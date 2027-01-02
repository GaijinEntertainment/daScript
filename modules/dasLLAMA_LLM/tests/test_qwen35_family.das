options gen2
options stack = 1048576
options persistent_heap   // a model's memory goes before the next one loads
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama   // the shared engine, whose dropped models a family's outlive
require dasllama/dasllama_gpu_knee   // with_draft_rows_said
require dasllama_llm/dasllama_llm
require _made_qwen35
require _qwen35_chats
require qwen35/qwen35
require ?cuda dasllama/dasllama_cuda_common
require ?vulkan dasllama/dasllama_vulkan_common
require daslib/fio
require daslib/jobque_boost
require strings

// The family as the server finds it: one name for every home, and the shared engine in the same program. What a home does is tested with that
// home, whose test file compiles its driver alone; this one compiles them all.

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

[test(description = "the family names the image of the home it is asked about, and refuses, with a reason, a home and a mode it does not have, a cache of floats, and drafts on the CPU")]
def test_family_by_home(t : T?) {
    var family = find_llm_family("qwen35")
    if (!stat(MODEL).is_valid || !stat(MODEL_K).is_valid) {
        t |> not_run("needs {MODEL} and {MODEL_K}")
        return
    }
    t |> success(find(family->refuses(MODEL, LlmSettings(home = "abacus")), "abacus") >= 0, "a home")
    t |> equal(family->image_name(MODEL_K, LlmSettings(home = "abacus")), "")
    var inscope all <- homes()
    for (home in keys(all)) {
        t |> success(find(family->image_name(MODEL_K, LlmSettings(home = home)), "qwen35-{home}") >= 0, "'{family->image_name(MODEL_K, LlmSettings(home = home))}'")
        for (how, why in [LlmSettings(home = home, mode = "hybrid"), LlmSettings(home = home, kv = KVDtype.f32)], ["hybrid", "not as f32"]) {
            t |> success(find(family->refuses(MODEL, how), why) >= 0, "{home}: '{family->refuses(MODEL, how)}' is for {why}")
        }
    }
    for (how in [LlmSettings(home = "cpu", drafter = "d.gguf"), LlmSettings(home = "cpu", must_draft = true)]) {
        t |> success(find(family->refuses(MODEL, how), "not on cpu") >= 0, "drafts on the CPU")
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
                with_dasllama_jobque() {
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

[test(description = "the image of a model with routed experts has a name of its own on each home that serves one, beside the dense models'")]
def test_routed_names(t : T?) {
    if (!stat(MODEL_ROUTED).is_valid) {
        t |> not_run("needs {MODEL_ROUTED}")
        return
    }
    var inscope all <- homes()
    for (home in keys(all)) {
        let name = find_llm_family("qwen35")->image_name(MODEL_ROUTED, LlmSettings(home = home))
        t |> equal(find(name, ".qwen35moe-{home}") >= 0, home == "cpu" || home == "metal", "{home}: '{name}'")
    }
}

//! what the server has the shared engine do between two models of its own: all it has on the card goes
def private drop_shared_model(home : string) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (home == "vulkan") {
            vk_drop_model_state()
        }
    }
    moe_gpu_drop_model()
}

//! a chat on `home` as it was with no such drop, one the drop comes into the middle of and one begun after it
def private beside_a_drop(t : T?; home : string) {
    var family = find_llm_family("qwen35")
    var how := EIGHT
    how.home = home
    if (!family->image_ready(MODEL, how)) {
        t |> equal(family->bake(MODEL, how), "", "baked for {home}")
    }
    var why = ""
    var m = family->load(MODEL, how, why)
    t |> equal(why, "", "served on {home}")
    return if (m == null)
    t |> equal(m->info().home, home)
    var inscope prompts <- [for (p in PROMPTS); encode_(*(m->text()->words()), p)]
    var inscope want <- greedy(m, prompts, 24l, 2048l)
    var inscope said : array<array<int64>>
    said |> resize(length(prompts))
    opens_all(m, prompts, 2048l, [SamplingParams()])
    say_on(m, 8l, said)
    drop_shared_model(home)
    say_on(m, 16l, said)
    m->drop_all()
    var inscope after <- greedy(m, prompts, 24l, 2048l)
    for (x, y, z, i in said, after, want, count()) {
        t |> equal(x, z, "{home}, stream {i}, the drop in its middle")
        t |> equal(y, z, "{home}, stream {i} begun after it")
    }
    unsafe {
        delete m
    }
}

[test(description = "on each home the family serves, a chat goes on as it was when the shared engine beside it is told to drop its model", timeout = 120)]
def test_beside_a_drop(t : T?) {
    if (!stat(MODEL).is_valid) {
        t |> not_run("needs {MODEL}")
        return
    }
    with_job_que() {
        setup_dasllama_jobque()
        var inscope all <- homes()
        for (home, here in keys(all), values(all)) {
            t |> run(home) @ capture(= home, = here) (own : T ?) {
                if (!here) {
                    own |> not_run("this box has no {home}")
                    return
                }
                beside_a_drop(own, home)
            }
        }
    }
}
