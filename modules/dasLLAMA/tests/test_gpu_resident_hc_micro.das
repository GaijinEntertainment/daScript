options gen2
options stack = 524288
options persistent_heap
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama_transformer
require dasllama/dasllama
require daslib/jobque_boost
require daslib/fio
require dasllama/dasllama_math
require dasllama/dasllama_gpu_tier
require dasllama/dasllama_gpu_resident
require dasllama/dasllama_gguf
require dasllama/dasllama_sampling
require dasllama/dasllama_env   // pf_window_rows, PF_ROWS_WIDE: the window the plan picks with no pin
require dasllama/dasllama_scheduler   // chunk_defaults, GPU_IDLE_CHUNK_TOKENS: the idle chunk follows the driver's window
require dasllama/dasllama_moe   // moe_pick_tape: the CPU arm routes as the device arm did
require dasllama/dasllama_common   // allow_cpu_prefill: the feed cell's CPU arm prefills on the CPU
require _model_form   // own_load
require _compares
require _model_tier
require _resident_feed
require _child_run
require ?cuda dasllama/dasllama_cuda_decode   // set_cuda_hot_fault_: the pool cell's no-room seat
require daslib/rtti   // this_context().last_exception: the pool cell's refusal

// The hyper-connection chain's k-deep speculative round on a carrier this box holds whole: Lynxpda's micro-qwen4exp (random
// weights in the real 4-layer cycle, hc 4, the PLE 3-gram side input, 8 experts top-2, a NextN head; 416 MB trunk + 149 MB
// head, `micro-qwen4exp/` under the models dir). The head shard as published carries no head mixer (nextn.hc_head_*); the
// `-hcmixer` twin the cells load adds one as a copy of the shard's own output_hc_* mixer (the same geometry, random either way).
// Random weights say nothing about text, so the cells read the driver's counters and the n-gram conv ring: a round of four
// rows forced to reject at row 0 rolls the ring back on the device - the rejected rows' slots hold their pre-round bytes again
// and the committed row's slot its row - with no verify passed to the CPU. The trunk and the published head are the
// `performance/model_specs.das` row's file and companion; the `-hcmixer` twin is minted by
// `harness/micro_qwen4exp_hcmixer.py`. The feed cell loads the trunk alone and holds the window chain and the split token
// command against the CPU chain, the draft cell the device draft against the CPU forward_mtp; every cell runs on the asked home
// (DASLLAMA_CUDA=1 runs it on the CUDA home). Skips: no trunk or head file
// under the models dir, the GPU tier not armed (DASLLAMA_GPU=1 on a device that serves the whole-model driver), not `-jit`.

let private MICRO_TRUNK = "micro-qwen4exp/micro-qwen4exp-realqsa.gguf"
let private MICRO_HEAD = "micro-qwen4exp/micro-qwen4exp-realqsa-mtp-hcmixer.gguf"
let private MICRO_PROMPT = 40l
let private DEPTH = 3l

//! the feed cell's CPU arm, the model off the device, prefills on the CPU by design
[init]
def private allow_cpu_prefill_intent() {
    allow_cpu_prefill()
}

//! the feed cell's bar, one for both homes: rounding compounds over the twelve layers alike on each (the FFN mixer row within
//! 0.1% of the CPU's at layer 0, 1-2.5% at layer 11), and the flat rows of random weights read it as 0.45-0.70 against maxima of
//! 2.6-3.1 on CUDA and Vulkan; the one-step-off control reads 2.7-3.8
let private MICRO_FEED_BAR_REL = 0.30
let private MICRO_FEED_STEPS = 6l

def private micro_ready(t : T?) : bool => resident_ready(t, path_join(models_dir(), MICRO_TRUNK)) && model_available(t, path_join(models_dir(), MICRO_HEAD))

//! the trunk loaded at q8 with the `-hcmixer` head pinned as its head, the head pin put back as it was found
def private load_micro() : Model {
    return <- with_mtp_head_path(path_join(models_dir(), MICRO_HEAD)) {
        return <- load_model_(path_join(models_dir(), MICRO_TRUNK), QuantMode.q8)
    }
}

//! the live region's n-gram conv ring off the device: [hist_rows x hc x dim] floats
def private live_ring(tr : Model) : array<float> {
    let c = tr.config
    var ring : array<float>
    ring |> resize(ple_hist_rows(c) * hc_dim(c))
    verify(rdec_dn_snap_ring(-1l, unsafe(addr(ring[0]))), "the driver landed no ring (no n-gram side input, or the driver is off)")
    return <- ring
}

//! the largest difference between the two rings' slot of position `pos` (the slots wrap at the ring's rows)
def private slot_diff(c : Config; a, b : array<float>; pos : int64) : float {
    let hcd = int(hc_dim(c))
    let slot = int(pos % ple_hist_rows(c))
    return span_maxdiff(a, b, slot * hcd, slot * hcd, hcd).diff
}

[test(description = "On micro-qwen4exp at depth 3 the device verifies four rows, and a forced reject at row 0 rolls back on the device with no CPU verify: the rejected rows' n-gram ring slots hold their pre-round bytes bit for bit, the committed slot its row")]
def test_gpu_resident_hc_micro_round_depth(t : T?) {
    t |> run("micro-qwen4exp at depth 3: the hyper-connection verify rail serves four rows on the device, and a reject at row 0 puts the n-gram ring's rejected slots back and recommits the committed row") @(t : T?) {
        if (!micro_ready(t)) return
        let depth_pin = mtp_depth_pin()
        set_mtp_depth(DEPTH)
        var tr <- load_micro()
        let c = tr.config
        t |> success(c.hyper_conn && has_ple_ngram(c) && c.n_layer_nextn > 0l && c.recr_mask != 0ul, "the fixture is the hyper-connection chain with the n-gram side input, recurrent layers and a NextN head")
        t |> success(moe_gpu_resident_active(), "the whole-model driver armed on the trunk and its head (the load log names any decline)")
        t |> equal(rdec_verify_rows(), DEPTH + 1l, "the driver prepared the depth-3 round's four verify rows, and the hyper-connection rail admits them")
        if (pf_window_rows_pin() <= 0l) {
            t |> equal(pf_window_rows(), PF_ROWS_WIDE, "with no window pinned the plan picks the wide window: the micro model fits it with its scratch (DASLLAMA_GPU_PF_ROWS unset)")
        }
        let defaults = chunk_defaults(tr)
        t |> equal(defaults.idle, max(GPU_IDLE_CHUNK_TOKENS, gpu_device_prefill_window()), "the idle chunk is the wider of the GPU floor and the driver's prompt window ({gpu_device_prefill_window()})")
        with_dasllama_jobque_() {
            var prompt <- resident_prompt(MICRO_PROMPT)
            var s <- create_session(tr, mirror_kv_dtype())
            let spec0 = get_mtp_spec()
            set_mtp_spec(true)
            forward_prefill(tr, s, prompt, MICRO_PROMPT, 0l)
            s.n_past = MICRO_PROMPT
            var before <- live_ring(tr)
            let force0 = get_mtp_force_reject_every()
            set_mtp_force_reject_every(1l)   // every round rejects at row 0: the committed token's row stands, the three drafts' rows roll back
            let verifies0 = moe_gpu_resident_verifies()
            let rollbacks0 = moe_gpu_resident_rollbacks()
            let passes0 = pass_count("verify_rows")
            let tok = argmax_of(s.logits)
            let acc = mtp_spec_round(tr, s, tok)
            set_mtp_force_reject_every(force0)
            set_mtp_spec(spec0)
            t |> equal(acc, 0l, "the forced reject accepted no draft")
            t |> equal(moe_gpu_resident_verifies() - verifies0, 1l, "the round's verify ran on the device")
            t |> equal(moe_gpu_resident_verify_rows(), DEPTH + 1l, "the device verify landed the four rows")
            t |> equal(moe_gpu_resident_rollbacks() - rollbacks0, 1l, "the reject rolled the region back on the device")
            t |> equal(pass_count("verify_rows") - passes0, 0l, "no verify passed to the CPU as verify_rows")
            t |> equal(s.n_past, MICRO_PROMPT + 1l, "the position moved by the committed token alone")
            var after <- live_ring(tr)
            let committed = slot_diff(c, before, after, MICRO_PROMPT)
            var rejected = 0.0
            for (r in range64(1l, DEPTH + 1l)) {
                rejected = max(rejected, slot_diff(c, before, after, MICRO_PROMPT + r))
            }
            to_log(LOG_INFO, "micro hc round: the committed row's slot moved by {committed}, the rejected rows' slots by {rejected}\n")
            t |> success(is_finite(committed) && committed > 0.0, "the committed row's slot holds its row, not the pre-round bytes ({committed})")
            t |> equal(rejected, 0.0, "the three rejected rows' slots hold their pre-round bytes again, bit for bit")
            // the no-route leg: a plain step after the round verifies nothing and rolls nothing back
            let verifies1 = moe_gpu_resident_verifies()
            let rollbacks1 = moe_gpu_resident_rollbacks()
            forward(tr, s, argmax_of(s.logits), s.n_past)
            t |> equal(moe_gpu_resident_verifies() - verifies1, 0l, "control: a plain step runs no verify - the verify counter stands")
            t |> equal(moe_gpu_resident_rollbacks() - rollbacks1, 0l, "control: a plain step rolls nothing back - the rollback counter stands")
            delete before
            delete after
            delete s
            delete prompt
        }
        restore_mtp_depth(depth_pin)
        delete tr
    }
}

//! `rounds` greedy speculative rounds on a fresh session over `prompt` under the chain cut `cut`: the drafts each round made
def private drafts_per_round(tr : Model; prompt : array<int64>; rounds : int64; cut : float) : array<int64> {
    var out : array<int64>
    out |> reserve(rounds)
    set_mtp_chain_min_p(cut)
    var s <- create_session(tr, mirror_kv_dtype())
    let spec0 = get_mtp_spec()
    set_mtp_spec(true)
    forward_prefill(tr, s, prompt, long_length(prompt), 0l)
    s.n_past = long_length(prompt)
    var sp = SamplingParams()
    s.spec_params = unsafe(addr(sp))
    var tok = sample_(s, sp)
    for (_r in range64(rounds)) {
        let drafted0 = s.mtp_drafted
        mtp_spec_round(tr, s, tok)
        out |> push(s.mtp_drafted - drafted0)
        tok = sample_(s, sp)
    }
    s.spec_params = null
    set_mtp_spec(spec0)
    delete s
    return <- out
}

[test(description = "On micro-qwen4exp at depth 3 the draft chain cut stops each round at one row under a 0.99 floor the random weights never reach, while with the cut at 0 every round drafts all three rows")]
def test_gpu_resident_hc_micro_chain_cut(t : T?) {
    t |> run("micro-qwen4exp at depth 3 under a chain cut of 0.99: random weights hold every draft under the floor, so each round drafts one row; with the cut at 0 each round drafts three") @(t : T?) {
        if (!micro_ready(t)) return
        let depth_pin = mtp_depth_pin()
        let cut0 = get_mtp_chain_min_p()
        set_mtp_depth(DEPTH)
        var tr <- load_micro()
        t |> success(moe_gpu_resident_active(), "the whole-model driver armed on the trunk and its head")
        with_dasllama_jobque_() {
            var prompt <- resident_prompt(MICRO_PROMPT)
            var whole <- drafts_per_round(tr, prompt, 4l, 0.0)
            var cut <- drafts_per_round(tr, prompt, 4l, 0.99)
            to_log(LOG_INFO, "micro hc chain cut: drafts a round with the cut off {whole}, at 0.99 {cut}\n")
            for (r in range64(4l)) {
                t |> equal(whole[r], DEPTH, "round {r} with the cut off drafts the depth's three rows")
                t |> equal(cut[r], 1l, "round {r} under the 0.99 cut drafts one row: the first draft's probability under the head sits under the floor")
            }
            delete whole
            delete cut
            delete prompt
        }
        set_mtp_chain_min_p(cut0)
        restore_mtp_depth(depth_pin)
        delete tr
    }
}

[test(description = "On micro-qwen4exp at depth 2 a seeded sampled stream through the device selection, every landing falling back to the rows, decodes the rows-landed stream token for token and accepts the same drafts")]
def test_gpu_resident_hc_micro_sampled_selection(t : T?) {
    t |> run("micro-qwen4exp at depth 2: a sampled stream through the device's selection on the hyper-connection chain decodes the rows-landed stream token for token, the same drafts accepted") @(t : T?) {
        if (!micro_ready(t)) return
        let depth_pin = mtp_depth_pin()
        set_mtp_depth(2l)
        var tr <- load_micro()
        t |> success(moe_gpu_resident_active(), "the whole-model driver armed on the trunk and its head")
        with_dasllama_jobque_() {
            var prompt <- resident_prompt(MICRO_PROMPT)
            var sp = SamplingParams(temp = 0.7, top_p = 0.9)
            let sel0 = get_select_landing()
            set_select_landing(false)
            var rows <- sampled_stream(tr, prompt, 24l, sp, 4242)
            set_select_landing(true)
            var sel <- sampled_stream(tr, prompt, 24l, sp, 4242)
            set_select_landing(sel0)
            to_log(LOG_INFO, "micro hc sampled: {length(sel.ids)} tokens, {sel.selections} selections, {sel.late_landings} late landings, {sel.accepted} against {rows.accepted} drafts accepted\n")
            to_log(LOG_INFO, "micro hc sampled: the rows-landed stream {rows.ids}\n")
            to_log(LOG_INFO, "micro hc sampled: the selection-landed stream {sel.ids}\n")
            t |> equal(rows.selections, 0l, "the rows-landed stream asked no selection")
            t |> success(sel.selections > 0l, "the selection served the hyper-connection chain's steps ({sel.selections} selections)")
            // what makes the two streams draw alike: random weights give every row a flat nucleus that reaches past the landed
            // survivors, so every landing falls back to the rows and both streams draw off the same rows with the same seed - the
            // plumbing's witness, not the selection's (test_mtp_sampled_walk.das holds the landed draw's equivalence)
            t |> equal(sel.late_landings, sel.selections, "every landing fell back to the rows: a random row's nucleus reaches past the survivors ({sel.late_landings} late landings of {sel.selections} selections)")
            t |> success(ids_equal(rows.ids, sel.ids), "the two streams agree token for token ({length(sel.ids)} tokens)")
            t |> equal(sel.accepted, rows.accepted, "the walk accepts the same drafts under the selection")
            delete rows
            delete sel
            delete prompt
        }
        restore_mtp_depth(depth_pin)
        delete tr
    }
}

//! the draft cell's bars, the Flash-Next draft cell's (`test_gpu_resident_hc.das`): one head layer over the same wide carry and taped
//! pick, so the trunk's compounded rounding is out of it
let private MICRO_DRAFT_BAR_REL = 0.20
let private MICRO_CARRY_BAR_REL = 0.05
let private MICRO_DRAFT_TOKEN = 3000l

[test(description = "On micro-qwen4exp one NextN draft through the resident head on the asked home's hyper-connection chain matches the CPU forward_mtp of a CPU-home load of the same files on the same token, wide carry, head rows and replayed pick within the logits and carry bars, its device pick the argmax, the CPU draft one row back the control")]
def test_gpu_resident_hc_micro_draft(t : T?) {
    own_load("drops the model mid-cell: the device draft's carry, head rows and taped picks replayed on the CPU prefill and forward_mtp of a CPU-home load of the same files in its own turn")
    t |> run("micro-qwen4exp: the device draft on the chain - the head's two segments around the host's sum - against the CPU forward_mtp on the same carry and pick") @(t : T?) {
        if (!micro_ready(t)) return
        var tr <- load_micro()
        t |> success(moe_gpu_resident_active(), "the whole-model driver armed on the trunk and its head (the load log names any decline)")
        with_dasllama_jobque_() {
            var prompt <- resident_prompt(MICRO_PROMPT)
            let spec0 = get_mtp_spec()
            set_mtp_spec(true)
            var s <- create_session(tr, mirror_kv_dtype())
            moe_pick_tape(MoePickTape.record)   // the prompt's and the head's selects: the CPU chain routes as the device did
            forward_prefill(tr, s, prompt, MICRO_PROMPT, 0l)
            s.n_past = MICRO_PROMPT
            t |> equal(s.mtp_h_pos1, MICRO_PROMPT, "the window chain landed the wide carry at the prompt's end")
            var h0 <- [for (x in s.mtp_h); x]
            t |> equal(long_length(h0), hc_dim(tr.config), "the carry is the wide residual")
            let n_layers = tr.config.n_layers
            let row = MICRO_PROMPT - 1l
            let drafts0 = moe_gpu_resident_drafts()
            var gpu <- draft_from(tr, s, MICRO_DRAFT_TOKEN, row, h0)
            moe_pick_tape(MoePickTape.off)
            t |> equal(moe_gpu_resident_drafts(), drafts0 + 1l, "the resident head drafted on the chain")
            let pick = moe_gpu_resident_draft_pick()
            served_every_call(t)
            moe_gpu_hydrate_session(tr, s)   //! the head's history the device warmed, down for the CPU draft to attend
            var head_rows <- layer_rows(tr, s, n_layers, row)
            delete s
            delete tr
            moe_gpu_drop_model()
            var cpu, one_row_back : Draft
            var tape = moe_pick_tape_stats()
            with_cpu_home_() {   //! the CPU reference is the CPU home's load of the files, in its own turn
                var tc <- load_micro()
                var sc <- create_session(tc, mirror_kv_dtype())
                moe_pick_tape(MoePickTape.replay)
                forward_prefill(tc, sc, prompt, MICRO_PROMPT, 0l)
                sc.n_past = MICRO_PROMPT
                layer_rows_into(tc, sc, n_layers, head_rows)   // the draft attends the device's head rows: its trunk's rounding stays out of the compare
                delete cpu
                cpu <- draft_from(tc, sc, MICRO_DRAFT_TOKEN, row, h0)
                tape = moe_pick_tape_stats()
                moe_pick_tape(MoePickTape.off)
                delete one_row_back
                one_row_back <- draft_from(tc, sc, prompt[row], row - 1l, h0)
                delete sc
                delete tc
            }
            set_mtp_spec(spec0)
            t |> equal(tape.seen, MICRO_PROMPT * n_layers + 1l, "the CPU chain replayed every taped select: the prompt's at every layer and the head's one")
            row_within_ctrl(t, "micro hc draft logits", gpu.logits, cpu.logits, one_row_back.logits, MICRO_DRAFT_BAR_REL, "(the CPU draft one row back as the control)")
            row_within_ctrl(t, "micro hc draft wide carry", gpu.h, cpu.h, one_row_back.h, MICRO_CARRY_BAR_REL, "(the CPU draft one row back as the control)")
            t |> equal(pick, argmax_of(gpu.logits), "the device pick is the argmax of the logits it landed")
            delete gpu
            delete cpu
            delete one_row_back
            delete head_rows
            delete h0
            delete prompt
        }
    }
}

[test(description = "`with_rdec_draft_unset` runs its block on an unset NextN draft seat and puts back the seat it found - an installed one or an unset one - when the block panics, raising the block's panic again")]
def test_with_rdec_draft_unset(t : T?) {
    t |> run("the seat found comes back after a panic inside the block, an installed seat installed and an unset one unset") @(t : T?) {
        let found_on = rdec_draft_installed()
        let found = unset_rdec_draft()
        for (on in [true, false]) {
            if (on) {
                reinstall_rdec_draft(found)
            }
            var inside = true
            let why = panic_text() $ {
                with_rdec_draft_unset() {
                    inside = rdec_draft_installed()
                    panic("the block's own panic")
                }
            }
            t |> success(!inside, "the block ran on an unset seat")
            t |> success(find(why, "the block's own panic") >= 0, "the block's panic is raised again: '{why}'")
            t |> equal(rdec_draft_installed(), on, "the seat is back as found ({on ? "installed" : "unset"}) after the panic")
            unset_rdec_draft()
        }
        if (found_on) {
            reinstall_rdec_draft(found)
        }
    }
}

[test(description = "With the transfer queue off a child arms the whole-model driver on micro-qwen4exp, announces no transfer queue, and prefills and steps on the compute timeline alone")]
def test_gpu_resident_hc_micro_single_queue(t : T?) {
    t |> run("micro-qwen4exp with the transfer queue off (DASLLAMA_VK_XFERQ=0): the host-experts form's streamed bundles and token command run on the compute timeline alone - a child loads, prefills and steps") @(t : T?) {
        if (!micro_ready(t)) return
        var out : string
        let rc = run_child(child_verb_cmd("resident-load", [(name = "DASLLAMA_VK_XFERQ", value = "0"), (name = "DAS_LOG_LEVEL", value = "info")],
            "\"{path_join(models_dir(), MICRO_TRUNK)}\" 0 step"), out)
        t |> equal(rc, 0, "the single-queue child ran to its end:\n{out}")
        t |> success(find(out, "RESIDENT_LOAD active=true") >= 0, "the whole-model driver armed without a transfer family:\n{out}")
        t |> success(find(out, "transfer queue armed") < 0, "no transfer queue served the child:\n{out}")
        t |> success(find(out, "RESIDENT_STEP prefill=") >= 0, "the child's prefill and token step ran on the compute timeline alone:\n{out}")
    }
}

[test(description = "On micro-qwen4exp's trunk the window chain and the split token command on the asked home, the CPU chain replaying the device's taped expert picks, hold the prompt's row and every fed step's within the routed bar of the CPU chain, the one-step-off control past it, every position served by the driver")]
def test_gpu_resident_hc_micro_feed(t : T?) {
    own_load("drops the model mid-cell: the device arm's taped expert picks replayed on the CPU chain of a CPU-home load of the same file in its own turn")
    t |> run("micro-qwen4exp's trunk: the hyper-connection window chain and split token command (the mixers, the n-gram side input, the sigmoid out-gate on the device, the routed experts on the host) against the CPU chain") @(t : T?) {
        let path = path_join(models_dir(), MICRO_TRUNK)
        if (!resident_ready(t, path)) return
        var tr <- with_mtp_head_path("") {
            return <- load_model_(path, QuantMode.q8)
        }
        let c = tr.config
        t |> success(c.hyper_conn && has_ple_ngram(c) && c.n_expert > 0l && c.n_layer_nextn == 0l, "the trunk alone is the hyper-connection MoE with the n-gram side input, no NextN head")
        t |> success(moe_gpu_resident_active(), "the whole-model driver armed on the trunk (the load log names any decline)")
        with_dasllama_jobque_() {
            var prompt <- resident_prompt(MICRO_PROMPT)
            var toks <- resident_feed(MICRO_FEED_STEPS)
            let served0 = gpu_resident_prefills_()
            let c0 = cuda_positions_served()
            var sg <- create_session(tr, mirror_kv_dtype())
            moe_pick_tape(MoePickTape.record)
            var gpu <- feed_logits(tr, sg, prompt, toks)
            moe_pick_tape(MoePickTape.off)
            t |> equal(gpu_resident_prefills_(), served0 + 1l, "the window chain served the prompt (its hyper-connection form)")
            cuda_served_since(t, c0, MICRO_PROMPT + MICRO_FEED_STEPS, "the micro feed")
            served_every_call(t)
            delete sg
            moe_gpu_drop_model()
            var cpu : array<array<float>>
            var tape = moe_pick_tape_stats()
            with_cpu_home_() {   //! the CPU reference is the CPU home's load of the file, in its own turn
                var tc <- with_mtp_head_path("") {
                    return <- load_model_(path, QuantMode.q8)
                }
                var sc <- create_session(tc, mirror_kv_dtype())
                moe_pick_tape(MoePickTape.replay)
                delete cpu
                cpu <- feed_logits(tc, sc, prompt, toks)
                tape = moe_pick_tape_stats()
                moe_pick_tape(MoePickTape.off)
                delete sc
                delete tc
            }
            t |> equal(tape.seen, (MICRO_PROMPT + MICRO_FEED_STEPS) * c.n_layers, "every CPU select replayed one taped select")
            feed_steps_within(t, tr, "micro hc ", MICRO_PROMPT, gpu, cpu, toks, MICRO_FEED_BAR_REL, "the split command")
            delete gpu
            delete cpu
            delete prompt
            delete toks
        }
        delete tr
    }
}

//! the trunk alone at q8 under `fault` on the CUDA home's pool seat: the panic's words, empty where the load armed (the model dropped either way)
def private pool_fault_load(path : string; fault : bool) : tuple<why : string; slots : int64> {
    var why = ""
    var slots = 0l
    static_if (typeinfo builtin_module_exists(cuda)) {
        let was = set_cuda_hot_fault_(fault)
        try {
            var tr <- with_mtp_head_path("") {
                return <- load_model_(path, QuantMode.q8)
            }
            slots = gpu_resident_hot_slots()
            delete tr
        } recover {
            why = this_context().last_exception
        }
        set_cuda_hot_fault_(was)
        moe_gpu_drop_model()
    }
    return (why = why, slots = slots)
}

[test(description = "On micro-qwen4exp's trunk on the CUDA home a routed layer's hot pool that finds no room fails the load naming the pool and the plan that charged it, and with the seat back the same load arms the pool")]
def test_gpu_resident_hc_micro_pool_room_fails(t : T?) {
    own_load("loads the trunk twice, the first under the pool's no-room seat where the load fails, each dropped in turn")
    t |> run("micro-qwen4exp's trunk on the CUDA home: a hot pool with no room fails the load by name, the seat back arms it") @(t : T?) {
        let path = path_join(models_dir(), MICRO_TRUNK)
        if (!resident_ready(t, path) || !cuda_home_asked(t)) return
        let faulted = pool_fault_load(path, true)
        t |> success(find(faulted.why, "hot expert pool") >= 0 && find(faulted.why, "found no room") >= 0 && find(faulted.why, "residency plan charged") >= 0,
            "the load under the no-room seat failed naming the pool: '{faulted.why}'")
        let plain = pool_fault_load(path, false)
        t |> equal(plain.why, "", "control: with the seat back the load arms")
        t |> success(plain.slots >= 4l, "control: ... and its hot pool holds slots on the routed layers ({plain.slots})")
    }
}

let private MICRO_STOP = 24l   //! the capture cell's checkpoint stop, inside the prompt's one window

[test(description = "On micro-qwen4exp's trunk a checkpoint stop inside the prompt window captures, on the asked home, the n-gram conv ring a window ending at the stop leaves - within a hundredth of its largest magnitude - and the ring the whole window leaves lands outside that bar")]
def test_gpu_resident_hc_micro_window_capture(t : T?) {
    own_load("reads the driver's live n-gram ring between two sessions' prefills on the trunk alone - the head-pinned load the round cells share would arm the draft head beside it")
    t |> run("micro-qwen4exp's trunk: a checkpoint stop inside the hyper-connection window holds the stop's n-gram conv ring") @(t : T?) {
        let path = path_join(models_dir(), MICRO_TRUNK)
        if (!resident_ready(t, path)) return
        var tr <- with_mtp_head_path("") {
            return <- load_model_(path, QuantMode.q8)
        }
        t |> success(moe_gpu_resident_active(), "the whole-model driver armed on the trunk (the load log names any decline)")
        with_dasllama_jobque_() {
            var prompt <- resident_prompt(MICRO_PROMPT)
            var head <- [for (i in range64(MICRO_STOP)); prompt[i]]
            var sb <- create_session(tr, mirror_kv_dtype())
            eval_(tr, sb, head)
            var want <- live_ring(tr)
            var sa <- create_session(tr, mirror_kv_dtype())
            sa.dn_stops <- [MICRO_STOP]
            let pf0 = gpu_resident_prefills_()
            eval_(tr, sa, prompt)
            t |> equal(gpu_resident_prefills_(), pf0 + 1l, "the window chain served the prompt with the stop inside it")
            t |> equal(long_length(sa.dn_captures), 1l, "the stop captured inside the window")
            var whole <- live_ring(tr)
            if (long_length(sa.dn_captures) == 1l) {
                t |> equal(long_length(sa.dn_captures[0].ple_hist), long_length(want), "the capture carries the n-gram ring")
                let bar = 1e-2 * logits_maxabs(want)
                let d = logits_maxdiff(sa.dn_captures[0].ple_hist, want)
                let ctrl = logits_maxdiff(whole, want)
                to_log(LOG_INFO, "micro hc capture at {MICRO_STOP}: the ring {d} off the window ending there (bar {bar}), the whole window's {ctrl}\n")
                t |> success(d <= bar, "the ring captured at {MICRO_STOP} is the one a window ending there leaves ({d} against a bar of {bar})")
                t |> success(ctrl > bar, "control: the ring the whole window leaves lands outside the bar ({ctrl})")
            }
            delete whole
            delete want
            delete sa
            delete sb
            delete head
            delete prompt
        }
        delete tr
    }
}
