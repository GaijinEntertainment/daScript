options gen2
options stack = 1048576
options persistent_heap   // a model's memory goes before the next one loads
options _dasllama_internal = true

require dastest/testing_boost public
require ../_qwen35_chats.das
require ../_made_folder.das
require dasllama/dasllama_cpu_mul
require dasllama/dasllama_cpu_weight_image
require dasllama/dasllama_weight_file
require qwen35/qwen35_file
require qwen35/qwen35moe_cpu
require daslib/strings_boost

// Qwen3.5 with routed experts on the CPU: the checks every home answers to, of the full model.

class private OnCpu : Qwen35Home {
    def override const name : string => "cpu"
    def override const away : string => ""
    def override const near_tie(_in_4_bits : bool) : float => 0.0
    def override const repeats : string => " a b c d e f g"         // at a sentence's end this model likes a line of its own as much as the tale
    def override const refuses(path : string; how : LlmSettings) : string => refuses_qwen35moe_cpu(path, how)
    def override const image_name(path : string; how : LlmSettings) : string => qwen35moe_cpu_image(path, how)
    def override const image_ready(path : string; how : LlmSettings) : bool => qwen35moe_cpu_image_ready(path, how)
    def override const bake(path : string; how : LlmSettings) : string => bake_qwen35moe_cpu(path, how)
    def override const load(path : string; how : LlmSettings; var why : string&) : LlmModel? => load_qwen35moe_cpu(path, how, why)
}

[init]
def private this_home {
    g_home = new OnCpu()
}

[test(description = "eight streams of the model with routed experts say what each says alone, in any windows, far into a context, after a step nobody takes and from whatever is kept of others", timeout = 600)]
def test_routed_eight_streams(t : T?) {
    eight_streams(t, [path = MODEL_ROUTED])
}

[test(description = "with one slot and an extra cache, a conversation with the model with routed experts that lost the slot comes back and says what it says fresh", timeout = 300)]
def test_routed_extra_cache(t : T?) {
    extra_cache(t, MODEL_ROUTED, array<KVDtype>())
}

[test(description = "the model with routed experts says what is in a picture its tower reads, however windows cut it, and asks for a picture only where its rows are gone", timeout = 300)]
def test_routed_pictures(t : T?) {
    pictures(t, [path = MODEL_ROUTED, tower = TOWER_ROUTED])
}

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
