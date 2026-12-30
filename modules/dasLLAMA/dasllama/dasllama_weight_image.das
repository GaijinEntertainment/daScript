options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_weight_image shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_convert   // floats to Q8_0
require dasllama/dasllama_gguf
require dasllama/dasllama_image   // image_source_stamp
require dasllama/dasllama_math   // reserve_resize
require dasllama/dasllama_weight_file public
require daslib/f16_cvt
require daslib/fio
require daslib/strings_boost
require math
require strings

//! The image a file's weights are served from: every plane of a `WeightFile` as one home's kernels read it. A home lays the planes
//! out as a function of the file's planes alone, so an image holds a head and bytes, and no directory. The homes' own halves are
//! `dasllama_metal_weight_image`, and `dasllama_gpu_planes` for the cards with memory of their own

//! whose image it is: `version` is bumped with any change to the order a family takes its planes in
struct ImageKind {
    family : string
    home : string
    version : uint64
    slab : uint64 = ~0ul                //!< the most bytes of one buffer of a card's: planes are laid out for buffers of it
    beside : string                     //!< the file whose planes the image has beside the source's, "" = none
}

struct ImageLayout {
    version : uint64                    //! the home's, bumped with any change to where it puts a plane or to a baked plane's bytes
    planes : array<FilePlane>           //! `WeightFile.planes`, each where the image has it
    bytes : uint64
}

let private MAGIC = 0x4745574C4D534144ul
let IMAGE_HEAD = 16384ul                //! a layout's first plane is here
let IMAGE_LINE = 256ul

def image_line(at : uint64) : uint64 => (at + IMAGE_LINE - 1ul) / IMAGE_LINE * IMAGE_LINE

//! the image beside `source`, one whichever part of a split model that is. Its name does not start with the whole of the file's: the
//! engine of dasLLAMA removes images of that shape it cannot read
def image_path(source : string; kind : ImageKind) : string {
    let beside = empty(kind.beside) ? "" : "-{trim_suffix(base_name(kind.beside), ".gguf")}"
    return "{trim_suffix(gguf_head_part(trim_suffix(source, "/")), ".gguf")}.{kind.family}-{kind.home}{beside}.dlim"
}

def private image_head(source : string; kind : ImageKind; lay : ImageLayout) : array<uint64> {
    let stamp = image_source_stamp(source)
    return <- [MAGIC, lay.version, kind.version, empty(kind.beside) ? stamp : hash_combine64(stamp, image_source_stamp(kind.beside)), lay.bytes]
}

//! the image beside `source` was baked from it, whole, by this layout
def layout_stands(lay : ImageLayout; source : string; kind : ImageKind) : bool {
    let path = image_path(source, kind)
    let st = stat(path)
    return false if (!st.is_valid || st.size != lay.bytes)
    var inscope want <- image_head(source, kind, lay)
    var inscope have : array<uint64>
    have |> resize(length(want))
    fopen(path, "rb") $(file) {
        if (file != null) {
            fread(file, have)
        }
    }
    for (h, w in have, want) {
        return false if (h != w)
    }
    return true
}

struct ImageWriter {
    @do_not_delete file : FILE const?
    at : uint64
    top : uint64                        //! the end of the furthest plane written
    failed : bool
}

//! `bytes` at `at` of the image; what nobody writes is zeros
def put_at(var w : ImageWriter; at : uint64; bytes : array<uint8> | #) {
    return if (w.failed || empty(bytes))
    if (w.at != at) {
        w.failed = fseek(w.file, int64(at), seek_set) != 0l
    }
    w.failed ||= long_fwrite(w.file, bytes) != long_length(bytes)
    w.at = at + uint64(long_length(bytes))
    w.top = max(w.top, w.at)
}

let FLOATS_AT_ONCE = 4194304l       //!< values, a whole number of Q8_0's blocks

//! plane `p` as an image has it: a `wide` one with its zeros
def as_stored(p : FilePlane) : FilePlane {
    var to = p
    to.values = stored_values(p)
    to.n = stored_row(p)
    to.wide = false
    return to
}

//! a folder's tensors of plane `p`, each with the place its values start at in the plane
def private made_of(f : WeightFile; p : FilePlane) : array<tuple<tensor : int; at : int64>> =>
    <- [for (t, at in [p.tensor, p.after], [0l, f.folder[0].tensors[p.tensor].n_elem]); (tensor = t, at = at); where t >= 0]

//! `n` values from the `at`th, whole rows, of a weight plane a folder has in floats
def private folder_floats(f : WeightFile; p : FilePlane; at, n : int64; @exact_size var wide : array<float>) {
    if (p.after >= 0) {
        wide |> clear()         // what the resize adds to nothing is zeros
    }
    wide |> reserve_resize(n)
    var inscope none : array<uint8>
    for (part in made_of(f, p)) {
        let t & = unsafe(f.folder[0].tensors[part.tensor])
        let from = max(at, part.at)
        let to = min(at + n, part.at + t.n_elem)
        if (from < to) {
            gguf_read_tensor_f32(f.folder[0], none, t.name, wide, from - at, to - from, from - part.at)
        }
    }
}

//! `n` values from the `at`th of a weight plane the file has in floats, widened into `wide`; a folder's, whole rows of them
def plane_floats(f : WeightFile; p : FilePlane; at, n : int64; @exact_size var wide : array<float>) {
    if (p.tensor >= 0) {
        folder_floats(f, p, at, n, wide)
        return
    }
    wide |> reserve_resize(n)
    unsafe {
        let here = reinterpret<uint8 const?>(f.shards[p.shard].base) + int64(p.off) + ggml_type_bytes(p.floats, at)
        if (p.floats == GGML_TYPE_BF16) {
            widen_bf16(addr(wide[0]), reinterpret<uint16 const?>(here), n)
        } elif (p.floats == GGML_TYPE_F16) {
            cvt_f16_to_f32(addr(wide[0]), reinterpret<uint16 const?>(here), n)
        } else {
            memcpy(addr(wide[0]), here, n * 4l)
        }
    }
}

//! ... `rows` rows of the plane from row `at`, each of a `wide` one with the zeros that make it whole; past the file's last row are rows of zeros
[mint_only(description = "this converts the rows of a plane a file has in floats into whole ones")]
def plane_rows(f : WeightFile; p : FilePlane; at, rows : int64; @exact_size var floats : array<float>) {
    let n = stored_row(p)
    let there = clamp(p.values / p.n - at, 0l, rows)
    if (n == p.n && there == rows) {
        plane_floats(f, p, at * n, rows * n, floats)
        return
    }
    floats |> clear()       // what the resize adds to nothing is zeros
    floats |> reserve_resize(rows * n)
    var inscope @exact_size row : array<float>
    for (r in range64(there)) {
        plane_floats(f, p, (at + r) * p.n, p.n, row)
        unsafe {
            memcpy(addr(floats[r * n]), addr(row[0]), p.n * 4l)
        }
    }
}

//! a folder has the codes and the scales of plane `p` apart, in MLX's formats or in NVFP4: `plane_codes` reads it, and `plane_blocks` does not
def is_folder_coded(p : FilePlane) : bool => p.tensor >= 0 && p.floats < 0

//! ... its quants and its scales, in file order
[mint_only(description = "this puts a folder's codes and scales in the planes of their format")]
def plane_codes(f : WeightFile; p : FilePlane; @exact_size var quants, scales : array<uint8>) {
    let units = p.values / kq_unit(p.fmt)
    if (p.after >= 0) {         // its rows do not fill it, and what the resizes add to nothing is zeros
        quants |> clear()
        scales |> clear()
    }
    quants |> reserve_resize(units * kq_qsb(p.fmt))
    scales |> reserve_resize(kq_sbytes(p.fmt, units))
    var inscope none : array<uint8>
    for (part in made_of(f, p)) {
        let t & = unsafe(f.folder[0].tensors[part.tensor])
        gguf_transcode_kq(f.folder[0], none, t.name, p.fmt, quants, scales, part.at, t.n_elem)
    }
}

//! the blocks of weight plane `p` in its format: where the file has them, or, of a plane it has in floats, Q8_0's, made into `room`
[mint_only(description = "this converts a plane a file has in floats into Q8_0 blocks")]
def plane_blocks(f : WeightFile; p : FilePlane; var room : array<uint8>) : uint8 const? {
    var from : uint8 const?
    unsafe {
        from = reinterpret<uint8 const?>(f.shards[p.shard].base) + int64(p.off)
    }
    return from if (p.floats < 0)
    room |> reserve_resize(kq_disk_bytes(KqFmt.q8, p.values))
    var inscope @exact_size wide : array<float>
    var inscope scales : array<float>
    var inscope quants : array<int8>
    let most = min(p.values, max(FLOATS_AT_ONCE / p.n, 1l) * p.n)       // whole rows
    quants |> resize(most)
    scales |> resize(most / 32l)
    for (piece in range64((p.values + most - 1l) / most)) {
        let at = piece * most
        let n = min(p.values - at, most)
        plane_floats(f, p, at, n, wide)
        unsafe {
            quantize_q8_0_into(wide, n, quants, scales, 0l, 0l)
            for (b in range64(n / 32l)) {
                var to = addr(room[(at / 32l + b) * 34l])
                *reinterpret<uint16?>(to) = uint16(f32_to_f16(scales[b]))
                memcpy(to + 2, addr(quants[b * 32l]), 32)
            }
        }
    }
    return unsafe(addr<uint8 const?>(room[0]))
}

//! ... of a `wide` plane of weights: half floats, the rows and the values of a row its zeros make whole
[mint_only(description = "this converts a plane a file has in floats into half floats")]
def plane_halves(f : WeightFile; p : FilePlane; @exact_size var room : array<uint8>) : uint8 const? {
    let rows = p.values / p.n
    let n = stored_row(p)
    if (stored_values(p) != p.values) {
        room |> clear()         // what the resize adds to nothing is zeros
    }
    room |> reserve_resize(int64(stored_bytes(p)))
    var inscope @exact_size floats : array<float>
    unsafe {
        let from = reinterpret<uint8 const?>(f.shards[p.shard].base) + int64(p.off)
        var halves = addr<uint16?>(room[0])
        for (r in range64(rows)) {
            if (p.floats == GGML_TYPE_F16) {
                memcpy(halves + r * n, from + r * p.n * 2l, p.n * 2l)
            } else {
                plane_floats(f, p, r * p.n, p.n, floats)
                cvt_f32_to_f16(halves + r * n, addr(floats[0]), p.n)
            }
        }
        return addr<uint8 const?>(room[0])
    }
}

//! writes the image of `lay` beside `source`, its planes by `planes`; "" = it stands, else why not
def write_image(lay : ImageLayout; source : string; kind : ImageKind; planes : block<(var w : ImageWriter) : void>) : string {
    let path = image_path(source, kind)
    let part = "{path}.part"
    var halves, whole = 0
    for (p in lay.planes) {
        halves += p.wide && p.floats >= 0 && p.floats != GGML_TYPE_F16 ? 1 : 0
        whole += p.exact && !p.wide && p.floats != GGML_TYPE_F32 ? 1 : 0
    }
    if (whole > 0) {
        to_log(LOG_INFO, "{base_name(source)}: {whole} of its weight tensors are floats of another sort, and are served as whole floats\n")
    }
    if (halves > 0) {
        to_log(LOG_INFO, "{base_name(source)}: {halves} of its weight tensors are floats of another sort, and are served as half floats\n")
    }
    var done = false
    fopen(part, "wb") $(file) {
        if (file != null) {
            var w = ImageWriter(file = file)
            var inscope head <- image_head(source, kind, lay)
            w.failed = long_fwrite(file, head) != long_length(head) * 8l
            w.at = uint64(long_length(head)) * 8ul
            invoke(planes, w)
            if (w.top < lay.bytes) {
                var inscope last <- [0u8]
                put_at(w, lay.bytes - 1ul, last)
            }
            done = !w.failed
        }
    }
    if (done && rename(part, path)) return ""
    remove(part)
    return "cannot write {int64(lay.bytes >> 20ul)} MB to {path}"
}

//! the weight planes the file has in floats and the image in Q8_0
def private count_floats_as_q8(f : WeightFile) : int {
    var n = 0
    for (p in f.planes) {
        n += p.floats >= 0 && !p.wide && !p.exact ? 1 : 0
    }
    return n
}

//! `f`'s planes where the image of `lay` has them, the file let go
def map_image(var f : WeightFile; lay : ImageLayout; source : string; kind : ImageKind) : string {
    if (!layout_stands(lay, source, kind)) return "{image_path(source, kind)} was not baked from this file"
    var bytes = 0ul
    var base = unsafe(fmap_open(image_path(source, kind), unsafe(addr(bytes))))
    if (base == null) return "cannot map {image_path(source, kind)}"
    let floats = count_floats_as_q8(f)
    if (floats > 0) {
        to_log(LOG_WARNING, "{base_name(source)}: {floats} of its weight tensors are floats, and are served as Q8_0\n")
    }
    unmap(f)
    f.shards |> push(MappedShard(base = base, bytes = bytes))
    f.planes := lay.planes
    for (p in f.planes) {
        p.tensor = -1
        p.after = -1
    }
    return ""
}
