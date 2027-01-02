options gen2
options stack = 1048576
options persistent_heap   // what one test maps goes before the next maps its own
options _dasllama_internal = true

require dastest/testing_boost public
require ../_made_folder.das
require ../_made_qwen35.das
require dasllama/dasllama_common   // apply_box_profile_runtime
require dasllama/dasllama_kqformat
require dasllama/dasllama_metal_memory
require dasllama/dasllama_metal_mul
require dasllama/dasllama_metal_routed
require dasllama/dasllama_metal_weight_image
require dasllama/dasllama_weight_file
require dasllama/dasllama_weight_image
require qwen35/qwen35_dflash_metal
require qwen35/qwen35_file
require qwen35/qwen35moe_metal
require daslib/f16_cvt   // f16_to_f32
require dasllama_llm/dasllama_llm
require strings
require math

// The Metal driver of Qwen3.5 with routed experts, with no model: what it refuses and its image. No other driver is compiled here.

[test(description = "a file the reader takes and Metal's kernels for experts do not is refused for what they lack: a factor an expert, a format, its drafting head's experts' too, so many experts or picks, a width")]
def test_routed_files_refused(t : T?) {
    with_a_made_path(t) $(path) {
        var inscope all <- made_routed()
        var inscope f <- opened(t, path, all, [arch = ARCH_ROUTED])
        f.shape.head = 256l
        f.shape.state = 128l
        f.shape.dim = 256l
        f.shape.ffn = 256l
        f.shape.expert_ffn = 256l
        f.shape.experts = 64l
        let fine = refuse_qwen35moe_metal(f)       // the last thing it asks: the made file's rows are of 32
        t |> success(find(fine, "no Metal kernel multiplies") >= 0, "the control: '{fine}'")
        let s = f.shape
        for (say, experts, picked, ffn in ["100 experts a layer: only whole 64s", "1024 experts a layer", "goes through 0 of 64", "goes through 100 experts", "experts of 96 by 256"], [100l, 1024l, 64l, 128l, 64l],
                [2l, 2l, 0l, 100l, 2l], [256l, 256l, 256l, 256l, 96l]) {
            f.shape.experts = experts
            f.shape.picked = picked
            f.shape.expert_ffn = ffn
            t |> success(find(refuse_qwen35moe_metal(f), say) >= 0, "{say}: '{refuse_qwen35moe_metal(f)}'")
            f.shape = s
        }
        let up = f.layers[1].expert_up
        let was = f.weights.planes[up].fmt
        f.weights.planes[up].fmt = KqFmt.mlx6b
        t |> success(find(refuse_qwen35moe_metal(f), "through the up weights of experts in {format_name(KqFmt.mlx6b)}") >= 0, "'{refuse_qwen35moe_metal(f)}'")
        f.weights.planes[up].fmt = was
        f.layers[1].expert_down_scales = f.layers[1].k_norm
        t |> success(find(refuse_qwen35moe_metal(f), "a factor each") >= 0, "'{refuse_qwen35moe_metal(f)}'")
        unmap(f.weights)
        var inscope head <- made_head()
        add_experts(head, [2])
        all |> push_clone_from(head)
        place(all)
        write_made(t, path, all, [drafts = 1l, arch = ARCH_ROUTED])
        var inscope headed <- open_routed_to_draft(path, LlmSettings(), false) $(_f) => ""
        headed.shape = s
        headed.shape.drafts = true
        t |> success(find(refuse_qwen35moe_metal(headed), "no Metal kernel multiplies") >= 0, "the control: '{refuse_qwen35moe_metal(headed)}'")
        headed.weights.planes[headed.drafter.layer.expert_down].fmt = KqFmt.mlx6b
        t |> success(find(refuse_qwen35moe_metal(headed), "through the down weights of experts in") >= 0, "the drafting head's experts: '{refuse_qwen35moe_metal(headed)}'")
        unmap(headed.weights)
    }
}

[test(description = "a file with routed experts is baked in Q8_0 too, which a dense file is served from as it lies")]
def test_routed_file_is_baked(t : T?) {
    with_a_made_path(t) $(path) {
        var inscope all <- made_routed()
        var inscope f <- opened(t, path, all, [arch = ARCH_ROUTED])
        t |> success(needs_image(f.weights))
        unmap(f.weights)
        var inscope plain <- made_tensors()
        var inscope dense <- opened(t, path, plain)
        t |> success(!needs_image(dense.weights), "the control: a dense one")
        unmap(dense.weights)
    }
}

[test(description = "a folder's image on Metal has a layer's router and the shared expert's gate, which the folder has in 8 bits or 6, as half floats up to whole 64s of rows")]
def test_routed_folder_image(t : T?) {
    in_a_made_folder(t) $(path) {
        write_folder(t, path, FolderKind.affine, FolderWrong(), true)
        var inscope f <- open_qwen35(path, false, false, "", false, ARCH_ROUTED)
        let own = ImageKind(family = "made", home = "metal", version = 1ul)
        t |> equal(bake_image(f.weights, path, own), "")
        t |> equal(serve_image(f.weights, path, own), "")
        var inscope there <- folder_tensors(FolderKind.affine, true)
        for (y, l in f.layers, count()) {
            for (at, name in [y.router, y.shared_gate], ["gate", "shared_expert_gate"]) {
                let p = f.weights.planes[at]
                let x & = unsafe(there[find_index_if(there) $(x) => ends_with(x.name, "layers.{l}.mlp.{name}")])
                let halves = unsafe(reinterpret<uint16 const?>(f32_at(f.weights, at)))
                var far = 0.0
                for (i in range64(wide_of(p.values / p.n) * stored_row(p))) {
                    let want = i < p.values ? folder_value(x, FolderKind.affine, i) : 0.0
                    let half = unsafe(halves[i])
                    far = max(far, abs(f16_to_f32(uint(half)) - want))
                }
                t |> success(far <= 0.004, "layer {l}, {name}: {far} off at the most")      // half floats of up to 16
            }
        }
        unmap(f.weights)
    }
}
