options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_weight_image shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_image   // image_source_stamp
require dasllama/dasllama_weight_file public
require daslib/fio
require daslib/strings_boost
require math
require strings

//! The image a file's weights are served from: every plane of a `WeightFile` as one home's kernels read it. A home lays the planes
//! out as a function of the file's planes alone, so an image holds a head and bytes, and no directory. The homes' own halves are
//! `dasllama_metal_weight_image` and `dasllama_cuda_weight_image`

//! whose image it is: `version` is bumped with any change to the order a family takes its planes in
struct ImageKind {
    family : string
    home : string
    version : uint64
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

//! the image beside `source`. Its name does not start with the whole of `source`'s: the engine of dasLLAMA removes images of
//! that shape it cannot read
def image_path(source : string; kind : ImageKind) : string =>
    "{source |> ends_with(".gguf") ? slice(source, 0, length(source) - 5) : source}.{kind.family}-{kind.home}.dlim"

def private image_head(source : string; kind : ImageKind; lay : ImageLayout) : array<uint64> =>
    <- [MAGIC, lay.version, kind.version, image_source_stamp(source), lay.bytes]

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

//! writes the image of `lay` beside `source`, its planes by `planes`; "" = it stands, else why not
def write_image(lay : ImageLayout; source : string; kind : ImageKind; planes : block<(var w : ImageWriter) : void>) : string {
    let path = image_path(source, kind)
    let part = "{path}.part"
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

//! `f`'s planes where the image of `lay` has them, the GGUF let go
def map_image(var f : WeightFile; lay : ImageLayout; source : string; kind : ImageKind) : string {
    if (!layout_stands(lay, source, kind)) return "{image_path(source, kind)} was not baked from this file"
    var bytes = 0ul
    var base = unsafe(fmap_open(image_path(source, kind), unsafe(addr(bytes))))
    if (base == null) return "cannot map {image_path(source, kind)}"
    unmap(f)
    f.shards |> push(MappedShard(base = base, bytes = bytes))
    f.planes := lay.planes
    return ""
}
