options gen2
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options persistent_heap
options _dasllama_internal = true

require dasllama/dasllama
require dasllama/dasllama_common   // apply_box_profile_runtime, set_metal_mode, the route knee setter
require dasllama/dasllama_scheduler   // nolint:STYLE030,LINT019 - the served decode leg's scheduler, inside the das_metal half
require ?das_metal dasllama/dasllama_metal_prefill   // the driver's per-window stage report
require ?das_metal dasllama/dasllama_metal_common    // the decode stage report, the per-kernel profile
require ../performance/profile_common.das   // nolint:STYLE029,LINT019 - tune_gate, used only inside the das_metal static_if halves
require llvm/daslib/llvm_tune   // nolint:STYLE030,LINT019 - tune_median, tune_cv_pct, used only inside the das_metal static_if halves
require daslib/clargs
require daslib/fio   // the --corpus read and the --dump-ids write
require daslib/cmp   // nolint:STYLE030,LINT019 - cmp_by, used only inside the das_metal static_if halves
require daslib/strings_boost   // nolint:STYLE030,LINT019 - split, used only inside the das_metal static_if halves
require strings   // nolint:STYLE030,LINT019 - to_int, used only inside the das_metal static_if halves
require math   // nolint:STYLE030,LINT019 - min, used only inside the das_metal static_if halves

// The short-window prefill probe: the Metal prefill driver's own stage report (GPU timestamps, the encode and
// wait walls, the readback) for windows of 2 to 512 tokens appended to a warm prefix, each a median over the
// reps after the first (the warmup rep), beside a decode step at the same position and, on request, the
// per-kernel GPU split of chosen window sizes (every captured node timed alone). The numbers are the driver's
// report, not a clock of this file's; `ARCHITECTURE_GPU_PREFILL_MOE.md#prefill-moe-gemv-route` reads them.
//
//   bin/daslang -jit modules/dasLLAMA/benchmarks/prefill_window_probe.das -- -m <model.gguf> [--prefix 2000] [-r 4]
//       [--kprof 2,8,64] [--gemv-max N] [--cold --windows 2967] [--served-decode 128 [--served-mtp]]
//
// --served-decode's per-kernel rows under --served-mtp are a speculative stream's, a round's stages named in front of
// them (draft, verify, head warm, replay): GPU ms a token, each node in a command buffer of its own.
//
// The sidecar beside this file (`prefill_window_probe.tune.json`, copied from the box's) applies the box's Metal
// crowns; without one every tensor twin runs its base form, and the report says so. A window the driver declines
// prints its refusal and no number. The run exits non-zero when no window row was served.
// `tune_gate()` runs before the first rep: a run on untuned CPU
// winners exits non-zero (DASLLAMA_ALLOW_UNTUNED=1 measures anyway,
// stamped not publishable).
// ATTRIBUTION SWEEP --ab: window GPU ms to each lever arm, no compare
// ATTRIBUTION SWEEP --cold: GPU ms to a cold first window, no compare
// `--ab devw` prints a window whose A arm ran no dev-W site as inert,
// with no number, and exits non-zero when every window was inert.

[CommandLineArgs]
struct Args {
    @clarg_short = "m"
    @clarg_doc = "Model GGUF path"
    model : string
    @clarg_doc = "warm prefix tokens ahead of the windows (default 2000)"
    prefix : int = 2000
    @clarg_short = "r"
    @clarg_doc = "reps per window size, the first a warmup (default 4)"
    reps : int = 4
    @clarg_doc = "per-kernel profile of these window sizes, comma list (default none)"
    kprof : string = ""
    @clarg_doc = "kernel rows to print per profiled window (default 24)"
    top : int = 24
    @clarg_doc = "per-kernel profile of this many decode steps after the decode row, GPU ms a step (default 0: none)"
    dec_kprof : int = 0
    @clarg_name = "served-decode"
    @clarg_doc = "a greedy stream through a scheduler made as the server makes a slot's, behind the prefix: 64 tokens timed as served, then this many under the per-kernel profile (default 0: none)"
    served_decode : int = 0
    @clarg_name = "served-mtp"
    @clarg_doc = "the --served-decode stream speculates through the model's NextN head at depth 1, as a server slot under --mtp: the timed tokens and the per-kernel profile are its rounds' (needs a head)"
    served_mtp : bool
    @clarg_doc = "the routed block's gathered-route knee in tokens (default -1: the box profile's)"
    gemv_max : int = -1
    @clarg_doc = "an interleaved A/B over every window size, one process: `knee` = the gathered route (knee 512) against the tiles (knee 0), `tail` = the K-quant GEMV-tail peel on against off, `devw` = the dev-W route on against off (the K-quant sites' scratch f16 panels against their own bytes), `split` = the short window's split-K tiles on against off, `split16` = the 16-row split stamps against the 32-row ones; reps a window per arm, alternating"
    ab : string = ""
    @clarg_doc = "window sizes to sweep, comma list (default 2,3,4,8,12,16,24,32,48,64,96,128,256,512)"
    windows : string = ""
    @clarg_doc = "a text file the token pool is encoded from, repeated as the run needs (default: the built-in house notes)"
    corpus : string = ""
    @clarg_name = "dump-ids"
    @clarg_doc = "write the token pool's ids, comma-separated, to this file - the same tokens for another engine's run"
    dump_ids : string = ""
    @clarg_doc = "cold windows: every rep and every profiled window runs on a fresh session from position 0 - the served first prefill - and no prefix is evaluated"
    cold : bool
    @clarg_short = "?"
    @clarg_doc = "Show this help and exit"
    help : bool
}

let WINDOWS <- [2, 3, 4, 8, 12, 16, 24, 32, 48, 64, 96, 128, 256, 512]

//! the token pool the prefix and every window read from: house notes, encoded as many times as the run needs
def private token_pool(m : Model; need : int; corpus : string = "") : array<int64> {
    var text = ("The kitchen light is on, the bedroom lights are off, the sprinkler runs at seven in the morning and again at dusk. " +
        "The thermostat holds twenty-one degrees while anyone is home and drops to eighteen overnight. " +
        "The garage door reports closed; the front door camera saw a courier at ten past two. " +
        "Groceries arrive on Thursday; the dishwasher finished its cycle an hour ago and wants emptying. ")
    if (!empty(corpus)) {
        fopen(corpus, "rb") $(f) {
            if (f == null) {
                panic("prefill_window_probe: can't open --corpus {corpus}")
            }
            text = fread(f)
        }
    }
    var pool : array<int64>
    while (length(pool) < need) {
        pool |> push_from(encode(m, text, empty(pool)))
    }
    return <- pool
}

//! one window of `n` tokens off the pool at `cursor` with every captured node timed alone, the top rows printed
def private kernel_profile(m : Model; var s : Session; pool : array<int64>; var cursor : int&; n, top : int) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var inscope win <- [for (i in range(n)); pool[cursor + i]]
        cursor += n
        metal_kernel_profile(true)
        eval(m, s, win)
        var inscope prof <- metal_kernel_profile_ms()
        metal_kernel_profile(false)
        var inscope rows <- [for (k, v in keys(prof), values(prof)); (name = k, ms = v)]
        var total = 0.0lf
        for (r in rows) {
            total += r.ms
        }
        sort(rows) <| cmp_by(-_.ms)
        print("\n--- per-kernel profile, npos={n}: {length(rows)} distinct dispatch shapes, {total} ms summed (each node alone)\n")
        for (i in range(min(top, length(rows)))) {
            print("{rows[i].ms}  {rows[i].name}\n")
        }
    }
}

//! `n` decode steps off the pool at `cursor` with every captured node timed alone, the top rows printed as GPU ms a step
def private decode_kernel_profile(m : Model; var s : Session; pool : array<int64>; cursor, n, top : int) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        metal_kernel_profile(true)
        for (i in range(n)) {
            eval(m, s, [pool[cursor + i]])
        }
        var inscope prof <- metal_kernel_profile_ms()
        let cost = metal_kernel_profile_span()
        metal_kernel_profile(false)
        var inscope rows <- [for (k, v in keys(prof), values(prof)); (name = k, ms = v / double(n))]
        var total = 0.0lf
        for (r in rows) {
            total += r.ms
        }
        sort(rows) <| cmp_by(-_.ms)
        print("\n--- per-kernel decode profile, {n} steps from pos {s.n_past - int64(n)}: {length(rows)} distinct dispatch shapes, {total} ms a step summed (a command buffer a node, back to back; the steps' GPU span {cost.span / double(n)} ms a step)\n")
        for (i in range(min(top, length(rows)))) {
            print("{rows[i].ms}  {rows[i].name}\n")
        }
    }
}

//! twelve decode steps off the pool at `cursor`, the driver's stage report a step
def private decode_reference(m : Model; var s : Session; pool : array<int64>; cursor : int) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        metal_decode_stage_reset()
        for (i in range(12)) {
            eval(m, s, [pool[cursor + i]])
        }
        let ds = metal_decode_stage_stats()
        if (ds.steps != 12l) {
            print("\ndecode step at pos {s.n_past}: REFUSED - the Metal driver served {ds.steps} of 12 steps (the rest fell to the CPU rails), no number\n")
            return
        }
        print("\ndecode step x{ds.steps} at pos {s.n_past}: gpu {ds.gpu_us / double(ds.steps) / 1000.0lf} ms  encode {double(ds.encode_us) / double(ds.steps) / 1000.0lf} ms  wait {double(ds.wait_us) / double(ds.steps) / 1000.0lf} ms\n")
    }
}

let private SERVED_WARM = 16    //! tokens ahead of the timed ones: the chain's first steps
let private SERVED_PLAIN = 64   //! tokens timed as served

//! one scheduler tick's sampled tokens of stream 1
def private served_tick(m : Model; var sch : Scheduler; var events : array<SchedEvent>) : tuple<more : bool; toks : int> {
    events |> clear()
    let more = scheduler_step(m, sch, events)
    var toks = 0
    for (e in events) {
        toks += e.kind == SchedEventKind.piece && e.token >= 0l ? 1 : 0
    }
    return (more = more, toks = toks)
}

//! A greedy stream of one scheduler - one stream, paged sessions, the device K/V sized once, as the server's slot - behind
//! `prefix` pool tokens: its first tokens untimed, `SERVED_PLAIN` timed as the scheduler serves them, then `n` under the
//! per-kernel profile
def private served_decode_profile(m : Model; pool : array<int64>; prefix, n, top : int; mtp : bool) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let spec0 = get_mtp_spec()
        let depth0 = mtp_depth_pin()
        if (mtp) {
            set_mtp_spec(true)
            set_mtp_depth(1l)
        }
        var sch <- create_scheduler(m, 1l, 4l, 0l, 64l, 0l, KVDtype.f16, mtp, -1l, DEFAULT_PREFIX_STATES, 0l, false, true)
        var req <- PendingReq(id = 1l, params = SamplingParams(), max_new = int64(SERVED_WARM + SERVED_PLAIN + n))
        req.prompt <- [for (i in range(prefix)); pool[i]]
        if (!submit(m, sch, req)) {
            print("\nserved decode: REFUSED - the scheduler took no request\n")
            return
        }
        var events : array<SchedEvent>
        var got = 0
        var more = true
        while (more && got < SERVED_WARM) {
            let tick = served_tick(m, sch, events)
            more = tick.more
            got += tick.toks
        }
        metal_decode_stage_reset()
        let t0 = ref_time_ticks()
        let plain0 = got
        while (more && got < SERVED_WARM + SERVED_PLAIN) {
            let tick = served_tick(m, sch, events)
            more = tick.more
            got += tick.toks
        }
        let us = get_time_usec(t0)
        let ds = metal_decode_stage_stats()
        let plain = got - plain0
        if (plain == 0) {
            print("\nserved decode: REFUSED - the stream ended inside its first {SERVED_WARM} tokens\n")
            return
        }
        print("\nserved decode behind {prefix} tokens: {plain} tokens, {double(us) / double(plain) / 1000.0lf} ms a token ({double(plain) * 1000000.0lf / double(us)} tok/s); the driver's {ds.steps} step(s): gpu {ds.gpu_us / double(max(ds.steps, 1l)) / 1000.0lf} ms a step\n")
        let drafted_timed = sch.mtp_drafted
        let accepted_timed = sch.mtp_accepted
        metal_kernel_profile(true)
        let prof0 = got
        while (more && got < SERVED_WARM + SERVED_PLAIN + n) {
            let tick = served_tick(m, sch, events)
            more = tick.more
            got += tick.toks
        }
        var inscope prof <- metal_kernel_profile_ms()
        let cost = metal_kernel_profile_span()
        metal_kernel_profile(false)
        let ntok = max(got - prof0, 1)
        if (mtp) {
            print("\nserved decode, speculative: the timed tokens' rounds drafted {drafted_timed} and accepted {accepted_timed}; the profiled {ntok} tokens' drafted {sch.mtp_drafted - drafted_timed} and accepted {sch.mtp_accepted - accepted_timed}\n")
        }
        var inscope rows <- [for (k, v in keys(prof), values(prof)); (name = k, ms = v / double(ntok))]
        var total = 0.0lf
        for (r in rows) {
            total += r.ms
        }
        sort(rows) <| cmp_by(-_.ms)
        print("\n--- per-kernel served decode profile, {ntok} tokens: {length(rows)} distinct dispatch shapes, {total} ms a token summed (a command buffer a node, back to back; GPU span {cost.span / double(ntok)} ms a token)\n")
        for (i in range(min(top, length(rows)))) {
            print("{rows[i].ms}  {rows[i].name}\n")
        }
        while (more) {
            more = served_tick(m, sch, events).more
        }
        set_mtp_spec(spec0)
        restore_mtp_depth(depth0)
        delete events
        delete sch
    }
}

def private sweep(a : Args) : int {   // nolint:STYLE038 — one flat sweep: the warm prefix, the window ladder with its A/B arms, the profile and the decode row
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var inscope windows <- empty(a.windows) ? clone_to_move(WINDOWS) : [for (w in split(a.windows, ",")); to_int(w); where to_int(w) > 0]
        var widest = 0
        for (w in windows) {
            widest = max(widest, w)
        }
        var span = 0   //! the tokens a warm run appends past its prefix: every window once a rep, then the profiled windows
        for (w in windows) {
            span += w * a.reps
        }
        for (ks in split(a.kprof, ",")) {
            widest = max(widest, to_int(ks))
            span += to_int(ks)
        }
        set_metal_mode(MetalMode.required)
        set_gpu_resident_regions(1l)
        set_gpu_ctx_max(int64(a.cold ? max(8192, widest + 64) : max(8192, a.prefix + span + 64)))
        set_gpu_ctx_strict(true)
        set_gpu_kv_dtype(KVDtype.f16)
        apply_box_profile_runtime()
        return 1 if (!tune_gate())
        if (a.gemv_max >= 0) {
            set_metal_moe_gemv_max(int64(a.gemv_max))
        }
        if (!empty(a.ab) && a.ab != "knee" && a.ab != "tail" && a.ab != "devw" && a.ab != "split" && a.ab != "split16") {
            print("prefill_window_probe: --ab takes `knee`, `tail`, `devw`, `split` or `split16`, not `{a.ab}`\n")
            return 2
        }
        let knee_before = metal_moe_gemv_max()
        let tail_before = get_metal_prefill_mm_tail()
        let devw_before = get_metal_prefill_dev_w()
        let split_before = get_metal_prefill_split_k()
        var rows_served = 0
        var rows_inert = 0
        with_dasllama_jobque() {   // nolint:STYLE037,LINT019 — the sweep's one block: the ladder and its A/B arms
            var m <- load_model(a.model, QuantMode.q8)
            var s <- create_session(m)
            let pool <- token_pool(m, (a.cold ? widest + 16 : a.prefix + max(6000, span + 64)) + a.dec_kprof, a.corpus)
            if (!empty(a.dump_ids)) {
                fopen(a.dump_ids, "wb") $(f) {
                    fwrite(f, join([for (id in pool); "{id}"], ","))
                }
            }   //! the decode row reads twelve tokens past the last window, the decode profile its steps past them
            print("model {m.config.dim}d x {m.config.n_layers}L vocab {m.config.vocab_size}; metal mode {get_metal_mode()}; gathered-route knee {pf_moe_gemv_knee()} tokens\n")
            if (!a.cold) {
                var prefix <- [for (i in range(a.prefix)); pool[i]]
                eval(m, s, prefix)
                print("warm prefix {s.n_past} tokens done\n")
            }
            var cursor = a.cold ? 0 : a.prefix
            let from = a.cold ? "each on a fresh session from 0" : "windows appended in sequence from {a.prefix}"
            if (empty(a.ab)) {
                print("\nnpos  gpu_ms  encode_ms  wait_ms  rb_ms  ms/tok  gpu_cv%  (medians of {a.reps - 1} after the warmup rep; {from})\n")
            } else {
                let arms = (a.ab == "knee" ? "route (knee 512) vs tiles (knee 0)" : (a.ab == "tail" ? "peel on vs off"
                    : (a.ab == "split" ? "split-K tiles vs whole-K tiles"
                    : (a.ab == "split16" ? "16-row split stamps vs 32-row" : "scratch panels vs own bytes"))))
                print("\nnpos  A_ms  B_ms  A/B  A_cv%  B_cv%  ({a.ab}: {arms}; medians of {a.reps} a arm, the arms alternating after one warmup rep of A; {from})\n")
            }
            for (n in windows) {
                var inscope gpu, enc, wait, rb, gpu_b : array<double>
                var declined = 0
                var devw_sites = 0l   //! the dev-W sites arm A's timed reps ran
                var split_sites = 0l   //! the split-K sites arm A's timed reps ran
                let reps = empty(a.ab) ? a.reps : 1 + 2 * a.reps
                for (r in range(reps)) {
                    let arm_b = !empty(a.ab) && r > 0 && (r - 1) % 2 == 1
                    if (a.ab == "knee") {
                        set_metal_moe_gemv_max(arm_b ? 0l : 512l)
                    } elif (a.ab == "tail") {
                        set_metal_prefill_mm_tail(!arm_b)
                    } elif (a.ab == "devw") {
                        set_metal_prefill_dev_w(!arm_b)
                    } elif (a.ab == "split") {
                        set_metal_prefill_split_k(!arm_b)
                    } elif (a.ab == "split16") {
                        set_metal_prefill_held("split_k16", arm_b)
                    }
                    if (a.cold) {
                        delete s
                        s <- create_session(m)
                        cursor = 0
                    }
                    var inscope win <- [for (i in range(n)); pool[cursor + i]]
                    cursor += n
                    metal_prefill_stage_reset()
                    let declines0 = metal_prefill_stats().declines
                    let devw0 = metal_prefill_devw_scratch_stats().sites
                    let split0 = metal_prefill_split_k_sites()
                    eval(m, s, win)
                    let st = metal_prefill_stage_stats()
                    if (r > 0 && !arm_b) {
                        devw_sites += metal_prefill_devw_scratch_stats().sites - devw0
                        split_sites += metal_prefill_split_k_sites() - split0
                    }
                    if (st.prefills != 1l) {
                        declined++
                        print("{n}  declined ({metal_prefill_stats().declines - declines0} decline(s) counted)\n")
                        continue
                    }
                    if (r == 0) {
                        continue
                    }
                    if (arm_b) {
                        gpu_b |> push(st.gpu_us / 1000.0lf)
                        continue
                    }
                    gpu |> push(st.gpu_us / 1000.0lf)
                    enc |> push(double(st.encode_us) / 1000.0lf)
                    wait |> push(double(st.wait_us) / 1000.0lf)
                    rb |> push(double(st.readback_us) / 1000.0lf)
                }
                if (declined > 0 || empty(gpu)) {
                    continue
                }
                if (a.ab == "devw" && devw_sites == 0l) {
                    print("{n}  inert: arm A ran no dev-W site, the devw lever changed nothing\n")
                    rows_inert++
                    continue
                }
                if ((a.ab == "split" || a.ab == "split16") && split_sites == 0l) {
                    print("{n}  inert: arm A ran no split-K site, the {a.ab} lever changed nothing\n")
                    rows_inert++
                    continue
                }
                let g = tune_median(gpu)
                if (empty(a.ab)) {
                    print("{n}  {g}  {tune_median(enc)}  {tune_median(wait)}  {tune_median(rb)}  {g / double(n)}  {tune_cv_pct(gpu)}\n")
                } else {
                    let gb = tune_median(gpu_b)
                    print("{n}  {g}  {gb}  {g / gb}  {tune_cv_pct(gpu)}  {tune_cv_pct(gpu_b)}\n")
                }
                rows_served++
            }
            if (!empty(a.ab)) {   //! the ladder ends on an arm-B rep: the profiles and the decode row below run at the settings the run started with
                set_metal_moe_gemv_max(knee_before)
                set_metal_prefill_mm_tail(tail_before)
                set_metal_prefill_dev_w(devw_before)
                set_metal_prefill_split_k(split_before)
                set_metal_prefill_held("split_k16", false)
            }
            for (ks in split(a.kprof, ",")) {
                let n = to_int(ks)
                if (n > 0) {
                    if (a.cold) {
                        delete s
                        s <- create_session(m)
                        cursor = 0
                    }
                    kernel_profile(m, s, pool, cursor, n, a.top)
                }
            }
            decode_reference(m, s, pool, cursor)
            if (a.served_decode > 0) {
                served_decode_profile(m, pool, a.prefix, a.served_decode, a.top, a.served_mtp)
            }
            if (a.dec_kprof > 0) {
                decode_kernel_profile(m, s, pool, cursor + 12, a.dec_kprof, a.top)
            }
            delete s
            delete m
        }
        if (rows_served == 0) {
            let why = rows_inert > 0 ? "the {a.ab} lever was inert" : "every window declined"
            print("no window row served - {why}\n")
            return 1
        }
        return 0
    } else {
        print("das_metal is not built into this binary\n")
        return 1
    }
}

[export]
def main : int {
    var parsed <- parse_args(type<Args>)
    if (parsed |> is_err) {
        print("error: {parsed |> unwrap_err}\n")
        print_help(get_command_info(type<Args>), "prefill_window_probe")
        return 2
    }
    let a <- parsed |> move_unwrap
    if (a.help || empty(a.model)) {
        print_help(get_command_info(type<Args>), "prefill_window_probe")
        return a.help ? 0 : 2
    }
    return sweep(a)
}
