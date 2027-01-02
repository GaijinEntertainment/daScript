options gen2
options stack = 1048576
options persistent_heap   // what one test maps goes before the next maps its own
options _dasllama_internal = true

require dastest/testing_boost public
require ../_made_folder.das
require dasllama/dasllama_cpu_mul
require dasllama/dasllama_cpu_weight_image
require dasllama/dasllama_weight_file
require qwen35/qwen35_file
require daslib/strings_boost
require strings

// The CPU driver of Qwen3.5 with routed experts, with no model: its image.

[test(description = "a folder's image on the CPU has a layer's router and the shared expert's gate as the floats the folder has in halves")]
def test_routed_folder_image(t : T?) {
    in_a_made_folder(t) $(path) {
        write_folder(t, path, FolderKind.nvfp4, FolderWrong(), true)
        var inscope f <- open_qwen35(path, false, false, "", false, ARCH_ROUTED)
        t |> equal(f.why, "")
        let box = cpu_box()
        let own = cpu_image_kind("made", 1ul)
        t |> equal(bake_cpu_image(box, f.weights, path, own), "")
        t |> equal(serve_cpu_image(box, f.weights, path, own), "")
        var inscope there <- folder_tensors(FolderKind.nvfp4, true)
        for (y, l in f.layers, count()) {
            for (at, name in [y.router, y.shared_gate], ["gate", "shared_expert_gate"]) {
                let x & = unsafe(there[find_index_if(there) $(x) => ends_with(x.name, "layers.{l}.mlp.{name}")])
                let rows = name == "gate" ? FOLDER_EXPERTS : 1l
                var inscope have <- f32_values(f.weights, at)
                t |> equal([for (v in have); v], [for (i in range64(rows * FOLDER_DIM)); folder_value(x, FolderKind.nvfp4, i)], "layer {l}, {name}")
            }
        }
        unmap(f.weights)
    }
}
