options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_cuda_weight_image shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_cuda_common
require dasllama/dasllama_gpu_planes public
require math

//! A served file's weights on CUDA: the image `dasllama_gpu_planes` bakes and maps is the one block of card memory they stand in.
//!
//!     let card = cuda_mem_alloc(dev_image_bytes(file))
//!     let q = cud_plane_at(file, card, y.q)                       // for `cud_mul`
//!     land_cud_image(file, card, k.stream)

let private PIECE = 67108864ul

//! a served file's planes into the caller's `card`, `dev_image_bytes` of it; false = the card failed
def land_cud_image(f : WeightFile; card : uint64; var stream : void?) : bool {
    let bytes = dev_image_bytes(f)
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

def cud_plane_at(f : WeightFile; card : uint64; plane : int) : DevPlane {
    let p = f.planes[plane]
    return DevPlane(fmt = p.fmt, d = p.values / p.n, n = p.n, quants = card + p.off - IMAGE_HEAD, scales = card + p.scales - IMAGE_HEAD)
}

//! an F32 plane's address
def cud_norm_at(f : WeightFile; card : uint64; plane : int) : uint64 => card + f.planes[plane].off - IMAGE_HEAD
