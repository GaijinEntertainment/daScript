options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_cuda_weight_image shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_cuda_mul   // the planes and their bake
require dasllama/dasllama_kqformat
require dasllama/dasllama_weight_image public
require daslib/array_boost   // nolint:STYLE030 - temp_array, a generic the rule does not count
require math

//! The image a file's weights are served from on CUDA: past its head it is the one block of card memory they stand in, byte for
//! byte, so a load is a copy. Every file needs one:
//!
//!     let KIND = ImageKind(family = "qwen35", home = "cuda", version = 1ul)
//!     if (!cud_image_stands(file, path, KIND)) { why = bake_cud_image(file, path, KIND) }     // the server's bake
//!     why = serve_cud_image(file, path, KIND)                     // at load: the planes are the image's from here on
//!     let q = cud_plane_at(file, card, y.q)                       // for `cud_mul`; `card` has room for cud_image_bytes(file)
//!     land_cud_image(file, card, k.stream)

let private VERSION = 1ul

def private lay_cud_image(f : WeightFile) : ImageLayout {
    var inscope at <- lay_cud_planes([for (p in f.planes); (fmt = p.fmt, d = p.values / p.n, n = p.n); where !p.norm])
    var lay = ImageLayout(version = VERSION, bytes = image_line(IMAGE_HEAD + at.bytes))
    lay.planes |> reserve(length(f.planes))
    var nth = 0
    for (p in f.planes) {
        var to = p
        to.shard = 0
        if (p.norm) {
            to.off = lay.bytes
            lay.bytes = image_line(lay.bytes + uint64(p.values) * 4ul)
        } else {
            to.off = IMAGE_HEAD + at.planes[nth].quants
            to.scales = IMAGE_HEAD + at.planes[nth].scales
            nth++
        }
        lay.planes |> push(to)
    }
    return <- lay
}

def cud_image_stands(f : WeightFile; source : string; kind : ImageKind) : bool {
    var inscope lay <- lay_cud_image(f)
    return layout_stands(lay, source, kind)
}

//! writes the image of `f`, opened from `source`, beside it; "" = it stands, else why not. It needs no card
def bake_cud_image(f : WeightFile; source : string; kind : ImageKind) : string {
    var inscope lay <- lay_cud_image(f)
    var inscope quants, scales : array<uint8>
    return write_image(lay, source, kind) $(var w) {
        for (p, to in f.planes, lay.planes) {
            break if (w.failed)
            unsafe {
                let from = reinterpret<uint8 const?>(f.shards[p.shard].base) + int64(p.off)
                if (p.norm) {
                    put_at(w, to.off, temp_array(from, p.values * 4l, type<uint8>))
                } else {
                    bake_cud_plane(p.fmt, from, p.values / p.n, p.n, quants, scales)
                    put_at(w, to.off, quants)
                    put_at(w, to.scales, scales)
                }
            }
        }
    }
}

//! `f`'s planes where its image has them, the GGUF let go
def serve_cud_image(var f : WeightFile; source : string; kind : ImageKind) : string {
    var inscope lay <- lay_cud_image(f)
    return map_image(f, lay, source, kind)
}

let private PIECE = 67108864ul

//! the bytes a served file takes on the card
def cud_image_bytes(f : WeightFile) : uint64 => f.shards[0].bytes - IMAGE_HEAD

//! a served file's planes into the caller's `card`, `cud_image_bytes` of it; false = the card failed
def land_cud_image(f : WeightFile; card : uint64; var stream : void?) : bool {
    let bytes = cud_image_bytes(f)
    var at = 0ul
    var sent = true
    while (sent && at < bytes) {
        let n = min(PIECE, bytes - at)
        unsafe {
            let from = reinterpret<uint8 const?>(f.shards[0].base) + int64(IMAGE_HEAD + at)
            sent = cuda_memcpy_htod(card + at, reinterpret<void?>(from), n, stream)
        }
        at += n
    }
    return sent && cud_sync()
}

def cud_plane_at(f : WeightFile; card : uint64; plane : int) : CudPlane {
    let p = f.planes[plane]
    return CudPlane(fmt = p.fmt, d = p.values / p.n, n = p.n, quants = card + p.off - IMAGE_HEAD, scales = card + p.scales - IMAGE_HEAD)
}

//! an F32 plane's address
def cud_norm_at(f : WeightFile; card : uint64; plane : int) : uint64 => card + f.planes[plane].off - IMAGE_HEAD
