options gen2
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options persistent_heap
options _dasllama_internal = true

require dasllama/dasllama
require dasllama/dasllama_common   // set_metal_mode, allow_cpu_prefill, generate, generate_mtp_greedy, the overrides
require dasllama/dasllama_dflash   // attach_dflash_drafter, set_dflash_draft_temp
require dasllama/dasllama_kqformat   // KqFmt: the Metal sites line
require dasllama/dasllama_math   // parallel_argmax
require dasllama/dasllama_sampling   // generate_, generate_mtp_sampled, set_seed_, set_mtp_draft_temp
require dasllama/dasllama_chat   // create_chat_renderer_, set_tools_, render_turn_, turn_stop_ids_: the tool-call arm's prompts
require ?das_metal dasllama/dasllama_metal_kernels   // nolint:STYLE030,LINT019 - the Metal decode driver, inside the das_metal half
require ?das_metal dasllama/dasllama_metal_dflash   // nolint:STYLE030,LINT019 - the drafter's device pass registers at init
require ?das_metal dasllama/dasllama_metal_decode   // nolint:STYLE030,LINT019 - set_metal_attn_tile_far, inside the das_metal half
require ?das_metal dasllama/dasllama_metal_common   // nolint:STYLE030,LINT019 - set_metal_decode_speculate, inside the das_metal half
require ?cuda dasllama/dasllama_cuda_dflash   // nolint:STYLE030,LINT019 - the CUDA drafter's stats, inside the CUDA half
require ?vulkan dasllama/dasllama_vulkan_dflash   // nolint:STYLE030,LINT019 - the drafter's Vulkan arm registers at init
require ?cuda dasllama/dasllama_cuda_decode   // nolint:STYLE030,LINT019 - the CUDA verify's wall, inside the CUDA half
require ?cuda dasllama/dasllama_cuda_mtp_gemma   // nolint:STYLE030,LINT019 - the assistant drafter's CUDA arm registers at init
require ?cuda _cuda_time   // nolint:STYLE030,LINT019 - the profile rail's report, inside the CUDA half
require ?das_metal dasllama/dasllama_metal_mtp_gemma   // nolint:STYLE030,LINT019 - the assistant drafter's Metal arm registers at init
require ../performance/profile_common.das   // nolint:STYLE029,LINT019 - tune_gate, inside the das_metal half
require ../../../utils/serverbench/_prompt_files.das   // read_ids, read_lines
require ../tests/_compares.das   // pick_gap_rel: a parting's gap as a share of the step's largest live logit
require ../../../utils/serverbench/_row_stats.das   // spread_of: a --race candidate's median and range
require daslib/clargs
require daslib/linq   // sequence_equal: a --race walk's ids against the first walk's
require daslib/fio
require math
require strings
require daslib/strings_boost

// The speculative round - the DFlash2 block drafter with -r, the trunk's own NextN head without - against the plain walk of
// the same sampler: the same prompt, the same budget, the same seed. Three accept modes
// (ARCHITECTURE_GPU_MTP_ACCEPT.md#dflash-sampled-drafts, #nextn-draft-temp): greedy (ids equal up to a near-tie: a parting
// is replayed and its gap printed, and a walk parting past NEAR_TIE_REL of the step's largest logit exits 2), sample
// (the exact draw-and-compare walk; ids equal where the verify's rows and the plain steps' give the draws one distribution)
// and residual (rejection sampling, the drafter at --draft-temp; distributed as the plain stream, not token-equal to it).
// Each prints tokens a round, drafts accepted of drafted, both walks' decode tok/s and both texts. --prompts runs one
// short chat turn a line (the tools of --tools declared, thinking off, each walk ending on the turn's stop) and pools them;
// --context-ids / --context-text put a long context ahead of every prompt.
//
// --race <lever> (Metal, greedy): an A/B of one lever of the DFlash2 round in this process, after the one load and attach -
// pass-ahead (the next pass committed behind the verify), dn-fold (the recurrent verify folds the kept rows) or walk-split
// (the selector's walk scores every predecessor side by side). The speculative walk alone of the one prompt (the first
// --prompts line, else --prompt-ids or the built-in text) runs --rounds times with the lever on and off, alternating which
// runs first; a row a walk names the lever, its value and the round, then each value's median decode tok/s and the spread
// of its rounds, and whether every walk's ids equal the first walk's. One warmup walk ahead of the rounds, the lever as
// it was, is dropped (the process's first walk runs slow); the summary covers every round after it. A lever whose
// engine counter says it did not serve exits 3; walks whose ids part exit 2. The lever ends at the value it held.
//
//   bin/daslang -jit modules/dasLLAMA/harness/dflash_probe.das -- -m <trunk.gguf> [-r <drafter.gguf>] [--steps 48]
//       [--mode greedy|sample|residual] [--temp 0.7] [--top-p 1] [--top-k 0] [--draft-temp <temp>] [--seed 4242]
//       [--prompt-ids <file> | --prompts <file> [--tools <file>]] [--context-text <file> [--context-tokens 3000]]
//       [--attn-tile-far <keys>] [--race pass-ahead|dn-fold|walk-split [--rounds 3]]

[CommandLineArgs]
struct Args {
    @clarg_short = "m"
    @clarg_doc = "Trunk GGUF path"
    model : string
    @clarg_short = "r"   //! not -d: after the `--` the JIT runner reads -d as its own --jit-dump and prints every module's IR
    @clarg_doc = "DFlash2 drafter GGUF path (absent: the trunk's NextN head drafts)"
    drafter : string
    @clarg_doc = "generated tokens a walk (default 48)"
    steps : int = 48
    @clarg_doc = "decode and verify on the Metal driver (the prompt still prefills on the CPU route, whose layer hook feeds the drafter's context)"
    metal : bool
    @clarg_doc = "print every round's drafts and accepted count"
    trace : bool
    @clarg_doc = "CUDA home: every launch of the speculative walks waited and timed, a kernel a line (the walks' own times then read slower)"
    times : bool
    @clarg_doc = "cap the sessions' context at this many positions (default: the model's; a host-cached session sizes its K/V to it)"
    ctx : int = 0
    @clarg_doc = "every drafter layer rings at the window (default: the layers the file leaves dense attend their whole context)"
    windowed : bool
    @clarg_doc = "drafts a round (1 .. 7; default: the engine's depth)"
    depth : int = 0
    @clarg_doc = "a file of comma-separated token ids as the prompt instead of the built-in text (a bench's prompt file, its chat template inside)"
    prompt_ids : string
    @clarg_doc = "dump the engine's profile sections over the speculative walk (needs JOBQUE_PROFILING=1 and -jit-no-cache)"
    prof : bool
    @clarg_doc = "the Metal single-row driver's greedy pre-encode chain: -1 adaptive (the engine's default), 0 off, 1 forced"
    chain : int = -1
    @clarg_doc = "print the Metal kernel census: of the traced walk's third round (every kernel the round dispatched, with its count), and under --prompts the speculative walks' dispatches a round"
    census : bool
    @clarg_doc = "the accept mode: greedy (argmax match), sample (draw each verify row, accept while it equals the draft), residual (rejection sampling with the residual)"
    mode : string = "greedy"
    @clarg_doc = "the sampler's temperature under sample / residual (default 0.7)"
    temp : float = 0.7
    @clarg_doc = "the sampler's nucleus under sample / residual (default 1: off)"
    top_p : float = 1.0
    @clarg_doc = "the sampler's top-k under sample / residual (default 0: off)"
    top_k : int = 0
    @clarg_doc = "the drafter's own temperature under residual (default: --temp; 0 = greedy drafts, a point-mass q)"
    draft_temp : float = -1.0
    @clarg_doc = "the seed both walks' rngs start from (default 4242)"
    seed : int = 4242
    @clarg_doc = "a file of user questions, one a line: each a chat turn of its own (thinking off), both walks pooled over them"
    prompts : string
    @clarg_doc = "a file of tool definitions (OpenAI tools[] entries), one JSON object a line, declared on every --prompts turn"
    tools : string
    @clarg_doc = "a file of comma-separated token ids put ahead of every prompt"
    context_ids : string
    @clarg_doc = "a text file whose first --context-tokens tokens go ahead of every prompt"
    context_text : string
    @clarg_doc = "the tokens --context-text contributes (default 3000)"
    context_tokens : int = 3000
    @clarg_name = "attn-tile-far"
    @clarg_doc = "Metal: the keys from which a full-context layer's attention takes the tile form (0 = at every depth, -1 = never; default: the driver's)"
    attn_tile_far : int = -2
    @clarg_doc = "Metal, greedy: race one lever of the DFlash2 round on and off in this process - pass-ahead, dn-fold or walk-split"
    race : string
    @clarg_doc = "--race: the rounds, each one walk with the lever on and one with it off (default 3)"
    rounds : int = 3
    @clarg_short = "?"
    @clarg_doc = "Show this help and exit"
    help : bool
}

let PROMPT = "Write a complete, well-commented Python module that implements a token-bucket rate limiter with per-key buckets, a sliding-window variant, a thread-safe wrapper, and a pytest test suite. Write at least 600 lines. Do not stop early."

//! the greedy speculative walk round by round: each round's drafts and the count accepted, printed - the `steps` ids and
//! the counts as `generate_mtp_sampled` returns them
var g_census_round = -1

def private walk_traced(m : Model; var s : Session; prompt : array<int64>; steps : int64) : MtpSampledWalk {
    let np = long_length(prompt)
    var w : MtpSampledWalk
    w.ids |> reserve(steps)
    set_mtp_spec(true)
    forward_prefill(m, s, prompt, np, 0l)
    s.n_past = np
    let t_gen = ref_time_ticks()
    var tok = argmax_row(s.logits)
    var round = 0
    while (long_length(w.ids) < steps) {
        w.ids |> push(tok)
        break if (long_length(w.ids) >= steps)
        let tr = ref_time_ticks()
        static_if (typeinfo builtin_module_exists(das_metal)) {
            if (round == g_census_round) {
                metal_kernel_coverage_reset()
            }
        }
        let d0 = s.mtp_drafted
        let a = mtp_spec_round(m, s, tok)
        let drafted = s.mtp_drafted - d0
        print("round {round} at {s.n_past - a - 1l}: anchor {tok} drafted {drafted} accepted {a} in {get_time_usec(tr) / 1000} ms\n")
        static_if (typeinfo builtin_module_exists(das_metal)) {
            if (round == g_census_round) {
                var inscope rows <- metal_kernel_coverage_served()
                for (row in rows) {
                    print("  census {row.name}: {row.n}\n")
                }
            }
        }
        w.drafted += drafted
        w.accepted += a
        w.rounds++
        round++
        for (j in range64(a)) {
            break if (long_length(w.ids) >= steps)
            w.ids |> push(s.mtp_vbatch[j + 1l])
        }
        break if (long_length(w.ids) >= steps)
        tok = argmax_row(s.logits)
    }
    w.gen_us = get_time_nsec(t_gen) / 1000l
    return <- w
}

//! the sampler a mode runs: a bare argmax under greedy, else the asked temperature, nucleus and top-k
def private mode_params(a : Args) : SamplingParams {
    return SamplingParams() if (a.mode == "greedy")
    return SamplingParams(temp = a.temp, top_p = a.top_p, top_k = int64(a.top_k))
}

//! the process-wide acceptance and the drafters' temperature a mode asks; false = no such mode
def private arm_mode(a : Args) : bool {
    if (a.mode == "greedy" || a.mode == "sample") {
        set_mtp_accept(MtpAccept.exact)
        set_dflash_draft_temp(0.0)
        set_mtp_draft_temp(0.0)
        return true
    }
    if (a.mode == "residual") {
        set_mtp_accept(MtpAccept.rejection)
        let temp = a.draft_temp >= 0.0 ? a.draft_temp : a.temp
        set_dflash_draft_temp(temp)
        set_mtp_draft_temp(temp)
        return true
    }
    return false
}

//! the decode rate of `n` ids over `us` microseconds
def private tok_per_s(n, us : int64) : double => us > 0l ? double(n) * 1.0e6lf / double(us) : 0.0lf

def private argmax_row(v : array<float>) : int64 => parallel_argmax(v, long_length(v))

//! the context every prompt carries ahead of it: --context-ids, else the first --context-tokens tokens of --context-text
def private context_of(a : Args; m : Model) : array<int64> {
    return <- read_ids(a.context_ids) if (!empty(a.context_ids))
    let text = empty(a.context_text) ? "" : fread(a.context_text)
    var ids <- empty(text) ? array<int64>() : encode(m, text, false)
    if (long_length(ids) > int64(a.context_tokens)) {
        ids |> resize(a.context_tokens)
    }
    return <- ids
}

//! the plain walk of one prompt and the speculative walk of the same sampler from the same seed
struct PairWalk {
    plain : array<int64>
    plain_us : int64   //! the plain walk's decode after its prefill
    spec : MtpSampledWalk
}

var private g_census : table<string; int64>   //! --census: the speculative walks' dispatches by kernel

//! both walks over `prompt`, each ending on the first id among `stops` or at --steps ids
def private walk_pair(a : Args; m : Model; prompt : array<int64>; var stops : array<int64>) : PairWalk {
    let steps = int64(a.steps)
    let params = mode_params(a)
    var p : PairWalk
    var s1 = make_run_state(m.config, KVDtype.f16, KVDtype.f16)
    set_seed_(s1, a.seed)
    p.plain |> reserve(steps)
    generate_(m, s1, prompt, params, steps) $(id : int64; _piece : string) : bool {
        p.plain |> push(id)
        return long_length(p.plain) < steps && find_index(stops, id) < 0
    }
    p.plain_us = s1.stat_gen_us
    p.spec <- walk_spec(a, m, prompt, stops)
    delete s1
    return <- p
}

//! the speculative walk of `prompt` under the mode's sampler from --seed, ending on the first id among `stops` or at --steps ids
def private walk_spec(a : Args; m : Model; prompt : array<int64>; var stops : array<int64>) : MtpSampledWalk {
    let steps = int64(a.steps)
    var s2 = make_run_state(m.config, KVDtype.f16, KVDtype.f16)
    set_seed_(s2, a.seed)
    if (a.prof) {
        forward_profile_reset()
    }
    static_if (typeinfo builtin_module_exists(das_metal)) {
        if (a.census) {
            metal_kernel_coverage_reset()
        }
    }
    var w : MtpSampledWalk
    if (a.trace && a.mode == "greedy" && empty(stops)) {
        w <- walk_traced(m, s2, prompt, steps)
    } else {
        static_if (typeinfo module_exists(dasllama_cuda_dflash)) {
            cud_launch_timing(a.times)
        }
        w <- generate_mtp_sampled(m, s2, prompt, mode_params(a), steps, stops)
        static_if (typeinfo module_exists(dasllama_cuda_dflash)) {
            cud_launch_timing(false)
        }
    }
    static_if (typeinfo builtin_module_exists(das_metal)) {
        if (a.census) {
            for (e in metal_kernel_coverage_served()) {
                g_census[e.name] += e.n
            }
        }
    }
    if (a.prof) {
        print("--- forward_profile: the speculative walk ---\n")
        forward_profile_report()
    }
    delete s2
    return <- w
}

//! how far under the plain walk's pick a greedy speculative walk's may sit where the two part, as a share of the step's largest
//! logit: the verify's rows and the one-row step round this far apart (`../ARCHITECTURE_CPU_KERNELS.md`) - the E2B Q8_0 trunk
//! under DFlash2 on the RTX 5060 Ti's CUDA home reads the rows 0.06 apart and parts at 0.012
let private NEAR_TIE_REL = 0.06

//! how far the speculative walk's id at the parting `at` sits under the plain walk's, as a share of the step's largest live
//! logit (`pick_gap_rel`), read on the plain walk's own one-row step replayed
def private parting_gap_rel(m : Model; prompt : array<int64>; p : PairWalk; at : int64) : float {
    var s = make_run_state(m.config, KVDtype.f16, KVDtype.f16)
    eval(m, s, prompt)
    var one : array<int64>
    one |> resize(1l)
    for (i in range64(at)) {
        one[0] = p.plain[i]
        eval(m, s, one)
    }
    let gap = pick_gap_rel(s.logits, p.plain[at], p.spec.ids[at])
    delete one
    delete s
    return gap
}

//! whether a greedy pair's walks, parting at their id `at`, part past a near-tie: the speculative pick more than
//! `NEAR_TIE_REL` under the plain pick at that step (the gap printed), or the step's row holding a NaN
def private parted_past_tie(m : Model; prompt : array<int64>; p : PairWalk; at : int64) : bool {
    let gap = parting_gap_rel(m, prompt, p, at)
    if (is_nan(gap)) {
        print("parted at {at}: the plain walk's step holds a NaN logit\n")
        return true
    }
    let tie = gap <= NEAR_TIE_REL
    print("parted at {at}: the speculative pick sits {fmt(":.3f", double(gap) * 100.0lf)}% of the step's largest logit under the plain pick - {tie ? "a near-tie" : "past a near-tie"}\n")
    return !tie
}

//! the leading ids both walks share
def private ids_equal(p : PairWalk) : int64 {
    var same = 0l
    while (same < long_length(p.plain) && same < long_length(p.spec.ids) && p.plain[same] == p.spec.ids[same]) {
        same++
    }
    return same
}

def private tokens_a_round(accepted, rounds : int64) : double => rounds > 0l ? double(accepted + rounds) / double(rounds) : 0.0lf

def private mode_line(a : Args) {
    let params = mode_params(a)
    let draft_temp = empty(a.drafter) ? get_mtp_draft_temp() : get_dflash_draft_temp()
    let depth = a.depth > 0 ? "{a.depth}" : (empty(a.drafter) ? "{get_mtp_depth()}" : "the block")
    print("mode {a.mode}: temp {params.temp} top-p {params.top_p} top-k {params.top_k}, draft temp {draft_temp}, seed {a.seed}, depth {depth}\n")
}

//! one prompt's two walks reported; 2 where a greedy walk's ids part from the plain walk's past a near-tie
def private walk_one(a : Args; m : Model; prompt : array<int64>) : int {
    var none : array<int64>
    var inscope p <- walk_pair(a, m, prompt, none)
    let w & = p.spec
    let same = ids_equal(p)
    mode_line(a)
    print("prompt {length(prompt)} ids\n")
    print("tokens a round {fmt(":.3f", tokens_a_round(w.accepted, w.rounds))} over {w.rounds} rounds; drafts accepted {w.accepted} of {w.drafted}\n")
    print("speculative {length(w.ids)} ids at {fmt(":.2f", tok_per_s(long_length(w.ids), w.gen_us))} tok/s; plain {length(p.plain)} ids at {fmt(":.2f", tok_per_s(long_length(p.plain), p.plain_us))} tok/s (decode alone, both)\n")
    print("ids equal for {same} of {min(length(p.plain), length(w.ids))}\n")
    static_if (typeinfo builtin_module_exists(das_metal)) {
        if (a.metal) {
            let sel = metal_dflash_selected()
            print("device passes: {sel.selected} selected, {sel.held} held ({metal_verify_ahead_rounds()} sampled), {metal_dflash_accepted()} accepted on the device\n")
            let pa = metal_pass_ahead_rounds()
            print("passes committed behind a verify: {pa.taken} taken, {pa.lost} dropped, {pa.declined} rounds built none\n")
        }
    }
    print("plain: {decode(m, p.plain)}\n")
    print("spec:  {decode(m, w.ids)}\n")
    var rc = 0
    if (same < min(long_length(p.plain), long_length(w.ids))) {
        print("{a.mode == "residual" ? "diverged (rejection sampling's draws are not the plain stream's)" : "MISMATCH"} at {same}: plain {p.plain[same]} vs speculative {w.ids[same]}\n")
        if (a.mode == "greedy" && parted_past_tie(m, prompt, p, same)) {
            rc = 2
        }
    }
    return rc
}

def private lever_known(name : string) : bool => name == "pass-ahead" || name == "dn-fold" || name == "walk-split"

//! the value --race's lever holds
def private lever_get(name : string) : bool {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        return get_metal_pass_ahead() if (name == "pass-ahead")
        return get_metal_dn_fold() if (name == "dn-fold")
        return get_metal_dflash_walk_split()
    } else {
        return false
    }
}

def private lever_set(name : string; on : bool) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        if (name == "pass-ahead") {
            set_metal_pass_ahead(on)
        } elif (name == "dn-fold") {
            set_metal_dn_fold(on)
        } else {
            set_metal_dflash_walk_split(on)
        }
    }
}

//! the engine's count of what --race's lever served: the passes taken behind a verify, the verifies that folded, the split
//! walk's encodes; -1 on a build with no Metal
def private lever_hits(name : string) : int64 {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        return metal_pass_ahead_rounds().taken if (name == "pass-ahead")
        return metal_verify_folds().adopted if (name == "dn-fold")
        return metal_dflash_walk_split_encodes()
    } else {
        return -1l
    }
}

//! one walk of a --race: its ids, its decode rate, and whether the lever's counter says it ran the other form
struct RaceWalk {
    ids : array<int64>
    tps : double
    inert : bool
}

//! the speculative walk of `prompt` with --race's lever `on`, its row printed
def private race_walk(a : Args; m : Model; prompt : array<int64>; var stops : array<int64>; round : int; on : bool) : RaceWalk {
    lever_set(a.race, on)
    let h0 = lever_hits(a.race)
    var inscope w <- walk_spec(a, m, prompt, stops)
    let hits = lever_hits(a.race) - h0
    let tps = tok_per_s(long_length(w.ids), w.gen_us)
    let served = h0 < 0l ? "the engine counts none" : "{hits}"
    print("RACE {a.race} {on ? "on " : "off"} round {round}: {length(w.ids)} ids, {w.rounds} rounds, accepted {w.accepted} of {w.drafted}, decode {fmt(":.3f", double(w.gen_us) / 1.0e6lf)} s, {fmt(":.2f", tps)} tok/s; the lever served: {served}\n")
    return <- RaceWalk(ids <- w.ids, tps = tps, inert = h0 >= 0l && (on ? hits == 0l : hits > 0l))
}

//! a --race candidate's line: the median decode rate over its rounds, the fastest and slowest, and their spread
def private race_summary(lever, value : string; tps : array<float>) {
    var t := tps
    let s = spread_of(t)
    print("RACE {lever} {value}: median {fmt(":.2f", s.median)} tok/s over {length(tps)} rounds, {fmt(":.2f", s.best)} .. {fmt(":.2f", s.worst)}, spread {fmt(":.1f", (s.worst - s.best) / s.median * 100.0)}%\n")
}

//! --race: `prompt`'s speculative walk --rounds times with the lever on and with it off, alternating which runs first; 2 where
//! a walk's ids part from the first walk's, 3 where the lever's counter says a walk ran the other form
def private race_lever(a : Args; m : Model; prompt : array<int64>; var stops : array<int64>) : int {
    let was = lever_get(a.race)
    print("RACE {a.race}: {a.rounds} rounds of the lever on and off, {length(prompt)} prompt ids, at most {a.steps} ids a walk; the lever was {was ? "on" : "off"}\n")
    var inscope warm <- walk_spec(a, m, prompt, stops)
    print("RACE {a.race} warmup walk, dropped: {fmt(":.2f", tok_per_s(long_length(warm.ids), warm.gen_us))} tok/s\n")
    var on_tps, off_tps : array<float>
    var first : array<int64>
    var parted = 0
    var inert = 0
    for (r in range(a.rounds)) {
        for (k in range(2)) {
            let on = ((r + k) & 1) == 0
            var inscope w <- race_walk(a, m, prompt, stops, r, on)
            if (on) {
                on_tps |> push(float(w.tps))
            } else {
                off_tps |> push(float(w.tps))
            }
            if (r == 0 && k == 0) {
                first := w.ids
            } elif (!sequence_equal(w.ids, first)) {
                parted++
            }
            inert += w.inert ? 1 : 0
        }
    }
    lever_set(a.race, was)
    race_summary(a.race, "on", on_tps)
    race_summary(a.race, "off", off_tps)
    if (parted == 0) {
        print("RACE {a.race} ids: identical across all {2 * a.rounds} walks\n")
    } else {
        print("RACE {a.race} ids: {parted} of {2 * a.rounds - 1} walks part from the first walk's\n")
    }
    if (inert > 0) {
        print("RACE {a.race}: the lever did not change what {inert} walks ran - an inert lever\n")
    }
    delete first
    return parted > 0 ? 2 : (inert > 0 ? 3 : 0)
}

//! a rendered chat turn and the ids that end its reply
struct PromptTurn {
    ids : array<int64>
    stops : array<int64>
}

//! one --prompts line rendered as a chat turn with the --tools declared and thinking off
def private chat_turn(m : Model; question : string; tools : array<string>) : PromptTurn {
    var inscope c <- create_chat_renderer_(m, "")
    var declared := tools
    set_tools_(c, declared)
    set_thinking_(c, false)
    add_user_(c, question)
    return <- PromptTurn(ids <- render_turn_(m, c), stops <- effective_stop_ids_(c))
}

def private one_line(text : string) : string => replace(text, "\n", "\\n")

//! --census: the speculative walks' dispatches a round, by kernel name
def private census_report(rounds : int64) {
    var total = 0l
    var inscope names <- [for (k in keys(g_census)); k]
    sort(names)
    for (k in names) {
        let hits = g_census?[k] ?? 0l
        total += hits
        print("CENSUS {fmt(":8.2f", double(hits) / double(rounds))} a round  {k}\n")
    }
    print("CENSUS {fmt(":8.2f", double(total) / double(rounds))} a round  ALL\n")
}

//! every --prompts line's two walks, `ctx` ahead of each, pooled: tokens a round, drafts accepted, the mean decode a request
//! (the first draw to the last id) and the pooled rate of both walks; 2 where a greedy walk's ids part from the plain walk's past a near-tie
def private walk_pool(a : Args; m : Model; ctx : array<int64>) : int {
    var inscope questions <- read_lines(a.prompts)
    var inscope tools <- empty(a.tools) ? array<string>() : read_lines(a.tools)
    if (empty(questions)) {
        print("no prompts in '{a.prompts}'\n")
        return 1
    }
    mode_line(a)
    print("{length(questions)} prompts, {length(tools)} tools, {length(ctx)} context ids ahead, at most {a.steps} ids a reply\n")
    var plain_ids = 0l
    var plain_us = 0l
    var spec_ids = 0l
    var spec_us = 0l
    var rounds = 0l
    var drafted = 0l
    var accepted = 0l
    var parted = 0
    var past_tie = 0
    for (q, i in questions, count()) {
        var turn <- chat_turn(m, q, tools)
        var prompt := ctx
        prompt |> push_from(turn.ids)
        var inscope p <- walk_pair(a, m, prompt, turn.stops)
        let same = ids_equal(p)
        if (same < min(long_length(p.plain), long_length(p.spec.ids))) {
            parted++
            if (a.mode == "greedy" && parted_past_tie(m, prompt, p, same)) {
                past_tie++
            }
        }
        print("prompt {i}: {length(prompt)} ids; plain {length(p.plain)} ids in {fmt(":.1f", double(p.plain_us) / 1000.0lf)} ms, spec {length(p.spec.ids)} ids in {fmt(":.1f", double(p.spec.gen_us) / 1000.0lf)} ms, {p.spec.rounds} rounds, accepted {p.spec.accepted} of {p.spec.drafted}, ids equal {same}\n")
        print("  spec: {one_line(decode(m, p.spec.ids))}\n")
        plain_ids += long_length(p.plain)
        plain_us += p.plain_us
        spec_ids += long_length(p.spec.ids)
        spec_us += p.spec.gen_us
        rounds += p.spec.rounds
        drafted += p.spec.drafted
        accepted += p.spec.accepted
        delete turn
        delete prompt
    }
    let n = double(length(questions))
    let pct = drafted > 0l ? double(accepted) * 100.0lf / double(drafted) : 0.0lf
    print("POOLED tokens a round {fmt(":.3f", tokens_a_round(accepted, rounds))} over {rounds} rounds; drafts accepted {accepted} of {drafted} ({fmt(":.1f", pct)}%)\n")
    print("POOLED speculative {spec_ids} ids, {fmt(":.1f", double(spec_us) / 1000.0lf / n)} ms a request, {fmt(":.2f", tok_per_s(spec_ids, spec_us))} tok/s; plain {plain_ids} ids, {fmt(":.1f", double(plain_us) / 1000.0lf / n)} ms a request, {fmt(":.2f", tok_per_s(plain_ids, plain_us))} tok/s\n")
    print("POOLED walks whose ids part: {parted} of {length(questions)}, {past_tie} past a near-tie\n")
    static_if (typeinfo module_exists(dasllama_cuda_dflash)) {
        if (a.times && rounds > 0l) {
            cuda_times_report("a round", rounds, 0.4lf, "ms in the timed launches of the speculative walks")
        }
    }
    static_if (typeinfo builtin_module_exists(das_metal)) {
        if (a.metal) {
            let ms = metal_dflash_stats()
            if (ms.passes > 0l) {
                print("DRAFTER pass on Metal: {fmt(":.2f", double(ms.gpu_us) / 1000.0lf / double(ms.passes))} ms on the device, {fmt(":.2f", double(ms.encode_us) / 1000.0lf / double(ms.passes))} ms of encode, over {ms.passes} passes and {ms.commits} commits since the attach\n")
                print("DRAFTER sites on Metal: {metal_dflash_sites(KqFmt.q8)} q8 weight multiplies encoded, {metal_dflash_rows8_sites_of(KqFmt.q8)} of them on the eight-row matrix form; a prompt's commits apart from the passes {fmt(":.1f", double(metal_dflash_commit_us()) / 1000.0lf)} ms in all; hazard barriers {metal_hazard_stats().barriers}, gated dispatches {metal_hazard_stats().gated}, undeclared {metal_hazard_stats().undeclared}\n")
            }
        }
    }
    if (a.census && rounds > 0l) {
        census_report(rounds)
    }
    let ds = dflash_device_stats()
    if (ds.passes > 0l && rounds > 0l) {
        let rms = double(spec_us) / 1000.0lf / double(rounds)
        let pms = double(ds.pass_us) / 1000.0lf / double(rounds)
        let cms = double(ds.commit_us) / 1000.0lf / double(rounds)
        print("ROUND {fmt(":.2f", rms)} ms: the drafter's pass {fmt(":.2f", pms)}, its commits {fmt(":.2f", cms)}, the rest {fmt(":.2f", rms - pms - cms)} (the verify, the captures' landing, the host's accept); {ds.selected} of {ds.passes} passes selected and {ds.walked} walked on the device\n")
        static_if (typeinfo module_exists(dasllama_cuda_dflash)) {
            if (cud_rdec_verify_us() > 0l) {
                let vs = cud_rdec_verify_split()
                print("VERIFY {fmt(":.2f", double(cud_rdec_verify_us()) / 1000.0lf / double(rounds))} ms a round: the settle ahead of it {fmt(":.2f", double(vs.settle_us) / 1000.0lf / double(rounds))}, the command {fmt(":.2f", double(vs.cmd_us) / 1000.0lf / double(rounds))}; {cud_rdec_verify_logits()} of {rounds} verifies landed their logits\n")
            }
        }
    }
    return past_tie > 0 ? 2 : 0
}

//! the one prompt a race or a single walk runs: the first --prompts line's chat turn, else --prompt-ids or the built-in text
//! (no stop ids); no ids where --prompts holds no line
def private turn_body(a : Args; m : Model) : PromptTurn {
    return <- PromptTurn(ids <- empty(a.prompt_ids) ? encode(m, PROMPT, true) : read_ids(a.prompt_ids)) if (empty(a.prompts))
    var inscope questions <- read_lines(a.prompts)
    var inscope tools <- empty(a.tools) ? array<string>() : read_lines(a.tools)
    return <- PromptTurn() if (empty(questions))
    return <- chat_turn(m, questions[0], tools)
}

//! `turn_body`'s prompt with `ctx` ahead of it
def private first_turn(a : Args; m : Model; ctx : array<int64>) : PromptTurn {
    var inscope t <- turn_body(a, m)
    return <- PromptTurn() if (empty(t.ids))
    var prompt := ctx
    prompt |> push_from(t.ids)
    return <- PromptTurn(ids <- prompt, stops <- t.stops)
}

//! the arm the flags ask: a --race, the pooled --prompts walk, else one prompt (--prompt-ids, else the built-in text), `ctx`
//! ahead
def private walk_both(a : Args; m : Model) : int {
    var inscope ctx <- context_of(a, m)
    return walk_pool(a, m, ctx) if (!empty(a.prompts) && empty(a.race))
    var inscope turn <- first_turn(a, m, ctx)
    if (empty(turn.ids)) {
        print("no prompts in '{a.prompts}'\n")
        return 1
    }
    return race_lever(a, m, turn.ids, turn.stops) if (!empty(a.race))
    return walk_one(a, m, turn.ids)
}

def private run(a : Args) : int {
    if (!arm_mode(a)) {
        print("unknown --mode '{a.mode}': greedy, sample or residual\n")
        return 2
    }
    if (!empty(a.race) && (!lever_known(a.race) || !a.metal || a.mode != "greedy" || a.rounds < 1)) {
        print("--race takes pass-ahead, dn-fold or walk-split, with --metal, the greedy mode and --rounds of 1 or more\n")
        return 2
    }
    allow_cpu_prefill(true)
    if (a.metal) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            set_metal_mode(MetalMode.required)
            apply_box_profile_runtime()
            return 1 if (!tune_gate())
            select_decode_override("metal")
            if (a.chain >= 0) {
                set_metal_decode_speculate(a.chain)
            }
            if (a.census) {
                g_census_round = 2
            }
            if (a.attn_tile_far > -2) {
                set_metal_attn_tile_far(int64(a.attn_tile_far))
            }
        } else {
            print("das_metal is not built into this binary\n")
            return 1
        }
    } else {
        set_metal_mode(MetalMode.off)
    }
    var rc = 0
    with_dasllama_jobque() {
        if (a.depth > 0) {   // ahead of the load too: a device home sizes its verify's rows to the depth it finds then
            set_mtp_depth(int64(a.depth))
        }
        set_gpu_resident_speculation_(true, a.drafter)   // ahead of the load: a device home's plan holds the drafter's planes and ring
        var m <- load_model(a.model, QuantMode.q8)
        if (a.ctx > 0) {
            m.config.seq_len = min(m.config.seq_len, int64(a.ctx))
        }
        if (a.windowed) {
            set_dflash_dense(false)
        }
        if (a.depth > 0) {
            set_mtp_depth(int64(a.depth))
        }
        if (empty(a.drafter)) {
            let side = m.config.n_layer_nextn <= 0 ? attach_mtp_sidecar_(m, a.model) : ""
            if (m.config.n_layer_nextn <= 0 && empty(side)) {
                print("{base_name(a.model)} carries no NextN head, no assistant drafter sits beside it and no -r drafter is named\n")
                rc = 1
            } elif (!empty(side)) {
                print("the assistant drafter {base_name(side)} drafts\n")
                rc = walk_both(a, m)
            } else {
                print("the NextN head drafts\n")
                rc = walk_both(a, m)
            }
        } else {
            let why = attach_dflash_drafter(m, a.drafter)
            set_dflash_trace(a.trace)
            if (!empty(why)) {
                print("drafter refused: {why}\n")
                rc = 1
            } else {
                print("drafter {base_name(a.drafter)} attached, pass on the {dflash_on_device() ? "device" : "CPU"}\n")
                rc = walk_both(a, m)
            }
        }
        delete m
    }
    return rc
}

[export, cold_path]
def main : int {
    var parsed <- parse_args(type<Args>)
    if (parsed |> is_err) {
        print("error: {parsed |> unwrap_err}\n")
        print_help(get_command_info(type<Args>), "dflash_probe")
        return 2
    }
    let a <- parsed |> move_unwrap
    if (a.help || empty(a.model)) {
        print_help(get_command_info(type<Args>), "dflash_probe")
        return a.help ? 0 : 2
    }
    return run(a)
}
