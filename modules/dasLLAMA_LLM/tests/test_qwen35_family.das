options gen2
options stack = 1048576
options persistent_heap   // what one test maps goes before the next maps its own
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama_math   // with_dasllama_jobque_
require dasllama/dasllama_gpu_knee   // with_draft_rows_said
require dasllama_llm/dasllama_llm
require _made_qwen35
require qwen35/qwen35
require ?cuda dasllama/dasllama_cuda_common
require ?vulkan dasllama/dasllama_vulkan_common
require daslib/jobque_boost
require strings

// The family as the server finds it: one name for every home. What a home does is tested with that home, whose test file compiles its driver
// alone; this one compiles them all.

//! the homes of this build, each with whether this box can serve it
def private homes : table<string; bool> {
    var all <- { "cpu" => true }
    static_if (typeinfo builtin_module_exists(das_metal)) {
        all |> insert("metal", true)
    }
    static_if (typeinfo builtin_module_exists(cuda)) {
        all |> insert("cuda", cud_init())
    }
    static_if (typeinfo builtin_module_exists(vulkan)) {
        all |> insert("vulkan", vk_moe_init())
    }
    return <- all
}

[test(description = "the family refuses, with a reason, a home and a mode it does not have, a cache of floats, and drafts on the CPU, and names no image for a home it does not have")]
def test_family_by_home(t : T?) {
    var family = find_llm_family("qwen35")
    with_a_made_path(t) $(path) {
        write_made(t, path, made_tensors())
        t |> success(find(family->refuses(path, LlmSettings(home = "abacus")), "abacus") >= 0, "a home")
        t |> equal(family->image_name(path, LlmSettings(home = "abacus")), "")
        var inscope all <- homes()
        for (home in keys(all)) {
            for (how, why in [LlmSettings(home = home, mode = "hybrid"), LlmSettings(home = home, kv = KVDtype.f32)], ["hybrid", "not as f32"]) {
                t |> success(find(family->refuses(path, how), why) >= 0, "{home}: '{family->refuses(path, how)}' is for {why}")
            }
        }
        for (how in [LlmSettings(home = "cpu", drafter = "d.gguf"), LlmSettings(home = "cpu", must_draft = true)]) {
            t |> success(find(family->refuses(path, how), "not on cpu") >= 0, "drafts on the CPU")
        }
    }
}

[test(description = "under a DASLLAMA_DRAFT_ROWS that names no token ids the family refuses, bakes and loads nothing on any home, and says which setting it is")]
def test_unread_draft_rows(t : T?) {
    var family = find_llm_family("qwen35")
    var inscope all <- homes()
    with_draft_rows_said("0") {
        for (home in keys(all)) {
            let how = LlmSettings(home = home)
            var why = ""
            t |> success(family->load("no_such.gguf", how, why) == null, home)
            for (said in [why, family->refuses("no_such.gguf", how), family->bake("no_such.gguf", how)]) {
                t |> success(said |> starts_with("DASLLAMA_DRAFT_ROWS=0 "), "{home}: '{said}'")
            }
        }
    }
}

[test(description = "a file with routed experts is no model the family takes unasked, and it is the CPU's and Metal's: the CPU bakes it into an image of its own name and loads it, Metal's driver says what it lacks for so small a one, and every other home refuses it, to bake and to load too, with the reason")]
def test_routed_by_home(t : T?) {
    var family = find_llm_family("qwen35")
    with_a_made_path(t) $(path) {
        write_made(t, path, made_routed(), [arch = ARCH_ROUTED, words = true])
        t |> success(!family->takes_by_default(path), "named by nobody it is the shared engine's")
        var inscope all <- homes()
        for (home in keys(all)) {
            let how = LlmSettings(home = home)
            t |> equal(find(family->image_name(path, how), "qwen35moe-cpu") >= 0, home == "cpu", "{home}: '{family->image_name(path, how)}'")
            t |> success(!family->image_ready(path, how), "{home}: before the bake")
            if (home == "cpu") {
                t |> equal(family->refuses(path, how), "", home)
                with_dasllama_jobque_() {
                    t |> equal(family->bake(path, how), "")
                    t |> success(family->image_ready(path, how), "after the bake")
                    var said = ""
                    var m = family->load(path, LlmSettings(home = home, ctx = 64l, streams = 1l, checkpoints = 1l), said)
                    t |> equal(said, "")
                    t |> success(m != null && m->info().home == "cpu", "loaded")
                    unsafe {
                        delete m
                    }
                }
                continue
            }
            var why = ""
            t |> success(family->load(path, how, why) == null, home)
            for (said in [why, family->refuses(path, how), family->bake(path, how)]) {
                t |> success(find(said, home == "metal" ? "a head of 32 values: 256 is served" : "routed experts on the CPU and on Metal, not on '{home}'") >= 0, "{home}: '{said}'")
            }
        }
    }
}
