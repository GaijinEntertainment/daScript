options gen2
options stack = 1048576
options persistent_heap   // a model's memory goes before the next one loads
options _dasllama_internal = true

require dastest/testing_boost public
require ../_qwen35_chats.das
require qwen35/qwen35moe_cpu

// Qwen3.5 with routed experts on the CPU: the checks every home answers to, of the full model.

class private OnCpu : Qwen35Home {
    def override const name : string => "cpu"
    def override const away : string => ""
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
