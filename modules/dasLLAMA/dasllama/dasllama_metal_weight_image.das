options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_metal_weight_image shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_gguf   // kq_disk_bytes
require dasllama/dasllama_image   // image_source_stamp
require dasllama/dasllama_kqformat
require dasllama/dasllama_metal_mul   // bake_metal_plane
require dasllama/dasllama_weight_file public
require daslib/array_boost   // nolint:STYLE030 - temp_array, a generic the rule does not count
require daslib/fio
require daslib/strings_boost
require strings

//! The image a file's weights are served from on Metal: every plane of a `WeightFile`, the k planes as the kernels bind them. Its
//! layout is a function of the planes alone, so the image holds a head and bytes, and no directory. A file of Q8_0 needs none:
//!
//!     let KIND = ImageKind(family = "llama", version = 1ul)
//!     if (needs_image(file) && !image_stands(file, path, KIND)) { why = bake_image(file, path, KIND) }     // the server's bake
//!     if (needs_image(file)) { why = serve_image(file, path, KIND) }      // at load: the planes are the image's from here on

//! whose image it is: `version` is bumped with any change to the order a family takes its planes in
struct ImageKind {
    family : string
    version : uint64
}

let private MAGIC = 0x4745574C4D534144ul
let private VERSION = 1ul               //! bumped with any change to `lay_image` or to a baked plane's bytes
let private HEAD_BYTES = 16384ul
let private LINE = 256ul

struct ImageLayout {
    planes : array<FilePlane>           //! `WeightFile.planes`, each where the image has it
    bytes : uint64
}

def needs_image(f : WeightFile) : bool {
    for (p in f.planes) {
        return true if (is_baked(p))
    }
    return false
}

//! the image beside `source`. Its name does not start with the whole of `source`'s: the engine of dasLLAMA removes images of
//! that shape it cannot read
def image_path(source : string; kind : ImageKind) : string =>
    "{source |> ends_with(".gguf") ? slice(source, 0, length(source) - 5) : source}.{kind.family}-metal.dlim"

def private stored_bytes(p : FilePlane) : uint64 => p.norm ? uint64(p.values) * 4ul : uint64(kq_disk_bytes(p.fmt, p.values))

def private is_baked(p : FilePlane) : bool => !p.norm && !metal_reads_disk(p.fmt)

def lay_image(f : WeightFile) : ImageLayout {
    var lay = ImageLayout(bytes = HEAD_BYTES)
    lay.planes |> reserve(length(f.planes))
    for (p in f.planes) {
        var at = p
        at.shard = 0
        at.off = lay.bytes
        if (is_baked(p)) {
            let b = metal_plane_bytes(p.fmt, p.values)
            at.scales = at.off + (uint64(b.quants) + LINE - 1ul) / LINE * LINE
            lay.bytes = at.scales + uint64(b.scales)
        } else {
            lay.bytes += stored_bytes(p)
        }
        lay.bytes = (lay.bytes + LINE - 1ul) / LINE * LINE
        lay.planes |> push(at)
    }
    return <- lay
}

def private image_head(source : string; kind : ImageKind; bytes : uint64) : array<uint64> => <- [MAGIC, VERSION, kind.version, image_source_stamp(source), bytes]

//! the image beside `source` was baked from it, whole, by this layout
def image_stands(f : WeightFile; source : string; kind : ImageKind) : bool {
    let path = image_path(source, kind)
    let st = stat(path)
    return false if (!st.is_valid)
    var inscope lay <- lay_image(f)
    return false if (st.size != lay.bytes)
    var inscope want <- image_head(source, kind, lay.bytes)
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

struct private Writer {
    @do_not_delete file : FILE const?
    at : uint64
    failed : bool
}

def private append(var w : Writer; bytes : array<uint8> | #) {
    w.failed ||= long_fwrite(w.file, bytes) != long_length(bytes)
    w.at += uint64(long_length(bytes))
}

def private pad_to(var w : Writer; at : uint64) {
    return if (w.failed || w.at == at)
    var inscope zeros : array<uint8>
    zeros |> resize(int64(at - w.at))
    append(w, zeros)
}

def private write_planes(var w : Writer; f : WeightFile; lay : ImageLayout) {
    var inscope quants, scales : array<uint8>
    for (p, to in f.planes, lay.planes) {
        break if (w.failed)
        pad_to(w, to.off)
        unsafe {
            let from = reinterpret<uint8 const?>(f.shards[p.shard].base) + int64(p.off)
            if (is_baked(p)) {
                bake_metal_plane(p.fmt, from, p.values, quants, scales)
                append(w, quants)
                pad_to(w, to.scales)
                append(w, scales)
            } else {
                append(w, temp_array(from, int64(stored_bytes(p)), type<uint8>))
            }
        }
    }
    pad_to(w, lay.bytes)
}

//! writes the image of `f`, opened from `source`, beside it; "" = it stands, else why not
def bake_image(f : WeightFile; source : string; kind : ImageKind) : string {
    let path = image_path(source, kind)
    let part = "{path}.part"
    var inscope lay <- lay_image(f)
    var done = false
    fopen(part, "wb") $(file) {
        if (file != null) {
            var w = Writer(file = file)
            var inscope head <- image_head(source, kind, lay.bytes)
            w.failed = long_fwrite(file, head) != long_length(head) * 8l
            w.at = uint64(long_length(head)) * 8ul
            write_planes(w, f, lay)
            done = !w.failed
        }
    }
    if (done && rename(part, path)) return ""
    remove(part)
    return "cannot write {int64(lay.bytes >> 20ul)} MB to {path}"
}

//! `f`'s planes where its image has them, the GGUF let go
def serve_image(var f : WeightFile; source : string; kind : ImageKind) : string {
    if (!image_stands(f, source, kind)) return "{image_path(source, kind)} was not baked from this file"
    var bytes = 0ul
    var base = unsafe(fmap_open(image_path(source, kind), unsafe(addr(bytes))))
    if (base == null) return "cannot map {image_path(source, kind)}"
    var inscope lay <- lay_image(f)
    unmap(f)
    f.shards |> push(MappedShard(base = base, bytes = bytes))
    f.planes := lay.planes
    return ""
}
