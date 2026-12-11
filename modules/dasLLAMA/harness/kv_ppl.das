options gen2
options stack = 524288
options persistent_heap
options _dasllama_internal = true

// The K/V codec instrument: the same windows of a text through the whole-model driver once a mirror codec, each window a
// prompt prefilled and the tokens after it teacher-forced a decode step at a time, every scored token read off a decode
// step - whose attention reads every earlier row through the codec, where a prefill window attends its own rows before
// they are stored. Each arm's perplexity, and its paired difference from the first codec's with the standard error: the
// codec's own cost, the weights and the tokens held equal. A codec the home steps down from (nvfp4 off a Blackwell card)
// is named and not scored. `--states` scores every codec once a recurrent-state precision, paired against the first arm
// the same way. Needs DASLLAMA_GPU=1 and a model the whole-model driver serves.
//   DASLLAMA_GPU=1 DASLLAMA_CUDA=1 daslang -jit modules/dasLLAMA/harness/kv_ppl.das -- -m <model.gguf> --text wiki.test.raw
// --metal scores the Metal home in its place: a load of the model's Metal image a precision, a session a codec on its mirror, the
// codec taken as asked - the serving rule's step-downs are the facade's, not this instrument's.
//   daslang -jit modules/dasLLAMA/harness/kv_ppl.das -- --metal -m <model.gguf> --text wiki.test.raw

require dasllama/dasllama_transformer   // the umbrella's [init] registrations arm the archs and the GPU home
require dasllama/dasllama_common
require dasllama/dasllama_core   // create_session, forward_prefill, forward, moe_gpu_drop_model
require dasllama/dasllama_kv_dtype   // kv_dtype_named
require dasllama/dasllama_math   // with_dasllama_jobque_
require dasllama/dasllama_gpu_resident
require dasllama/dasllama_image   // load_model_metal_memory: the Metal arm's load
require ?das_metal dasllama/dasllama_metal_decode   // nolint:STYLE030,LINT019 - metal_decode_stats, inside the Apple half alone
require ../tests/_resident_feed.das   // load_resident_at, cuda_positions_served
require ../tests/_model_tier.das      // mirror_kv_dtype, target_logp
require ../tests/_compares.das        // argmax_of
require _ppl   // text_file_ids, mean_of, paired_delta
require daslib/clargs
require daslib/strings_boost   // split
require strings
require math

[CommandLineArgs]
struct Args {
    @clarg_short = "m"
    @clarg_doc = "GGUF model path: a model the whole-model driver serves"
    model : string

    @clarg_doc = "The text scored (wikitext-2's wiki.test.raw)"
    text : string

    @clarg_doc = "The mirror codecs scored, a comma list; the first is the reference the others are paired against"
    codecs : string = "f16,q8_0,nvfp4"

    @clarg_doc = "The recurrent state's precisions scored, a comma list of f32 and f16: every codec is scored once a precision"
    states : string = "f32"

    @clarg_doc = "Windows scored, window w starting at token w x (prefill + steps)"
    windows : int = 80

    @clarg_doc = "A window's prompt length in tokens"
    prefill : int = 512

    @clarg_doc = "The teacher-forced decode steps scored after a window's prompt"
    steps : int = 512

    @clarg_doc = "Score the Metal home: a load of the Metal image a recurrent-state precision, a session a codec"
    metal : bool

    @clarg_short = "?"
    @clarg_name = "show-help"
    @clarg_doc = "Show this help and exit"
    help : bool
}

//! the windows' shape: `windows` of them, each `prefill` prompt ids and `steps` scored decode steps
struct Walk {
    windows : int64
    prefill : int64
    steps : int64
}

struct ArmScore {
    kv : KVDtype
    state : string = "f32"   //! the recurrent state's precision the arm loaded under
    armed : KVDtype      //! the codec the mirror armed at; the arm is scored where it is `kv`
    nll : array<float>   //! a scored token's negative log-likelihood, window by window
    picks : array<int64> //! the argmax at each scored token
    hits : int64         //! the scored tokens the argmax named
    load_s : double      //! the wall of the arm's load, in seconds
    prompt_s : double
    step_s : double
}

//! the decode steps the Metal home has served; -1 on a build without it
def metal_steps_served() : int64 {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        return metal_decode_stats().decodes
    } else {
        return -1l
    }
}

//! `walk_score` on the Metal image `tr`, every scored step held to the Metal driver
def metal_arm_score(tr : Model; ids : array<int64>; kv : KVDtype; walk : Walk; state : string; load_s : double) : ArmScore {
    let served0 = metal_steps_served()
    var sc <- walk_score(tr, ids, kv, walk, state, load_s)
    if (metal_steps_served() - served0 < walk.windows * walk.steps) {
        panic("kv_ppl: the Metal driver served {metal_steps_served() - served0} decode steps of the {walk.windows * walk.steps} scored - an arm ran on the CPU")
    }
    return <- sc
}

//! the loads that follow keep the recurrent state at `state`; false, with the spelling printed, where it names no precision
def state_named(state : string) : bool {
    return true if (set_recurrent_state(state))
    print("error: '{state}' names no recurrent-state precision (f32, f16)\n")
    return false
}

//! the Metal home's arms: a load a recurrent-state precision, every codec a session on its mirror
def metal_arms(cfg : Args; codecs : array<KVDtype>; states : array<string>; walk : Walk) : array<ArmScore> {
    var arms : array<ArmScore>
    arms |> reserve(length(codecs) * length(states))
    set_metal_mode(MetalMode.required)
    for (state in states) {
        if (!state_named(state)) {
            delete arms
            return <- arms
        }
        let t_load = ref_time_ticks()
        var tr <- load_model_metal_memory(cfg.model)
        let load_s = double(get_time_usec(t_load)) / 1.0e6lf
        tr.config.seq_len = min(tr.config.seq_len, walk.prefill + walk.steps + 8l)   // a session's K/V at the file's full context is gigabytes a window
        var inscope ids <- text_file_ids(tr, cfg.text)
        let need = walk.windows * (walk.prefill + walk.steps) + 1l
        if (long_length(ids) < need) {
            panic("{cfg.text} tokenizes to {long_length(ids)} ids, under the {need} the windows need")
        }
        for (kv in codecs) {
            let why = kv_codec_geometry_why(tr.config, kv)
            if (!empty(why)) {
                print("  {kv}: not scored - {why}\n")
                continue
            }
            arms |> emplace <| metal_arm_score(tr, ids, kv, walk, state, load_s)
            arm_line(arms[length(arms) - 1])
        }
        delete tr
    }
    return <- arms
}

//! every window's decode steps scored on the model `tr`, a session of codec `kv` a window, under the recurrent state's
//! precision `state`, after a load of `load_s` seconds
def walk_score(tr : Model; ids : array<int64>; kv : KVDtype; walk : Walk; state : string = "f32"; load_s : double = 0.0lf) : ArmScore {
    var sc = ArmScore(kv = kv, state = state, armed = kv, load_s = load_s)
    sc.nll |> reserve(walk.windows * walk.steps)
    sc.picks |> reserve(walk.windows * walk.steps)
    with_dasllama_jobque_() {
        for (w in range64(walk.windows)) {
            let start = w * (walk.prefill + walk.steps)
            var inscope prompt <- [for (i in range64(start, start + walk.prefill)); ids[i]]
            var s <- create_session(tr, kv)
            let t0 = ref_time_ticks()
            forward_prefill(tr, s, prompt, walk.prefill, 0l)
            sc.prompt_s += double(get_time_usec(t0)) / 1.0e6lf
            let t1 = ref_time_ticks()
            for (p in range64(walk.prefill, walk.prefill + walk.steps)) {
                forward(tr, s, ids[start + p], p)
                let target = ids[start + p + 1l]
                let pick = argmax_of(s.logits)
                sc.nll |> push(-target_logp(s.logits, target))
                sc.picks |> push(pick)
                if (pick == target) {
                    sc.hits++
                }
            }
            sc.step_s += double(get_time_usec(t1)) / 1.0e6lf
            delete s
        }
    }
    return <- sc
}

//! `walk_score` on the model `tr` armed at `kv`, every position held to the CUDA driver where the build has one
def arm_score(tr : Model; ids : array<int64>; kv : KVDtype; walk : Walk; state : string; load_s : double) : ArmScore {
    let served0 = cuda_positions_served()
    var sc <- walk_score(tr, ids, kv, walk, state, load_s)
    let asked = walk.windows * (walk.prefill + walk.steps)
    if (served0 >= 0l && cuda_positions_served() - served0 < asked) {
        panic("kv_ppl: the CUDA driver served {cuda_positions_served() - served0} positions of the {asked} prefilled and scored - an arm ran on the CPU")
    }
    return <- sc
}

//! the scored tokens at which two arms' argmax differ
def picks_apart(a, b : ArmScore) : int64 {
    var n = 0l
    for (x, y in a.picks, b.picks) {
        if (x != y) {
            n++
        }
    }
    return n
}

//! the codecs a comma list names; empty, with the spelling printed, where one is no codec
def codecs_of(list : string) : array<KVDtype> {
    var out : array<KVDtype>
    let names <- split(list, ",")
    out |> reserve(length(names))
    for (name in names) {
        let named = kv_dtype_named(strip(name))
        if (!named.known || named.dt == KVDtype.automatic) {
            print("error: '{name}' names no K/V codec to score\n")
            delete out
            return <- out
        }
        out |> push(named.dt)
    }
    return <- out
}

//! an arm's own line, printed as the arm ends
def arm_line(a : ArmScore) {
    if (a.armed != a.kv) {
        print("  {a.kv}, state {a.state}: not scored - the mirror armed at {a.armed}\n")
    } else {
        print("  {a.kv}, state {a.state}: ppl {exp(mean_of(a.nll))}  argmax hits {a.hits} of {length(a.nll)}; the load {a.load_s} s, the prompts {a.prompt_s} s, the scored steps {a.step_s} s\n")
    }
}

//! every scored arm after the first against the first, token by token
def paired_lines(arms : array<ArmScore>) {
    return if (arms[0].armed != arms[0].kv)
    for (i in range(1, length(arms))) {
        continue if (arms[i].armed != arms[i].kv)
        let d = paired_delta(arms[i].nll, arms[0].nll)
        print("  {arms[i].kv}, state {arms[i].state} against {arms[0].kv}, state {arms[0].state}: paired nll delta {d.mean} +- {d.se} = a ppl ratio of {exp(d.mean)}; the argmax differs at {picks_apart(arms[i], arms[0])} of {length(arms[0].nll)} tokens\n")
    }
}

[export, cold_path]
def main() : int {
    if (!jit_enabled()) {
        print("This instrument is JIT-only - run with: daslang -jit <file>\n")
        return 1
    }
    var r <- parse_args(type<Args>)
    if (r |> is_err) {
        print("error: {r |> unwrap_err}\n\n")
        print_help(get_command_info(type<Args>), "kv_ppl")
        return 1
    }
    let cfg <- r |> move_unwrap
    if (cfg.help || empty(cfg.model) || empty(cfg.text)) {
        print_help(get_command_info(type<Args>), "kv_ppl")
        return cfg.help ? 0 : 1
    }
    var codecs <- codecs_of(cfg.codecs)
    return 1 if (empty(codecs))
    var states <- [for (w in split(cfg.states, ",")); strip(w)]
    let walk = Walk(windows = int64(cfg.windows), prefill = int64(cfg.prefill), steps = int64(cfg.steps))
    let need = walk.windows * (walk.prefill + walk.steps) + 1l
    var ids : array<int64>
    var arms : array<ArmScore>
    arms |> reserve(length(codecs) * length(states))
    print("K/V codecs on {cfg.model}: {walk.windows} windows, {walk.prefill} prompt tokens and {walk.steps} teacher-forced decode steps each, {walk.windows * walk.steps} tokens scored\n")
    if (cfg.metal) {
        delete arms
        arms <- metal_arms(cfg, codecs, states, walk)
        if (!empty(arms)) {
            paired_lines(arms)
        }
        delete arms
        delete ids
        delete codecs
        delete states
        return 0
    }
    for (kv in codecs) {
        for (state in states) {
            return 1 if (!state_named(state))
            let t_load = ref_time_ticks()
            var tr <- load_resident_at(cfg.model, kv, 1l, walk.prefill + walk.steps + 8l)   // the context capped at a window: a session's K/V at the file's full context is gigabytes a window
            let load_s = double(get_time_usec(t_load)) / 1.0e6lf
            if (!moe_gpu_resident_active()) {
                print("the whole-model driver declined {cfg.model} (the load log names why)\n")
                return 1
            }
            if (empty(ids)) {
                delete ids
                ids <- text_file_ids(tr, cfg.text)
                if (long_length(ids) < need) {
                    panic("{cfg.text} tokenizes to {long_length(ids)} ids, under the {need} the windows need")
                }
            }
            let armed = mirror_kv_dtype()
            if (armed == kv) {
                arms |> emplace <| arm_score(tr, ids, kv, walk, state, load_s)
            } else {
                arms |> emplace <| ArmScore(kv = kv, state = state, armed = armed)
            }
            arm_line(arms[length(arms) - 1])
            delete tr
            moe_gpu_drop_model()
        }
    }
    paired_lines(arms)
    delete arms
    delete ids
    delete codecs
    delete states
    return 0
}
