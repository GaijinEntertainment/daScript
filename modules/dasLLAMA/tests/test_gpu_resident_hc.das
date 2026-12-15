options gen2
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options persistent_heap   // + explicit deletes below: the model and sessions free before exit
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama_transformer   // umbrella fires each arch [init] registration (qwen4exp)
require dasllama/dasllama   // create_session, moe_gpu_drop_model
require daslib/jobque_boost
require daslib/fio
require dasllama/dasllama_math   // with_dasllama_jobque_ (the engine-standard jobque config)
require dasllama/dasllama_gpu_tier   // moe_gpu_tier_installed / gpu_want_auto: is the tier armed
require dasllama/dasllama_gpu_resident   // moe_gpu_resident_active: did the whole-model driver take the model
require dasllama/dasllama_env   // g_env_vulkan.vk_kv32: the f32 mirror passes the f16 sessions as codec
require dasllama/dasllama_moe   // moe_pick_tape: the CPU arm routes as the device arm did
require dasllama/dasllama_gguf
require _model_tier   // models_dir() + model_available() presence/size-tier gate
require _resident_feed   // feed_logits, feed_steps_within
require _resident_regions   // adopted_row: the continuation cell's adopted checkpoint
require _cpu_gpu_model   // with_cpu_and_gpu_model, the forms: the trunk's block
require _parity_cells   // the parity cells the block's parity knob reaches (`_::`): the trunk's model_specs parity row on its block
require _mtp_cpu_cells   // mtp_flashnext_invariance_cell: the head-pinned CPU form's invariance pair
require _metal_matrix_cells   // the support matrix's qwen4exp row on the served image
require _metal_mtp_cells   // the Metal MTP rail's arms on the served image
require _metal_blob_twin   // metal_overrides_seat: the capture cell's overrides put back
require _scheduler_cells   // capture_stops_leg, counting_prompt: the n-gram capture cell
require _compares   // mismatch_exact, logits_maxdiff: the capture cell's compares
require _scheduler_rig   // sched_replies: the block-drafter cell's streams
require dasllama/dasllama_dflash   // dflash_on_device: the block-drafter cell's pass runs on the device
require dasllama/dasllama_gpu_knee   // nolint:STYLE030,LINT019 — VK_DRAFT_ROWS_AMD: the draft cut the Vulkan cell pins, unused in the darwin world
require dasllama/dasllama_lever   // with_put_back: the cell's pins handed back however it leaves
require ?vulkan dasllama/dasllama_vulkan_common   // set_vk_draft_rows_: the cell's draft cut

// The whole-model resident driver on the hyper-connection carrier (Qwen3.8-Flash-Next UD-IQ4_XS, three shards, the large
// tier, DASLLAMA_GPU=1): the wide residual's mixer seams, the n-gram side input and the deltanet sigmoid out-gate on the
// device, the routed experts on the device where the card holds them (the whole form) and summed on the host between the
// segments of the window chain and of the split token command where it does not (the host form).
// `test_gpu_resident_hc_forms` loads the trunk once on the device and once on the CPU, both with the split head shard
// (Qwen3.8-Flash-Next-GGUF/MTP/mtp-Qwen3.8-Flash-Next-shared-Q8_0.gguf), and skips without the trunk or the head: the
// device half runs the forced feed, the NextN draft, the speculative round and the continuation, and hands the CPU half
// its rows and its expert picks (the decode pick tape; the device's own picks through the pick log in the whole form) -
// the routed experts' top-10 over 4 mixed streams flip a near-tie on kernel-order noise alone, and one flipped expert moves the
// whole row past any bar. Every row's logits within the bar, the one-step-off control past it. The CPU form also runs
// the self-speculative decode's invariance pair (`_mtp_cpu_cells.das`), and the Metal home's head-pinned served image
// the support matrix's qwen4exp row, the scheduler's n-gram capture and the Metal MTP rail's arms.
// `test_gpu_resident_hc_block_rounds` loads the Flash-Next Coder (IQ1_M, two shards) with the same head at two mirror
// regions and attaches the DFlash2 drafter (drafters/Qwen3.8-Flash-Next-DFlash2-GGUF): it skips without the Coder, the
// head or the drafter, off the Vulkan home (`vulkan_home_asked`: the joint round is that tier's) and in a build
// without dasVulkan.

[init]
def private allow_cpu_prefill_intent() {
    allow_cpu_prefill()   // the control arm prefills on the CPU by design
}

//! the routed block's bar (test_gpu_resident_qwen_moe's reading); with the routing pinned the arms read 0.37-0.68 against
//! bars of 1.7-2.6, the control 5.2-12.0 (the RTX 5060 Ti)
let private LOGIT_BAR_REL = 0.20
let private HC_PROMPT = 48l   //! past the pool's 32-row window floor: the prompt's routed rows split between the device and the host
//! the head's wide carry with the routing pinned: the arms read 0.06 against a max of 22 (0.3%), the draft one row back 3.5 (16%)
//! (the RTX 5060 Ti)
let private CARRY_BAR_REL = 0.05
//! the verify rows against the split command's one-row steps on the same lanes (N-column stamps round apart, the two pools split picks apart; the regions files' split bar): rows read 0.05-0.07 of the max logit, carry rows 0.01-0.08, the one-row-off controls 10 bars and more
let private HC_SPLIT_BAR_REL = 0.12
let private SPLIT_CARRY_BAR_REL = 0.10
//! ... and against the CPU chain's one-row steps, that rounding compounding with the rails' own (the regions files' rows-form wide bar): rows read 0.16-0.25 of the max logit (row 1 inherits row 0's), carry rows 0.07-0.17
//! (both on the RTX 5060 Ti)
let private WIDE_BAR_REL = 0.35
let private WIDE_CARRY_BAR_REL = 0.25
let private FN_HEAD = "Qwen3.8-Flash-Next-GGUF/MTP/mtp-Qwen3.8-Flash-Next-shared-Q8_0.gguf"
let private DRAFT_TOKEN = 3000l

struct private Round {
    draft : int64
    dev0, dev1 : array<float>   //! the verify's two logits rows off the device
    devh0, devh1 : array<float>   //! ... and its two wide carry rows
    h0 : array<float>   //! the carry the round drafted from (the prompt's last wide residual)
}

//! what the trunk's device form leaves its CPU form: each cell's device rows, and the expert picks the CPU chain replays - the
//! host's own tape where the host selected (the host form), the picks the device's log landed where the card holds the experts
struct private HcDeviceHalf {
    ran : bool
    whole : bool                  //! the device selected the experts: the tapes are the pick log's
    chain : array<array<float>>   //! the window chain's row, then a row a fed token
    chain_tape : array<int64>
    chain_ran : bool
    round : Round
    round_tape : array<int64>     //! the head's select, then the two rows' selects a layer
    round_ran : bool
    draft : Draft
    draft_h0 : array<float>       //! the carry the draft read: the prompt's last wide residual
    draft_pick : int64
    draft_scored : int64          //! the classifier rows the draft scored
    draft_tape : array<int64>     //! the head's one select
    draft_ran : bool
    ring : array<float>           //! the n-gram conv ring after the continuation
    ring_tape : array<int64>      //! the continuation's two windows' picks as the one window's over the whole prompt
    ring_ran : bool
}

//! a device half's tape opens: the host records where it selects; the whole form's selects land in the pick log
def private tape_open(whole : bool) {
    if (!whole) {
        moe_pick_tape(MoePickTape.record)
    }
}

//! ... and closes: the host's tape copied into `tape`
def private tape_close(whole : bool; var tape : array<int64>) {
    if (!whole) {
        delete tape
        tape <- moe_pick_tape_picks()
        moe_pick_tape(MoePickTape.off)
    }
}

//! one speculative round on the device over `prompt`: the draft, the two-row verify, the accept or the rollback - the counters say
//! every seat served, the accept follows row 0's argmax, and the pick tape records the head's select then the rows' selects a layer
[cold_path]
def private hc_round(t : T?; tr : Model; prompt : array<int64>; whole : bool; var tape : array<int64>) : Round {
    var s <- create_session(tr, mirror_kv_dtype())
    let spec0 = get_mtp_spec()
    set_mtp_spec(true)
    forward_prefill(tr, s, prompt, long_length(prompt), 0l)
    s.n_past = long_length(prompt)
    var r <- Round(h0 <- [for (x in s.mtp_h); x])
    let drafts0 = moe_gpu_resident_drafts()
    let verifies0 = moe_gpu_resident_verifies()
    let rollbacks0 = moe_gpu_resident_rollbacks()
    tape_open(whole)
    let acc = mtp_spec_round(tr, s, DRAFT_TOKEN)
    tape_close(whole, tape)
    if (whole) {   // the head's slot holds the draft's select, a trunk slot the verify's two rows
        t |> success(landed_slot_picks(tr.config.n_layers, 1l, false, tape) && landed_trunk_picks(tr, 2l, false, tape), "the pick log landed the round's selects: the head's, then two rows a routed layer")
    }
    set_mtp_spec(spec0)
    t |> equal(moe_gpu_resident_drafts(), drafts0 + 1l, "the round's draft ran on the device")
    t |> equal(moe_gpu_resident_verifies(), verifies0 + 1l, "the round's verify ran on the device")
    served_every_call(t)
    r.draft = s.mtp_vbatch[1]
    let vocab = tr.config.vocab_size
    let hd = hc_dim(tr.config)
    t |> success(long_length(s.mtp_logits_b) >= 2l * vocab && long_length(s.mtp_hrows) >= 2l * hd, "the verify landed two logits rows and two wide carry rows")
    r.dev0 <- [for (i in range64(vocab)); s.mtp_logits_b[i]]
    r.dev1 <- [for (i in range64(vocab)); s.mtp_logits_b[vocab + i]]
    r.devh0 <- [for (i in range64(hd)); s.mtp_hrows[i]]
    r.devh1 <- [for (i in range64(hd)); s.mtp_hrows[hd + i]]
    t |> equal(moe_gpu_resident_verify_rows(), 2l, "the device verify landed two rows: the token and the draft")
    let a0 = argmax_of(r.dev0)
    let a1 = argmax_of(r.dev1)
    to_log(LOG_INFO, "hc round: draft {r.draft} '{decode_(tr, [r.draft])}', verify row 0 argmax {a0} '{decode_(tr, [a0])}' ({a0 == r.draft ? "accepts" : "rejects"} the draft), row 1 argmax {a1} '{decode_(tr, [a1])}', accepted {acc}, rollbacks {moe_gpu_resident_rollbacks() - rollbacks0}, position {s.n_past}\n")
    t |> equal(acc, a0 == r.draft ? 1l : 0l, "the round accepted the draft exactly where row 0's argmax is the draft")
    t |> equal(moe_gpu_resident_rollbacks() - rollbacks0, a0 == r.draft ? 0l : 1l, "a reject rolled the region back on the device, an accept did not")
    t |> equal(s.n_past, HC_PROMPT + 1l + acc, "the position moved by the token and the accepted draft")
    delete s
    return <- r
}

struct private LaneSteps {
    l0, l1 : array<float>   //! the two tokens' logits, a one-row step each
    h0, h1 : array<float>   //! ... and the wide carry after each
    seen : int64   //! the selects the two lanes replayed
}

//! the round's two tokens as one-row steps on its pick lanes (row 0's lane, then row 1's): `carry_split` reads the split step's landed
//! carry (`mtp_h`), else the CPU chain's wide residual
[cold_path]
def private lane_steps(tr : Model; var s : Session; tok0, tok1, k : int64; carry_split : bool) : LaneSteps {
    var r : LaneSteps
    moe_pick_tape_lane(1l, 2l, k)
    forward(tr, s, tok0, HC_PROMPT)
    r.seen = moe_pick_tape_stats().seen
    r.l0 <- [for (x in s.logits); x]
    r.h0 <- [for (x in (carry_split ? s.mtp_h : s.hc_res)); x]
    moe_pick_tape_lane(2l, 2l, k)
    forward(tr, s, tok1, HC_PROMPT + 1l)
    r.seen += moe_pick_tape_stats().seen
    moe_pick_tape(MoePickTape.off)
    r.l1 <- [for (x in s.logits); x]
    r.h1 <- [for (x in (carry_split ? s.mtp_h : s.hc_res)); x]
    let a0 = argmax_of(r.l0)
    let a1 = argmax_of(r.l1)
    to_log(LOG_INFO, "hc lane steps ({carry_split ? "the split command" : "the CPU chain"}): row 0 argmax {a0} '{decode_(tr, [a0])}', row 1 argmax {a1} '{decode_(tr, [a1])}'\n")
    return <- r
}

//! one speculative round on the device (the draft, the two-row verify, the accept or the rollback): its two rows and wide carry rows
//! against the split command's one-row steps and the CPU's on the round's pick lanes, the other row as each row's control
//! the speculative round's device half: the round on the device, its rows and its picks kept; where the host selects, the two
//! verify rows against the split command's one-row steps on the round's pick lanes too
def private hc_round_device(t : T?; tr : Model; var d : HcDeviceHalf) {
    let home_rows = rdec_home_nrow_max()
    let home_slots = rdec_home_routed_slots()
    t |> equal(rdec_token_n_rows(), min(home_rows, home_slots / 10l), "the N-row command steps the {gpu_home()} home's {home_rows} rows where the routed slot planes hold their ten picks a row: {home_slots} slots (the GPU home, by DASLLAMA_CUDA={g_env_gpu.cuda ? 1 : 0} or set_gpu_home, sets both counts)")
    let tape_before = moe_pick_tape_mode()
    var prompt <- resident_prompt(HC_PROMPT)
    d.round <- hc_round(t, tr, prompt, d.whole, d.round_tape)
    let k = tr.config.n_expert_used
    let nl = tr.config.n_layers
    t |> equal(long_length(d.round_tape), (1l + 2l * nl) * k, "the round left its picks: the head's select, then the two rows' selects a layer")
    if (d.whole) {
        to_log(LOG_INFO, "hc round: the device selects its experts - the round's rows are held to the CPU's one-row steps on its landed picks\n")
    } else {
        let heat = g_env_gpu.gpu_heat ?? HOT_SLOTS_AUTO
        var sd <- create_session(tr, mirror_kv_dtype())
        let spec1 = get_mtp_spec()
        set_mtp_spec(true)   // the split steps land the carry
        forward_prefill(tr, sd, prompt, long_length(prompt), 0l)
        sd.n_past = long_length(prompt)
        var ds <- lane_steps(tr, sd, DRAFT_TOKEN, d.round.draft, k, true)
        set_mtp_spec(spec1)
        delete sd
        t |> equal(ds.seen, 2l * nl, "the two split steps replayed the rows' lanes, a select a routed layer each")
        row_within_ctrl(t, "hc verify row 0 against the split command's one-row step, picks alike (DASLLAMA_GPU_HEAT {heat})", d.round.dev0, ds.l0, ds.l1, HC_SPLIT_BAR_REL, "(the split step of row 1 as the control)")
        row_within_ctrl(t, "hc verify row 1 against the split command's one-row step, picks alike (DASLLAMA_GPU_HEAT {heat})", d.round.dev1, ds.l1, ds.l0, HC_SPLIT_BAR_REL, "(the split step of row 0 as the control)")
        row_within_ctrl(t, "hc verify carry row 0 against the split command's one-row step, picks alike (DASLLAMA_GPU_HEAT {heat})", d.round.devh0, ds.h0, ds.h1, SPLIT_CARRY_BAR_REL, "(the split step's carry of row 1 as the control)")
        row_within_ctrl(t, "hc verify carry row 1 against the split command's one-row step, picks alike (DASLLAMA_GPU_HEAT {heat})", d.round.devh1, ds.h1, ds.h0, SPLIT_CARRY_BAR_REL, "(the split step's carry of row 0 as the control)")
        delete ds
    }
    delete prompt
    t |> equal(int(moe_pick_tape_mode().mode), int(tape_before.mode), "the pick tape is back at the mode the cell found")
    d.round_ran = true
}

//! ... and its CPU half on sessions of `kv`: the CPU draft and the two tokens' one-row steps on the round's pick lanes, against
//! the round's two verify rows and wide carry rows
def private hc_round_cpu(t : T?; tr : Model; d : HcDeviceHalf; kv : KVDtype) {
    let k = tr.config.n_expert_used
    let nl = tr.config.n_layers
    var prompt <- resident_prompt(HC_PROMPT)
    var sc <- create_session(tr, kv)
    forward_prefill(tr, sc, prompt, long_length(prompt), 0l)
    sc.n_past = long_length(prompt)
    var cpu_draft : Draft
    var cs : LaneSteps
    var tape_d = (seen = 0l, miss = 0l)
    with_put_back($ {
        moe_pick_tape(MoePickTape.off)
    }) {
        moe_pick_tape_replay_from(d.round_tape)
        moe_pick_tape_lane(0l, 1l, k)
        delete cpu_draft
        cpu_draft <- draft_from(tr, sc, DRAFT_TOKEN, HC_PROMPT - 1l, d.round.h0)
        tape_d = moe_pick_tape_stats()
        delete cs
        cs <- lane_steps(tr, sc, DRAFT_TOKEN, d.round.draft, k, false)
    }
    t |> equal(tape_d.seen + cs.seen, 1l + 2l * nl, "the CPU draft and the two token steps replayed the round's selects, a lane each")
    let cpu_a = argmax_of(cpu_draft.logits)
    to_log(LOG_INFO, "hc round: the CPU draft's argmax {cpu_a} '{decode_(tr, [cpu_a])}' against the device's draft {d.round.draft} '{decode_(tr, [d.round.draft])}'; tape: {tape_d.seen + cs.seen} selects replayed\n")
    row_within_ctrl(t, "hc verify row 1 logits against the CPU's one-row step", d.round.dev1, cs.l1, cs.l0, WIDE_BAR_REL, "(the CPU's row 0 as the control)")
    row_within_ctrl(t, "hc verify row 0 logits against the CPU's one-row step", d.round.dev0, cs.l0, cs.l1, WIDE_BAR_REL, "(the CPU's row 1 as the control)")
    row_within_ctrl(t, "hc verify wide carry row 0 against the CPU's one-row step", d.round.devh0, cs.h0, cs.h1, WIDE_CARRY_BAR_REL, "(the CPU's carry row 1 as the control)")
    row_within_ctrl(t, "hc verify wide carry row 1 against the CPU's one-row step", d.round.devh1, cs.h1, cs.h0, WIDE_CARRY_BAR_REL, "(the CPU's carry row 0 as the control)")
    delete cs
    delete cpu_draft
    delete sc
    delete prompt
}

//! the NextN head on the hyper-connection chain, its device half: one draft through the resident head, its logits, carry and
//! pick kept with the carry it read and the head's one select
def private hc_draft_device(t : T?; tr : Model; var d : HcDeviceHalf) {
    t |> success(!mtp_head_path_pin().set, "the head pin is cleared for the process after the load")
    t |> equal(tr.config.n_layer_nextn, 1l, "the split head attached")
    let tape_before = moe_pick_tape_mode()
    var prompt <- resident_prompt(HC_PROMPT)
    var s <- create_session(tr, mirror_kv_dtype())
    let spec0 = get_mtp_spec()
    set_mtp_spec(true)
    forward_prefill(tr, s, prompt, long_length(prompt), 0l)
    s.n_past = long_length(prompt)
    set_mtp_spec(spec0)
    t |> equal(s.mtp_h_pos1, HC_PROMPT, "the window chain landed the wide carry at the prompt's end")
    d.draft_h0 <- [for (x in s.mtp_h); x]
    t |> equal(long_length(d.draft_h0), hc_dim(tr.config), "the carry is the wide residual")
    let row = HC_PROMPT - 1l
    let drafts0 = moe_gpu_resident_drafts()
    tape_open(d.whole)
    d.draft <- draft_from(tr, s, DRAFT_TOKEN, row, d.draft_h0)
    tape_close(d.whole, d.draft_tape)
    if (d.whole) {
        t |> success(landed_slot_picks(tr.config.n_layers, 1l, false, d.draft_tape), "the head's slot of the pick log landed the draft's select")
    }
    t |> equal(long_length(d.draft_tape), tr.config.n_expert_used, "the draft left the head's one select")
    t |> equal(moe_gpu_resident_drafts(), drafts0 + 1l, "the resident head drafted on the chain")
    t |> equal(s.mtp_h_pos1, 0l, "the draft's carry is the head's own: its watermark stays 0")
    served_every_call(t)
    d.draft_pick = moe_gpu_resident_draft_pick()
    d.draft_scored = home_draft_rows(long_length(d.draft.logits))
    t |> equal(d.draft_pick, argmax_of(d.draft.logits), "the device pick is the argmax of the logits it landed")
    t |> equal(scored_past(d.draft.logits, d.draft_scored), 0l, "the device scored no row past its {d.draft_scored} ({home_draft_rows_label()}): each holds the undrafted mark")
    t |> equal(int(moe_pick_tape_mode().mode), int(tape_before.mode), "the pick tape is back at the mode the cell found")
    delete s
    delete prompt
    d.draft_ran = true
}

//! ... and its CPU half on sessions of `kv`: forward_mtp over the device's carry and the head's own select, the draft one row
//! back the control
def private hc_draft_cpu(t : T?; tr : Model; d : HcDeviceHalf; kv : KVDtype) {
    var prompt <- resident_prompt(HC_PROMPT)
    var s <- create_session(tr, kv)
    let spec0 = get_mtp_spec()
    set_mtp_spec(true)   // the prompt warms the head's rows
    forward_prefill(tr, s, prompt, long_length(prompt), 0l)
    s.n_past = long_length(prompt)
    set_mtp_spec(spec0)
    let row = HC_PROMPT - 1l
    var cpu, one_row_back : Draft
    var tape = (seen = 0l, miss = 0l)
    with_put_back($ {
        moe_pick_tape(MoePickTape.off)
    }) {
        moe_pick_tape_replay_from(d.draft_tape)
        delete cpu
        cpu <- draft_from(tr, s, DRAFT_TOKEN, row, d.draft_h0)
        tape = moe_pick_tape_stats()
        moe_pick_tape(MoePickTape.off)
        delete one_row_back
        one_row_back <- draft_from(tr, s, prompt[row], row - 1l, d.draft_h0)
    }
    let ag = argmax_of(d.draft.logits)
    let ac = argmax_of(cpu.logits)
    to_log(LOG_INFO, "hc draft (row {row}, token {DRAFT_TOKEN}): argmax cpu {ac} ({cpu.logits[ac]}), resident {ag} ({d.draft.logits[ag]}), device pick {d.draft_pick}; tape: {tape.seen} selects replayed, {tape.miss} picks off the CPU's own\n")
    t |> equal(tape.seen, 1l, "the CPU head replayed the device head's one select")
    var dev <- lead_rows(d.draft.logits, d.draft_scored)
    var want <- lead_rows(cpu.logits, d.draft_scored)
    var back <- lead_rows(one_row_back.logits, d.draft_scored)
    row_within_ctrl(t, "hc draft logits over the {d.draft_scored} rows the draft scored", dev, want, back, LOGIT_BAR_REL, "(the CPU draft one row back as the control)")
    row_within_ctrl(t, "hc draft wide carry", d.draft.h, cpu.h, one_row_back.h, CARRY_BAR_REL, "(the CPU draft one row back as the control)")
    pick_agrees(t, tr, "hc draft (row {row}, token {DRAFT_TOKEN})", d.draft_pick, cpu.logits, LOGIT_BAR_REL)
    delete dev
    delete want
    delete back
    delete cpu
    delete one_row_back
    delete s
    delete prompt
}

//! the window chain and the token command, their device half: the prompt's row and a row a fed token, with every select's picks
def private hc_chain_device(t : T?; tr : Model; var d : HcDeviceHalf) {
    t |> success(tr.config.hyper_conn && tr.config.n_expert > 0l && tr.config.dn_z_sigmoid, "the carrier is the hyper-connection MoE with the sigmoid out-gate the chain exists for")
    var prompt <- resident_prompt(HC_PROMPT)
    var toks <- resident_feed(6l)
    let n = long_length(prompt)
    let vocab = tr.config.vocab_size
    let served0 = gpu_resident_prefills_()
    var sg <- create_session(tr, mirror_kv_dtype())
    var landed = true
    tape_open(d.whole)
    forward_prefill(tr, sg, prompt, n, 0l)
    d.chain |> emplace <| logits_of(sg, vocab)
    if (d.whole) {
        landed &&= landed_trunk_picks(tr, n, true, d.chain_tape)
    }
    d.chain |> reserve(long_length(toks) + 1l)
    for (st in range64(long_length(toks))) {
        forward(tr, sg, toks[st], n + st)
        d.chain |> emplace <| logits_of(sg, vocab)
        if (d.whole) {
            landed &&= landed_trunk_picks(tr, 1l, false, d.chain_tape)
        }
    }
    tape_close(d.whole, d.chain_tape)
    t |> success(landed, "every routed layer's slot of the pick log landed its rows' picks")
    t |> equal(long_length(d.chain_tape), (n + long_length(toks)) * tr.config.n_layers * tr.config.n_expert_used, "the feed left a pick set a select: the prompt's rows and the tokens' over every routed layer")
    t |> success(moe_gpu_resident_active(), "the whole-model driver stayed armed through the run")
    t |> equal(gpu_resident_prefills_(), served0 + 1l, "the window chain served the prompt (its hyper-connection form)")
    served_every_call(t)
    let hot = gpu_resident_hot_stats()
    let slots = gpu_resident_hot_slots()
    to_log(LOG_INFO, "hot expert pool: {slots} slots a layer, {hot.uploads} experts uploaded, {hot.hits} of {hot.picks} decode picks and {hot.window_hits} of {hot.window_rows} window slot rows served on the device\n")
    if (slots > 0l) {
        let knob = "gpu_resident_hot_slots() = {slots}, DASLLAMA_GPU_HEAT = {g_env_gpu.gpu_heat ?? HOT_SLOTS_AUTO} (-1 = unset, the plan's own count)"
        t |> equal(hot.picks, long_length(toks) * tr.config.n_layers * tr.config.n_expert_used, "every routed layer took the pool, and every decode pick went through it ({knob})")
        t |> success(hot.uploads > 0l && hot.hits > 0l && hot.hits < hot.picks, "the prompt's picks filled the pool, the device served some of the steps' picks and the host the rest ({knob})")
        t |> equal(hot.window_rows, n * tr.config.n_layers * tr.config.n_expert_used, "the tier's expert chain took every routed layer's window ({knob})")
        t |> success(hot.window_hits > 0l && hot.window_hits < hot.window_rows, "the device served some of the window's slot rows through the expert tiles and the host the rest ({knob})")
    }
    delete sg
    delete toks
    delete prompt
    d.chain_ran = true
}

//! ... and their CPU half on sessions of `kv`: the CPU chain over the same feed replaying those picks, every row within the routed bar
def private hc_chain_cpu(t : T?; tr : Model; d : HcDeviceHalf; kv : KVDtype) {
    var prompt <- resident_prompt(HC_PROMPT)
    var toks <- resident_feed(6l)
    var sc <- create_session(tr, kv)
    var cpu : array<array<float>>
    var tape = (seen = 0l, miss = 0l)
    with_put_back($ {
        moe_pick_tape(MoePickTape.off)
    }) {
        moe_pick_tape_replay_from(d.chain_tape)   // the compare reads the seams, not the near-ties
        delete cpu
        cpu <- feed_logits(tr, sc, prompt, toks)
        tape = moe_pick_tape_stats()
    }
    delete sc
    t |> equal(tape.seen, (long_length(prompt) + long_length(toks)) * tr.config.n_layers, "every CPU select replayed one of the device half's selects (the arms route in the same order, the prompt's rows then a token a step)")
    to_log(LOG_INFO, "pick tape: the CPU chain's own top-k left {tape.miss} picks off the device half's ({tape.seen} selects replayed)\n")
    feed_steps_within(t, tr, "", long_length(prompt), d.chain, cpu, toks, LOGIT_BAR_REL, d.whole ? "the token command" : "the split command")
    delete cpu
    delete toks
    delete prompt
}

//! a two-token prompt on the hyper-connection chain takes the window chain, on the one-region form `tr`: the token command's
//! peel declines the wide residual
def private hc_short_window_cell(t : T?; tr : Model) {
    t |> success(moe_gpu_resident_active(), "the whole-model driver armed on the trunk (the load log names any decline)")
    assert_short_window_takes_chain(t, tr, "a hyper-connection chain")
}

//! the trunk's context: the sessions' and the mirror's
let private HC_CTX = 2048l
//! the served image's cells' context past the indexer's: the n-gram capture cell's one window
let private HC_METAL_CTX = 1024l

//! On the head-pinned served image in device mode, speculation off:
//! four stops, each ending a window, attach and continue as a fresh
//! prefill, and the side input the region keeps at a stop is the same
//! whichever windows led to it; the overrides and the speculation knob
//! put back as found
def private hc_capture_stops_cell(t : T?; var m : Model) {
    unsafe {   //! the cell reads the block's model by reference
        let title = ("Metal prefill: the four stops each end a window on the n-gram side-input " +
            "carrier in device mode, each attaches and continues as a fresh prefill does (needs " +
            "Qwen3.8-Flash-Next, --category flash-next)")
        t |> run(title) @capture(& m)(t : T ?) {
            static_if (typeinfo builtin_module_exists(das_metal)) {
                return if (!jit_only(t) || !family_on(t, "qwen4exp") || !arm_on(t, "fam-qwen4exp"))
                let spec0 = get_mtp_spec()
                set_mtp_spec(false)
                with_ctx_cut(m, HC_METAL_CTX) {
                    hc_capture_stops_legs(t, m)
                }
                set_mtp_spec(spec0)
            }
        }
    }
}

//! the capture cell's legs under the Metal overrides, the seat put
//! back after them
def private hc_capture_stops_legs(t : T?; m : Model) {   // nolint:LINT012,LINT019 - das_metal half
    static_if (typeinfo builtin_module_exists(das_metal)) {
        t |> success(m.metal_blob && m.config.hyper_conn && has_ple_ngram(m.config),
            ("the served image is the metal-blob hyper-connection carrier with the n-gram " +
            "side input"))
        let seat = metal_overrides_seat()
        with_dasllama_jobque() {
            t |> success(select_prefill_override("metal"), "the Metal prefill override registered")
            t |> success(select_decode_override("metal"), "the Metal decode override registered")
            var inscope prompt <- counting_prompt(m, 60)
            let np = long_length(prompt)
            t |> success(np > 220l,
                "the prompt holds every stop with room past the last ({np} tokens)")
            let stops <- [48l, 96l, 160l, np - 1l]
            var inscope cap <- capture_stops_leg(t, m, prompt, stops, HC_METAL_CTX,
                "ngram, a first window of {stops[0]} rows", [device = true])
            //! a device-home stream's window ends at a stop alone: another
            //! first stop is another pair of windows under the second
            let early <- [32l, stops[1], stops[2], stops[3]]
            var inscope live <- capture_stops_leg(t, m, prompt, early, HC_METAL_CTX,
                "ngram, a first window of {early[0]} rows", [device = true])
            //! the n-gram side input at the second stop - the last
            //! tokens and the conv history the pre-step reads - as the
            //! region keeps it at a window's end, whichever two windows
            //! led there: the tokens bit for bit, the history within a hundredth of
            //! its largest magnitude, the first stop's history outside
            //! that bar the control. The CPU legs of
            //! `test_scheduler_capture_stops` hold a capture inside a
            //! window to the state a window ending there leaves.
            let at = stops[1]
            t |> success(!empty(live[1].ple_prev) && !empty(live[1].ple_hist),
                "ngram: stop {at} carries the side input")
            t |> equal(mismatch_exact(cap[1].ple_prev, live[1].ple_prev), 0,
                ("ngram: the last tokens captured at stop {at} are the ones a window ending " +
                "there leaves ({cap[1].ple_prev} against {live[1].ple_prev})"))
            let bar = 1e-2 * logits_maxabs(live[1].ple_hist)
            let hd = logits_maxdiff(cap[1].ple_hist, live[1].ple_hist)
            let hc = logits_maxdiff(cap[0].ple_hist, live[1].ple_hist)
            t |> success(hd <= bar, ("ngram: the side input's conv history captured at stop " +
                "{at} is the one a window ending there leaves ({hd} against a bar of {bar})"))
            t |> success(hc > bar,
                ("ngram: control - stop {stops[0]}'s side-input history lands outside the " +
                "bar ({hc})"))
            let state_d = logits_maxdiff(cap[1].state, live[1].state)
            let state_c = logits_maxdiff(cap[0].state, live[1].state)
            to_log(LOG_INFO, ("ngram: stop {at}'s history, captured against a window's end: " +
                "{hd} (stop {stops[0]}'s: {hc}, the bar {bar}); its state: {state_d} (stop " +
                "{stops[0]}'s: {state_c}, magnitude {logits_maxabs(live[1].state)})\n"))
        }
        restore_metal_overrides(seat)
    }
}

//! the head-pinned served image's cells: the indexer's codec walks at
//! the form's context, then at the capture cell's the support matrix's
//! row and the n-gram capture, then the MTP rail's arms, whose
//! half-crown cell shuts the drivers down
def private hc_metal_cells(t : T?; var m : Model; form : ModelForm) {
    var why = ""
    t |> equal(kv_codec_served(m.config, KVDtype.automatic, why), default_kv_dtype_(), "Flash-Next: an unnamed codec keeps the box's default on the Metal home - the model was not trained under nvfp4")
    with_ctx_cut(m, QSA_CODEC_CTX) {
        //! tq4 is the block codec this carrier is checked under: it was not trained for nvfp4
        qsa_codec_metal(t, m, "Flash-Next", [KVDtype.f16, KVDtype.q8_0, KVDtype.tq4], KVDtype.tq4)
        qsa_pool_metal(t, m, "Flash-Next", KVDtype.tq4)
        mtp_deep_codec_metal(t, m, "Flash-Next", 760, KVDtype.tq4)
    }
    with_ctx_cut(m, HC_METAL_CTX) {
        matrix_qwen4exp_metal(t, m, form)
        hc_capture_stops_cell(t, m)
        mtp_parity_metal(t, m, form, mtp_parity_qwen38_flash_next())
    }
}

// A prompt continued on the whole-model driver: its second half as a continuation window from the first half's position, and
// the same second half from a checkpoint a fresh session adopts after the first session stepped past it (`adopted_row`: the
// recurrent state and the n-gram conv ring ride the checkpoint row; the pre-step's id window comes from the tokens) - each
// against the whole prompt through one window at the wide bar (the pool's fill and the meet's split flip a near-tie expert run
// to run), its n-gram conv ring after the continuation row for row against the CPU chain's, a zeroed ring the control. Skips: no
// file, no armed tier, DASLLAMA_VK_KV32=1 (the f32 mirror passes every f16 session as codec).


let private FN_DRAFTER = "drafters/Qwen3.8-Flash-Next-DFlash2-GGUF/Qwen3.8-Flash-Next-DFlash2-Q8_0.gguf"
let private BLOCK_TOKENS = 32l       //! a stream's reply under the block drafter's rounds
let private BLOCK_HARSH_CUT = 64l    //! a draft cut under the space's id: the count's digits and commas sit under it, the space between them past it, so its blocks land fewer drafts

//! one stream's leg of the block-drafter cell under the draft cut `cut` (0 = off): the count's reply under the rounds is the
//! plain reply `plain` token for token; the drafts its verifies accepted back
def private block_rounds_leg(t : T?; tr : Model; prompt, plain : array<int64>; cut : int64; tag : string) : int64 {
    var accepted : int64
    static_if (typeinfo builtin_module_exists(vulkan)) {
        set_vk_draft_rows_(cut)
        var one : array<array<int64>>
        one |> push_clone(prompt)
        let v0 = moe_gpu_resident_verifies()
        var got <- sched_replies(tr, one, BLOCK_TOKENS, mirror_kv_dtype(), true)
        served_every_call(t)
        to_log(LOG_INFO, "hc block rounds, {tag}: {got.accepted} of {got.drafted} drafts accepted, {moe_gpu_resident_verifies() - v0} verifies\n")
        t |> success(moe_gpu_resident_verifies() > v0, "{tag}: the rounds' verifies ran on the resident driver")
        to_log(LOG_INFO, "hc block rounds, {tag}, plain: {eyeball_text(tr, plain)}\nhc block rounds, {tag}, drafted: {eyeball_text(tr, got.ids[0])}\n")
        t |> success(ids_equal(got.ids[0], plain), "{tag}: the reply under the block drafter's rounds is the plain reply token for token: {got.ids[0]} against {plain}")
        t |> success(got.drafted > 0l, "{tag}: the rounds drafted ({got.drafted})")
        accepted = got.accepted
        delete got
        delete one
    }
    return accepted
}

//! the block drafter's rounds on the Coder's form `tr`: one stream under three draft cuts, then two streams' blocks in one verify
def private block_rounds_cell(t : T?; var tr : Model) {
    unsafe {   // the cell captures the block's model by reference
        t |> run("the Flash-Next Coder + its DFlash2 drafter on the chain: one stream's rounds against the plain reply under three draft cuts, then two streams' blocks in one verify") @capture(& tr)(t : T ?) {
            static_if (typeinfo builtin_module_exists(vulkan)) {
                let rows_pin = vk_draft_rows_()
                let spec0 = get_mtp_spec()
                set_mtp_spec(true)   // the rounds' verify lands its rows on the device only under the speculative knob
                with_put_back($ {
                    set_mtp_spec(spec0)
                    set_vk_draft_rows_(rows_pin)
                    detach_block_drafter()
                }) {
                    t |> success(moe_gpu_resident_active(), "the whole-model driver armed on the Coder at two mirror regions (the load log names any decline)")
                    t |> equal(gpu_resident_host_layers(), 0l, "the card holds the Coder's routed experts whole: the chain serves several streams' rows in one command")
                    with_dasllama_jobque_() {
                        var pa <- counting_prompt(tr, 20)
                        var pb <- counting_prompt(tr, 33)
                        var only_a, only_b, both : array<array<int64>>
                        only_a |> push_clone(pa)
                        only_b |> push_clone(pb)
                        both |> push_clone(pa)
                        both |> push_clone(pb)
                        let verifies0 = moe_gpu_resident_verifies()
                        var plain <- sched_replies(tr, only_a, BLOCK_TOKENS, mirror_kv_dtype(), false)
                        t |> equal(long_length(plain.ids[0]), BLOCK_TOKENS, "the plain stream emitted its tokens")
                        t |> equal(moe_gpu_resident_verifies(), verifies0, "control: the plain reply runs no verify")
                        let why = attach_block_drafter(tr, path_join(models_dir(), FN_DRAFTER))
                        t |> equal(why, "", "the drafter attaches")
                        if (empty(why)) {
                            t |> success(dflash_on_device(), "the drafter's pass runs on the device")
                            t |> success(VK_DRAFT_ROWS_AMD == 98_304l && BLOCK_HARSH_CUT == 64l, "the rule's cut is 98,304 rows and the harsh one 64 ({VK_DRAFT_ROWS_AMD}, {BLOCK_HARSH_CUT})")
                            let off = block_rounds_leg(t, tr, pa, plain.ids[0], 0l, "the cut off")
                            let rule = block_rounds_leg(t, tr, pa, plain.ids[0], VK_DRAFT_ROWS_AMD, "the cut at {VK_DRAFT_ROWS_AMD} rows")
                            let harsh = block_rounds_leg(t, tr, pa, plain.ids[0], BLOCK_HARSH_CUT, "the cut at {BLOCK_HARSH_CUT} rows")
                            t |> success(off > 0l && rule > 0l, "the count's drafts land with the cut off ({off}) and at the rule's rows ({rule})")
                            t |> success(harsh < off, "control: a cut the count's tokens sit past lands fewer drafts ({harsh} against {off}) - the pass scores the cut's rows alone")
                            set_vk_draft_rows_(rows_pin)   // the streams' leg runs at the device's own cut
                            t |> equal(rdec_tick_streams(), 2l, "the tier's rounds carry two streams on the armed chain")
                            let joint0 = moe_gpu_resident_joint_verifies()
                            var ref_a <- sched_replies(tr, only_a, BLOCK_TOKENS, mirror_kv_dtype(), true)
                            var ref_b <- sched_replies(tr, only_b, BLOCK_TOKENS, mirror_kv_dtype(), true)
                            t |> equal(moe_gpu_resident_joint_verifies(), joint0, "control: a lone stream's rounds join nothing")
                            var got <- sched_replies(tr, both, BLOCK_TOKENS, mirror_kv_dtype(), true)
                            served_every_call(t)
                            to_log(LOG_INFO, "hc block rounds, two streams: {moe_gpu_resident_joint_verifies() - joint0} joint verifies, {got.accepted} of {got.drafted} drafts accepted\n")
                            t |> success(moe_gpu_resident_joint_verifies() > joint0, "the two streams' blocks verified in one command ({moe_gpu_resident_joint_verifies() - joint0} joint verifies)")
                            t |> success(got.accepted > 0l, "the joint rounds' drafts land ({got.accepted} of {got.drafted})")
                            to_log(LOG_INFO, "hc block rounds, stream A alone: {eyeball_text(tr, ref_a.ids[0])}\nhc block rounds, stream A beside B: {eyeball_text(tr, got.ids[0])}\n")
                            to_log(LOG_INFO, "hc block rounds, stream B alone: {eyeball_text(tr, ref_b.ids[0])}\nhc block rounds, stream B beside A: {eyeball_text(tr, got.ids[1])}\n")
                            t |> success(ids_equal(got.ids[0], ref_a.ids[0]), "stream A beside B emits what it emits under its own rounds: {got.ids[0]} against {ref_a.ids[0]}")
                            t |> success(ids_equal(got.ids[1], ref_b.ids[0]), "stream B beside A emits what it emits under its own rounds: {got.ids[1]} against {ref_b.ids[0]}")
                            delete got
                            delete ref_a
                            delete ref_b
                        }
                        delete plain
                        delete only_a
                        delete only_b
                        delete both
                        delete pa
                        delete pb
                    }
                }
            } else {
                t |> skip("dasVulkan not present")
            }
        }
    }
}

[test(description = "On the Flash-Next Coder with its routed experts on the device and its DFlash2 drafter attached, at two mirror regions on the Vulkan home: a count's greedy reply under the block drafter's rounds is the plain reply token for token with the draft cut off, at the AMD rule's 98,304 rows and at a harsh 64 rows, drafts accepted with the cut off and fewer at the harsh cut; and two greedy streams whose blocks verify in one command emit what each emits under its own rounds, the joint verify served")]
def test_gpu_resident_hc_block_rounds(t : T?) {
    return if (!family_on(t, "qwen35") || !model_available(t, path_join(models_dir(), FN_HEAD)) || !model_available(t, path_join(models_dir(), FN_DRAFTER)) || !vulkan_home_asked(t, "the joint round of a block drafter's streams is the Vulkan tier's"))
    // the head rides the load and the drafter's whole round is asked for before it, as a server's --drafter asks
    with_cpu_and_gpu_model(t, "llm", "Qwen3.8-Flash-Next-GSQ-RCO-Coder-Uncen-IQ1_M-GGUF/Qwen3.8-Flash-Next-GSQ-RCO-Coder-Uncen-IQ1_M-00001-of-00002.gguf", HC_CTX, [device_form(regions = 2l, mtp_head = FN_HEAD, block_rounds = true)], false) $(var m, _form) {
        block_rounds_cell(t, m)
    }
}

let private ROUTED_WIDE_BAR_REL = 0.5   //! a routed carrier's device run against itself reads up to 20%: the bar holds the routing flips, the ring compare carries the teeth
let private RING_BAR_REL = 0.02         //! the device's n-gram ring against the CPU chain's: the window's rows and the side rows rounded once each
let private HALF = 48l                  //! past the hot pool's 32-row window floor on a routed carrier

//! two windows' picks, a layer after a layer each, as the one window's over both: a layer's rows of the first, then of the second
def private windows_as_one(a, b : array<int64>; layers : int64) : array<int64> {
    let na = long_length(a) / layers
    let nb = long_length(b) / layers
    var out : array<int64>
    out |> reserve(long_length(a) + long_length(b))
    for (l in range64(layers)) {
        for (i in range64(na)) {
            out |> push(a[l * na + i])
        }
        for (i in range64(nb)) {
            out |> push(b[l * nb + i])
        }
    }
    return <- out
}

//! the continuations' device half: in place and from an adopted checkpoint against the whole prompt through one window, and the
//! n-gram conv ring after the continuation kept for the CPU half
def private hc_continuation_device(t : T?; tr : Model; var d : HcDeviceHalf) {
    t |> success(tr.config.hyper_conn && has_ple_ngram(tr.config), "the carrier is the hyper-connection model with the n-gram side input the continuation hands off")
    var prompt <- resident_prompt(2l * HALF)
    var first <- [for (i in range64(HALF)); prompt[i]]
    var rest <- [for (i in range64(HALF, 2l * HALF)); prompt[i]]
    let served0 = gpu_resident_prefills_()
    var whole <- prefill_row(tr, prompt, 2l * HALF, mirror_kv_dtype())
    var sc <- create_session(tr, mirror_kv_dtype())
    var first_tape, rest_tape : array<int64>
    var landed = true
    tape_open(d.whole)
    forward_prefill(tr, sc, first, HALF, 0l)
    if (d.whole) {
        landed &&= landed_trunk_picks(tr, HALF, true, first_tape)
    }
    sc.n_past = HALF
    forward_prefill(tr, sc, rest, HALF, HALF)
    if (d.whole) {
        landed &&= landed_trunk_picks(tr, HALF, true, rest_tape)
    } else {   // the host's tape holds the first window's selects, then the second's
        var both : array<int64>
        tape_close(false, both)
        let half_len = long_length(both) / 2l
        delete first_tape
        first_tape <- [for (i in range64(half_len)); both[i]]
        delete rest_tape
        rest_tape <- [for (i in range64(half_len, long_length(both))); both[i]]
        delete both
    }
    t |> success(landed, "every routed layer's slot of the pick log landed each window's picks")
    d.ring_tape <- windows_as_one(first_tape, rest_tape, tr.config.n_layers)
    t |> equal(long_length(d.ring_tape), 2l * HALF * tr.config.n_layers * tr.config.n_expert_used, "the two windows left a pick set a row of every routed layer")
    delete first_tape
    delete rest_tape
    t |> equal(gpu_resident_prefills_(), served0 + 3l, "the window chain served every prefill: the whole prompt, the first half and its continuation (none passed to the CPU rails)")
    served_every_call(t)
    var cont <- [for (x in sc.logits); x]
    var into : DnSnapshot
    var snap <- gpu_device_kv_snapshot(sc, 2l * HALF, into)
    t |> equal(snap.pos, 2l * HALF, "the device's snapshot stands at the continuation's end")
    d.ring := snap.ple_hist
    delete snap
    delete sc
    var adopted <- adopted_row(t, tr, prompt, HALF)
    let wide = row_bar(whole, ROUTED_WIDE_BAR_REL)
    row_within_say(t, tr, "the continuation from the first half's position against the whole prompt", cont, whole, wide)
    row_within_say(t, tr, "the continuation from the adopted checkpoint against the whole prompt", adopted, whole, wide)
    row_within_say(t, tr, "the continuation from the adopted checkpoint against the one continued in place", adopted, cont, wide)
    delete adopted
    delete cont
    delete whole
    delete rest
    delete first
    delete prompt
    d.ring_ran = true
}

//! ... and the ring's teeth on sessions of `kv`: the CPU chain's ring over the same prompt under the continuation's picks, a zeroed
//! ring the control
def private hc_continuation_cpu(t : T?; tr : Model; d : HcDeviceHalf; kv : KVDtype) {
    var prompt <- resident_prompt(2l * HALF)
    var sh <- create_session(tr, kv)
    var tape = (seen = 0l, miss = 0l)
    with_put_back($ {
        moe_pick_tape(MoePickTape.off)
    }) {
        moe_pick_tape_replay_from(d.ring_tape)
        forward_prefill(tr, sh, prompt, 2l * HALF, 0l)
        tape = moe_pick_tape_stats()
    }
    t |> equal(tape.seen, 2l * HALF * tr.config.n_layers, "the CPU chain's window replayed the continuation's selects, a row of every routed layer")
    to_log(LOG_INFO, "hc continuation: the CPU chain's own top-k left {tape.miss} picks off the device's ({tape.seen} selects replayed)\n")
    t |> equal(long_length(d.ring), long_length(sh.ple_conv_hist), "the device's ring and the host's hold the same rows")
    let ring_bar = row_bar(sh.ple_conv_hist, RING_BAR_REL)
    row_within(t, "the n-gram conv ring after the continuation against the CPU chain's", d.ring, sh.ple_conv_hist, ring_bar)
    var zeroed : array<float>
    zeroed |> resize(long_length(d.ring))
    control_past(t, "the n-gram conv ring", d.ring, zeroed, ring_bar)
    delete zeroed
    delete sh
    delete prompt
}

//! the trunk's device form: every cell's device half, a subtest each
def private hc_device_cells(t : T?; var m : Model; var d : HcDeviceHalf) {
    d.whole = gpu_resident_host_layers() == 0l
    to_log(LOG_INFO, "hc forms: the device form {d.whole ? "holds the routed experts (the whole form): the CPU half replays the picks its log landed" : "leaves the routed experts on the host (the host form): the CPU half replays the host's tape"}\n")
    unsafe {   //! the cells capture the loaded model and the device half by reference
        t |> run("Qwen3.8-Flash-Next: a two-token prompt takes the window chain, not the token command's peel") @capture(& m)(t : T ?) {
            hc_short_window_cell(t, m)
        }
        t |> run("Qwen3.8-Flash-Next: the window chain and the token command on the device, their rows and expert picks kept for the CPU chain") @capture(& m, & d)(t : T ?) {
            with_dasllama_jobque_() {
                hc_chain_device(t, m, d)
            }
        }
        t |> run("Qwen3.8-Flash-Next + its split head: one speculative round with the draft and the two-row verify on the device") @capture(& m, & d)(t : T ?) {
            with_dasllama_jobque_() {
                hc_round_device(t, m, d)
            }
        }
        t |> run("Qwen3.8-Flash-Next + its split head: one NextN draft through the resident head on the chain") @capture(& m, & d)(t : T ?) {
            hc_draft_device(t, m, d)
        }
        t |> run("Qwen3.8-Flash-Next: a prompt continued from its position on the device, and from an adopted checkpoint, against one window") @capture(& m, & d)(t : T ?) {
            with_dasllama_jobque_() {
                hc_continuation_device(t, m, d)
            }
        }
    }
    d.ran = true
}

//! the trunk's CPU form with the head: every cell's CPU half against what the device form kept, a subtest each; a device half that
//! did not finish fails its CPU half by name
def private hc_cpu_cells(t : T?; var m : Model; form : ModelForm; d : HcDeviceHalf) {
    unsafe {   //! the cells capture the loaded model and the device half by reference
        if (form.alone) {
            mtp_flashnext_invariance_cell(t, m)
        }
        if (!d.ran) {
            skip_cell(t, "Qwen3.8-Flash-Next, {form_name(form)}: no device form ran, so no device half is here to compare")
            return
        }
        let kv = form.kv
        t |> run("Qwen3.8-Flash-Next: the CPU chain replaying the device's expert picks against the window chain and the token command") @capture(& m, & d)(t : T ?) {
            t |> success(d.chain_ran, "the device half of the cell finished")
            if (d.chain_ran) {
                with_dasllama_jobque_() {
                    hc_chain_cpu(t, m, d, kv)
                }
            }
        }
        t |> run("Qwen3.8-Flash-Next + its split head: the round's two verify rows and wide carry rows against the CPU's one-row steps on the round's pick lanes") @capture(& m, & d)(t : T ?) {
            t |> success(d.round_ran, "the device half of the cell finished")
            if (d.round_ran) {
                with_dasllama_jobque_() {
                    hc_round_cpu(t, m, d, kv)
                }
            }
        }
        t |> run("Qwen3.8-Flash-Next + its split head: the resident head's draft against the CPU forward_mtp on the same token, wide carry and select") @capture(& m, & d)(t : T ?) {
            t |> success(d.draft_ran, "the device half of the cell finished")
            if (d.draft_ran) {
                hc_draft_cpu(t, m, d, kv)
            }
        }
        t |> run("Qwen3.8-Flash-Next: the n-gram conv ring after the continuation against the CPU chain's") @capture(& m, & d)(t : T ?) {
            t |> success(d.ring_ran, "the device half of the cell finished")
            if (d.ring_ran) {
                with_dasllama_jobque_() {
                    hc_continuation_cpu(t, m, d, kv)
                }
            }
        }
    }
}

[test(description = "On Qwen4-35B-A3B's served Metal image loaded at 4096 positions, behind a 3691-token window past the indexer's dense rows: an unnamed codec resolves to nvfp4 and a tq4 ask is served, every mirror codec's walk dispatches its own pick-list stamp and holds the f16 rows that attend every key, two nvfp4 streams in one batched step read their single-row steps' rows, and the depth-2 NextN walk on nvfp4 emits the plain walk's tokens with drafts accepted")]
def test_metal_qwen4_35b_kv_codecs(t : T?) {
    return if (!family_on(t, "qwen35"))
    var forms <- [metal_form(image = true, ctx = QSA_CODEC_CTX)]
    with_cpu_and_gpu_model(t, "llm", "Qwen4-35B-A3B-GGUF/UD-Q4_K_M/Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf", QSA_CODEC_CTX, forms, false) $(var m, form) {
        if (form.on_metal) {
            var why = ""
            t |> equal(kv_codec_served(m.config, KVDtype.automatic, why), KVDtype.nvfp4, "Qwen4-35B: an unnamed codec resolves to nvfp4 on the Metal home, the cache the model was trained under")
            let asked = kv_codec_served(m.config, KVDtype.tq4, why)
            t |> equal(asked, KVDtype.tq4, "Qwen4-35B: an indexer model serves a block codec as asked on the Metal home ({why})")
            qsa_codec_metal(t, m, "Qwen4-35B", [KVDtype.f16, KVDtype.q8_0, KVDtype.tq4, KVDtype.nvfp4], KVDtype.nvfp4)
            qsa_pool_metal(t, m, "Qwen4-35B", KVDtype.nvfp4)
            mtp_deep_codec_metal(t, m, "Qwen4-35B", 760, KVDtype.nvfp4)
        }
    }
    delete forms
}

[test(description = "On Qwen3.8-Flash-Next with its split head the trunk loads once on the device and once on the CPU, and every cell's device half hands its CPU half its rows and the expert picks to replay - the host's own tape where the host selects, the picks the device's log landed where the card holds the experts. The window chain and the token command hold every row within the routed bar of the CPU chain under those picks; one speculative round accepts exactly where row 0's argmax is the draft, its two verify rows and wide carry rows within the wide bars of the CPU's one-row steps on the round's pick lanes and, where the host selects, within the split bars of the split command's; one NextN draft through the resident head matches the CPU forward_mtp on the same token, carry and select over the rows the draft scored, its device pick the argmax, the draft one row back the control; a two-token prompt takes the window chain; continuations in place and from an adopted checkpoint stay within the wide routed bar of the whole prompt, and the n-gram conv ring after them matches the CPU chain's with a zeroed ring the control; the file's model_specs parity row, the head's self-speculation invariance on the CPU, and the Metal form's cells")]
def test_gpu_resident_hc_forms(t : T?) {
    return if (!family_on(t, "qwen35") || !model_available(t, path_join(models_dir(), FN_HEAD)))
    var d : HcDeviceHalf
    // where the host sums the experts the prompt's window is the host's too: a streamed window runs no host select for the tape
    var forms <- [device_form(regions = 1l, pf_stream = false, mtp_head = FN_HEAD), cpu_cells_form(mtp_head = FN_HEAD), metal_form(image = true, ctx = QSA_CODEC_CTX, mtp_head = FN_HEAD)]
    with_pick_log() {
        with_cpu_and_gpu_model(t, "llm", "Qwen3.8-Flash-Next-GGUF/UD-IQ4_XS/Qwen3.8-Flash-Next-UD-IQ4_XS-00001-of-00003.gguf", HC_CTX, forms, false, parity = true) $(var m, form) {
            if (form.on_metal) {
                hc_metal_cells(t, m, form)
            } elif (!form.on_gpu) {
                if (m.config.n_layer_nextn > 0l) {   // the parity row's own CPU form carries no head: the CPU halves run on the head's form
                    hc_cpu_cells(t, m, form, d)
                }
            } elif (g_env_vulkan.vk_kv32 != 0l) {
                skip_cell(t, "Qwen3.8-Flash-Next, {form_name(form)}: DASLLAMA_VK_KV32=1: the f32 mirror passes every f16 session as codec")
            } else {
                hc_device_cells(t, m, d)
            }
        }
    }
    delete forms
    delete d
}
