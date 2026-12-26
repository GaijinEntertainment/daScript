options gen2
options _dasllama_internal = true

module _vulkan_image_cells shared public

require _discrete_image_cells
require _vulkan_readback
require dasllama/dasllama_vulkan_weight_image
require dasllama/dasllama_vulkan_mul
require strings

let private KIND = ImageKind(family = "made", home = "vulkan", version = 1ul, slab = VUL_SLAB)

def vulkan_image_round(t : T?) {
    discrete_image_round(t, KIND) $(f, want) {
        let absent = vulkan_absent()
        if (empty(absent) && vk_moe_init()) {
            planes_on_card(t, f, want)
            return
        }
        var inscope k <- make_vul_kit(64l)
        t |> success(starts_with(k.err, "no Vulkan card came up") && find(k.err, absent) >= 0, "a driver is told why: '{k.err}'")
        t |> skip("the file's half held; no Vulkan card to land it on")
    }
}

//! the card holds at every plane's place what the image holds
def private planes_on_card(t : T?; f : WeightFile; want : array<array<uint8>>) {
    var inscope w <- vul_image_room(f, KIND)
    t |> equal(length(w.bufs), long_length(f.planes) > f.apart ? 4 : 2, "a buffer for the planes and one for the floats, and as many for those that can be left out")
    return if (empty(w.bufs))
    land_vul_image(f, w)
    for (p, i in f.planes, count()) {
        if (p.norm) {
            var inscope floats <- download(vul_norm_at(f, w, i), type<uint8>)
            t |> equal(mismatch_exact(floats, want[i * 2]), 0, "plane {i} on the card")
            continue
        }
        if (p.book) {
            let book = vul_book_at(f, w, i)
            var inscope quants <- download(book.quants, type<uint8>)
            var inscope scales <- download(book.scales, type<uint8>)
            t |> equal(mismatch_exact(quants, want[i * 2]), 0, "codebook {i} on the card")
            t |> equal(mismatch_exact(scales, want[p.fmt == KqFmt.q8 ? i * 2 : i * 2 + 1]), 0, "codebook {i}'s scales on the card")
            continue
        }
        let plane = vul_plane_at(f, w, i)
        t |> equal(plane.d * plane.n, p.values)
        let at = plane_seats(w, plane)
        var inscope quants <- download(at.quants, type<uint8>)
        var inscope scales <- download(at.scales, type<uint8>)
        t |> equal(mismatch_exact(quants, want[i * 2]), 0, "plane {i} on the card")
        t |> equal(mismatch_exact(scales, want[i * 2 + 1]), 0, "plane {i}'s scales on the card")
    }
}
