options gen2
options _dasllama_internal = true

module _metal_batched_cells shared public

//! the Metal batched driver's cells per model file, each on the Metal form its model's block loads; no entry loads a model

require dastest/testing_boost public
require dasllama/dasllama   // nolint:STYLE030,LINT019 - the public facade, reached inside the das_metal halves
require dasllama/dasllama_common   // nolint:STYLE030,LINT019 - mtp_seam_declines, inside the das_metal halves
require dasllama/dasllama_math   // nolint:STYLE030,LINT019 - parallel_argmax, inside the das_metal halves
require _metal_blob_twin   // segments_window, metal_kernel_count_prefix, counting_text: the window's and the scan's witnesses, the ring cells' long prompt
require dasllama/dasllama_env   // nolint:STYLE030,LINT019 - set_pf_window_rows_pin, inside the das_metal halves
require dasllama/dasllama_lever   // nolint:STYLE030,LINT019 - with_put_back, inside the das_metal halves
require dasllama/dasllama_batch   // nolint:STYLE030,LINT019 - batch_step_census, inside the das_metal halves
require dasllama/dasllama_bench   // nolint:STYLE030,LINT019 - bench_tg_batched_rep, inside the das_metal halves
require dasllama/dasllama_llm_adapter   // nolint:STYLE030,LINT019 - the scheduler the joint cell drives, inside the das_metal halves
require dasllama/dasllama_gpu_tier   // nolint:STYLE030,LINT019 - gpu_kv_regions_ask, inside the das_metal halves
require _scheduler_rig   // nolint:STYLE030,LINT019 - toks_of, inside the das_metal halves
require _compares   // nolint:STYLE030,LINT019 - logits_maxdiff, inside the das_metal halves
require ?das_metal dasllama/dasllama_metal_common   // metal_batch_decode_stats - the batched driver's own count
require ?das_metal dasllama/dasllama_metal_decode   // nolint:STYLE030,LINT019 - the pre-encode lever and its taken count, inside the das_metal halves
require ?das_metal dasllama/dasllama_metal_prefill   // nolint:STYLE030,LINT019 - metal_prefill_shutdown before the leak gate, inside the das_metal halves
require ?das_metal metal/das_metal_boost   // nolint:STYLE030,LINT019 - metal_live_object_count for the leak gate, inside the das_metal halves
require daslib/env_registry   // nolint:STYLE030,LINT019 - env_is_set, inside the das_metal halves
require daslib/jobque_boost
require math   // nolint:STYLE030,LINT019 - max, min, inside the das_metal halves
require _model_tier
require _model_form   // with_ctx_cut: a cell's own context on the form's one load
require _scratch_dir   // nolint:STYLE030,LINT019 - scratch_path, inside the das_metal halves
require _resident_feed   // nolint:STYLE029,LINT019 - batched_logits_rows, inside the das_metal half

// The batched bench row on the Metal batched driver: `bench_tg_batched_rep`'s scheduler starts in
// device mode, its streams' K/V in their own regions, and every timed step goes through ONE batched
// dispatch - the llama carrier, the E-series (PLE rows form), the shared-expert MoE (rows site),
// the deltanet hybrid (recurrent rows against per-session slots) and the NextN carrier (GPU
// logits, the carry landed per row) each serve at a rate; the self-speculative streams tick through
// their own rounds, token-exact against each stream alone; a two-row sampled tick the driver declines steps its rows one at a
// time, each stream token-exact against sampling right after its own forward. The refusal contract lives in
// test_batch_decode.das.
// Each cell runs on the Metal form of its model's block (`metal_form`, the blob twin under `MetalMode.required`), inside
// the block's job queue, its sessions' context cut to the cell's own (`metal_cell`): the form skips as one cell on a build
// without das_metal, off the JIT and without the carrier under models_dir() - the large-tier shexp carrier unless
// DASLLAMA_PARITY_FULL=1 - and a cell skips where the run's family filter leaves its family out.

//! `cell` on the Metal form's model `tr` as the subtest `name`: under the family filter `family`, the sessions' context cut to
//! `cap` positions for it and put back after
def private metal_cell(t : T?; name, family : string; var tr : Model; cap : int64;
                       cell : function<(t : T?; tr : Model) : void>) {
    unsafe {
        t |> run(name) @capture(& tr)(t : T ?) {
            return if (!family_on(t, family))
            with_ctx_cut(tr, cap) {
                with_kv_regions(METAL_CELL_REGIONS) {
                    invoke(cell, t, tr)
                }
            }
        }
    }
}

//! what one served batched row reports: `bench_tg_batched_rep`'s refusal and rate over 4 streams of 32 positions and 8 steps,
//! and the steps the device batched driver, the CPU batched stack and the Metal batched driver each counted over it
struct private BatchedRow {
    why : string
    tps : double
    device_steps : int64
    cpu_stack_steps : int64
    metal_steps : int64
}

//! the batched row timed on `tr` and the step counters around it (`BatchedRow`), for the cell's own asserts
def private batched_row_run(tr : Model) : BatchedRow {   // nolint:LINT012,LINT019 - the body is the das_metal half
    var r : BatchedRow
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let census0 = batch_step_census()
        let steps0 = metal_batch_decode_stats().steps
        let served = bench_tg_batched_rep(tr, 4l, 32l, 8l, 1l)
        let census1 = batch_step_census()
        r = BatchedRow(why = served.why, tps = served.tps, device_steps = census1.device - census0.device,
            cpu_stack_steps = census1.cpu_stack - census0.cpu_stack, metal_steps = metal_batch_decode_stats().steps - steps0)
    }
    return r
}

def private batched_row_llama(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        t |> equal(gpu_device_sessions(), 0l, "no whole-model driver homes a stream: the row's streams are host-cached")
        let r = batched_row_run(tr)
        t |> equal(r.why, "", "the row is served: {r.why}")
        t |> success(r.tps > 0.0lf, "... at a rate ({r.tps:.1f} tok/s summed over 4 streams)")
        t |> success(r.device_steps >= 8l, "the timed steps went through the device batched driver ({r.device_steps} device steps)")
        t |> equal(r.cpu_stack_steps, 0l, "no step ran on the CPU batched stack")
        t |> success(r.metal_steps >= 8l, "the Metal batched driver counts the steps as its own")
    }
}

def private batched_row_eseries(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let r = batched_row_run(tr)
        t |> equal(r.why, "", "the row is served: {r.why}")
        t |> success(r.tps > 0.0lf, "... at a rate ({r.tps:.1f} tok/s summed over 4 streams)")
        t |> success(r.device_steps >= 8l, "the timed steps went through the device batched driver ({r.device_steps} device steps)")
        t |> equal(r.cpu_stack_steps, 0l, "the blob-only model never reached the CPU batched stack")
    }
}

let private GATHER_STEPS = 6l
let private LLAMA_FILE = "Llama-3.2-1B-Instruct-Q8_0.gguf"
let private E2B_FILE = "gemma-4-E2B-it-Q8_0.gguf"

//! three host-cached sessions over three prompts batched through GATHER_STEPS steps on the Metal batched driver: every row's
//! logits a step, with the driver's own step count asserted
def private metal_batched_logits(t : T?; tr : Model) : array<array<float>> {   // nolint:LINT012,LINT019 — reached from the das_metal halves
    var rows : array<array<float>>
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var prompts <- [ <- encode(tr, "Count from one to twenty: one, two, three,", true, false),
                         <- encode(tr, "The letters of the alphabet in order: a, b, c, d,", true, false),
                         <- encode(tr, "List the days of the week: Monday, Tuesday,", true, false)]
        var feeds <- [for (i in range(3)); [for (st in range64(GATHER_STEPS)); 400l + 37l * st + 11l * int64(i)]]
        rows <- batched_logits_rows(t, tr, prompts, feeds, KVDtype.f16, GATHER_STEPS) <| $ => metal_batch_decode_stats().steps
        delete feeds
        delete prompts
    }
    return <- rows
}

//! the distinct-session batched step gathers its rows off their ids on the device (`metal_batch_rows_gathered` up by every row,
//! the host embedding none, `batch_rows_host_embedded`), each row's logits at every step bit for bit the same steps' with the
//! gather off (`set_metal_batch_gather(false)`: the host embeds every row and the step pokes it up), which gathers none - the control
def private batch_gather(t : T?; tr : Model; file : string) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let gather0 = metal_batch_gather()
        set_metal_batch_gather(true)
        let g0 = metal_batch_rows_gathered()
        let h0 = batch_rows_host_embedded()
        var dev <- metal_batched_logits(t, tr)
        t |> equal(metal_batch_rows_gathered() - g0, 3l * GATHER_STEPS, "every batched row gathered off its id")
        t |> equal(batch_rows_host_embedded() - h0, 0l, "the host embedded no batched row")
        set_metal_batch_gather(false)
        let g1 = metal_batch_rows_gathered()
        let h1 = batch_rows_host_embedded()
        var host <- metal_batched_logits(t, tr)
        t |> equal(metal_batch_rows_gathered() - g1, 0l, "with the gather off no batched row gathered: the counter's control")
        t |> equal(batch_rows_host_embedded() - h1, 3l * GATHER_STEPS, "with the gather off the host embedded every batched row")
        set_metal_batch_gather(gather0)
        gathered_rows_bit_same(t, tr, file, dev, host, 3l)
        delete dev
        delete host
    }
}

def private batch_gather_llama(t : T?; tr : Model) {
    batch_gather(t, tr, LLAMA_FILE)
}

def private batch_gather_eseries(t : T?; tr : Model) {
    batch_gather(t, tr, E2B_FILE)
}




def private batched_row_shexp(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        cut_within(t, "", tr, 4l)
        let r = batched_row_run(tr)
        t |> equal(r.why, "", "the row is served: {r.why}")
        t |> success(r.tps > 0.0lf, "... at a rate ({r.tps:.1f} tok/s summed over 4 streams)")
        t |> success(r.device_steps >= 8l, "the timed steps went through the device batched driver ({r.device_steps} device steps)")
        t |> equal(r.cpu_stack_steps, 0l, "the blob-only model never reached the CPU batched stack")
    }
}

//! the rows and the single GEMV forms round the router's logits apart and a near-tie flips an expert: the plain-MoE bar of
//! the q30 MTP verify row (`mtp_verify_qwen3_30b_a3b_cut`: 1.6e-3 at most on the M1 Max, the one-step-off control 9.7 at least)
let private SHEXP_SAMESLAB_BAR = 2.0
let private SHEXP_SAMESLAB_ROUNDS = 12l

def private batched_row_shexp_sameslab(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        cut_within(t, "", tr, 4l)
        let c = tr.config
        let vocab = c.vocab_size
        var prompt <- encode(tr, "The capital of France is Paris, the capital of Italy is", true, false)
        var sa = make_run_state(c, KVDtype.f16, KVDtype.f16)
        var sb = make_run_state(c, KVDtype.f16, KVDtype.f16)
        select_prefill_override("metal")
        eval_(tr, sa, prompt)
        eval_(tr, sb, prompt)
        select_prefill_override("")
        select_decode_override("metal")
        var ws <- create_batch_workspace_(tr)
        let before = metal_batch_decode_stats().steps
        var one <- [parallel_argmax(sa.logits, vocab)]
        eval_(tr, sa, one)   // the region-building step on both
        eval_(tr, sb, one)
        finish_pending_step()
        var prev := sa.logits
        var maxd = 0.0
        var off_min = 1e30
        var finite = true
        var served_rounds = 0l
        for (r in range64(SHEXP_SAMESLAB_ROUNDS)) {
            one[0] = parallel_argmax(sa.logits, vocab)
            eval_(tr, sa, one)
            finish_pending_step()
            let pos = sb.n_past
            if (!verify_batch_step(tr, ws, sb, one, pos, 1l)) {
                t |> failure("round {r}: the same-slab verify declined one row")
                break
            }
            served_rounds++
            sb.n_past = pos + 1l
            var d = 0.0
            var doff = 0.0
            for (v in range64(vocab)) {
                d = max(d, nan_wide_diff(sa.logits[v], sb.mtp_logits_b[v]))
                doff = max(doff, nan_wide_diff(prev[v], sb.mtp_logits_b[v]))
                finite = finite && is_finite(prev[v]) && is_finite(sb.mtp_logits_b[v])
            }
            maxd = max(maxd, d)
            off_min = min(off_min, doff)
            let single_top = parallel_argmax(sa.logits, vocab)
            let verify_top = parallel_argmax(sb.mtp_logits_b, vocab)
            to_log(LOG_INFO, "shexp same-slab round {r} pos={pos} maxd={d} off={doff} single_top={single_top} '{eyeball_text(tr, [single_top])}' verify_top={verify_top} '{eyeball_text(tr, [verify_top])}'\n")
            prev := sa.logits
        }
        select_decode_override("")
        t |> equal(served_rounds, SHEXP_SAMESLAB_ROUNDS, "every round's one-row verify served")
        t |> success(metal_batch_decode_stats().steps - before >= SHEXP_SAMESLAB_ROUNDS, "the batched driver stepped every round ({metal_batch_decode_stats().steps - before} steps)")
        t |> success(maxd <= SHEXP_SAMESLAB_BAR, "the one-row verify's logits sit within {SHEXP_SAMESLAB_BAR} of the single-row step's at every round (widest {maxd})")
        t |> success(finite, "both steps' logits are finite at every round before the one-step-off control")
        t |> success(off_min > SHEXP_SAMESLAB_BAR, "the one-step-off control lands outside the bar at every round (nearest {off_min})")
        delete ws
        delete one
        delete prev
        delete sa
        delete sb
        delete prompt
    }
}

def private batched_row_nextn_plain(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let prev_spec = get_mtp_spec()
        set_mtp_spec(false)
        let census0 = batch_step_census()
        let served = bench_tg_batched_rep(tr, 4l, 32l, 8l, 1l)
        set_mtp_spec(prev_spec)
        t |> equal(served.why, "", "the row is served: {served.why}")
        t |> success(served.tps > 0.0lf, "... at a rate ({served.tps:.1f} tok/s summed over 4 streams)")
        let census1 = batch_step_census()
        t |> success(census1.device - census0.device >= 8l, "the timed steps rode the batched driver ({census1.device - census0.device} device steps)")
        t |> equal(census1.cpu_stack, census0.cpu_stack, "no step reached the CPU batched stack (the blob-only classifier tail would panic)")
        // the carry: after plain batched steps a stream's speculative round starts warm
        var sch <- create_scheduler(tr, 2l, 2l, 32l, 0l, 0l, KVDtype.f16, false)
        var events : array<SchedEvent>
        for (i in range64(2l)) {
            var req <- PendingReq(id = i + 1l, prompt <- bench_prompt(32l, i + 1l), max_new = 32l)
            verify(submit(tr, sch, req), "the queue holds the two streams")
        }
        for (_i in range64(10l)) {   // the prefill quanta, the tick that starts both streams, then batched decode steps
            scheduler_step(tr, sch, events)
            delete events
        }
        for (st in sch.eng.rows) {
            //! the encode-ahead pipeline lands a step at the next step's start, so the carry trails n_past by at most one
            t |> success(st.session.mtp_h_pos1 >= st.session.n_past - 1l && st.session.n_past > 36l, "stream {st.id}: the plain batched steps landed the row's post-norm hidden as the carry (h_pos1 {st.session.mtp_h_pos1}, n_past {st.session.n_past})")
        }
        let ids <- [for (st in sch.streams); st.id]
        for (id in ids) {
            evict(sch, id, events)
        }
        scheduler_step(tr, sch, events)
        delete events
        delete sch
    }
}

def private batched_row_mtp(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let prev_spec = get_mtp_spec()
        set_mtp_spec(true)
        let census0 = batch_step_census()
        let served = bench_tg_batched_rep(tr, 4l, 32l, 8l, 1l, true)
        set_mtp_spec(prev_spec)
        t |> success(find(served.why, "one at a time") >= 0, "the row refuses by name - a speculative tick runs each stream's round alone: {served.why}")
        t |> equal(served.tps, 0.0lf, "... and reads no rate")
        let census1 = batch_step_census()
        t |> equal(census1.device - census0.device, 0l, "no tick counted as a batched device step ({census1.device - census0.device})")
        t |> equal(census1.cpu_stack, census0.cpu_stack, "no tick reached the CPU batched stack")
    }
}

def private batched_row_mtp_depth2(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var prompt <- encode(tr, "Count from one to twenty: one, two, three,", true, false)
        let total = long_length(prompt) - 1l + 24l
        var toks : array<array<int64>>
        var drafted, accepted : array<int64>
        toks |> reserve(2)
        drafted |> reserve(2)
        accepted |> reserve(2)
        let rows0 = dn_rows_dispatches()
        let half_rows0 = dn_half_rows_dispatches()
        for (k in range64(1l, 3l)) {   //! the scheduler's round is depth 1 by contract; the depth-k entry is the greedy walk's
            set_mtp_depth(k)
            var s = make_run_state(tr.config, KVDtype.f16, KVDtype.f16)
            var nd = 0l
            var na = 0l
            toks |> emplace(generate_mtp_greedy(tr, s, prompt, total, nd, na))
            drafted |> push(nd)
            accepted |> push(na)
            delete s
        }
        clear_mtp_depth()
        log_gen_texts(tr, "depth 1, depth 2", toks[0], toks[1])
        t |> success(ids_equal(toks[1], toks[0]), "depth 2 tokens == depth 1 tokens")
        t |> success(drafted[1] > drafted[0], "the depth-2 rounds drafted more than the depth-1 rounds over the same reply ({drafted[1]} against {drafted[0]}): the second draft is made")
        t |> success(accepted[1] > 0l, "depth 2 accepted drafts ({accepted[1]} of {drafted[1]})")
        if (tr.config.recr_mask != 0ul) {
            let rows = dn_rows_dispatches() - rows0
            let halves = dn_state_half(tr)
            t |> success(rows > 0l, "the verifies' recurrent rows ran on the device ({rows} rows and fold dispatches)")
            t |> equal(dn_half_rows_dispatches() - half_rows0, halves ? rows : 0l, "every one of them on the stamp of the state's element the load keeps (halves: {halves})")
        }
        delete toks
        delete drafted
        delete accepted
        delete prompt
    }
}

def private pick_ask(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let prev_spec = get_mtp_spec()
        set_mtp_spec(false)   //! the plain step's pick alone: a round's picks are the verify seat's
        var prompt <- encode(tr, "Count from one to twenty: one, two, three,", true, false)
        var none : array<int64>
        let greedy = SamplingParams()
        var ref : array<int64>
        var rs <- create_session(tr)
        generate(tr, rs, prompt, greedy, 20l) $(id, _pc) {
            ref |> push(id)
            return true
        }
        delete rs
        let picks0 = metal_picks_landed()
        var sch <- create_scheduler(tr, 1l, 4l, 64l, 0l, 0l, KVDtype.f16, false)
        var events : array<SchedEvent>
        t |> success(submit(tr, sch, make_req(1l, prompt, greedy, 20l, none)), "greedy stream queued")
        drain(tr, sch, events)
        let landed = metal_picks_landed() - picks0
        var got <- toks_of(events, 1l)
        log_gen_texts(tr, "pick ask (generate, scheduler)", ref, got)
        t |> success(ids_equal(got, ref), "the greedy stream's tokens == generate()'s, which reads its rows on the host")
        t |> success(landed > 0l && landed <= long_length(got), "the stream's steps landed their picks ({landed} picks over {length(got)} tokens)")
        delete sch
        delete events
        delete got
        let picks1 = metal_picks_landed()
        var sch2 <- create_scheduler(tr, 1l, 4l, 64l, 0l, 0l, KVDtype.f16, false)
        var events2 : array<SchedEvent>
        t |> success(submit(tr, sch2, make_req(2l, prompt, SamplingParams(temp = 0.7, top_k = 1l, penalty = 1.1), 20l, none)), "sampling stream queued")
        drain(tr, sch2, events2)
        t |> equal(metal_picks_landed() - picks1, 0l, "a stream whose sampler is not a bare argmax lands no pick (the control)")
        set_mtp_spec(prev_spec)
        delete sch2
        delete events2
        delete ref
        delete prompt
    }
}

//! a scheduler of `streams` streams on `tr` cut to `ctx` rows
def private streams_scheduler(var tr : Model; streams, ctx : int64) : Scheduler {
    let seq = tr.config.seq_len
    tr.config.seq_len = min(seq, ctx)
    var sch <- create_scheduler(tr, streams, 4l, 64l, 0l, 0l, KVDtype.f16, false, 64l)
    tr.config.seq_len = seq
    return <- sch
}

//! a Metal scheduler states its streams ahead of their sessions, and two schedulers' streams add up: the K/V arena is cut for
//! every stated stream, each stream of both steps in a region of its own, and each scheduler's delete withdraws its streams;
//! both start in device mode; the two-stream scheduler runs in it, its two prompts prefilled in one segmented window, against
//! the one-stream scheduler with the mode turned off
def private kv_regions_stated_cell(t : T?; var tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        with_kv_regions(1l) {
            t |> equal(metal_kv_sessions_asked(), 1l, "no scheduler holds a stream ahead of the cell: one region asked")
            var prompt <- encode(tr, "Count from one to forty: one, two, three, four, five, six, seven, eight, nine, ten, eleven, twelve,", true, false)   //! the count dictates the next tokens: no near tie flips between the two modes' windows
            var one_s <- streams_scheduler(tr, 1l, KV_REGIONS_CTX)
            var two_s <- streams_scheduler(tr, 2l, KV_REGIONS_CTX)
            t |> equal(metal_kv_sessions_asked(), 3l, "both schedulers' streams are stated: three regions asked")
            t |> success(one_s.eng.device_kv && two_s.eng.device_kv, "a Metal-image model's schedulers start in device mode")
            t |> success(!set_device_kv(one_s, false), "the idle one-stream scheduler turns the mode off: the control")
            var none : array<int64>
            var events : array<SchedEvent>
            with_ctx_cut(tr, KV_REGIONS_CTX) {
                t |> success(submit(tr, one_s, make_req(1l, prompt, SamplingParams(), 4l, none)), "the one-stream scheduler's stream is queued")
                t |> success(submit(tr, two_s, make_req(2l, prompt, SamplingParams(), 4l, none)), "the two-stream scheduler's first stream is queued")
                t |> success(submit(tr, two_s, make_req(3l, prompt, SamplingParams(), 4l, none)), "and its second")
                scheduler_step(tr, one_s, events)
                let seg0 = metal_prefill_segment_windows()
                scheduler_step(tr, two_s, events)
                t |> equal(metal_prefill_segment_windows() - seg0, 1l, "the device-mode scheduler's two prompts prefill in one segmented window")
                t |> equal(metal_decode_region_stats().regions, 3l, "the three live streams hold a region each")
                drain(tr, one_s, events)
                drain(tr, two_s, events)
            }
            var a <- toks_of(events, 1l)
            var b <- toks_of(events, 2l)
            var c <- toks_of(events, 3l)
            log_gen_texts(tr, "one prompt, mode off against a device-mode stream", a, b)
            t |> success(length(a) == 4 && ids_equal(a, b) && ids_equal(a, c), "the device-mode scheduler's two streams emit the mode-off stream's four tokens of the one prompt")
            delete one_s
            t |> equal(metal_kv_sessions_asked(), 2l, "the one-stream scheduler's delete withdraws its stream")
            delete two_s
            t |> equal(metal_kv_sessions_asked(), 1l, "the two-stream scheduler's delete withdraws the rest")
            t |> equal(metal_decode_region_stats().regions, 0l, "and no region is held")
            delete a
            delete b
            delete c
            delete events
            delete prompt
        }
    }
}

def private batched_row_mtp_joint_invariance(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let prev_spec = get_mtp_spec()
        set_mtp_spec(true)
        var prompts <- [ <- encode(tr, "Count from one to twenty: one, two, three,", true, false),
                         <- encode(tr, "The letters of the alphabet in order: a, b, c, d,", true, false),
                         <- encode(tr, "List the days of the week: Monday, Tuesday,", true, false)]
        var none : array<int64>
        let greedy = SamplingParams()
        // each stream alone: its rounds verify two rows through the same rows forms
        var refs : array<array<int64>>
        refs |> reserve(3)
        var solo_drafted = 0l
        var solo_accepted = 0l
        for (pi in range64(3l)) {
            var sch0 <- create_scheduler(tr, 1l, 4l, 64l, 0l, 0l, KVDtype.f16, true)
            var events0 : array<SchedEvent>
            t |> success(submit(tr, sch0, make_req(pi + 1l, prompts[pi], greedy, 20l, none)), "solo stream {pi + 1l} queued")
            drain(tr, sch0, events0)
            refs |> emplace(toks_of(events0, pi + 1l))
            solo_drafted += sch0.mtp_drafted
            solo_accepted += sch0.mtp_accepted
            delete sch0
            delete events0
        }
        t |> success(solo_accepted * 2l > solo_drafted, "the solo rounds accept more than half their drafts ({solo_accepted} of {solo_drafted})")
        var sch <- create_scheduler(tr, 3l, 4l, 64l, 0l, 0l, KVDtype.f16, true)
        var events : array<SchedEvent>
        for (pi in range64(3l)) {
            t |> success(submit(tr, sch, make_req(10l + pi, prompts[pi], greedy, 20l, none)), "joint stream {10l + pi} queued")
        }
        let census0 = batch_step_census()
        drain(tr, sch, events)
        let census1 = batch_step_census()
        set_mtp_spec(prev_spec)
        t |> equal(sch.eng.joined_max, 0l, "every tick steps its streams through their own rounds (the widest tick carried {sch.eng.joined_max})")
        for (pi in range64(3l)) {
            var got <- toks_of(events, 10l + pi)
            log_gen_texts(tr, "joint stream {pi} (solo, joint)", refs[pi], got)
            t |> success(ids_equal(got, refs[pi]), "joint stream {pi} tokens == its solo stream")
            delete got
        }
        t |> success(sch.mtp_drafted > 0l, "the joint ticks drafted ({sch.mtp_drafted} drafts)")
        t |> equal(sch.mtp_drafted, solo_drafted, "the joint ticks drafted what the three solo streams drafted together ({sch.mtp_drafted} against {solo_drafted})")
        t |> equal(sch.mtp_accepted, solo_accepted, "... and accepted the same drafts ({sch.mtp_accepted} against {solo_accepted})")
        t |> equal(census1.device - census0.device, 0l, "a tick of three speculating streams is no batched step: each stream runs its own round ({census1.device - census0.device} device steps)")
        delete sch
        delete events
        delete refs
        delete prompts
    }
}

def private batched_row_mtp_joint_staggered(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let prev_spec = get_mtp_spec()
        set_mtp_spec(true)
        //! group 0 is shallow, the LAST group deep: the round's chunk count and its attention form must follow the deepest row, not the first group's
        let fox = repeat("The quick brown fox jumps over the lazy dog while the farmer counts his sheep one by one in the field. ", 12)
        let deep = "{fox}Count from one to twenty: one, two, three,"
        var prompts <- [ <- encode(tr, "Count from one to twenty: one, two, three,", true, false),
                         <- encode(tr, "The letters of the alphabet in order: a, b, c, d,", true, false),
                         <- encode(tr, deep, true, false)]
        t |> success(long_length(prompts[2]) > 200l, "the deep stream's prompt crosses three chunk boundaries ({long_length(prompts[2])} tokens)")
        var none : array<int64>
        let greedy = SamplingParams()
        var refs : array<array<int64>>
        refs |> reserve(3)
        for (pi in range64(3l)) {
            var sch0 <- create_scheduler(tr, 1l, 4l, 64l, 0l, 0l, KVDtype.f16, true)
            var events0 : array<SchedEvent>
            t |> success(submit(tr, sch0, make_req(pi + 1l, prompts[pi], greedy, 24l, none)), "solo stream {pi + 1l} queued")
            drain(tr, sch0, events0)
            refs |> emplace(toks_of(events0, pi + 1l))
            delete sch0
            delete events0
        }
        var sch <- create_scheduler(tr, 3l, 4l, 64l, 0l, 0l, KVDtype.f16, true)
        var events : array<SchedEvent>
        for (pi in range64(3l)) {
            t |> success(submit(tr, sch, make_req(10l + pi, prompts[pi], greedy, 24l, none)), "joint stream {10l + pi} queued")
        }
        drain(tr, sch, events)
        set_mtp_spec(prev_spec)
        t |> equal(sch.eng.joined_max, 0l, "every tick steps its streams through their own rounds (the widest tick carried {sch.eng.joined_max})")
        for (pi in range64(3l)) {
            var got <- toks_of(events, 10l + pi)
            log_gen_texts(tr, "staggered stream {pi} (solo, joint)", refs[pi], got)
            t |> success(ids_equal(got, refs[pi]), "staggered stream {pi} tokens == its solo stream")
            delete got
        }
        delete sch
        delete events
        delete refs
        delete prompts
    }
}

//! the recurrent scan's dispatches on both stamps since the census reset; 0 before the drivers compiled them
//! the recurrent stage's dispatches: every stamp of the scan template (`MetalDnScanT`, the f32 and half forms) and the fat
//! chain's fused step (`MetalDnStepFused`: conv, scan and gate as one dispatch over the step's groups)
def private dn_scan_dispatches() : int64 => metal_kernel_count_prefix("MetalDnScan") + metal_kernel_count_prefix("MetalDnStepFused")

//! `dn_scan_dispatches`' share on the half state's stamps (`_st16`)
def private dn_half_state_dispatches() : int64
    => metal_kernel_count_prefix("MetalDnScanSt16") + metal_kernel_count_prefix("MetalDnScanHSt16") + metal_kernel_count_prefix("MetalDnStepFusedSt16")

//! a verify's recurrent dispatches: a group's rows through the fused rows stamp or its fold form, either state element
def private dn_rows_dispatches() : int64 => metal_kernel_count_prefix("MetalDnRowsFused") + metal_kernel_count_prefix("MetalDnRowsFold")

//! `dn_rows_dispatches`' share on the half state's stamps
def private dn_half_rows_dispatches() : int64 => metal_kernel_count_prefix("MetalDnRowsFusedSt16") + metal_kernel_count_prefix("MetalDnRowsFoldSt16")

def private batched_row_deltanet(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let census0 = batch_step_census()
        let scans0 = dn_scan_dispatches()
        let halves0 = dn_half_state_dispatches()
        let calls0 = metal_decode_stats().decodes + metal_prefill_stats().prefills
        let served = bench_tg_batched_rep(tr, 4l, 32l, 8l, 1l)
        t |> equal(served.why, "", "the row is served: {served.why}")
        t |> success(served.tps > 0.0lf, "... at a rate ({served.tps:.1f} tok/s summed over 4 streams)")
        let census1 = batch_step_census()
        t |> success(census1.device - census0.device >= 8l, "the timed steps went through the device batched driver ({census1.device - census0.device} device steps)")
        t |> equal(census1.cpu_stack, census0.cpu_stack, "the hybrid never reached the CPU batched stack")
        //! the recurrent stages run once a layer a step over every row (`ARCHITECTURE_GPU_MTP.md#dn-group-stages`): a
        //! row-at-a-time step would scan four times a layer
        let nrec = recurrent_layer_count(tr.config)
        let calls = census1.device - census0.device + metal_decode_stats().decodes + metal_prefill_stats().prefills - calls0
        t |> equal(dn_scan_dispatches() - scans0, calls * nrec, "one scan dispatch a recurrent layer a device call ({calls} calls, {nrec} recurrent layers)")
        let halves = dn_state_half(tr)
        let halves_ran = dn_half_state_dispatches() - halves0
        t |> equal(halves_ran, halves ? calls * nrec : 0l, "every recurrent dispatch ran on the stamp of the state's element the load keeps (halves: {halves}, recurrent_state {recurrent_state_named()})")
        // nine streams: more rows than the region cache's resting size
        let wide = bench_tg_batched_rep(tr, 9l, 32l, 8l, 2l)
        t |> equal(wide.why, "", "the nine-stream row is served: {wide.why}")
        t |> success(wide.tps > 0.0lf, "... at a rate ({wide.tps:.1f} tok/s summed over 9 streams)")
        let census2 = batch_step_census()
        t |> success(census2.device - census1.device >= 8l, "its timed steps went through the device batched driver ({census2.device - census1.device} device steps)")
    }
}

let private SEG_DN_NEW = 24l   //! the greedy steps after a segmented window: enough for a divergent state to show as text

//! Two sessions' tails as ONE window on the deltanet hybrid: each recurrent layer walks a segment's rows against that
//! session's own state and conv history, so the steps after it read what the single-window session's read.
def private segments_deltanet(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let pa <- encode(tr, "The quick brown fox jumps over the lazy dog while the farmer counts his sheep one by one, and then the", true, false)
        let pb <- encode(tr, "In the beginning there was a small village by the river, where every morning", true, false)
        let ca = long_length(pa) * 2l / 3l
        let cb = long_length(pb) / 2l
        var a1 <- [for (i in range64(ca)); pa[i]]
        var a2 <- [for (i in range64(ca, long_length(pa))); pa[i]]
        var b1 <- [for (i in range64(cb)); pb[i]]
        var b2 <- [for (i in range64(cb, long_length(pb))); pb[i]]
        var ra <- two_window_greedy(tr, a1, a2, SEG_DN_NEW)
        var rb <- two_window_greedy(tr, b1, b2, SEG_DN_NEW)
        var sa = make_run_state(tr.config, KVDtype.f16, KVDtype.f16)
        var sb = make_run_state(tr.config, KVDtype.f16, KVDtype.f16)
        eval_(tr, sa, a1)
        eval_(tr, sb, b1)
        segments_window(t, tr, sa, sb, a2, b2, "the deltanet tails")
        let dec0 = metal_decode_stats().decodes
        var ga2 <- greedy_from(tr, sa, long_length(pa), SEG_DN_NEW)
        var gb2 <- greedy_from(tr, sb, long_length(pb), SEG_DN_NEW)
        t |> equal(metal_decode_stats().decodes - dec0, 2l * SEG_DN_NEW, "the greedy steps were the device's")
        to_log(LOG_INFO, "segments first, single windows: {eyeball_text(tr, ra.ids)}\n")
        to_log(LOG_INFO, "segments first, one window:     {eyeball_text(tr, ga2)}\n")
        to_log(LOG_INFO, "segments second, single windows: {eyeball_text(tr, rb.ids)}\n")
        to_log(LOG_INFO, "segments second, one window:     {eyeball_text(tr, gb2)}\n")
        t |> success(ids_equal(ra.ids, ga2), "the first session's {SEG_DN_NEW} greedy steps after the segmented window are its single windows'")
        t |> success(ids_equal(rb.ids, gb2), "the second session's {SEG_DN_NEW} greedy steps after the segmented window are its single windows'")
        t |> success(!ids_equal(ra.ids, rb.ids), "the two sessions' streams differ, so a crossed state would show")
        delete ra
        delete rb
        delete sa
        delete sb
        delete ga2
        delete gb2
        delete a1
        delete a2
        delete b1
        delete b2
    }
}

//! `prompt` as one window on a session of its own, then `n` greedy steps
def private one_window_greedy(tr : Model; prompt : array<int64>; n : int64) : array<int64> {
    var s = make_run_state(tr.config, KVDtype.f16, KVDtype.f16)
    eval_(tr, s, prompt)
    var ids <- greedy_from(tr, s, long_length(prompt), n)
    delete s
    return <- ids
}

//! Two fresh sessions open in one segmented window while two older live sessions hold the whole arena: the first fresh
//! session's state takes a slice of its own, and the second takes the other older one's, never the slice the window just gave
//! the first (`kv_region_joint_hold`'s stamp, which `dn_slot_prepare` gives a slice it cuts). Each fresh session's greedy
//! steps after the window are its single window's; a shared slice would cross the two states.
def private segments_deltanet_full_arena(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let pa <- encode(tr, "The quick brown fox jumps over the lazy dog while the farmer counts his sheep one by one, and then the", true, false)
        let pb <- encode(tr, "In the beginning there was a small village by the river, where every morning", true, false)
        let po <- encode(tr, "Count from one to ten: one, two,", true, false)
        var ra <- one_window_greedy(tr, pa, SEG_DN_NEW)
        var rb <- one_window_greedy(tr, pb, SEG_DN_NEW)
        with_kv_regions(2l) {
            var o1 = make_run_state(tr.config, KVDtype.f16, KVDtype.f16)
            var o2 = make_run_state(tr.config, KVDtype.f16, KVDtype.f16)
            eval_(tr, o1, po)
            eval_(tr, o2, po)
            var sa = make_run_state(tr.config, KVDtype.f16, KVDtype.f16)
            var sb = make_run_state(tr.config, KVDtype.f16, KVDtype.f16)
            segments_window(t, tr, sa, sb, pa, pb, "two fresh sessions over a full arena")
            t |> success(metal_dn_in_slice_(sa.uid) && metal_dn_in_slice_(sb.uid), "each fresh session's state stands in its own slice")
            var ga <- greedy_from(tr, sa, long_length(pa), SEG_DN_NEW)
            var gb <- greedy_from(tr, sb, long_length(pb), SEG_DN_NEW)
            log_gen_texts(tr, "first fresh session (single window, segmented)", ra, ga)
            log_gen_texts(tr, "second fresh session (single window, segmented)", rb, gb)
            t |> success(ids_equal(ra, ga) && ids_equal(rb, gb), "each fresh session's {SEG_DN_NEW} greedy steps are its single window's")
            t |> success(!ids_equal(ra, rb), "the two streams differ, so a crossed state would show")
            delete ga
            delete gb
            delete sa
            delete sb
            delete o1
            delete o2
        }
        delete ra
        delete rb
    }
}

//! A recurrent model's parked claim hands its rows over only where its state stands (`ARCHITECTURE_GPU_MTP.md#dn-slot-pool`):
//! at the position it was parked at, and at a checkpoint the session kept - there the state comes off the checkpoint row on
//! the device. Either way the adopter's tail lands the logits of one session over the opening and the tail, bit for bit.
def private deltanet_device_checkpoints(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var opening <- encode(tr, "The lamp in the hall is on and the door to the garden is shut, and the cat", true, false)
        var mid <- encode(tr, " that nobody ever fed", false, false)
        var tail <- encode(tr, " sleeps on the warm step by the kitchen", false, false)
        let n = long_length(opening)
        with_dasllama_jobque() {
            var whole <- device_prefilled(t, tr, opening)
            eval_(tr, whole, tail)
            var donor <- device_prefilled(t, tr, opening)
            let copies0 = dn_ckpt_copies()
            t |> success(gpu_device_kv_checkpoint(donor), "a live recurrent session keeps its state at its position")
            t |> equal(dn_ckpt_copies() - copies0, 1l, "the checkpoint is one device copy")
            eval_(tr, donor, mid)
            let claim = gpu_device_kv_park(donor)
            delete donor
            t |> equal(gpu_device_kv_parked_pos(claim), n + long_length(mid), "the parked state stands at the session's last position")
            var kept <- gpu_device_kv_checkpoints(claim)
            t |> success(length(kept) == 1 && kept[0] == n, "the claim keeps the one checkpoint, at the opening's end ({kept})")
            delete kept
            var taker <- create_device_session(tr, KVDtype.f16)
            t |> success(!gpu_device_kv_adopt(taker, claim, n + 1l), "rows the claim holds are refused where no state stands (the control)")
            t |> success(gpu_device_kv_adopt(taker, claim, n), "the claim is adopted at its checkpoint")
            t |> equal(dn_ckpt_copies() - copies0, 2l, "the state came off the checkpoint row on the device")
            eval_(tr, taker, tail)
            t |> equal(logits_maxdiff(taker.logits, whole.logits), 0.0, "the checkpoint's adopter lands the logits of one session over the opening and the tail")
            delete taker
            var donor2 <- device_prefilled(t, tr, opening)
            let claim2 = gpu_device_kv_park(donor2)
            delete donor2
            var taker2 <- create_device_session(tr, KVDtype.f16)
            t |> success(gpu_device_kv_adopt(taker2, claim2, n), "a claim is adopted where its state was parked")
            t |> equal(dn_ckpt_copies() - copies0, 2l, "... with no copy: the state stands in its slot")
            eval_(tr, taker2, tail)
            t |> equal(logits_maxdiff(taker2.logits, whole.logits), 0.0, "the parked state's adopter lands the same logits")
            delete taker2
            delete whole
        }
        delete opening
        delete mid
        delete tail
    }
}

//! Three turns through a device-mode scheduler on a recurrent model: the second, which goes on from the first, adopts the
//! state where it was parked; the third shares the system opening alone and adopts the checkpoint the first turn's prefill
//! kept there. Each turn emits what a scheduler with the mode off emits, where nothing is cached (the control).
def private deltanet_device_mode_turns(t : T?; tr : Model) {
    device_mode_turns_rows(t, tr, 0)
}

//! The same three turns with each slice keeping two checkpoint rows (`set_metal_dn_snaps_`), fewer than the default four:
//! the scheduler plans its stops for the two its slices keep, and the turns are the mode-off scheduler's.
def private deltanet_device_mode_turns_two_rows(t : T?; tr : Model) {
    device_mode_turns_rows(t, tr, 2)
}

//! the three turns with the slices' checkpoint rows pinned to `rows` (0: the pick unpinned)
def private device_mode_turns_rows(t : T?; tr : Model; rows : int) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let pin = get_metal_dn_snaps_()
        set_metal_dn_snaps_(rows)
        var sys <- encode(tr, "You answer in one short sentence and never ask questions back.", true, false)
        var ask_a <- encode(tr, " Count from one to twenty: one, two, three,", false, false)
        var ask_b <- encode(tr, " Name the days of the week: Monday, Tuesday,", false, false)
        var more <- encode(tr, " and then", false, false)
        let nsys = long_length(sys)
        var none : array<int64>
        var outs : array<array<array<int64>>>
        outs |> resize(2)
        for (device, o in [true, false], outs) {
            let kind = device ? "device mode" : "the mode off"
            var sch <- create_scheduler(tr, 1l, 4l, 64l, 0l, 0l, KVDtype.f16, false, 64l)
            if (rows > 0) {
                t |> equal(sch.eng.slice_ckpt_rows, int64(rows), "{kind}: the scheduler's slices keep the checkpoint rows asked")
            } else {
                t |> success(sch.eng.slice_ckpt_rows >= 1l && sch.eng.slice_ckpt_rows <= int64(RDEC_DN_SNAPS), "{kind}: unasked, the pick keeps 1 to {RDEC_DN_SNAPS} rows ({sch.eng.slice_ckpt_rows}: the knob's, or the most the device holds)")
            }
            t |> equal(set_device_kv(sch, device), device, "{kind}: an idle scheduler takes the mode")
            var events : array<SchedEvent>
            var first := sys
            first |> push_from(ask_a)
            var r1 <- make_req(1l, first, SamplingParams(), 8l, none)
            r1.system_at = nsys
            let copies0 = dn_ckpt_copies()
            t |> success(submit(tr, sch, r1), "{kind}: the first turn is queued")
            drain(tr, sch, events)
            o |> emplace(toks_of(events, 1l))
            t |> equal(dn_ckpt_copies() - copies0, device ? 1l : 0l, device ? "device mode: the first turn's prefill kept the state at the system opening's end" : "the mode off: no checkpoint row is written")
            var second := first
            second |> push_from(o[0], more)
            var r2 <- make_req(2l, second, SamplingParams(), 8l, none)
            r2.system_at = nsys
            var cached0 = sch.cached_tokens
            t |> success(submit(tr, sch, r2), "{kind}: the second turn is queued")
            drain(tr, sch, events)
            o |> emplace(toks_of(events, 2l))
            var cached = sch.cached_tokens - cached0
            t |> success(device ? cached >= long_length(first) : cached == 0l,
                device ? "device mode: the second turn adopts the first turn's rows and state ({cached} of {length(second)} tokens cached)" : "the mode off: nothing is cached (the control)")
            var third := sys
            third |> push_from(ask_b)
            var r3 <- make_req(3l, third, SamplingParams(), 8l, none)
            r3.system_at = nsys
            cached0 = sch.cached_tokens
            t |> success(submit(tr, sch, r3), "{kind}: the third turn is queued")
            drain(tr, sch, events)
            o |> emplace(toks_of(events, 3l))
            cached = sch.cached_tokens - cached0
            t |> equal(cached, device ? nsys : 0l, device ? "device mode: the third turn adopts the system opening at its checkpoint" : "the mode off: nothing is cached (the control)")
            delete first
            delete second
            delete third
            delete events
            delete sch
        }
        for (k in range(3)) {
            log_gen_texts(tr, "turn {k + 1} (device mode, the mode off)", outs[0][k], outs[1][k])
            t |> success(length(outs[0][k]) == 8 && ids_equal(outs[0][k], outs[1][k]), "turn {k + 1}'s eight tokens are the same either way")
        }
        set_metal_dn_snaps_(pin)
        delete outs
        delete sys
        delete ask_a
        delete ask_b
        delete more
    }
}

//! The recurrent state's precision is a load's: under `auto` this model's load keeps halves, naming another under the loaded
//! model moves nothing, and after a weights drop - a load's reload prep - the load reads the precision named; a walk under
//! `f32` dispatches no half-state stamp and the float ones, the leg the half loads' stamp counts never run
def private deltanet_precision_latch(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let named_was = recurrent_state_named()
        with_put_back($ {
            set_recurrent_state_(named_was)
            bump_weights_epoch()
        }) {
            set_recurrent_state_("auto")
            bump_weights_epoch()
            t |> success(dn_state_half(tr), "auto: the load keeps halves - no recurrent head of this model decays past 1")
            set_recurrent_state_("f32")
            t |> success(dn_state_half(tr), "f32 named under the loaded model: the load's halves stand")
            bump_weights_epoch()
            t |> success(!dn_state_half(tr), "after a weights drop the precision is read again: floats")
            let pa <- encode(tr, "Count from one to ten: one, two, three,", true, false)
            var s = make_run_state(tr.config, KVDtype.f16, KVDtype.f16)
            let scans0 = dn_scan_dispatches()
            let halves0 = dn_half_state_dispatches()
            eval_(tr, s, pa)
            var toks <- greedy_from(tr, s, long_length(pa), 4l)
            t |> success(dn_scan_dispatches() - scans0 > 0l, "the float load's window and steps ran their recurrent stages on the device ({dn_scan_dispatches() - scans0} dispatches)")
            t |> equal(dn_half_state_dispatches() - halves0, 0l, "... none of them on a half-state stamp")
            delete toks
            delete s
        }
    }
}

//! A session's recurrent state lives in its K/V slice (`ARCHITECTURE_GPU_MTP.md#dn-slot-pool`): it is held while the session
//! lives and leaves with its release, and as many live sessions as regions step in turn, each token for token itself alone,
//! every step on the device.
def private deltanet_state_slots(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let n = 3l
        let steps = 6l
        metal_decode_shutdown()   // every region and state slot of the cells before goes: the next pool is cut for the ask
        metal_prefill_shutdown()
        with_kv_regions(n) {
            var prompts : array<array<int64>>
            prompts |> reserve(n)
            for (i in range64(n)) {
                var p <- encode(tr, "Session {i} counts slowly: {i}, {i + 1l}, {i + 2l}, {i + 3l}, and then", true, false)
                prompts |> emplace(p)
            }
            var refs : array<array<int64>>
            refs |> reserve(n)
            for (i in range64(n)) {
                var s = make_run_state(tr.config, KVDtype.f16, KVDtype.f16)
                eval_(tr, s, prompts[i])
                var r <- greedy_from(tr, s, long_length(prompts[i]), steps)
                refs |> emplace(r)
                let uid = s.uid
                t |> success(dn_slot_holds(uid), "session {i}'s state is held while it lives")
                t |> success(metal_dn_in_slice_(uid), "session {i}'s state lives in its K/V slice")
                if (i == 0l) {
                    let r0 = dn_slot_region_offs(uid, 0l)
                    let r1 = dn_slot_region_offs(uid, 1l)
                    t |> equal(r1.state_off - r0.state_off, uint64(long_length(s.dn_state)) * dn_step_state_elem() + uint64(long_length(s.dn_conv_state) * 4l),
                        "a region holds the state in the slot's element ({dn_step_state_elem()} bytes) and the history as floats")
                }
                delete s
                t |> success(!dn_slot_holds(uid), "session {i}'s state left with its release")
            }
            var inscope live : array<Session>
            live |> reserve(n)
            for (i in range64(n)) {
                var s = make_run_state(tr.config, KVDtype.f16, KVDtype.f16)
                eval_(tr, s, prompts[i])
                live |> emplace(s)
            }
            var got : array<array<int64>>
            got |> resize(n)
            for (g in got) {
                g |> resize(steps)
            }
            let dec0 = metal_decode_stats().decodes
            for (k in range64(steps)) {
                for (i in range64(n)) {
                    let next = argmax(live[i], tr.config.vocab_size)
                    got[i][k] = next
                    forward(tr, live[i], next, long_length(prompts[i]) + k)
                }
            }
            t |> equal(metal_decode_stats().decodes - dec0, n * steps, "every step of {n} sessions in turn was the device's")
            for (i in range64(n)) {
                to_log(LOG_INFO, "session {i} alone:   {eyeball_text(tr, refs[i])}\n")
                to_log(LOG_INFO, "session {i} in turn: {eyeball_text(tr, got[i])}\n")
                t |> success(ids_equal(refs[i], got[i]), "session {i}'s {steps} steps in turn are its steps alone")
            }
            let uid0 = live[0].uid
            delete live
            t |> success(!dn_slot_holds(uid0), "the live sessions' states left with their release")
            delete prompts
            delete refs
            delete got
        }
    }
}

//! `n` steps on `s` from `pos` fed the greedy pick except at every `miss_every`-th step (0 = none), which feeds the pick's
//! next id instead: the fed tokens, and every step's logits concatenated
def private fed_steps(tr : Model; var s : Session; pos, n, miss_every : int64; var logits : array<float>) : array<int64> {
    var ids : array<int64>
    ids |> reserve(n)
    for (i in range64(n)) {
        let pick = argmax(s, tr.config.vocab_size)
        let next = miss_every > 0l && (i + 1l) % miss_every == 0l ? (pick + 1l) % tr.config.vocab_size : pick
        ids |> push(next)
        forward(tr, s, next, pos + i)
        logits |> push_from(s.logits)
    }
    return <- ids
}

//! The single row's greedy chain on a recurrent hybrid: the chained step reads the recurrent region the step in flight writes and
//! writes the other, so a step the chain mispredicted leaves the live state whole (`ARCHITECTURE_GPU_MTP_DECODE_PICK.md#greedy-chain`)
def private deltanet_greedy_chain(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let prior_spec = metal_decode_spec_mode()
        let pa <- encode(tr, "The quick brown fox jumps over the lazy dog while the farmer counts his sheep one by one, and then the", true, false)
        let np = long_length(pa)
        for (miss_every in [0l, 3l]) {
            var inscope plain_l, chain_l : array<float>
            set_metal_decode_speculate(0)
            var sa = make_run_state(tr.config, KVDtype.f16, KVDtype.f16)
            eval_(tr, sa, pa)
            var plain <- fed_steps(tr, sa, np, CHAIN_STEPS, miss_every, plain_l)
            set_metal_decode_speculate(1)
            let sp0 = metal_decode_spec_stats()
            let dec0 = metal_decode_stats().decodes
            var sb = make_run_state(tr.config, KVDtype.f16, KVDtype.f16)
            eval_(tr, sb, pa)
            var chain <- fed_steps(tr, sb, np, CHAIN_STEPS, miss_every, chain_l)
            let sp1 = metal_decode_spec_stats()
            let hits = sp1.hits - sp0.hits
            let misses = sp1.misses - sp0.misses
            let tag = miss_every == 0l ? "greedy" : "fed off the pick every {miss_every} steps"
            to_log(LOG_INFO, "chain {tag}: plain {eyeball_text(tr, plain)}\n")
            to_log(LOG_INFO, "chain {tag}: chain {eyeball_text(tr, chain)}\n")
            t |> equal(metal_decode_stats().decodes - dec0, CHAIN_STEPS, "{tag}: every step the device's")
            t |> success(hits > 0l, "{tag}: the chain served steps on the hybrid ({hits} hits, {misses} misses)")
            if (miss_every > 0l) {
                t |> success(misses > 0l, "{tag}: the off-pick feeds mispredicted chained steps ({misses})")
            } else {
                t |> equal(misses, 0l, "{tag}: a greedy feed mispredicts nothing")
            }
            t |> success(ids_equal(plain, chain), "{tag}: the chained run's tokens are the plain run's")
            t |> equal(logits_maxdiff(plain_l, chain_l), 0.0, "{tag}: every step's logits are the plain step's to the bit")
            delete plain
            delete chain
            delete sa
            delete sb
        }
        set_metal_decode_speculate(prior_spec)
    }
}

let private CHAIN_STEPS = 24l   //! the steps a chain cell feeds

let private PAGED_MTP_NEW = 150l

//! A scheduler asked for pages over a Metal-image model takes no page for its streams - the pool stands behind their regions: its stream is the flat scheduler's.
def private paged_mtp(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let prev_spec = get_mtp_spec()
        set_mtp_spec(true)
        var prompt <- encode(tr, "Count from one to one hundred: one, two, three,", true, false)
        var none : array<int64>
        let greedy = SamplingParams()
        var toks : array<array<int64>>
        toks |> reserve(2)
        t |> equal(chunk_defaults(tr).idle, METAL_IDLE_CHUNK_TOKENS, "a Metal-served model's idle prefill quantum is its 4096-row window")
        t |> equal(chunk_defaults(tr).chunk, METAL_IDLE_CHUNK_TOKENS, "and its chunk beside a decoding stream is the same whole window")
        for (page_rows in [0l, 64l]) {
            let kind = page_rows == 0l ? "flat" : "paged"
            var sch <- create_scheduler(tr, 1l, 4l, 64l, page_rows, 0l, KVDtype.f16, true)
            t |> success(!sch.eng.paged && sch.eng.pooled == (page_rows > 0l), "{kind}: a Metal-image model's streams take no page - their K/V lives on the device - and the pages asked stand behind the regions")
            var events : array<SchedEvent>
            t |> success(submit(tr, sch, make_req(1l, prompt, greedy, PAGED_MTP_NEW, none)), "{kind} stream queued")
            drain(tr, sch, events)
            toks |> emplace(toks_of(events, 1l))
            t |> equal(long_length(toks[length(toks) - 1]), PAGED_MTP_NEW, "{kind}: the stream emitted every token")
            t |> success(sch.mtp_accepted > 0l, "{kind}: the rounds drafted and accepted ({sch.mtp_accepted} of {sch.mtp_drafted}) - a plain fallback would pass vacuously")
            delete sch
            delete events
        }
        set_mtp_spec(prev_spec)
        log_gen_texts(tr, "speculative stream (flat, paged)", toks[0], toks[1])
        t |> success(ids_equal(toks[0], toks[1]), "the stream asked for pages emits the flat stream's tokens")
        delete toks
        delete prompt
    }
}

//! four greedy streams through the scheduler with the pre-encode rail off, then on: token for token, the on arm's steps
//! committed from the step pre-encoded under the one before
def private pre_encode(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let prior_pre = metal_batch_pre_enabled()
        if (!env_is_set("DASLLAMA_METAL_BATCH_PRE")) {
            t |> success(!prior_pre, "the pre-encode rail ships off")
        }
        var prompts <- [ <- encode(tr, "Count from one to twenty: one, two, three,", true, false),
                         <- encode(tr, "The letters of the alphabet in order: a, b, c, d,", true, false),
                         <- encode(tr, "List the days of the week: Monday, Tuesday,", true, false),
                         <- encode(tr, "The planets of the solar system, from the sun outward: Mercury, Venus,", true, false)]
        var none : array<int64>
        let greedy = SamplingParams()
        var refs : array<array<int64>>
        refs |> reserve(4)
        for (arm in range(2)) {
            let pre = arm == 1
            set_metal_batch_pre(pre)
            let taken0 = metal_batch_pre_taken()
            var sch <- create_scheduler(tr, 4l, 4l, 64l, 0l, 0l, KVDtype.f16, false)
            var events : array<SchedEvent>
            for (pi in range64(4l)) {
                t |> success(submit(tr, sch, make_req(pi + 1l, prompts[pi], greedy, 24l, none)), "stream {pi + 1l} queued (pre {pre})")
            }
            drain(tr, sch, events)
            let taken = metal_batch_pre_taken() - taken0
            if (!pre) {
                t |> equal(taken, 0l, "rail off: no step committed from a pre-encode")
                for (pi in range64(4l)) {
                    refs |> emplace(toks_of(events, pi + 1l))
                }
            } else {
                t |> success(taken >= 16l, "rail on: {taken} steps committed the step pre-encoded by the call before them")
                for (pi in range64(4l)) {
                    var got <- toks_of(events, pi + 1l)
                    log_gen_texts(tr, "stream {pi} (encoded at call, pre-encoded)", refs[pi], got)
                    t |> success(ids_equal(got, refs[pi]), "stream {pi}: the pre-encoded steps emit the reference tokens")
                    delete got
                }
            }
            delete sch
            delete events
        }
        //! the rail's retire under a PARKED step: the on arm leaves the next step pre-encoded; the lever's off retires it, the drivers' shutdown drops the rest, and the live-object count reads what either left behind
        set_metal_batch_pre(false)
        metal_decode_shutdown()
        metal_prefill_shutdown()
        t |> equal(metal_live_object_count(), 0l, "no leaked Metal objects after the parked pre-encoded step's retire and the drivers' shutdown")
        set_metal_batch_pre(prior_pre)
        delete refs
        delete prompts
    }
}

//! two greedy streams held by value in an array, as a scheduler holds its streams, through `eval_batch_`: a step over both, a
//! second after the array moved them, the first stream deleted and erased, then steps over the second alone. `pre` arms the
//! pre-encode rail and `pipe` the pipelined landing; the tokens of every step come back, the second stream's last
def private landing_walk(t : T?; tr : Model; prompts : array<array<int64>>; pre, pipe : bool) : array<int64> {   // nolint:LINT012,LINT019 — the body is the das_metal half
    var got : array<int64>
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let greedy = SamplingParams()
        let tag = "pre {pre}, pipe {pipe}"
        set_metal_batch_pre(pre)
        set_metal_batch_pipe(pipe)
        var pool : array<Session>
        pool |> reserve(length(prompts))
        got |> reserve(8)
        for (pr in prompts) {
            var s <- create_session(tr)
            eval_(tr, s, pr)
            pool |> emplace(s)
        }
        var ws <- create_batch_workspace_(tr)
        var rows <- [unsafe(addr(pool[0])), unsafe(addr(pool[1]))]
        var toks <- [sample(pool[0], greedy), sample(pool[1], greedy)]
        got |> push_from(toks)
        let taken0 = metal_batch_pre_taken()
        eval_batch_(tr, ws, rows, toks)
        t |> equal(metal_batch_landing_parked(), pre || pipe, "{tag}: after the step a landing {pre || pipe ? "names" : "names no"} session")
        metal_decode_flush() if (pipe)   //! the pipelined rail's sampling contract: the step in flight lands before its logits are read
        //! the array moves its sessions with no release: the slots a step encoded ahead was built over hold moved-out sessions
        var moved : array<Session>
        moved |> reserve(2)
        for (i in range(2)) {
            moved |> emplace(pool[i])
        }
        rows[0] = unsafe(addr(moved[0]))
        rows[1] = unsafe(addr(moved[1]))
        for (i in range(2)) {
            toks[i] = sample(moved[i], greedy)
        }
        got |> push_from(toks)
        eval_batch_(tr, ws, rows, toks)
        if (pre && !pipe) {
            t |> equal(metal_batch_pre_taken() - taken0, 1l, "{tag}: the second step committed the step encoded ahead of the move")
            for (s in moved) {
                t |> equal(s.mtp_h_pos1, s.n_past, "{tag}: the landing moved the carry mark of the session where it stands now")
            }
        }
        //! the scheduler's reap: the session finalized in place, then the erase that moves the one after it
        let landed0 = metal_batch_decode_stats().steps
        delete moved[0]
        t |> success(!metal_batch_landing_parked(), "{tag}: a session's release leaves no landing that names a session")
        if (pipe) {
            t |> equal(metal_batch_decode_stats().steps - landed0, 1l, "{tag}: the release landed the step in flight")
        }
        moved |> erase(0)
        rows |> resize(1)
        rows[0] = unsafe(addr(moved[0]))
        toks |> resize(1)
        for (_ in range(3)) {
            toks[0] = sample(moved[0], greedy)
            got |> push(toks[0])
            eval_batch_(tr, ws, rows, toks)
            metal_decode_flush()
        }
        got |> push(sample(moved[0], greedy))
        rows |> clear()   //! borrowed pointers
        delete toks
        delete ws
        delete moved
        delete pool
    }
    return <- got
}

//! a landing never outlives the sessions it names: the walk with every step built at its call is the reference, and the
//! pre-encode rail and the pipelined landing each emit its tokens across a move of the sessions and a release of one
def private landing_release(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let prior_pre = metal_batch_pre_enabled()
        let prior_pipe = metal_batch_pipe_enabled()
        set_metal_mtp_carry_hidden(true)   //! every landed row moves its session's carry mark: the write a stale pointer loses
        var prompts <- [ <- encode(tr, "Count from one to twenty: one, two, three,", true, false),
                         <- encode(tr, "The letters of the alphabet in order: a, b, c, d,", true, false)]
        var want <- landing_walk(t, tr, prompts, false, false)
        var pre <- landing_walk(t, tr, prompts, true, false)
        t |> success(ids_equal(pre, want), "the pre-encode rail emits the reference tokens across the move and the release: {pre} against {want}")
        var pipe <- landing_walk(t, tr, prompts, false, true)
        t |> success(ids_equal(pipe, want), "the pipelined landing emits the reference tokens across the move and the release: {pipe} against {want}")
        set_metal_mtp_carry_hidden(false)
        set_metal_batch_pipe(prior_pipe)
        set_metal_batch_pre(false)
        metal_decode_shutdown()
        metal_prefill_shutdown()
        t |> equal(metal_live_object_count(), 0l, "no leaked Metal objects after the walks and the drivers' shutdown")
        set_metal_batch_pre(prior_pre)
        delete pipe
        delete pre
        delete want
        delete prompts
    }
}

let private PAIR_STEPS = 12l

//! two sampled f16 streams over `prompts`, `PAIR_STEPS` steps each on the Metal decode override: each row samples right after
//! its own forward, or - `batched` - both rows step through one `eval_batch_` call and sample after it, the batched driver
//! declining the tick under `decline` (the probe seam)
def private sampled_pair(tr : Model; prompts : array<array<int64>>; var sp : SamplingParams; batched : bool; decline : bool) : array<array<int64>> {   // nolint:LINT012,LINT019 — the body is the das_metal half
    var got : array<array<int64>>
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var flat : array<int64>   //! step-major: both rows' tokens a step
        flat |> reserve(2l * PAIR_STEPS)
        var sa <- create_session(tr)
        var sb <- create_session(tr)
        set_seed(sa, 11)
        set_seed(sb, 22)
        eval_(tr, sa, prompts[0])
        eval_(tr, sb, prompts[1])
        sa.spec_params = unsafe(addr(sp))   //! the served stream's ask: each row's step lands its selection for the sampler
        sb.spec_params = unsafe(addr(sp))
        var ws <- create_batch_workspace_(tr)
        var both <- [unsafe(addr(sa)), unsafe(addr(sb))]
        var toks <- [sample(sa, sp), sample(sb, sp)]
        for (_ in range64(PAIR_STEPS)) {
            if (batched) {
                let prior = get_metal_batch_decline_()
                set_metal_batch_decline_(decline)
                eval_batch_(tr, ws, both, toks)
                set_metal_batch_decline_(prior)
                for (i in range(2)) {
                    toks[i] = sample(*both[i], sp)
                }
            } else {
                for (i in range(2)) {
                    forward(tr, *both[i], toks[i], both[i].n_past)
                    both[i].n_past++
                    toks[i] = sample(*both[i], sp)
                }
            }
            flat |> push_from(toks)
        }
        got <- [for (i in range64(2l)); [for (st in range64(PAIR_STEPS)); flat[st * 2l + i]]]
        sa.spec_params = null
        sb.spec_params = null
        both |> clear()   //! borrowed pointers: the sessions are this function's locals
        delete flat
        delete ws
        delete sa
        delete sb
    }
    return <- got
}

//! the selection landing is one a process: a two-row tick the batched driver declines (the probe seam) steps its rows one
//! at a time (`batch_rows_one_at_a_time`) and lands each row's selection into its own logits before the next row's forward
//! overwrites it. Both sides run each row through the one `forward` entry point on the same session state, so their logits are
//! bit-identical and the streams token-exact; the probe off (the batched driver serves the tick) and the landing off
//! are the census's and the selection count's controls
def private per_row_tick_sampled(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let prior_landing = get_select_landing()
        set_select_landing(true)
        var prompts <- [ <- encode(tr, "Once upon a time", true, false),
                         <- encode(tr, "The capital of France is", true, false)]
        var sp = SamplingParams(temp = 0.8, top_k = 40l)
        var solo <- sampled_pair(tr, prompts, sp, false, false)
        let census0 = batch_step_census()
        let sel0 = sel_selections()
        var rows <- sampled_pair(tr, prompts, sp, true, true)
        let census1 = batch_step_census()
        let landed = sel_selections() - sel0
        t |> equal(census1.per_row - census0.per_row, PAIR_STEPS, "every two-row tick stepped its rows one at a time")
        t |> success(landed >= 2l * PAIR_STEPS, "every row's step landed its selection ({landed} landings over {2l * PAIR_STEPS} row steps)")
        for (i in range(2)) {
            log_gen_texts(tr, "stream {i} (the CPU line sampled after its own forward, the GPU line the per-row tick; both on Metal)", solo[i], rows[i])
            t |> success(ids_equal(rows[i], solo[i]), "stream {i}: the per-row tick's tokens == the tokens sampled right after its own forward")
        }
        set_select_landing(false)
        let sel1 = sel_selections()
        var unlanded <- sampled_pair(tr, prompts, sp, true, true)
        t |> equal(sel_selections() - sel1, 0l, "with the landing off no step landed a selection: the count's control")
        set_select_landing(true)
        let census2 = batch_step_census()
        var device <- sampled_pair(tr, prompts, sp, true, false)
        let census3 = batch_step_census()
        t |> equal(census3.per_row - census2.per_row, 0l, "with the probe off no tick stepped a row at a time: the census's control")
        delete device
        delete unlanded
        delete rows
        delete solo
        delete prompts
        set_select_landing(prior_landing)
    }
}

let KV_REGIONS_CTX = 512l   //! the stated-regions cell's context
let METAL_ROW_CTX = 256l   //! the context most cells cut to: the Llama, E2B and shared-expert files' Metal forms'
let METAL_DELTANET_CTX = 512l   //! the Qwen3.5-0.8B Q8_0 Metal form's: its paged and segmented cells' context
let METAL_NEXTN_CTX = 1024l   //! the Qwen3.5-0.8B-MTP Q8_0 Metal form's: the staggered cell's deep prompt

//! a device-home session over `prompt` on `tr`, prefilled: the Metal home pins its region and keeps no host cache
def private device_prefilled(t : T?; tr : Model; prompt : array<int64>) : Session {
    var s <- create_device_session(tr, KVDtype.f16)
    t |> success(s.kv_pinned && !s.device_kv && empty(s.key_cache), "a Metal device-home session is pinned to its region and holds no host cache")
    eval_(tr, s, prompt)
    return <- s
}

//! A finished Metal session parks its rows under a claim and a fresh session adopts them: the adopter's tail lands the logits
//! of one session over the opening and the tail, bit for bit, with no prefill of the opening; a claim hands over no more rows
//! than it holds, is spent by its adoption, and dies when another session takes its region.
def private device_park_adopt(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var opening <- encode(tr, "The lamp in the hall is on and the door to the garden is shut, and the cat", true, false)
        var tail <- encode(tr, " sleeps on the warm step by the kitchen", false, false)
        let n = long_length(opening)
        with_dasllama_jobque() {
            var whole <- device_prefilled(t, tr, opening)
            eval_(tr, whole, tail)
            var donor <- device_prefilled(t, tr, opening)
            t |> equal(gpu_device_kv_claim(donor), -int64(donor.uid), "a live session holds its region under a Metal claim")
            let parked0 = metal_kv_parked_()
            let claim = gpu_device_kv_park(donor)
            t |> success(claim < 0l && metal_kv_parked_() == parked0 + 1l, "the park answers a Metal claim and keeps the slice ({claim})")
            delete donor
            t |> equal(metal_kv_parked_(), parked0 + 1l, "the parked slice outlives its session")
            var other <- create_device_session(tr, KVDtype.q8_0)
            t |> success(!gpu_device_kv_adopt(other, claim, n), "a claim's rows are no other codec's session's")
            delete other
            var taker <- create_device_session(tr, KVDtype.f16)
            t |> success(!gpu_device_kv_adopt(taker, claim, n + 1l), "a claim hands over no more rows than it holds")
            let rows0 = metal_prefill_stats().prefills
            t |> success(gpu_device_kv_adopt(taker, claim, n), "the claim's rows are adopted")
            t |> success(taker.n_past == n && metal_kv_holds_(taker.uid) && metal_kv_parked_() == parked0, "the adopter stands at the opening's end in the claim's slice")
            eval_(tr, taker, tail)
            t |> equal(metal_prefill_stats().prefills - rows0, 1l, "the adopter prefilled its tail alone")
            t |> equal(logits_maxdiff(taker.logits, whole.logits), 0.0, "the adopter's logits are the logits of one session over the opening and the tail")
            var again <- create_device_session(tr, KVDtype.f16)
            t |> success(!gpu_device_kv_adopt(again, claim, n), "a claim is spent by its adoption")
            delete again
            let left = gpu_device_kv_park(taker)
            t |> equal(metal_kv_parked_(), parked0 + 1l, "the adopter parks in its turn")
            bump_weights_epoch()
            t |> equal(metal_kv_parked_(), 0l, "a weights drop gives back every parked slice")
            var late <- create_device_session(tr, KVDtype.f16)
            t |> success(!gpu_device_kv_adopt(late, left, n), "... and the claim it stood under is gone")
            delete late
            delete taker
            delete whole
        }
        delete opening
        delete tail
    }
}

//! With one region asked: a parked claim dies when a fresh session takes its region, and a live device-home session's region
//! is taken by no one - an outsider's first step panics and the pinned session steps on.
def private device_pin_and_claim_loss(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        metal_decode_shutdown()   // every region of the cells before goes with the arena: the next one is cut for the one asked
        metal_prefill_shutdown()
        var prompt <- encode(tr, "The lamp in the hall is on and the door to the garden is shut.", true, false)
        with_kv_regions(1l) {
            with_dasllama_jobque() {
                var donor <- device_prefilled(t, tr, prompt)
                let claim = gpu_device_kv_park(donor)
                delete donor
                var live <- device_prefilled(t, tr, prompt)   //! takes the one region, the parked claim's
                var late <- create_device_session(tr, KVDtype.f16)
                t |> success(!gpu_device_kv_adopt(late, claim, long_length(prompt)), "a claim whose region another session took is dead")
                var outsider <- create_session(tr, KVDtype.f16)
                var refused = false
                try {
                    eval_(tr, outsider, prompt)
                } recover {
                    refused = true
                }
                t |> success(refused && metal_kv_holds_(live.uid), "an outsider finds the one region pinned: its first step panics, the region stays its holder's")
                var ids <- greedy_eval_steps(tr, live, 4)
                t |> equal(length(ids), 4, "the pinned session steps on")
                delete ids
                delete outsider
                delete late
                delete live
            }
        }
        delete prompt
    }
}

let private ARENA_COPY_RUN = 4096ul   //! the bytes a device copy dispatch moves under the copy-run probe: a slice in thousands of runs

//! With one region asked and held, a second region asked grows the arena under the held one - a recurrent model's states with
//! their slices - its device copy in runs of `run` bytes (0 = the default run): the fresh session takes the room added, and the
//! session that held its region across the grow lands, after its tail, the logits of one session over the opening and the
//! tail, bit for bit. Returns those logits
def private arena_grow_leg(t : T?; tr : Model; opening, tail : array<int64>; run : uint64;
                           tag : string) : array<float> {   // nolint:LINT012,LINT019 - the body is the das_metal half
    var got : array<float>
    static_if (typeinfo builtin_module_exists(das_metal)) {
        metal_decode_shutdown()   // every region of the cells before goes with the arena: the next one is cut for the one asked
        metal_prefill_shutdown()
        let prior_run = get_metal_device_copy_run_probe_()
        with_put_back($ { set_metal_device_copy_run_probe_(prior_run) }) {
            set_metal_device_copy_run_probe_(run)
            with_kv_regions(1l) {
                with_dasllama_jobque() {
                    var whole <- device_prefilled(t, tr, opening)
                    eval_(tr, whole, tail)
                    var want := whole.logits
                    delete whole
                    let grows0 = metal_kv_arena_grows_()
                    var held <- device_prefilled(t, tr, opening)
                    t |> equal(metal_kv_arena_grows_(), grows0, "{tag}a session the arena was cut for grows nothing (the control)")
                    gpu_kv_regions_ask(2l)
                    var fresh <- device_prefilled(t, tr, opening)
                    t |> equal(metal_kv_arena_grows_() - grows0, 1l, "{tag}a region asked while the one cut is held grows the arena once")
                    if (recurrent_layer_count(tr.config) > 0l) {
                        t |> success(metal_dn_in_slice_(held.uid) && metal_dn_in_slice_(fresh.uid), "{tag}... and a recurrent model's states stand in their slices across the grow")
                    }
                    t |> success(metal_kv_holds_(held.uid) && metal_kv_holds_(fresh.uid), "{tag}the holder keeps its region and the fresh session takes the room added")
                    eval_(tr, held, tail)
                    t |> equal(logits_maxdiff(held.logits, want), 0.0, "{tag}the session that held its region across the grow lands the logits of one session over the opening and the tail")
                    got := held.logits
                    delete want
                    delete fresh
                    delete held
                }
            }
        }
    }
    return <- got
}

//! the grow under the default copy run, then under `ARENA_COPY_RUN`: the held rows past the first run read back by the tail
//! land the default grow's logits bit for bit
def private device_arena_grows(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var inscope opening <- encode(tr, "The lamp in the hall is on and the door to the garden is shut, and the cat", true, false)
        var inscope tail <- encode(tr, " sleeps on the warm step by the kitchen", false, false)
        var inscope plain <- arena_grow_leg(t, tr, opening, tail, 0ul, "")
        var inscope cut <- arena_grow_leg(t, tr, opening, tail, ARENA_COPY_RUN, "copy runs of {ARENA_COPY_RUN} bytes: ")
        let held_bytes = long_length(opening) * kv_row_bytes(KVDtype.f16, kv_row_total(tr)) * 2l   //! the held rows' K and V, every layer
        let diff = logits_maxdiff(cut, plain)
        var pick_cut, pick_plain = 0l
        with_dasllama_jobque() {
            pick_cut = argmax_of(cut)
            pick_plain = argmax_of(plain)
        }
        to_log(LOG_INFO, ("arena grow in copy runs of {ARENA_COPY_RUN} bytes: the held rows alone {held_bytes} bytes, " +
            "{int64(uint64(held_bytes) / ARENA_COPY_RUN)} runs at the least; logits max difference to the default run's grow " +
            "{diff}; next token '{eyeball_text(tr, [pick_cut])}' vs '{eyeball_text(tr, [pick_plain])}'\n"))
        t |> success(uint64(held_bytes) > ARENA_COPY_RUN, "the held rows span more than one copy run ({held_bytes} bytes)")
        t |> equal(diff, 0.0, "the grow's copy in runs carries every run to its own offset: the holder's logits are the default run's bit for bit")
    }
}

//! Two recurrent models of different state shapes hold live device-home streams at once (`ARCHITECTURE_GPU_MTP.md#dn-slot-pool`):
//! each session's state lives in its own model's K/V slice, and their steps taken in turn are, token for token, each one's
//! steps alone. The two models' state sizes differ (the cell's premise, asserted), and every step is the device's. The compare
//! is exact: both sides step through `eval_` on one device from the same window, and only the state's slice differs.
def deltanet_two_shapes_cell(t : T?; a, b : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let steps = 6
        var pa <- encode(a, "Count from one to ten: one, two, three,", true, false)
        var pb <- encode(b, "List the days of the week: Monday, Tuesday,", true, false)
        with_kv_regions(2l) {
            with_dasllama_jobque() {
                var ra <- device_prefilled(t, a, pa)
                var want_a <- greedy_eval_steps(a, ra, steps)
                delete ra
                var rb <- device_prefilled(t, b, pb)
                var want_b <- greedy_eval_steps(b, rb, steps)
                delete rb
                let pre0 = metal_decode_stats().decodes
                var sa <- device_prefilled(t, a, pa)
                var sb <- device_prefilled(t, b, pb)
                t |> equal(metal_decode_stats().decodes - pre0, 0l, "the two prefills count no device decode (the counter's control)")
                t |> success(long_length(sa.dn_state) != long_length(sb.dn_state), "the two models' recurrent states are two shapes ({length(sa.dn_state)} and {length(sb.dn_state)} floats)")
                t |> success(metal_dn_in_slice_(sa.uid) && metal_dn_in_slice_(sb.uid), "each live session's state lives in its own model's K/V slice")
                var got_a, got_b : array<int64>
                var one_a <- [argmax_of(sa.logits, a.config.vocab_size)]
                var one_b <- [argmax_of(sb.logits, b.config.vocab_size)]
                let dec0 = metal_decode_stats().decodes
                for (_k in range(steps)) {
                    got_a |> push(one_a[0])
                    eval_(a, sa, one_a)
                    one_a[0] = argmax_of(sa.logits, a.config.vocab_size)
                    got_b |> push(one_b[0])
                    eval_(b, sb, one_b)
                    one_b[0] = argmax_of(sb.logits, b.config.vocab_size)
                }
                t |> equal(metal_decode_stats().decodes - dec0, int64(2 * steps), "every step of the two sessions in turn was the device's")
                log_gen_texts(a, "first model (alone, in turn)", want_a, got_a)
                log_gen_texts(b, "second model (alone, in turn)", want_b, got_b)
                t |> success(ids_equal(want_a, got_a) && ids_equal(want_b, got_b), "each session's {steps} steps in turn are its steps alone")
                delete one_a
                delete one_b
                delete got_a
                delete got_b
                delete want_a
                delete want_b
                delete sa
                delete sb
            }
        }
        delete pa
        delete pb
    }
}

//! A conversation's second turn through a device-mode scheduler adopts the rows its first turn parked - its opening is cached,
//! not prefilled - and emits what a scheduler with the mode off emits, where nothing is cached (the control).
def private device_mode_next_turn(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var first <- encode(tr, "Count from one to twenty: one, two, three,", true, false)
        var none : array<int64>
        var outs : array<array<int64>>
        outs |> reserve(2)
        for (device in [true, false]) {
            let kind = device ? "device mode" : "the mode off"
            var sch <- create_scheduler(tr, 1l, 4l, 64l, 0l, 0l, KVDtype.f16, false, 64l)
            t |> equal(set_device_kv(sch, device), device, "{kind}: an idle scheduler takes the mode")
            var events : array<SchedEvent>
            t |> success(submit(tr, sch, make_req(1l, first, SamplingParams(), 8l, none)), "{kind}: the first turn is queued")
            drain(tr, sch, events)
            var reply <- toks_of(events, 1l)
            var second := first   //! the conversation so far: the count goes on
            second |> push_from(reply)
            let cached0 = sch.cached_tokens
            t |> success(submit(tr, sch, make_req(2l, second, SamplingParams(), 8l, none)), "{kind}: the second turn is queued")
            drain(tr, sch, events)
            let cached = sch.cached_tokens - cached0
            t |> success(device ? cached >= long_length(first) : cached == 0l,
                device ? "device mode: the second turn adopts the first turn's rows ({cached} of {length(second)} tokens cached)" : "the mode off: nothing is cached (the control)")
            outs |> emplace(toks_of(events, 2l))
            delete second
            delete reply
            delete events
            delete sch
        }
        log_gen_texts(tr, "second turn (device mode, the mode off)", outs[0], outs[1])
        t |> success(length(outs[0]) == 8 && ids_equal(outs[0], outs[1]), "the second turn's eight tokens are the same either way")
        delete outs
        delete first
    }
}

//! conversation `id` over `ask` through `sch`, its system opening `nsys` rows, drained: the prompt rows it found cached
def private system_turn(t : T?; tr : Model; var sch : Scheduler; id : int64; ask : array<int64>; nsys : int64; var events : array<SchedEvent>) : int64 {
    var none : array<int64>
    var req <- make_req(id, ask, SamplingParams(), 8l, none)
    req.system_at = nsys
    let cached0 = sch.cached_tokens
    t |> success(submit(tr, sch, req), "conversation {id} is queued")
    drain(tr, sch, events)
    return sch.cached_tokens - cached0
}

//! the first conversation of a live copy stands where the second copies from: a recurrent one's prefill at the system opening's
//! end, where its own state stands, a dense one decoding
def private opened(sch : Scheduler; recurrent : bool; nsys : int64; events : array<SchedEvent>) : bool {
    return !empty(toks_of(events, 1l)) if (!recurrent)
    return !empty(sch.streams) && sch.streams[0].n_prefilled >= nsys
}

//! A Metal scheduler whose streams' regions pass the device's largest buffer is refused at its creation, the bytes named
//! (`ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-prefix-copy`); a scheduler that fits is made (the control).
def private device_fit_refusal(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let refused = panic_text() $ {
            var over <- create_scheduler(tr, 1000000l, 4l, 64l, 0l, 0l, KVDtype.f16, false, 64l, DEFAULT_PREFIX_STATES, 0l, false)
            delete over
        }
        t |> success(find(refused, "1000000 stream(s) of") >= 0 && find(refused, "past the device's largest buffer") >= 0, "a million streams are refused at creation by their bytes: '{refused}'")
        let asked0 = metal_kv_sessions_asked()
        gpu_kv_fixed_room(1000000l, 64l)   // another scheduler's million streams, stated
        let beside = panic_text() $ {
            var two <- create_scheduler(tr, 2l, 4l, 64l, 0l, 0l, KVDtype.f16, false, 64l)
            delete two
        }
        gpu_kv_fixed_room(-1000000l, 64l)
        t |> success(find(beside, "2 stream(s) of") >= 0 && find(beside, "in 1000002 region(s)") >= 0,
            "two streams beside another scheduler's million are refused by the regions together: '{beside}'")
        let was = gpu_kv_regions_asked()
        gpu_kv_regions_ask(1000000l)
        let asked = panic_text() $ {
            var two <- create_scheduler(tr, 2l, 4l, 64l, 0l, 0l, KVDtype.f16, false, 64l)
            delete two
        }
        gpu_kv_regions_ask(was)
        t |> success(find(asked, "in 1000000 region(s)") >= 0, "two streams under a million regions asked are refused by the regions asked: '{asked}'")
        t |> equal(metal_kv_sessions_asked(), asked0, "a refused scheduler leaves no room stated")
        var fits <- create_scheduler(tr, 2l, 4l, 64l, 0l, 0l, KVDtype.f16, false, 64l)
        t |> equal(fits.max_streams, 2l, "two streams fit and the scheduler is made (the control)")
        delete fits
    }
}

//! the ring's floor of the stream in `sch` whose prompt is `rows` long; -1 where no stream's is
def private stream_floor(sch : Scheduler; rows : int64) : int64 {
    for (st in sch.eng.rows) {
        return gpu_device_kv_floor(gpu_device_kv_claim(st.session)) if (long_length(st.prompt) == rows)
    }
    return -1l
}

//! A ringed model's live copy (`ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-prefix-copy`): a conversation whose longest live match
//! is a stream whose ring passed the opening copies the shorter opening another live stream still holds, and every
//! conversation emits the mode-off scheduler's tokens.
def private device_ring_live(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        metal_decode_shutdown()
        metal_prefill_shutdown()
        var sys <- encode(tr, "You answer in one short sentence and never ask questions back.", true, false)
        var count <- encode(tr, counting_text(400), false, false)
        var tail_c <- encode(tr, " Name the days of the week: Monday, Tuesday,", false, false)
        var tail_d <- encode(tr, " What number comes next?", false, false)
        let nsys = long_length(sys)
        let nshare = nsys + 16l
        var ask_a := sys
        ask_a |> push_from(count)
        var ask_c := sys
        ask_c |> push_from(tail_c)
        var ask_d <- [for (i in range64(nshare)); ask_a[i]]
        ask_d |> push_from(tail_d)
        var none : array<int64>
        var outs : array<array<array<int64>>>
        outs |> resize(2)
        let pin = get_device_pool_pin_()
        let window = pf_window_rows_pin()
        set_device_pool_pin_("off")
        set_pf_window_rows_pin(512l)   // a ring of the window and these rows: the long prompt's floor passes the opening
        with_kv_regions(4l) {
            for (device, o in [true, false], outs) {
                let kind = device ? "device mode" : "the mode off"
                var sch <- create_scheduler(tr, 3l, 4l, 64l, 64l, 0l, KVDtype.f16, false, 64l)
                t |> equal(set_device_kv(sch, device), device, "{kind}: an idle scheduler takes the mode")
                var events : array<SchedEvent>
                var ra <- make_req(1l, ask_a, SamplingParams(), 24l, none)
                var rc <- make_req(2l, ask_c, SamplingParams(), 24l, none)
                ra.system_at = nsys
                rc.system_at = nsys
                t |> success(submit(tr, sch, ra) && submit(tr, sch, rc), "{kind}: the long conversation and the short one are queued")
                while ((empty(toks_of(events, 1l)) || empty(toks_of(events, 2l))) && scheduler_step(tr, sch, events)) {
                    pass
                }
                t |> success(!empty(toks_of(events, 1l)) && !empty(toks_of(events, 2l)), "{kind}: both conversations decode when the third arrives")
                if (device) {
                    let floor = stream_floor(sch, long_length(ask_a))
                    t |> success(floor > nshare, "device mode: the long conversation's ring floor {floor} passes the {nshare} rows the third shares with it")
                }
                let copies0 = metal_kv_prefix_copies_()
                let cached = system_turn(t, tr, sch, 3l, ask_d, nsys, events)
                let copies = metal_kv_prefix_copies_()
                t |> success(device ? cached >= nsys - 1l && cached < nshare && copies.copies == copies0.copies + 1l : cached == 0l,
                    device ? "device mode: the third conversation copied {cached} rows, the system opening {nsys}, off the short live one - the long one's ring holds no opening ({copies.copies - copies0.copies} copy)"
                    : "the mode off: nothing is cached (the control)")
                for (id in range64(1l, 4l)) {
                    o |> emplace(toks_of(events, id))
                }
                delete events
                delete sch
            }
        }
        set_pf_window_rows_pin(window)
        set_device_pool_pin_(pin)
        for (k in range(3)) {
            log_gen_texts(tr, "ring conversation {k + 1} (device mode, the mode off)", outs[0][k], outs[1][k])
            t |> success(!empty(outs[0][k]) && ids_equal(outs[0][k], outs[1][k]), "ring conversation {k + 1}'s {length(outs[0][k])} tokens are the same either way")
        }
        delete outs
        delete sys
        delete count
        delete tail_c
        delete tail_d
        delete ask_a
        delete ask_c
        delete ask_d
    }
}

//! A cache drop frees the parked regions: two conversations that share an opening, admitted after it, take a region each as
//! on a fresh arena - the second copies the opening - so the first one asked again finds all its rows.
def private device_drop_frees(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        metal_decode_shutdown()
        metal_prefill_shutdown()
        var ask_colors <- encode(tr, "Colors of the rainbow: red, orange,", false, false)   // no BOS: it matches no claim
        var ask_fruit <- encode(tr, "Fruits of the garden: apple, pear,", false, false)
        var opening <- encode(tr, "You answer in one short sentence and never ask questions back.", true, false)
        var tail_a <- encode(tr, " Name the days of the week: Monday, Tuesday,", false, false)
        var tail_b <- encode(tr, " What number comes next?", false, false)
        var ask_a := opening
        ask_a |> push_from(tail_a)
        var ask_b := opening
        ask_b |> push_from(tail_b)
        let pin = get_device_pool_pin_()
        set_device_pool_pin_("off")
        with_kv_regions(2l) {
            var sch <- create_scheduler(tr, 2l, 4l, 64l, 64l, 0l, KVDtype.f16, false, 64l)
            t |> success(set_device_kv(sch, true), "an idle scheduler takes device mode")
            sched_turn(tr, sch, 1l, ask_colors)
            sched_turn(tr, sch, 2l, ask_fruit)
            t |> equal(metal_kv_parked_(), 2l, "two parked claims hold the two regions")
            t |> equal(cache_drop(sch).parked, 2l, "the drop counts both")
            t |> equal(metal_kv_parked_(), 0l, "... and frees their regions")
            let first = sched_turn(tr, sch, 3l, ask_a).cached
            let second = sched_turn(tr, sch, 4l, ask_b).cached
            let again = sched_turn(tr, sch, 5l, ask_a).cached
            t |> equal(first, 0l, "the first conversation after the drop is prefilled whole")
            t |> success(second >= long_length(opening) - 1l, "the second takes the {long_length(opening)}-row opening off it ({second} rows)")
            t |> equal(again, long_length(ask_a) - 1l, "the first asked again finds all its rows: the second copied them and took no region")
            delete sch
        }
        set_device_pool_pin_(pin)
        delete ask_colors
        delete ask_fruit
        delete opening
        delete tail_a
        delete tail_b
        delete ask_a
        delete ask_b
    }
}

//! A ringed model's eviction (`ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-prefix-copy`): a parked claim whose tokens open a longer
//! claim whose ring has passed them is not held elsewhere, so a fresh conversation takes the least recently used region and the
//! short claim's prompt asked again finds its rows.
def private device_ring_evicts(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        metal_decode_shutdown()
        metal_prefill_shutdown()
        var ask_colors <- encode(tr, "Colors of the rainbow: red, orange,", false, false)   // no BOS: it matches no claim
        var ask_fruit <- encode(tr, "Fruits of the garden: apple, pear,", false, false)
        var ask_days <- encode(tr, "The days of the week are Monday, Tuesday,", true, false)
        var count <- encode(tr, counting_text(400), false, false)
        var ask_long := ask_days
        ask_long |> push_from(count)
        var tail <- encode(tr, " Wednesday, and then", false, false)
        var ask_again := ask_days
        ask_again |> push_from(tail)
        let ndays = long_length(ask_days)
        var none : array<int64>
        var outs : array<array<array<int64>>>
        outs |> resize(2)
        var hits : array<int64>
        let pin = get_device_pool_pin_()
        let window = pf_window_rows_pin()
        set_device_pool_pin_("off")
        set_pf_window_rows_pin(512l)
        with_kv_regions(3l) {
            for (device, o in [true, false], outs) {
                let kind = device ? "device mode" : "the mode off"
                var sch <- create_scheduler(tr, 3l, 4l, 64l, 64l, 0l, KVDtype.f16, false, 64l)
                t |> equal(set_device_kv(sch, device), device, "{kind}: an idle scheduler takes the mode")
                var colors <- sched_turn(tr, sch, 1l, ask_colors)
                var events : array<SchedEvent>
                t |> success(submit(tr, sch, make_req(2l, ask_days, SamplingParams(), 1l, none)) && submit(tr, sch, make_req(3l, ask_long, SamplingParams(), 8l, none)),
                    "{kind}: a short conversation and a long one opening with it are queued")
                drain(tr, sch, events)
                if (device) {
                    t |> equal(metal_kv_parked_(), 3l, "device mode: three parked claims hold the three regions")
                    let long_claim = sch.eng.parked[length(sch.eng.parked) - 1].claim
                    let floor = gpu_device_kv_floor(long_claim)
                    t |> success(floor > ndays, "device mode: the long claim's ring floor {floor} passes the {ndays} rows the short claim holds")
                }
                var fruit <- sched_turn(tr, sch, 4l, ask_fruit)
                var again <- sched_turn(tr, sch, 5l, ask_again)
                hits |> push(again.cached)
                o |> emplace(colors.toks)
                o |> emplace(toks_of(events, 2l))
                o |> emplace(toks_of(events, 3l))
                o |> emplace(fruit.toks)
                o |> emplace(again.toks)
                delete events
                delete sch
            }
        }
        set_pf_window_rows_pin(window)
        set_device_pool_pin_(pin)
        t |> success(hits[0] >= ndays - 1l, "device mode: the short prompt asked again finds its {hits[0]} rows - the fresh conversation took the least recently used region, not the one whose opening the long claim's ring no longer holds")
        for (k in range(5)) {
            log_gen_texts(tr, "ring evict turn {k + 1} (device mode, the mode off)", outs[0][k], outs[1][k])
            t |> success(!empty(outs[0][k]) && ids_equal(outs[0][k], outs[1][k]), "ring evict turn {k + 1}'s {length(outs[0][k])} tokens are the same either way")
        }
        delete hits
        delete outs
        delete ask_colors
        delete ask_fruit
        delete ask_days
        delete count
        delete ask_long
        delete tail
        delete ask_again
    }
}

//! gemma-3-1b's ringed Metal form's device-mode cells on its model `tr`, a blob twin of `ctx` positions or more
def metal_gemma3_ring_cells(t : T?; var tr : Model; ctx : int64) {
    metal_cell(t, "with no host pool, a conversation whose longest live match is a stream whose ring passed the opening copies the shorter opening another live stream holds (gemma-3-1b Q8)",
        "gemma3", tr, ctx, @@device_ring_live)
    metal_cell(t, "with no host pool, a parked claim whose opening a longer claim's ring no longer holds is not taken first (gemma-3-1b Q8)",
        "gemma3", tr, ctx, @@device_ring_evicts)
}

//! A shared opening with no host pool (`ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-prefix-copy`): a conversation admitted while another decodes copies their system opening - and a recurrent state - off its region, each emitting the mode-off scheduler's tokens.
//! Tokens compare exactly: both sides run the same f16 rows through the same kernels, a copied row byte for byte its source.
def private device_copy_live(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        metal_decode_shutdown()
        metal_prefill_shutdown()
        let recurrent = tr.config.recr_mask != 0ul
        var sys <- encode(tr, "You answer in one short sentence and never ask questions back. You count in words, one number a word.", true, false)
        var tail_a <- encode(tr, " Count from one to twenty: one, two, three,", false, false)
        var tail_b <- encode(tr, " Name the days of the week: Monday, Tuesday,", false, false)
        let nsys = long_length(sys)
        var ask_a := sys
        var ask_b := sys
        ask_a |> push_from(tail_a)
        ask_b |> push_from(tail_b)
        var none : array<int64>
        var outs : array<array<array<int64>>>
        outs |> resize(2)
        let pin = get_device_pool_pin_()
        set_device_pool_pin_("off")
        with_kv_regions(3l) {   // a region past the two streams' stands free once both park
            for (device, o in [true, false], outs) {
                let kind = device ? "device mode" : "the mode off"
                var sch <- create_scheduler(tr, 2l, 4l, 64l, 64l, 0l, KVDtype.f16, false, 64l)
                t |> success(!sch.eng.pooled && !sch.eng.paged, "{kind}: DASLLAMA_DEVICE_POOL=off keeps no host pool and its streams take no page")
                t |> equal(set_device_kv(sch, device), device, "{kind}: an idle scheduler takes the mode")
                let copies0 = metal_kv_prefix_copies_()
                let steps0 = metal_decode_stats().decodes + metal_batch_decode_stats().steps
                var events : array<SchedEvent>
                var ra <- make_req(1l, ask_a, SamplingParams(), 12l, none)
                ra.system_at = nsys
                t |> success(submit(tr, sch, ra), "{kind}: the first conversation is queued")
                while (!opened(sch, recurrent, nsys, events) && scheduler_step(tr, sch, events)) {
                    pass
                }
                t |> success(opened(sch, recurrent, nsys, events), recurrent ? "{kind}: the first conversation's prefill stands at the system opening's end when the second arrives" : "{kind}: the first conversation decodes when the second arrives")
                let cached = system_turn(t, tr, sch, 2l, ask_b, nsys, events)
                let copies = metal_kv_prefix_copies_()
                let opening = recurrent ? cached == nsys : cached >= nsys - 1l
                t |> success(device ? opening && copies.copies == copies0.copies + 1l && copies.rows - copies0.rows == cached
                    : cached == 0l && copies.copies == copies0.copies,
                    device ? "device mode: the second conversation copied {cached} of {length(ask_b)} rows off the live first one's region, the system opening {nsys} ({copies.copies - copies0.copies} copy, {copies.rows - copies0.rows} rows)"
                    : "the mode off: nothing is cached and no prefix copied (the control)")
                if (device) {
                    let steps = metal_decode_stats().decodes + metal_batch_decode_stats().steps - steps0
                    t |> success(steps > 0l, "device mode: the conversations' steps ran on the device ({steps} single and batched steps)")
                }
                let copies1 = metal_kv_prefix_copies_()
                let third = system_turn(t, tr, sch, 3l, ask_b, nsys, events)
                let opening_c = recurrent ? third == nsys : third >= nsys - 1l
                t |> success(device ? opening_c && metal_kv_prefix_copies_().copies == copies1.copies + 1l : third == 0l,
                    device ? "device mode: a third conversation, both parked and a region free, copied {third} rows off a parked claim, the claim keeping its own"
                    : "the mode off: the third conversation caches nothing (the control)")
                for (id in range64(1l, 4l)) {
                    o |> emplace(toks_of(events, id))
                }
                delete events
                delete sch
            }
        }
        set_device_pool_pin_(pin)
        for (k in range(3)) {
            log_gen_texts(tr, "conversation {k + 1} (device mode, the mode off)", outs[0][k], outs[1][k])
            t |> success(!empty(outs[0][k]) && ids_equal(outs[0][k], outs[1][k]), "conversation {k + 1}'s {length(outs[0][k])} tokens are the same either way")
        }
        delete outs
        delete sys
        delete ask_a
        delete ask_b
        delete tail_a
        delete tail_b
    }
}

//! Eviction that keeps openings (`ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-prefix-copy`): with three regions and no host pool, a fourth conversation takes one of two regions holding the same rows, not the least recently used one, so both prompts asked again find their rows.
//! Tokens compare exactly: both sides run the same f16 rows through the same kernels, a copied row byte for byte its source.
def private device_spare_evicts(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        metal_decode_shutdown()
        metal_prefill_shutdown()
        var ask_days <- encode(tr, "The days of the week are Monday, Tuesday,", true, false)
        var ask_shared <- encode(tr, "Count from one to twenty: one, two, three,", true, false)
        var ask_colors <- encode(tr, "Colors of the rainbow: red, orange,", false, false)   // no BOS: it matches no claim, so its region comes off the take
        var none : array<int64>
        var outs : array<array<array<int64>>>
        outs |> resize(2)
        var hits : array<tuple<days_cached : int64; shared_cached : int64>>
        let pin = get_device_pool_pin_()
        set_device_pool_pin_("off")
        with_kv_regions(3l) {
            for (device, o in [true, false], outs) {
                let kind = device ? "device mode" : "the mode off"
                var sch <- create_scheduler(tr, 3l, 4l, 64l, 64l, 0l, KVDtype.f16, false, 64l)
                t |> equal(set_device_kv(sch, device), device, "{kind}: an idle scheduler takes the mode")
                let steps0 = metal_decode_stats().decodes + metal_batch_decode_stats().steps
                var days1 <- sched_turn(tr, sch, 1l, ask_days)
                var events : array<SchedEvent>
                t |> success(submit(tr, sch, make_req(2l, ask_shared, SamplingParams(), 8l, none)) && submit(tr, sch, make_req(3l, ask_shared, SamplingParams(), 8l, none)),
                    "{kind}: two conversations on one prompt are queued")
                drain(tr, sch, events)
                var a <- toks_of(events, 2l)
                var b <- toks_of(events, 3l)
                log_gen_texts(tr, "{kind}: the two conversations on one prompt", a, b)
                t |> success(ids_equal(a, b), "{kind}: the two conversations on one prompt park the same rows")
                if (device) {
                    t |> equal(metal_kv_parked_(), 3l, "device mode: three parked claims hold the three regions, so the fourth conversation's region is another claim's")
                }
                var colors1 <- sched_turn(tr, sch, 4l, ask_colors)
                var days2 <- sched_turn(tr, sch, 5l, ask_days)
                var shared2 <- sched_turn(tr, sch, 6l, ask_shared)
                hits |> push((days_cached = days2.cached, shared_cached = shared2.cached))
                if (device) {
                    let steps = metal_decode_stats().decodes + metal_batch_decode_stats().steps - steps0
                    t |> success(steps > 0l, "device mode: the turns' steps ran on the device ({steps} single and batched steps)")
                }
                o |> emplace(days1.toks)
                o |> emplace(a)
                o |> emplace(colors1.toks)
                o |> emplace(days2.toks)
                o |> emplace(shared2.toks)
                delete events
                delete b
                delete sch
            }
        }
        set_device_pool_pin_(pin)
        t |> success(hits[0].days_cached >= long_length(ask_days) - 1l && hits[0].shared_cached >= long_length(ask_shared) - 1l,
            "device mode: the first prompt asked again finds its rows ({hits[0].days_cached} cached) and so does the shared one ({hits[0].shared_cached} cached) - the fourth conversation took a region whose rows stand in another")
        t |> success(hits[1].days_cached == 0l && hits[1].shared_cached == 0l, "the mode off: nothing is cached (the control)")
        for (k in range(5)) {
            log_gen_texts(tr, "turn {k + 1} (device mode, the mode off)", outs[0][k], outs[1][k])
            t |> success(!empty(outs[0][k]) && ids_equal(outs[0][k], outs[1][k]), "turn {k + 1}'s {length(outs[0][k])} tokens are the same either way")
        }
        delete hits
        delete outs
        delete ask_days
        delete ask_shared
        delete ask_colors
    }
}

//! More conversations than regions (`ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-region-arena`): with one region asked, a second
//! conversation takes the first one's region - the device copies its rows down into the pool's pages first - and the first
//! conversation's next turn comes back up out of the pool, its opening cached. Each turn emits what a scheduler with the
//! mode off emits, where nothing is cached and no row moves (the control).
def private device_pool_turns(t : T?; tr : Model) {
    device_pool_turns_of(t, tr, false)
}

//! ... through a speculating scheduler: the draft head's rows go down and come back with the trunk's, and the returning
//! conversation still drafts - its verify accepts drafts as the mode-off scheduler's does
def private device_pool_turns_mtp(t : T?; tr : Model) {
    device_pool_turns_of(t, tr, true)
}

def private device_pool_turns_of(t : T?; tr : Model; mtp : bool) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        metal_decode_shutdown()   // every region of the cells before goes with the arena: the next one is cut for the one asked
        metal_prefill_shutdown()
        var ask_a <- encode(tr, "Count from one to twenty: one, two, three,", true, false)
        var ask_b <- encode(tr, "The days of the week are Monday, Tuesday,", true, false)
        var more <- encode(tr, " and then", false, false)
        var outs : array<array<array<int64>>>
        outs |> resize(2)
        var accepted : array<int64>   //! the returning turn's accepted drafts, device mode then the mode off
        let pin = get_device_pool_pin_()
        set_device_pool_pin_("on")   // the cell is the pool's: auto on a box whose memory holds no pool would keep none
        with_kv_regions(1l) {
            for (device, o in [true, false], outs) {
                let kind = device ? "device mode" : "the mode off"
                var sch <- create_scheduler(tr, 1l, 4l, 64l, 64l, 0l, KVDtype.f16, mtp, 64l, 256l)
                t |> success(sch.eng.pooled && !sch.eng.paged && sch.mtp == mtp, "{kind}: the scheduler keeps a pool, its streams take no page{mtp ? ", and it speculates" : ""}")
                t |> equal(set_device_kv(sch, device), device, "{kind}: an idle scheduler takes the mode")
                let rows0 = metal_kv_pool_rows_()
                var a1 <- sched_turn(tr, sch, 1l, ask_a)
                var b1 <- sched_turn(tr, sch, 2l, ask_b)
                let down = metal_kv_pool_rows_().down - rows0.down
                t |> success(device ? down >= long_length(ask_a) : down == 0l,
                    device ? "device mode: the first conversation's rows went down into the pool before its region was taken ({down} rows)" : "the mode off: no row goes down (the control)")
                var second := ask_a
                second |> push_from(a1.toks, more)
                let acc0 = sch.mtp_accepted
                var a2 <- sched_turn(tr, sch, 3l, second, mtp ? 24l : 8l)
                accepted |> push(sch.mtp_accepted - acc0)
                let up = metal_kv_pool_rows_().up - rows0.up
                t |> success(device ? a2.cached >= long_length(ask_a) && up >= a2.cached : a2.cached == 0l && up == 0l,
                    device ? "device mode: the first conversation's next turn came back up out of the pool ({a2.cached} of {length(second)} tokens cached, {up} rows up)" : "the mode off: nothing is cached and no row comes up (the control)")
                o |> emplace(a1.toks)
                o |> emplace(b1.toks)
                o |> emplace(a2.toks)
                delete second
                delete sch
            }
        }
        set_device_pool_pin_(pin)
        for (k in range(3)) {
            log_gen_texts(tr, "turn {k + 1} (device mode, the mode off)", outs[0][k], outs[1][k])
            t |> success(!empty(outs[0][k]) && ids_equal(outs[0][k], outs[1][k]), "turn {k + 1}'s {length(outs[0][k])} tokens are the same either way")
        }
        if (mtp) {
            t |> success(accepted[1] > 0l && accepted[0] * 2l >= accepted[1],
                "the turn that came back out of the pool still drafts: {accepted[0]} drafts accepted, {accepted[1]} with the mode off")
        }
        delete accepted
        delete outs
        delete ask_a
        delete ask_b
        delete more
    }
}

//! A device-mode scheduler's finished turn through a context file (`ARCHITECTURE_ENGINE_SERVING.md#context-file`): the save
//! brings down the rows the region alone holds, another scheduler restores the file, and the conversation's next turn starts
//! from it, token for token the turn of the scheduler that kept the rows; a scheduler that restored nothing caches nothing.
def private device_context_file(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let path = scratch_path("dasllama_ctx_metal_device.bin")
        let pin = get_device_pool_pin_()
        set_device_pool_pin_("on")   // a context file goes through the host pool: auto on a box whose memory holds none keeps none
        var first <- encode(tr, "Count from one to twenty: one, two, three,", true, false)
        var more <- encode(tr, " and then", false, false)
        var a <- create_scheduler(tr, 1l, 4l, 64l, 64l, 0l, KVDtype.f16, false, 64l, 256l)
        t |> success(a.eng.device_kv && !set_device_kv(a, false), "a Metal scheduler starts in device mode and an idle one turns it off")
        var unmoded <- context_save(tr, a, path)
        t |> success(find(unmoded.why, "not in device mode") >= 0, "a Metal scheduler outside device mode keeps no context to save: '{unmoded.why}'")
        delete unmoded
        set_device_kv(a, true)
        var inscope a1 <- sched_turn(tr, a, 1l, first)
        var saved <- context_save(tr, a, path)
        t |> equal(saved.why, "", "the save ran")
        t |> success(saved.tokens >= long_length(first), "it holds the prompt and what the turn added ({saved.tokens} tokens of a {length(first)}-token prompt)")
        var second := first
        second |> push_from(a1.toks, more)
        var inscope kept <- sched_turn(tr, a, 2l, second)
        var b <- create_scheduler(tr, 1l, 4l, 64l, 64l, 0l, KVDtype.f16, false, 64l, 256l)
        set_device_kv(b, true)
        var got <- context_restore(tr, b, path)
        t |> equal(got.why, "", "the restore ran")
        t |> equal(got.tokens, saved.tokens, "it took the tokens the save wrote")
        var inscope back <- sched_turn(tr, b, 2l, second)
        var c <- create_scheduler(tr, 1l, 4l, 64l, 64l, 0l, KVDtype.f16, false, 64l, 256l)
        set_device_pool_pin_(pin)
        set_device_kv(c, true)
        var inscope cold <- sched_turn(tr, c, 2l, second)
        t |> success(back.cached >= long_length(first), "the next turn started from the restored file ({back.cached} of {length(second)} tokens cached)")
        t |> equal(cold.cached, 0l, "control: a scheduler that restored nothing prefills the turn whole")
        log_gen_texts(tr, "next turn (the scheduler that kept the rows, the one that restored the file)", kept.toks, back.toks)
        t |> success(length(kept.toks) == 8 && ids_equal(kept.toks, back.toks) && ids_equal(kept.toks, cold.toks), "the next turn's eight tokens are the same from the kept rows, the restored file and a whole prefill")
        delete got
        delete saved
        delete a
        delete b
        delete c
        delete first
        delete more
        delete second
    }
}

//! one media turn through `sch`: `prompt` with the rows [lo, hi) handed as media rows - the embedding rows of `media`'s
//! tokens there; the tokens it emitted and the prompt positions it found cached
def private media_turn(t : T?; tr : Model; var sch : Scheduler; id : int64; prompt, media : array<int64>; lo, hi : int64) : tuple<toks : array<int64>; cached : int64> {
    var events : array<SchedEvent>
    var over := prompt
    for (k in range64(lo, hi)) {
        over[k] = media[k]
    }
    let cached0 = sch.cached_tokens
    t |> success(submit(tr, sch, media_req(tr, id, over, lo, hi, false, SamplingParams(), 8l)), "request {id} is queued")
    drain(tr, sch, events)
    var toks <- toks_of(events, id)
    delete events
    delete over
    return <- (toks <- toks, cached = sch.cached_tokens - cached0)
}

//! A media turn through a device-mode scheduler: the next turn of the conversation adopts the parked rows across the media
//! span, and a turn that carries other media at the same place shares only the text ahead of it. Each turn emits what a
//! scheduler with the mode off emits, and the first what the same prompt emits as tokens alone - the media rows are the
//! span's own embedding rows.
def private device_media_turns(t : T?; tr : Model) {   // nolint:LINT012,LINT019 - the body is the das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var first <- encode(tr, "The lamp in the hall is on and the door to the garden is shut, and the cat sleeps on the warm step by the", true, false)
        var other <- encode(tr, "A train left the station at noon with nine cars, two engines and a crew of eleven on the way to the", true, false)
        var more <- encode(tr, " and then", false, false)
        let lo = 6l
        let hi = 10l
        var outs : array<array<array<int64>>>
        outs |> resize(2)
        for (device, o in [true, false], outs) {
            let kind = device ? "device mode" : "the mode off"
            var sch <- create_scheduler(tr, 1l, 4l, 64l, 0l, 0l, KVDtype.f16, false, 64l)
            t |> equal(set_device_kv(sch, device), device, "{kind}: an idle scheduler takes the mode")
            var plain <- sched_turn(tr, sch, 1l, first)
            var m1 <- media_turn(t, tr, sch, 2l, first, first, lo, hi)
            t |> success(ids_equal(plain.toks, m1.toks), "{kind}: the media turn emits what the same prompt emits as tokens alone")
            var second := first
            second |> push_from(m1.toks, more)
            var m2 <- media_turn(t, tr, sch, 3l, second, second, lo, hi)
            t |> success(device ? m2.cached >= long_length(first) : m2.cached == 0l,
                device ? "device mode: the next turn adopts the parked rows across the media span ({m2.cached} of {length(second)} positions cached)" : "the mode off: nothing is cached (the control)")
            var m3 <- media_turn(t, tr, sch, 4l, second, other, lo, hi)
            t |> equal(m3.cached, device ? lo : 0l, device ? "device mode: other media at the same place shares the text ahead of it alone" : "the mode off: nothing is cached (the control)")
            o |> emplace(m1.toks)
            o |> emplace(m2.toks)
            o |> emplace(m3.toks)
            delete plain
            delete second
            delete sch
        }
        for (k in range(3)) {
            log_gen_texts(tr, "media turn {k + 1} (device mode, the mode off)", outs[0][k], outs[1][k])
            t |> success(length(outs[0][k]) == 8 && ids_equal(outs[0][k], outs[1][k]), "media turn {k + 1}'s eight tokens are the same either way")
        }
        delete outs
        delete first
        delete other
        delete more
    }
}

//! the Llama-3.2-1B Q8_0 Metal form's cells on its model `tr`, a blob twin of 256 positions or more
def metal_llama_1b_cells(t : T?; var tr : Model) {
    metal_cell(t, "the batched row serves host-cached streams through the batched driver (Llama-3.2-1B Q8)",
        "llama", tr, METAL_ROW_CTX, @@batched_row_llama)
    metal_cell(t, "the batched step gathers every row off its id, bit for bit the rows the host embeds (Llama-3.2-1B-Instruct-Q8_0.gguf)",
        "llama", tr, METAL_ROW_CTX, @@batch_gather_llama)
    metal_cell(t, "four greedy streams emit the same tokens whether each batched step is encoded at its call or pre-encoded under the step before it (Llama-3.2-1B Q8)",
        "llama", tr, METAL_ROW_CTX, @@pre_encode)
    metal_cell(t, "a batched step's landing follows its sessions through a move and never outlives a released one (Llama-3.2-1B Q8)",
        "llama", tr, METAL_ROW_CTX, @@landing_release)
    metal_cell(t, "a two-row tick stepped one row at a time on Metal: each sampled stream emits what it emits sampling right after its own forward (Llama-3.2-1B Q8)",
        "llama", tr, METAL_ROW_CTX, @@per_row_tick_sampled)
    metal_cell(t, "a parked Metal session's rows are adopted by a fresh one with no prefill, and a claim is spent, bounded and mortal (Llama-3.2-1B Q8)",
        "llama", tr, METAL_ROW_CTX, @@device_park_adopt)
    metal_cell(t, "a cache drop frees the parked regions for the conversations after it (Llama-3.2-1B Q8)",
        "llama", tr, METAL_ROW_CTX, @@device_drop_frees)
    metal_cell(t, "a parked claim dies with its region and a pinned Metal session's region is taken by no outsider (Llama-3.2-1B Q8)",
        "llama", tr, METAL_ROW_CTX, @@device_pin_and_claim_loss)
    metal_cell(t, "a region asked while the arena's one is held grows the arena, and the holder's rows stand (Llama-3.2-1B Q8)",
        "llama", tr, METAL_ROW_CTX, @@device_arena_grows)
    metal_cell(t, "a device-mode scheduler's second turn adopts the first turn's parked rows and emits the mode-off scheduler's tokens (Llama-3.2-1B Q8)",
        "llama", tr, METAL_ROW_CTX, @@device_mode_next_turn)
    metal_cell(t, "a media turn through a device-mode scheduler parks its rows: the next turn adopts them across the media span, other media shares the text ahead alone (Llama-3.2-1B Q8)",
        "llama", tr, METAL_ROW_CTX, @@device_media_turns)
    metal_cell(t, "with one region, a second conversation pushes the first one's rows down into the pool and the first one's next turn comes back up out of it (Llama-3.2-1B Q8)",
        "llama", tr, METAL_ROW_CTX, @@device_pool_turns)
    metal_cell(t, "a device-mode scheduler's turn saves to a context file, and another scheduler restores it and serves the next turn from it (Llama-3.2-1B Q8)",
        "llama", tr, METAL_ROW_CTX, @@device_context_file)
    metal_cell(t, "with no host pool, a conversation admitted while another decodes copies their shared opening off its region on the device and both emit the mode-off scheduler's tokens (Llama-3.2-1B Q8)",
        "llama", tr, METAL_ROW_CTX, @@device_copy_live)
    metal_cell(t, "with no host pool, a region whose rows stand in another region is the one a fresh conversation takes, so the least recently used conversation's rows outlive it (Llama-3.2-1B Q8)",
        "llama", tr, METAL_ROW_CTX, @@device_spare_evicts)
    metal_cell(t, "a Metal scheduler whose streams' regions pass the device's largest buffer is refused at creation, the bytes named (Llama-3.2-1B Q8)",
        "llama", tr, METAL_ROW_CTX, @@device_fit_refusal)
    unsafe {
        t |> run("two Metal schedulers' streams add up to the K/V regions asked, each stream steps in a region of its own, and each delete withdraws its streams (Llama-3.2-1B Q8)") @capture(& tr)(t : T ?) {
            return if (!family_on(t, "llama"))
            kv_regions_stated_cell(t, tr)
        }
    }
}

//! the gemma-4-E2B Q8_0 Metal form's cells on its model `tr`, a blob twin of 256 positions or more
def metal_gemma4_e2b_cells(t : T?; var tr : Model) {
    metal_cell(t, "the batched row serves an E-series carrier through the batched driver's PLE rows form (gemma-4-E2B Q8)",
        "gemma4e", tr, METAL_ROW_CTX, @@batched_row_eseries)
    metal_cell(t, "the batched step gathers every row off its id, bit for bit the rows the host embeds (gemma-4-E2B-it-Q8_0.gguf)",
        "gemma", tr, METAL_ROW_CTX, @@batch_gather_eseries)
}

//! the Qwen1.5-MoE-A2.7B-4L Q8_0 Metal form's cells on its model `tr`, a blob twin of 256 positions or more
def metal_qwen_moe_cells(t : T?; var tr : Model) {
    metal_cell(t, "the batched row serves a shared-expert MoE through the batched driver's rows site (Qwen1.5-MoE-A2.7B-4L Q8_0)",
        "qwen2moe", tr, METAL_ROW_CTX, @@batched_row_shexp)
    metal_cell(t, "one row of a shared-expert MoE through the batched driver's same-slab verify binds its own panels: its logits are the single-row step's (Qwen1.5-MoE-A2.7B-4L Q8_0)",
        "qwen2moe", tr, METAL_ROW_CTX, @@batched_row_shexp_sameslab)
}

//! the Qwen3.5-0.8B-MTP Q8_0 Metal form's cells on its model `tr`, a blob twin of 1024 positions or more
def metal_qwen35_mtp_cells(t : T?; var tr : Model) {
    metal_cell(t, "the plain batched row serves a NextN-headed model with GPU logits, each row's post-norm hidden landing as its stream's carry (Qwen3.5-0.8B-MTP Q8)",
        "qwen35", tr, METAL_ROW_CTX, @@batched_row_nextn_plain)
    metal_cell(t, "the batched row refuses self-speculative streams: each stream runs its own round a tick, no batched step (Qwen3.5-0.8B-MTP Q8)",
        "qwen35", tr, METAL_ROW_CTX, @@batched_row_mtp)
    metal_cell(t, "a depth-2 walk drafts its second token through the host chain and emits what the depth-1 walk emits (Qwen3.5-0.8B-MTP Q8)",
        "qwen35", tr, 512l, @@batched_row_mtp_depth2)
    metal_cell(t, "a greedy stream's steps land their pick in the logits' place and emit what generate() emits; a sampling stream lands none (Qwen3.5-0.8B-MTP Q8)",
        "qwen35", tr, 512l, @@pick_ask)
    metal_cell(t, "three self-speculative streams through one scheduler emit what each emits alone (Qwen3.5-0.8B-MTP Q8)",
        "qwen35", tr, 512l, @@batched_row_mtp_joint_invariance)
    metal_cell(t, "three speculating streams at different depths across a 64-row chunk boundary emit what each emits alone (Qwen3.5-0.8B-MTP Q8)",
        "qwen35", tr, METAL_NEXTN_CTX, @@batched_row_mtp_joint_staggered)
    metal_cell(t, "a scheduler asked for pages over a Metal-image model takes no page for its streams, and its self-speculative stream emits what the flat one emits (Qwen3.5-0.8B-MTP Q8)",
        "qwen35", tr, 512l, @@paged_mtp)
    metal_cell(t, "a speculating scheduler's conversation goes down into the pool and comes back up still drafting, its tokens the mode-off scheduler's (Qwen3.5-0.8B-MTP Q8)",
        "qwen35", tr, 512l, @@device_pool_turns_mtp)
}

//! the Qwen3.5-0.8B Q8_0 Metal form's cells on its model `tr`, a blob twin of 512 positions or more
def metal_qwen35_cells(t : T?; var tr : Model) {
    metal_cell(t, "the batched row serves a deltanet hybrid through the batched driver's recurrent rows form (Qwen3.5-0.8B Q8)",
        "qwen35", tr, METAL_ROW_CTX, @@batched_row_deltanet)
    metal_cell(t, "the recurrent state's precision is read once a load: another named under the model moves nothing until a weights drop (Qwen3.5-0.8B Q8)",
        "qwen35", tr, 512l, @@deltanet_precision_latch)
    metal_cell(t, "two sessions' chunks as one window on a deltanet hybrid emit what single windows emit - each segment's state its own (Qwen3.5-0.8B Q8)",
        "qwen35", tr, 512l, @@segments_deltanet)
    metal_cell(t, "two fresh sessions opening in one segmented window over an arena two older sessions hold take a slice each, never one between them, and emit their single windows' tokens (Qwen3.5-0.8B Q8)",
        "qwen35", tr, 512l, @@segments_deltanet_full_arena)
    metal_cell(t, "a recurrent model's parked claim is adopted where its state stands - where it was parked, or at a kept checkpoint off a device copy - and nowhere else (Qwen3.5-0.8B Q8)",
        "qwen35", tr, METAL_ROW_CTX, @@deltanet_device_checkpoints)
    metal_cell(t, "a device-mode scheduler on a recurrent model adopts the parked state for the next turn and the system opening's checkpoint for another conversation, emitting the mode-off scheduler's tokens (Qwen3.5-0.8B Q8)",
        "qwen35", tr, 512l, @@deltanet_device_mode_turns)
    metal_cell(t, "with each slice keeping two checkpoint rows, a device-mode scheduler on a recurrent model plans its stops for the two and its turns emit the mode-off scheduler's tokens (Qwen3.5-0.8B Q8)",
        "qwen35", tr, 512l, @@deltanet_device_mode_turns_two_rows)
    metal_cell(t, "with one region, a second conversation pushes a recurrent one's rows and state down into the pool and its next turn comes back up out of it (Qwen3.5-0.8B Q8)",
        "qwen35", tr, 512l, @@device_pool_turns)
    metal_cell(t, "a device-mode scheduler's turn on a recurrent model saves to a context file, and another scheduler restores it and serves the next turn from it (Qwen3.5-0.8B Q8)",
        "qwen35", tr, 512l, @@device_context_file)
    metal_cell(t, "with no host pool, a conversation admitted while another decodes copies their system opening and its state off that one's region and checkpoint row on the device, both emitting the mode-off scheduler's tokens (Qwen3.5-0.8B Q8)",
        "qwen35", tr, 512l, @@device_copy_live)
    metal_cell(t, "a session's recurrent state lives in its K/V slice: released sessions give theirs back and three live sessions stepping in turn are each token for token itself alone (Qwen3.5-0.8B Q8)",
        "qwen35", tr, METAL_ROW_CTX, @@deltanet_state_slots)
    metal_cell(t, "a region asked while the arena's one is held grows the arena, and the holder's rows and the state in its slice stand (Qwen3.5-0.8B Q8)",
        "qwen35", tr, METAL_ROW_CTX, @@device_arena_grows)
    metal_cell(t, "the greedy chain serves a deltanet hybrid: chained steps token for token the plain steps, and a mispredicted step's rerun reads the state the chain did not touch (Qwen3.5-0.8B Q8)",
        "qwen35", tr, METAL_ROW_CTX, @@deltanet_greedy_chain)
    metal_cell(t, "four greedy streams on a deltanet hybrid emit the same tokens with the batched step pre-encoded under the one before (Qwen3.5-0.8B Q8)",
        "qwen35", tr, METAL_ROW_CTX, @@pre_encode)
}
