options gen2
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options _dasllama_internal = true
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends

require dastest/testing_boost public
require dasllama/dasllama_transformer   // umbrella fires each arch [init] registration; requiring dasllama_common directly would drop them

// The arch registry must self-populate at [init]: every supported architecture registered with its
// block kernels + a well-formed chat template — a user turn carrying a content slot, a generation
// prompt (assistant_open), and stop tokens. The template is data only in this phase; the chat engine
// that renders it lands in a later phase. No model file needed — the registry is [init]-populated.

def private has_content(turn : ChatTurn) : bool {
    for (p in turn.parts) {
        if (p.kind == ChatPartKind.content) {
            return true
        }
    }
    return false
}

[test(description = "The [init] registry holds exactly the nineteen supported arch names, no more, and an unknown arch name is not registered")]
def test_arch_registry_populated(t : T?) {
    t |> run("all nineteen arches self-register at [init]") @(t : T?) {
        let expected <- ["llama", "mistral3", "qwen2", "qwen2vl", "qwen3", "qwen3vl", "phi3", "gemma2", "gemma3", "gemma4", "qwen2moe", "qwen3moe", "qwen3vlmoe", "qwen35", "qwen35moe", "qwen3next", "qwen4exp", "glm4moe", "gpt-oss"]
        for (name in expected) {
            t |> success(has_arch(name), "arch '{name}' registered")
        }
        t |> equal(length(arch_names()), length(expected))
        t |> success(!has_arch("bogus_arch"), "unknown arch not registered")
    }
}

[test(description = "Every registered arch is ruled on how an image row reads the rope sections: qwen3vl, qwen3vlmoe, qwen35, qwen35moe, qwen3next and qwen4exp resolve to mrope_interleaved (the IMROPE walk), every other arch to the contiguous MROPE walk, and an arch in neither list fails")]
def test_mrope_walk_flags(t : T?) {
    t |> run("each arch's image rows walk the rope sections as its reference decoder's do - the flag decides the builder") @(t : T?) {
        let interleaved <- { "qwen3vl", "qwen3vlmoe", "qwen35", "qwen35moe", "qwen3next", "qwen4exp" }
        let contiguous <- { "llama", "mistral3", "qwen2", "qwen2vl", "qwen3", "phi3", "gemma2", "gemma3", "gemma4", "qwen2moe", "qwen3moe", "glm4moe", "gpt-oss" }
        for (name in arch_names()) {
            let ruled = key_exists(interleaved, name) || key_exists(contiguous, name)
            t |> success(ruled, "arch '{name}' has no rope-walk ruling: list it with the walk the reference build gives the arch's image rows (its interleaved multi-section rope type walks interleaved, every other type contiguous) and set Config.mrope_interleaved in its configure to match")
            continue if (!ruled)
            var m = Model()
            resolve_arch(m, name)
            t |> equal(m.config.mrope_interleaved, key_exists(interleaved, name), "'{name}' resolves to its ruled walk")
            delete m
        }
    }
}

[test(description = "Per-arch LlmCaps reports no system role for gemma2, gemma3 and gemma4 and a system role for every other registered arch")]
def test_llm_caps(t : T?) {
    t |> run("per-arch LlmCaps: gemma has no system role, everyone else does") @(t : T?) {
        for (name in ["gemma2", "gemma3", "gemma4"]) {
            t |> success(!arch_lcaps(name).system_prompt, "'{name}' system_prompt false")
        }
        for (name in ["llama", "mistral3", "qwen2", "qwen2vl", "qwen3", "qwen3vl", "phi3", "qwen2moe", "qwen3moe", "qwen3vlmoe", "qwen35", "qwen35moe", "qwen3next", "qwen4exp", "glm4moe", "gpt-oss"]) {
            t |> success(arch_lcaps(name).system_prompt, "'{name}' system_prompt true")
        }
    }
}

[test(description = "The chat templates carry the exact audio span marker strings for qwen2, qwen2vl, qwen3vl and gemma4, and llama splices audio embeddings bare with no markers")]
def test_audio_wrap_parts(t : T?) {
    t |> run("audio span markers: qwen2 family wraps, llama splices bare") @(t : T?) {
        for (name in ["qwen2", "qwen2vl"]) {
            let ct <- arch_chat(name)
            t |> equal(length(ct.audio_pre.parts), 1, "'{name}' audio_pre")
            t |> equal(ct.audio_pre.parts[0].s, "<|audio_bos|>")
            t |> equal(length(ct.audio_post.parts), 1, "'{name}' audio_post")
            t |> equal(ct.audio_post.parts[0].s, "<|audio_eos|>")
        }
        let q3 <- arch_chat("qwen3vl")
        t |> equal(q3.audio_pre.parts[0].s, "<|audio_start|>", "qwen3vl audio_pre")
        t |> equal(q3.audio_post.parts[0].s, "<|audio_end|>", "qwen3vl audio_post")
        let g4 <- arch_chat("gemma4")
        t |> equal(g4.audio_pre.parts[0].s, "<|audio>", "gemma4 audio_pre - gemma4a_transcribe reads its span from arch_chat(\"gemma4\")")
        t |> equal(g4.audio_post.parts[0].s, "<audio|>", "gemma4 audio_post - gemma4a_transcribe reads its span from arch_chat(\"gemma4\")")
        let lt <- arch_chat("llama")
        t |> success(empty(lt.audio_pre.parts) && empty(lt.audio_post.parts), "llama-3: bare embeddings")
    }
}

[test(description = "Every arch chat template has a user turn with a content slot, a non-empty assistant_open and stop tokens, with mistral3 opening bare and glm4moe carrying its prelude and think_suppress")]
def test_arch_chat_templates(t : T?) {
    t |> run("each arch has a well-formed chat template") @(t : T?) {
        for (name in ["llama", "qwen2", "qwen2vl", "qwen3", "qwen3vl", "phi3", "gemma2", "gemma3", "gemma4", "qwen2moe", "qwen3moe", "qwen3vlmoe", "qwen35", "qwen35moe", "qwen3next", "glm4moe", "gpt-oss"]) {
            let ct <- arch_chat(name)
            t |> success(!empty(ct.user.parts), "'{name}' user turn non-empty")
            t |> success(has_content(ct.user), "'{name}' user turn has a content slot")
            t |> success(!empty(ct.assistant_open.parts), "'{name}' assistant_open non-empty")
            t |> success(!empty(ct.stop), "'{name}' has stop tokens")
        }
        // mistral3 (v7-tekken): the reply opens bare right after [/INST] — assistant_open is
        // deliberately empty, so it sits outside the loop's non-empty assertion
        let mt <- arch_chat("mistral3")
        t |> success(has_content(mt.user), "'mistral3' user turn has a content slot")
        t |> success(empty(mt.assistant_open.parts), "'mistral3' reply opens bare after [/INST]")
        t |> success(!empty(mt.stop), "'mistral3' has stop tokens")
        // glm4moe extras: the conversation-start prelude turn + the non-thinking prefill
        let gt <- arch_chat("glm4moe")
        t |> success(!empty(gt.prelude.parts), "'glm4moe' [gMASK]<sop> prelude present")
        t |> success(!empty(gt.think_suppress.parts), "'glm4moe' think_suppress wired")
    }
}
