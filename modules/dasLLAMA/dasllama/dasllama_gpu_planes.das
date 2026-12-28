options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_gpu_planes shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_convert   // kq_transcode_units
require dasllama/dasllama_gemm_schema   // the device blocks of a format
require dasllama/dasllama_gguf   // kq_disk_bytes
require dasllama/dasllama_kqformat
require dasllama/dasllama_layout   // kq_gather_rows_dev
require dasllama/dasllama_math   // reserve_resize
require dasllama/dasllama_mint_only public
require dasllama/dasllama_par
require dasllama/dasllama_weight_image public
require daslib/array_boost   // nolint:STYLE030 - temp_array, a generic the rule does not count
require daslib/math_bits
require daslib/math_boost   // round_up
require math

//! Weight planes the way a discrete card's kernels read them, CUDA's and Vulkan's alike: where they go in card memory, the bake of
//! a GGUF tensor into one, and the image of a whole file of them. No card is needed for any of it. A file is served from its image,
//! which past its head is the card memory the planes stand in, byte for byte, so a load is a copy. Every file needs one:
//!
//!     let KIND = ImageKind(family = "qwen35", home = "cuda", version = 1ul)       // slab = the most of one buffer, where there is a most
//!     if (!dev_image_stands(file, path, KIND)) { why = bake_dev_image(file, path, KIND) }     // the server's bake
//!     why = serve_dev_image(file, path, KIND)                     // at load: the planes are the image's from here on
//!
//! `dev_image_bytes(file, KIND.slab)` of card memory then hold it, and `dasllama_cuda_weight_image` or `dasllama_vulkan_weight_image` lands it.

//! a weight plane, `d` rows of `n` values: its bytes from the start of the memory its layout is in
struct DevPlane {
    fmt : KqFmt
    d : int64
    n : int64
    quants : uint64
    scales : uint64
    slab : int                      //!< the slab both are in
}

let private LINE_BLOCKS = 128l          //!< a plane starts on a whole one of these, so both its addresses are on the kernels' widest load

//! where planes go: `slabs` one after another, slab i from `slabs[i]` to `slabs[i + 1]`, the last to `bytes`
struct DevLayout {
    @exact_size planes : array<DevPlane>
    slabs : array<uint64>
    bytes : uint64
}

def slab_bytes(lay : DevLayout; slab : int) : uint64 => (slab + 1 < length(lay.slabs) ? lay.slabs[slab + 1] : lay.bytes) - lay.slabs[slab]

//! the formats a discrete card's kernels multiply
def dev_serves(f : KqFmt) : bool => f != KqFmt.mx4 && !kq_mlx_affine(f)

def dev_formats : array<KqFmt> => <- [for (slot in range(KQ_FMT_COUNT)); kq_fmt_of_slot(slot); where dev_serves(kq_fmt_of_slot(slot))]

//! a row of `f` weights is a multiple of this many values long where a home's kernels take whole `unit`s: `unit` or the format's block, the longer
def row_unit(f : KqFmt; unit : int64) : int64 => max(unit, kq_group_elems(f))

//! "" = the kernels of `home` multiply every weight of the file, by its format and by rows of whole groups of its blocks, or of whole
//! `unit`s of values where that is more, and look rows up in every codebook. No card is asked, so a file is refused before its image
//! is baked
def refuse_dev_planes(f : WeightFile; home : string; unit : int64 = 1l) : string {
    for (p in f.planes) {
        continue if (p.norm)
        if (p.book) {
            if (kq_walk_code(p.fmt) < 0) return "no {home} kernel looks rows up in a codebook of {p.fmt} weights"
            if (p.scale != 1.0) return "a codebook of {p.fmt} weights has a scale of its own beside it"
            continue
        }
        if (!dev_serves(p.fmt)) return "no {home} kernels multiply {p.fmt} weights"
        let whole = row_unit(p.fmt, unit)
        if (p.n % whole != 0l) return "no {home} kernel multiplies rows of {p.n} values by {p.fmt} weights: they go by whole {whole}s"
    }
    return ""
}

typedef PlaneSize = tuple<fmt : KqFmt; d : int64; n : int64>

def private slab_blocks(s : PlaneSize) : int64 => round_up(kq_blocks_for(s.n, s.d, s.fmt), LINE_BLOCKS)

def private run_bytes(f : KqFmt; blocks : int64) : uint64 {
    let b = dev_block_bytes(f)
    return image_line(uint64(blocks * b.qsb)) + image_line(uint64(dev_scale_bytes(b, blocks)))
}

//! the planes of `run`, all of format `f`, `blocks` between them, side by side from `lay.bytes`
def private place_run(var lay : DevLayout; sizes : array<PlaneSize>; f : KqFmt; run : array<int>; blocks : int64) {
    return if (empty(run))
    let b = dev_block_bytes(f)
    let scales_at = lay.bytes + image_line(uint64(blocks * b.qsb))
    var at = 0l
    for (i in run) {
        let s = sizes[i]
        lay.planes[i] = DevPlane(fmt = f, d = s.d, n = s.n, quants = lay.bytes + uint64(at * b.qsb), scales = scales_at + uint64(dev_scale_off(b, at)),
            slab = length(lay.slabs) - 1)
        at += slab_blocks(s)
    }
    lay.bytes += run_bytes(f, blocks)
}

//! Places for planes of `sizes`, those of one format side by side: a step multiplies neighbours in one launch. A slab is up to
//! `most` bytes, or one plane that takes more
def lay_dev_planes(sizes : array<PlaneSize>; most : uint64) : DevLayout {
    var lay = DevLayout(slabs <- [0ul])
    lay.planes |> reserve_resize(long_length(sizes))
    var inscope run : array<int>
    run |> reserve(length(sizes))
    for (f in dev_formats()) {
        var blocks = 0l
        for (s, i in sizes, count()) {
            continue if (s.fmt != f)
            let more = slab_blocks(s)
            if (lay.bytes - lay.slabs[length(lay.slabs) - 1] + run_bytes(f, blocks + more) > most) {
                place_run(lay, sizes, f, run, blocks)
                run |> clear()
                blocks = 0l
                lay.slabs |> push(lay.bytes) if (lay.bytes != lay.slabs[length(lay.slabs) - 1])
            }
            run |> push(i)
            blocks += more
        }
        place_run(lay, sizes, f, run, blocks)
        run |> clear()
    }
    return <- lay
}

//! `groups` groups of a GGUF tensor's blocks into quants and scales, on the job threads where there are any; `from`, `q` and `s` = the
//! bytes of a group in each of the three
[mint_only(description = "this converts a GGUF tensor's blocks into a discrete card's quants and scales")]
def private transcode_groups(f : KqFmt; disk : uint8 const?; var quants, scales : uint8?; groups, from, q, s : int64) {
    let piece = 1024l
    let pieces = int((groups + piece - 1l) / piece)
    maybe_parallel_for(0, pieces, is_job_que_available() ? min(pieces, 64) : 1) $(p0, p1) {
        unsafe {
            let u0 = int64(p0) * piece
            let u1 = min(int64(p1) * piece, groups)
            if (f == KqFmt.q8) {
                for (u in range64(u0, u1)) {
                    memcpy(scales + u * s, disk + u * from, s)
                    memcpy(quants + u * q, disk + u * from + s, q)
                }
            } else {
                kq_transcode_units(f, disk, quants, scales, u0, u1, from, q, s)
            }
        }
    }
}

//! the bytes of a codebook of `values`: a Q8_0 one is its file's blocks, each with its own scale, and any other the quants and the scales its
//! reader leaves
def dev_book_bytes(f : KqFmt; values : int64) : tuple<q : int64; s : int64> {
    return (q = kq_disk_bytes(f, values), s = 0l) if (f == KqFmt.q8)
    return (q = values / kq_unit(f) * kq_qsb(f), s = kq_sbytes(f, values / kq_unit(f)))
}

//! a codebook's blocks at `disk` as the kernels look rows up in them
[mint_only(description = "this converts a GGUF tensor's blocks into a discrete card's codebook")]
def bake_dev_book(f : KqFmt; disk : uint8 const?; values : int64; @exact_size var quants : array<uint8>; @exact_size var scales : array<uint8>) {
    let bytes = dev_book_bytes(f, values)
    quants |> reserve_resize(bytes.q)
    scales |> reserve_resize(bytes.s)
    unsafe {
        if (f == KqFmt.q8) {
            memcpy(addr(quants[0]), disk, bytes.q)
        } else {
            transcode_groups(f, disk, addr(quants[0]), addr(scales[0]), values / kq_group_elems(f), kq_disk_bytes(f, kq_group_elems(f)), kq_qsb(f) * kq_sgroup(f),
                kq_sbytes(f, kq_sgroup(f)))
        }
    }
}

//! a GGUF tensor's blocks at `disk`, `d` rows of `n` values, as the card reads them, on the job threads where there are any. `scale`
//! is the file's own factor for the whole tensor: an NVFP4 plane alone has a place for one
[mint_only(description = "this converts a GGUF tensor's blocks into a discrete card's weight plane")]
def bake_dev_plane(f : KqFmt; disk : uint8 const?; d, n : int64; @exact_size var quants : array<uint8>; @exact_size var scales : array<uint8>; scale : float = 1.0) {
    if (scale != 1.0 && f != KqFmt.nv4) {
        panic("dasLLAMA: a {f} plane has no place for a tensor's own scale")
    }
    let bytes = dev_rows_bytes(f, n, d)
    let b = dev_block_bytes(f)
    let sb = kq_sb(f)                   // a superblock's rows are laid out once more, in the card's order
    let units = d * n / kq_group_elems(f)
    let from = kq_disk_bytes(f, kq_group_elems(f))
    let q = b.sgroup * (sb ? kq_qsb(f) : b.qsb)
    let s = sb ? kq_sbytes(f, b.sgroup) : b.ssb
    quants |> reserve_resize(bytes.q)
    scales |> reserve_resize(bytes.s)
    var inscope @exact_size file_quants : array<uint8>
    var inscope @exact_size file_scales : array<uint8>
    file_quants |> reserve_resize(sb ? units * q : 0l)
    file_scales |> reserve_resize(sb ? units * s : 0l)
    unsafe {
        var qp = sb ? addr(file_quants[0]) : addr(quants[0])
        var sp = sb ? addr(file_scales[0]) : addr(scales[0])
        transcode_groups(f, disk, qp, sp, units, from, q, s)
    }
    if (sb) {
        gather_dev_plane(f, file_quants, file_scales, d, n, quants, scales, scale)
    }
}

//! quants and scales of `d` rows of `n` values of a superblock format, in file order, into a card's, `scale` over all of them
[mint_only(description = "this converts a weight plane into the order a discrete card's kernels read")]
def gather_dev_plane(f : KqFmt; file_quants, file_scales : array<uint8>; d, n : int64; @exact_size var quants, scales : array<uint8>; scale : float) {
    let bytes = dev_rows_bytes(f, n, d)
    let factor <- [float_bits_to_uint(scale)]
    quants |> reserve_resize(bytes.q)
    scales |> reserve_resize(bytes.s)
    unsafe {
        kq_gather_rows_dev(f, addr<uint8 const?>(file_quants[0]), addr<uint8 const?>(file_scales[0]), n, d, d, quants, scales, 0l, 0l, factor)
    }
}

//! ... of a plane the file has in floats, whose rows go straight into Q8_0's quants and scales; a `wide` one's with their zeros
[mint_only(description = "this quantizes a tensor of floats into a discrete card's Q8_0 quants and scales")]
def bake_dev_floats(f : WeightFile; p : FilePlane; @exact_size var quants : array<uint8>; @exact_size var scales : array<uint8>) {
    let n = stored_row(p)
    let rows = stored_values(p) / n
    let bytes = dev_rows_bytes(KqFmt.q8, n, rows)
    quants |> reserve_resize(bytes.q)
    scales |> reserve_resize(bytes.s)
    let at_once = max(FLOATS_AT_ONCE / n, 1l)
    var inscope @exact_size floats : array<float>
    var inscope @exact_size whole_scales : array<float>
    for (piece in range64((rows + at_once - 1l) / at_once)) {
        let at = piece * at_once
        let many = min(rows - at, at_once)
        plane_rows(f, p, at, many, floats)
        unsafe {
            quantize_rows_q8_halves(addr<float const?>(floats[0]), n, many, addr<int8?>(quants[at * n]), addr<uint16?>(scales[at * n / 32l * 2l]), whole_scales)
        }
    }
}

//! the rows of one pass: a decode step's, a stream each, or a prefill window's
struct MulRun {
    rows : int64
    step : bool
}

def step_rows(rows : int64) : MulRun => MulRun(rows = rows, step = true)
def window_rows(rows : int64) : MulRun => MulRun(rows = rows)

let WINDOW_PAD = 128l               //!< a window's rows are padded to whole ones of these at the most

//! the rows a window's buffers have room for
def padded_rows(rows : int64) : int64 => round_up(rows, WINDOW_PAD)

//! the runs of up to `most.rows` whose plans differ: every step, and a window at each whole tile and under one
def each_run(most : MulRun; blk : block<(run : MulRun) : void>) {
    let grain = most.step ? 1l : 32l
    for (i in range64(1l, (most.rows + grain - 1l) / grain + 1l)) {
        invoke(blk, MulRun(rows = i * grain, step = most.step))
        if (!most.step && i == 1l) {
            invoke(blk, window_rows(1l))
        }
    }
}

def private common_rows(planes : array<DevPlane>) : int64 {
    var a = planes[0].d
    for (p in planes) {
        var b = p.d
        while (b != 0l) {
            let rest = a % b
            a = b
            b = rest
        }
    }
    return a
}

//! the blocks from `from` to `to`, one block of card memory holding both; -1 = no launch reaches one from the other
def private blocks_between(from, to : DevPlane) : int64 {
    return -1l if (to.slab != from.slab || to.fmt != from.fmt || to.quants < from.quants || to.scales < from.scales)
    let b = dev_block_bytes(from.fmt)
    let blocks = int64(to.quants - from.quants) / b.qsb
    return (blocks * b.qsb == int64(to.quants - from.quants) && blocks % b.sgroup == 0l && blocks < 1l << 32l
        && uint64(dev_scale_off(b, blocks)) == to.scales - from.scales) ? blocks : -1l
}

let private PIECES_MOST = 16l

//! A step's one launch over planes that multiply the same x, their output rows side by side: a pair of words for every `piece` of
//! them, its block from the plane `first` and x's, 0. No pairs = a launch each
struct DevJoin {
    first : int
    piece : int64
    pairs : array<uint>
}

def join_dev_planes(planes : array<DevPlane>) : DevJoin {
    var j = DevJoin()
    return <- j if (length(planes) < 2)
    j.piece = common_rows(planes)
    var rows = 0l
    for (p, i in planes, count()) {
        rows += p.d
        j.first = p.quants < planes[j.first].quants ? i : j.first
    }
    return <- j if (rows / j.piece > PIECES_MOST)
    j.pairs |> resize(rows / j.piece * 2l)
    var n = 0l
    for (p in planes) {
        let at = blocks_between(planes[j.first], p)
        if (at < 0l) {
            j.pairs |> clear()
            return <- j
        }
        for (i in range64(p.d / j.piece)) {
            j.pairs[n] = uint(at + kq_blocks_for(p.n, i * j.piece, p.fmt))
            n += 2l
        }
    }
    return <- j
}

let private VERSION = 1ul           //!< bumped with any change to where a plane goes, or to a baked plane's bytes

//! the image `f`'s planes are served from: past its head it is the card memory they stand in, byte for byte, slabs of weights and
//! then the floats and codebooks. The planes `f` has `apart` come after all of it, laid out alike: without them the rest stands where it stood
struct DevImage {
    file : ImageLayout
    slabs : array<uint64>           //!< where each starts in card memory, those of floats and codebooks among them
    bytes : uint64                  //!< of card memory
}

def lay_dev_image(f : WeightFile; most : uint64) : DevImage {
    let all = long_length(f.planes)
    let apart = min(f.apart, all)
    // an image laid out for other buffers is not this one, though the bytes may be as many
    var lay = DevImage(file = ImageLayout(version = VERSION ^ ~most, bytes = IMAGE_HEAD))
    lay_part(lay, f, range64(0l, apart), most)
    lay_part(lay, f, range64(apart, all), most)
    lay.bytes = lay.file.bytes - IMAGE_HEAD
    return <- lay
}

def private multiplied(p : FilePlane) : bool => !p.norm && !p.book

def private lay_part(var lay : DevImage; f : WeightFile; part : range64; most : uint64) {
    let start = lay.file.bytes
    var inscope sizes : array<PlaneSize>
    sizes |> reserve(part.y - part.x)
    for (i in part) {
        let p = as_stored(f.planes[i])
        sizes |> push((fmt = p.fmt, d = p.values / p.n, n = p.n)) if (multiplied(p))
    }
    var inscope at <- lay_dev_planes(sizes, most)
    lay.slabs |> reserve(long_length(lay.slabs) + long_length(at.slabs) + 1l)
    if (at.bytes > 0ul) {
        for (slab in at.slabs) {
            lay.slabs |> push(start - IMAGE_HEAD + slab)
        }
    }
    lay.file.bytes = image_line(start + at.bytes)
    let floats = lay.file.bytes
    var nth = 0
    lay.file.planes |> reserve(long_length(lay.file.planes) + part.y - part.x)
    for (i in part) {
        var to = as_stored(f.planes[i])
        to.shard = 0
        to.exact = false        // a card multiplies it as Q8_0
        if (to.norm) {
            to.off = lay.file.bytes
            lay.file.bytes = image_line(lay.file.bytes + uint64(to.values) * 4ul)
        } elif (to.book) {
            let bytes = dev_book_bytes(to.fmt, to.values)
            to.off = lay.file.bytes
            to.scales = bytes.s == 0l ? to.off : image_line(to.off + uint64(bytes.q))
            lay.file.bytes = image_line(to.scales + uint64(bytes.s == 0l ? bytes.q : bytes.s))
        } else {
            to.off = start + at.planes[nth].quants
            to.scales = start + at.planes[nth].scales
            nth++
        }
        lay.file.planes |> push(to)
    }
    if (floats < lay.file.bytes) {
        lay.slabs |> push(floats - IMAGE_HEAD)
    }
}

def dev_image_stands(f : WeightFile; source : string; kind : ImageKind) : bool {
    var inscope lay <- lay_dev_image(f, kind.slab)
    return layout_stands(lay.file, source, kind)
}

//! writes the image of `f`, opened from `source`, beside it; "" = it stands, else why not
[mint_only(root = true, description = "this bakes a file's image for a card with memory of its own")]
def bake_dev_image(f : WeightFile; source : string; kind : ImageKind) : string {
    var inscope lay <- lay_dev_image(f, kind.slab)
    var inscope room : array<uint8>
    var inscope @exact_size file_quants : array<uint8>
    var inscope @exact_size quants : array<uint8>
    var inscope @exact_size scales : array<uint8>
    return write_image(lay.file, source, kind) $(var w) {
        for (p, to in f.planes, lay.file.planes) {
            break if (w.failed)
            if (p.floats >= 0 && multiplied(p)) {
                bake_dev_floats(f, p, quants, scales)
                put_at(w, to.off, quants)
                put_at(w, to.scales, scales)
                continue
            }
            if (is_folder_coded(p)) {
                plane_codes(f, p, file_quants, room)
                gather_dev_plane(p.fmt, file_quants, room, p.values / p.n, p.n, quants, scales, p.scale)
                put_at(w, to.off, quants)
                put_at(w, to.scales, scales)
                continue
            }
            let from = plane_blocks(f, p, room)
            if (p.norm) {
                put_at(w, to.off, unsafe(temp_array(from, p.values * 4l, type<uint8>)))
            } elif (p.book) {
                bake_dev_book(p.fmt, from, p.values, quants, scales)
                put_at(w, to.off, quants)
                put_at(w, to.scales, scales) if (!empty(scales))
            } else {
                bake_dev_plane(p.fmt, from, p.values / p.n, p.n, quants, scales, p.scale)
                put_at(w, to.off, quants)
                put_at(w, to.scales, scales)
            }
        }
    }
}

//! `f`'s planes where its image has them, the file let go
def serve_dev_image(var f : WeightFile; source : string; kind : ImageKind) : string {
    var inscope lay <- lay_dev_image(f, kind.slab)
    return map_image(f, lay.file, source, kind)
}

//! the bytes a served file's planes take on the card, in slabs of up to `most`: those it has `apart` only while it has them
def dev_image_bytes(f : WeightFile; most : uint64 = ~0ul) : uint64 {
    var inscope lay <- lay_dev_image(f, most)
    return lay.bytes
}
