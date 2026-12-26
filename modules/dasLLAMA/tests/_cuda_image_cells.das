options gen2
options _dasllama_internal = true

module _cuda_image_cells shared public

require _discrete_image_cells
require dasllama/dasllama_cuda_weight_image
require dasllama/dasllama_cuda_mul

let private KIND = ImageKind(family = "made", home = "cuda", version = 1ul)

def cuda_image_round(t : T?) {
    discrete_image_round(t, KIND) $(f, want) {
        if (cud_init()) {
            planes_on_card(t, f, want)
        } else {
            t |> skip("the file's half held; no CUDA card to land it on")
        }
    }
}

//! the card holds at every plane's address what the image holds
def private planes_on_card(t : T?; f : WeightFile; want : array<array<uint8>>) {
    let card = cuda_mem_alloc(dev_image_bytes(f))
    t |> success(card != 0ul && land_cud_image(f, card, g_cud.stream))
    return if (card == 0ul)
    for (p, i in f.planes, count()) {
        let w = cud_plane_at(f, card, i)
        var inscope quants <- buf_download(p.norm ? cud_norm_at(f, card, i) : w.quants, length(want[i * 2]), type<uint8>)
        t |> equal(mismatch_exact(quants, want[i * 2]), 0, "plane {i} on the card")
        if (has_scales(p)) {
            t |> equal(w.d * w.n, p.values)
            var inscope scales <- buf_download(w.scales, length(want[i * 2 + 1]), type<uint8>)
            t |> equal(mismatch_exact(scales, want[i * 2 + 1]), 0, "plane {i}'s scales on the card")
        }
    }
    cuda_mem_free(card)
}
