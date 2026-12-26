options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_vulkan_weight_image shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_gpu_planes public
require dasllama/dasllama_gpu_rail   // RailBuf
require dasllama/dasllama_vulkan_mul   // the weights' buffers

//! A served file's weights on Vulkan: the image `dasllama_gpu_planes` bakes and maps is the buffers they stand in, one after another.
//!
//!     let KIND = ImageKind(family = "qwen35", home = "vulkan", version = 1ul, slab = VUL_SLAB)
//!     var w <- vul_image_room(file, KIND)                         // no buffers = the card has not dev_image_bytes(file, KIND.slab)
//!     let q = vul_plane_at(file, w, y.q)                          // for `vul_mul`
//!     land_vul_image(file, w)

//! room for a served file's planes, a buffer for each slab, of weights or of floats and codebooks; no buffers = the card has not that much.
//! Planes the file had `apart` and that were taken off it get none
def vul_image_room(f : WeightFile; kind : ImageKind) : VulWeights {
    var inscope lay <- lay_dev_image(f, kind.slab)
    return <- vul_weights(lay.slabs, lay.bytes)
}

//! ... and the planes into it
def land_vul_image(f : WeightFile; w : VulWeights) {
    var at = 0ul
    for (buf, end in w.bufs, w.ends) {
        unsafe {
            put_bytes(RailBuf(dev = buf, bytes = int64(end - at)), reinterpret<uint8 const?>(f.shards[0].base) + int64(IMAGE_HEAD + at))
        }
        at = end
    }
}

def vul_plane_at(f : WeightFile; w : VulWeights; plane : int) : DevPlane {
    let p = f.planes[plane]
    let at = p.off - IMAGE_HEAD
    return DevPlane(fmt = p.fmt, d = p.values / p.n, n = p.n, quants = at, scales = p.scales - IMAGE_HEAD, slab = slab_of(w, at))
}

//! an F32 plane's place
def vul_norm_at(f : WeightFile; w : VulWeights; plane : int) : RailBuf {
    let p = f.planes[plane]
    return seat_of(w, p.off - IMAGE_HEAD, p.values * 4l)
}

//! a codebook's two runs, the same one twice where each block has its own scale
def vul_book_at(f : WeightFile; w : VulWeights; plane : int) : PlaneSeats {
    let p = f.planes[plane]
    let bytes = dev_book_bytes(p.fmt, p.values)
    return (quants = seat_of(w, p.off - IMAGE_HEAD, bytes.q), scales = seat_of(w, p.scales - IMAGE_HEAD, bytes.s == 0l ? bytes.q : bytes.s))
}
