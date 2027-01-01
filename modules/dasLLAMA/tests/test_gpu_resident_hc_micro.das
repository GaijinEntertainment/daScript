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
require dasllama/dasllama_env   // pf_window_rows, PF_ROWS_WIDE: the window the plan picks with no pin, beside the home's `rdec_pf_rows_widest`
require dasllama/dasllama_llm_adapter   // chunk_defaults, GPU_IDLE_CHUNK_TOKENS: the idle chunk follows the driver's window
require dasllama/dasllama_moe   // moe_pick_tape: the CPU arm routes as the device arm did
require dasllama/dasllama_qsa   // qsa_host_rows_out / qsa_host_rows_in: the device's head keys carried to the CPU arm
require dasllama/dasllama_common   // allow_cpu_prefill: the feed cell's CPU arm prefills on the CPU
require dasllama/dasllama_gpu_knee   // vk_alt_stamps: the batched cell pins the alternate stamps off
require dasllama/dasllama_lever   // with_put_back: the pin handed back however the cell leaves
require ?vulkan dasllama/dasllama_vulkan_common   // set_vk_alt_device_rules_: the device's own alternates off for the batched cell
require ?vulkan dasllama/dasllama_vulkan_decode   // vk_rdec_row_counts_split_alike: the joint cell's split precondition
require ?vulkan dasllama/dasllama_vulkan_classes   // qsa_select_parts_device_fits: the deep indexer cell's device
require _model_form   // own_load
require _compares
require _model_tier
require _resident_feed
require _child_run
require _scheduler_rig   // sched_replies: the joint cell's streams
require ?cuda dasllama/dasllama_cuda_decode   // set_cuda_hot_fault_: the pool cell's no-room seat
require daslib/rtti   // this_context().last_exception: the pool cell's refusal
require daslib/linq   // any

// The hyper-connection chain's k-deep speculative round on a carrier this box holds whole: Lynxpda's micro-qwen4exp (random
// weights in the real 4-layer cycle, hc 4, the PLE 3-gram side input, 8 experts top-2, a NextN head; 416 MB trunk + 149 MB
// head, `micro-qwen4exp/` under the models dir). The head shard as published carries no head mixer (nextn.hc_head_*); the
// `-hcmixer` twin the cells load adds one as a copy of the shard's own output_hc_* mixer (the same geometry, random either way).
// Random weights say nothing about text, so the round cells read the driver's counters and the n-gram conv ring: a round of four
// rows forced to reject at row 0 rolls the ring back on the device - the rejected rows' slots hold their pre-round bytes again
// and the committed row's slot its row - with no verify passed to the CPU. The trunk and the published head are the
// `performance/model_specs.das` row's file and companion; the `-hcmixer` twin is minted by
// `harness/micro_qwen4exp_hcmixer.py`. The feed cell loads the trunk alone and holds the window chain and the split token
// command against the CPU chain, the draft cell the device draft against the CPU forward_mtp, each on the asked home
// (DASLLAMA_CUDA=1 runs it on the CUDA home). The whole-form, pick-log, two-region, batched-step and joint-round cells
// compare the device's logits form against form and session against session, and with the draft-cut cell they are the
// Vulkan tier's: each skips off the Vulkan home (`vulkan_home_asked`) and in a build without dasVulkan. Skips: no trunk
// or head file under the models dir, the GPU tier not armed (DASLLAMA_GPU=1 on a device that serves the whole-model
// driver), not `-jit`; the indexer codecs cell also skips under DASLLAMA_VK_KV32=1, which arms the f32 mirror over the codecs
// it asks, and the indexer's selection-in-parts cell skips under it and on a device without 1,024-thread workgroups in subgroups
// of 32, the sampled-selection cell on one without 1,024-thread workgroups; the codecs cell reads no window tile count where flash
// attention is off (DASLLAMA_VK_FA=0) or the device has no cooperative-matrix tile path.
// The n-gram gather cell skips on a Vulkan device with no 64-bit shader integers. The token-table cell is the CUDA home's:
// it skips where the run does not ask that home (`cuda_home_asked`).

let private MICRO_TRUNK = "micro-qwen4exp/micro-qwen4exp-realqsa.gguf"
let private MICRO_HEAD = "micro-qwen4exp/micro-qwen4exp-realqsa-mtp-hcmixer.gguf"
let private MICRO_PROMPT = 40l
let private DEPTH = 3l
let private FORMS_BAR_REL = 0.45   //! the whole form against the host form, of the row's max |logit|: the device's select and the host's flip a near-tie of the fixture's 8 random experts apart - one flipped pick of two moves a fed row up to 0.23, two up to 0.38, while the prompt's row, which no pick flips, sits under 0.01; the row one step off reads past 0.8

//! the feed cell's CPU arm, the model off the device, prefills on the CPU by design
[init]
def private allow_cpu_prefill_intent() {
    allow_cpu_prefill()
}

//! the feed cell's bar, one for both homes: rounding compounds over the twelve random layers (the FFN mixer row within 0.1% of
//! the CPU's at layer 0, 1-2.5% at layer 11), the picks pinned by the tape; on the discrete home every row reads 0.19-0.33 of its
//! max |logit| under every attention, FFN-feed and expert-stream form, and the one-step-off control 2.7-3.8 absolute against
//! maxima of 2.4-3.1 - 0.40 clears the worst row by a fifth and leaves the control past twice the bar
let private MICRO_FEED_BAR_REL = 0.40
let private MICRO_FEED_STEPS = 6l

def private micro_ready(t : T?) : bool => resident_ready(t, path_join(models_dir(), MICRO_TRUNK)) && model_available(t, path_join(models_dir(), MICRO_HEAD))

//! the trunk loaded at q8 with the `-hcmixer` head pinned as its head, the head pin put back as it was found
def private load_micro() : Model {
    own_load("loads the trunk with the fixture's head pinned for the load: the pin is the cell's own")
    return <- with_mtp_head_path(path_join(models_dir(), MICRO_HEAD)) {
        return <- load_model_(path_join(models_dir(), MICRO_TRUNK), QuantMode.q8)
    }
}

//! `load` with the routed experts asked onto the host, the ask put back after: the form whose selects the pick tape records
//! (the plan's own form holds the micro model's expert stacks on the device, where the device selects)
def private on_host_form(load : block<() : Model>) : Model {
    let pin = gpu_host_layers_pin()
    set_gpu_host_layers(1l)
    var tr <- invoke(load)
    set_gpu_host_layers(pin)
    return <- tr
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
        let cut_pin = mtp_chain_min_p_pin()
        set_mtp_chain_min_p(0.0)   // the cell reads the depth's own rounds: the trunk's default cut would end a chain at its first doubted draft
        set_mtp_depth(DEPTH)
        var tr <- load_micro()
        let c = tr.config
        t |> success(c.hyper_conn && has_ple_ngram(c) && c.n_layer_nextn > 0l && c.recr_mask != 0ul, "the fixture is the hyper-connection chain with the n-gram side input, recurrent layers and a NextN head")
        t |> success(moe_gpu_resident_active(), "the whole-model driver armed on the trunk and its head (the load log names any decline)")
        t |> equal(rdec_verify_rows(), DEPTH + 1l, "the driver prepared the depth-3 round's four verify rows, and the hyper-connection rail admits them")
        if (pf_window_rows_pin() <= 0l) {
            let first = max(PF_ROWS_WIDE, rdec_pf_rows_widest())
            t |> equal(pf_window_rows(), first, "with no window pinned the plan picks the window its home tries first ({first} rows, {cuda_knob()}): the micro model fits it with its scratch (DASLLAMA_GPU_PF_ROWS unset)")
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
        restore_mtp_chain_min_p(cut_pin)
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
        let cut_pin = mtp_chain_min_p_pin()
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
        restore_mtp_chain_min_p(cut_pin)
        restore_mtp_depth(depth_pin)
        delete tr
    }
}

let private MICRO_DRAFT_CUT = 4096l      //! the draft cut the cell pins: far under the fixture's vocabulary, so a random head drafts past it with the cut off
let private MICRO_DRAFT_ROUNDS = 4l
let private MICRO_UNDRAFTED = -1.0e29    //! a landed draft row's logit past the cut reads under this: the device scored no such row

//! what a draft-cut cell reads off a fresh session: every id `MICRO_DRAFT_ROUNDS` rounds drafted (the chain cut off, so each
//! round drafts the depth), the id the stream took after each, and one draft's landed logits row
struct private DraftLeg {
    ids : array<int64>
    took : array<int64>
    row : array<float>
}

//! every id `MICRO_DRAFT_ROUNDS` rounds of a fresh session of `tr` over `prompt` drafted under `sp`, and the one the stream took after each round
def private drafted_rounds(tr : Model; prompt : array<int64>; var sp : SamplingParams) : DraftLeg {
    var leg : DraftLeg
    let n = long_length(prompt)
    var s <- create_session(tr, mirror_kv_dtype())
    forward_prefill(tr, s, prompt, n, 0l)
    s.n_past = n
    set_seed_(s, 4242)
    s.spec_params = unsafe(addr(sp))
    var tok = sample_(s, sp)
    leg.ids |> reserve(MICRO_DRAFT_ROUNDS * DEPTH)
    leg.took |> reserve(MICRO_DRAFT_ROUNDS)
    for (_r in range64(MICRO_DRAFT_ROUNDS)) {
        let drafted0 = s.mtp_drafted
        mtp_spec_round(tr, s, tok)
        for (d in range64(s.mtp_drafted - drafted0)) {
            leg.ids |> push(s.mtp_vbatch[1l + d])
        }
        tok = sample_(s, sp)
        leg.took |> push(tok)
    }
    s.spec_params = null
    delete s
    return <- leg
}

def private draft_leg(tr : Model; prompt : array<int64>) : DraftLeg {
    let n = long_length(prompt)
    let spec0 = get_mtp_spec()
    set_mtp_spec(true)
    var sp = SamplingParams()
    var leg <- drafted_rounds(tr, prompt, sp)
    var sr <- create_session(tr, mirror_kv_dtype())   // a session of its own: a draft outside a round leaves the carry another position's
    forward_prefill(tr, sr, prompt, n, 0l)
    sr.n_past = n
    forward_mtp(tr, sr, MICRO_PROMPT_TOKEN, n - 1l)   // lands its logits row: the draft a sampled or doubted chain reads
    leg.row <- [for (x in sr.logits); x]
    delete sr
    set_mtp_spec(spec0)
    return <- leg
}

let private MICRO_PROMPT_TOKEN = 3000l   //! the token the cell's one landed draft takes

[test(description = "On micro-qwen4exp on the Vulkan home with the draft cut pinned at 4096 rows, every id the NextN head drafts over four rounds of depth 3 sits under the cut and a draft's landed logits row reads every row past the cut as never proposed, its best row under the cut; with the cut pinned off the same rounds draft an id past it and the landed row's logits past it are scored")]
def test_gpu_resident_hc_micro_draft_rows(t : T?) {
    t |> run("micro-qwen4exp: the head's drafts under a draft cut of 4096 rows, and with the cut off") @(t : T?) {
        if (!micro_ready(t) || !vulkan_home_asked(t, "the draft cut is the Vulkan home's")) return
        static_if (typeinfo builtin_module_exists(vulkan)) {
            let depth_pin = mtp_depth_pin()
            let cut_pin = mtp_chain_min_p_pin()
            let rows_pin = vk_draft_rows_()
            with_put_back($ {
                set_vk_draft_rows_(rows_pin)
                restore_mtp_chain_min_p(cut_pin)
                restore_mtp_depth(depth_pin)
            }) {
                set_mtp_depth(DEPTH)
                set_mtp_chain_min_p(0.0)   // every round drafts the depth: the trunk's default cut would end a chain at its first doubted draft
                micro_draft_rows_leg(t, MICRO_DRAFT_CUT)
                micro_draft_rows_leg(t, 0l)
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! one leg of the draft-cut cell under the pin `cut` (0 = the cut off), on a load of its own: a model records its draft command once
def private micro_draft_rows_leg(t : T?; cut : int64) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        set_vk_draft_rows_(cut)
        var tr <- load_micro_form(0l)
        t |> success(moe_gpu_resident_active(), "the whole-model driver armed on the trunk and its head (the load log names any decline)")
        let vocab = tr.config.vocab_size
        t |> success(vocab > 2l * MICRO_DRAFT_CUT, "the fixture's vocabulary ({vocab}) reaches well past the cell's cut")
        with_dasllama_jobque_() {
            var prompt <- resident_prompt(MICRO_PROMPT)
            var leg <- draft_leg(tr, prompt)
            served_every_call(t)
            var past = 0l
            for (id in leg.ids) {
                past += id >= MICRO_DRAFT_CUT ? 1l : 0l
            }
            var row_best = 0l
            var tail_scored = 0l
            var head_scored = 0l
            for (i in range64(vocab)) {
                row_best = leg.row[i] > leg.row[row_best] ? i : row_best
                head_scored += (i < MICRO_DRAFT_CUT && !(leg.row[i] <= MICRO_UNDRAFTED)) ? 1l : 0l
                tail_scored += (i >= MICRO_DRAFT_CUT && !(leg.row[i] <= MICRO_UNDRAFTED)) ? 1l : 0l
            }
            to_log(LOG_INFO, "micro hc draft rows, cut {cut}: drafted {leg.ids}, {past} past row {MICRO_DRAFT_CUT}; the landed row's best {row_best}, {tail_scored} rows scored past the cut\n")
            t |> equal(long_length(leg.ids), MICRO_DRAFT_ROUNDS * DEPTH, "every round drafted the depth's three rows")
            if (cut > 0l) {
                t |> equal(past, 0l, "under the cut no drafted id sits at or past row {cut}")
                t |> equal(tail_scored, 0l, "the landed draft row reads every row past the cut as never proposed")
                t |> equal(head_scored, 4096l, "the landed draft row scored the cut's 4096 rows, every one of them")
                t |> success(row_best < cut, "the landed row's best logit sits under the cut (row {row_best})")
                sampled_drafts_under(t, tr, prompt, cut)
            } else {
                t |> success(past > 0l, "control: with the cut off the random head drafts past row {MICRO_DRAFT_CUT} ({past} of {long_length(leg.ids)} drafts)")
                t |> success(tail_scored > (vocab - MICRO_DRAFT_CUT) / 2l, "control: with the cut off the landed row's logits past row {MICRO_DRAFT_CUT} are scored ({tail_scored} of {vocab - MICRO_DRAFT_CUT})")
            }
            delete leg
            delete prompt
        }
        delete tr
    }
}

//! whether the asked home's device lands a sampled stream's selection: a Vulkan one whose workgroups stop under the selection's
//! threads lands the rows
def private selection_served : bool {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        return gpu_want_cuda() || g_gpu.max_wg_invocations >= int64(CLS_SELECT_WG)
    } else {
        return true
    }
}

//! a sampled stream draws its drafts from what the device's selection landed of a draft's row, or, where a flat row's nucleus reaches past that, from the
//! row landed late: neither has an id past `cut`
[cold_path]
def private sampled_drafts_under(t : T?; tr : Model; prompt : array<int64>; cut : int64) {
    let accept0 = get_mtp_accept()
    let sel0 = get_select_landing()
    let spec0 = get_mtp_spec()
    let temp0 = get_mtp_draft_temp()
    with_put_back($ {
        set_mtp_draft_temp(temp0)
        set_mtp_accept(accept0)
        set_select_landing(sel0)
        set_mtp_spec(spec0)
    }) {
        set_mtp_accept(MtpAccept.rejection)
        set_mtp_draft_temp(-1.0)   // the stream's own
        set_select_landing(true)
        set_mtp_spec(true)
        for (temp, flat in [0.7, 0.01], [true, false]) {
            var sp = SamplingParams(temp = temp, top_p = 0.9)
            let sel_n = sel_selections()
            let late_n = sel_fallbacks()
            var leg <- drafted_rounds(tr, prompt, sp)
            let sels = sel_selections() - sel_n
            let late = sel_fallbacks() - late_n
            let trunk = MICRO_DRAFT_ROUNDS + 1l      // the trunk's own landings at most: one a round and the prompt's
            if (selection_served()) {
                t |> success(sels > trunk && (flat ? late > trunk : late == 0l), "temperature {temp}: {sels} selections, {late} of them landed their rows late")
            }
            t |> equal(long_length(leg.ids), MICRO_DRAFT_ROUNDS * DEPTH, "temperature {temp}: every round drafted the depth's three rows")
            t |> success(!any(leg.ids) $(id) => id >= cut, "temperature {temp}: no id drawn sits at or past row {cut}: {leg.ids}")
            t |> success(any(leg.took) $(id) => id >= cut, "temperature {temp}: the stream itself takes ids past the cut: {leg.took}")
            delete leg
        }
    }
}

[test(description = "On micro-qwen4exp at depth 2 a seeded sampled stream through the device selection, every landing falling back to the rows, decodes the rows-landed stream token for token and accepts the same drafts")]
def test_gpu_resident_hc_micro_sampled_selection(t : T?) {
    t |> run("micro-qwen4exp at depth 2: a sampled stream through the device's selection on the hyper-connection chain decodes the rows-landed stream token for token, the same drafts accepted") @(t : T?) {
        if (!micro_ready(t)) return
        let depth_pin = mtp_depth_pin()
        let cut_pin = mtp_chain_min_p_pin()
        set_mtp_chain_min_p(0.0)   // the cell reads the depth's own rounds: the trunk's default cut would end a chain at its first doubted draft
        set_mtp_depth(2l)
        var tr <- load_micro()
        t |> success(moe_gpu_resident_active(), "the whole-model driver armed on the trunk and its head")
        with_dasllama_jobque_() {
            if (!selection_served()) {
                t |> skip("the selection needs workgroups of 1,024 threads, more than this device runs")
                return
            }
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
        restore_mtp_chain_min_p(cut_pin)
        restore_mtp_depth(depth_pin)
        delete tr
    }
}

//! the draft cell's bars, the Flash-Next draft cell's (`test_gpu_resident_hc.das`): one head layer over the same wide carry and taped
//! pick, so the trunk's compounded rounding is out of it
let private MICRO_DRAFT_BAR_REL = 0.20
let private MICRO_CARRY_BAR_REL = 0.05
let private MICRO_DRAFT_TOKEN = 3000l
//! the picks cell's logits bar, of the row's max |logit|: behind a long prompt the head's attention is a small share of the row,
//! so another pick list moves the logits by a tenth of a row's scale and the draft bar would pass it
let private MICRO_PICKS_BAR_REL = 0.02

[test(description = "On micro-qwen4exp one NextN draft through the resident head on the asked home's hyper-connection chain matches the CPU forward_mtp of a CPU-home load of the same files on the same token, wide carry, head rows and replayed pick within the logits and carry bars, its device pick the argmax, the CPU draft one row back the control")]
def test_gpu_resident_hc_micro_draft(t : T?) {
    own_load("drops the model mid-cell: the device draft's carry, head rows and taped picks replayed on the CPU prefill and forward_mtp of a CPU-home load of the same files in its own turn")
    t |> run("micro-qwen4exp: the device draft on the chain - the head's two segments around the host's sum - against the CPU forward_mtp on the same carry and pick") @(t : T?) {
        if (!micro_ready(t)) return
        var tr <- on_host_form() {
            return <- load_micro()
        }
        micro_draft_vs_cpu(t, tr, MICRO_PROMPT, false)
    }
}

//! the head slot's pooled keys of the blocks an `n`-row history completes, traded end for end: another pick for every query past the dense rows
def private swap_head_pooled_keys(c : Config; var sc : Session; n : int64) {
    let hs = c.indexer_head_size
    let seen = n / c.indexer_ratio
    let base = sc.qsa_slot[c.n_layers] * sc.qsa_blocks * hs
    for (b in range64(seen / 2l)) {
        for (i in range64(hs)) {
            swap(sc.qsa_pool[base + b * hs + i], sc.qsa_pool[base + (seen - 1l - b) * hs + i])
        }
    }
}

//! One NextN draft through the resident head behind an `n`-token prompt on `tr` (the cell's own, gone when it returns) against
//! the CPU `forward_mtp` of a CPU-home load on the same token, wide carry, head rows and replayed picks. The control is the CPU
//! draft one row back; under `picks` the CPU head attends over the device's own head keys and the control is the CPU draft with
//! the head slot's pooled keys traded end for end - another pick list over the same rows
def private micro_draft_vs_cpu(t : T?; var tr : Model; n : int64; picks : bool) {
    t |> success(moe_gpu_resident_active(), "the whole-model driver armed on the trunk and its head (the load log names any decline)")
    t |> success(gpu_resident_host_layers() > 0l, "the host-layers ask keeps the routed experts on the host: the tape records the device arm's selects")
    with_dasllama_jobque_() {
        var prompt <- resident_prompt(n)
        let spec0 = get_mtp_spec()
        set_mtp_spec(true)
        var s <- create_session(tr, mirror_kv_dtype())
        moe_pick_tape(MoePickTape.record)   // the prompt's and the head's selects: the CPU chain routes as the device did
        forward_prefill(tr, s, prompt, n, 0l)
        s.n_past = n
        t |> equal(s.mtp_h_pos1, n, "the window chain landed the wide carry at the prompt's end")
        var h0 <- [for (x in s.mtp_h); x]
        t |> equal(long_length(h0), hc_dim(tr.config), "the carry is the wide residual")
        let n_layers = tr.config.n_layers
        let row = n - 1l
        let drafts0 = moe_gpu_resident_drafts()
        var gpu <- draft_from(tr, s, MICRO_DRAFT_TOKEN, row, h0)
        moe_pick_tape(MoePickTape.off)
        t |> equal(moe_gpu_resident_drafts(), drafts0 + 1l, "the resident head drafted on the chain")
        let pick = moe_gpu_resident_draft_pick()
        served_every_call(t)
        moe_gpu_hydrate_session(tr, s)   //! the head's history the device warmed, down for the CPU draft to attend
        var head_rows <- layer_rows(tr, s, n_layers, row)
        var head_keys : array<uint16>
        if (picks) {   //! ... and the raw indexer keys its rows carry, a slot after a slot
            head_keys |> resize(qsa_slot_count(tr.config) * row * tr.config.indexer_head_size)
            qsa_host_rows_out(tr.config, s, 0l, row, unsafe(addr(head_keys[0])))
        }
        let ctx = tr.config.seq_len
        delete s
        delete tr
        moe_gpu_drop_model()
        var cpu, ctrl : Draft
        var tape = moe_pick_tape_stats()
        with_cpu_home_() {   //! the CPU reference is the CPU home's load of the files, in its own turn
            var tc <- load_micro()
            tc.config.seq_len = min(tc.config.seq_len, ctx)
            var sc <- create_session(tc, mirror_kv_dtype())
            moe_pick_tape(MoePickTape.replay)
            forward_prefill(tc, sc, prompt, n, 0l)
            sc.n_past = n
            layer_rows_into(tc, sc, n_layers, head_rows)   // the draft attends the device's head rows: its trunk's rounding stays out of the compare
            if (picks) {
                qsa_host_rows_in(tc, sc, 0l, row, unsafe(addr<uint16 const?>(head_keys[0])))
            }
            delete cpu
            cpu <- draft_from(tc, sc, MICRO_DRAFT_TOKEN, row, h0)
            tape = moe_pick_tape_stats()
            moe_pick_tape(MoePickTape.off)
            if (picks) {
                swap_head_pooled_keys(tc.config, sc, n)
            }
            delete ctrl
            ctrl <- draft_from(tc, sc, picks ? MICRO_DRAFT_TOKEN : prompt[row], picks ? row : row - 1l, h0)
            delete sc
            delete tc
        }
        set_mtp_spec(spec0)
        let why = picks ? "(the CPU draft over traded head keys as the control)" : "(the CPU draft one row back as the control)"
        t |> equal(tape.seen, n * n_layers + 1l, "the CPU chain replayed every taped select: the prompt's at every layer and the head's one")
        row_within_ctrl(t, "micro hc draft logits", gpu.logits, cpu.logits, ctrl.logits, picks ? MICRO_PICKS_BAR_REL : MICRO_DRAFT_BAR_REL, why)
        row_within_ctrl(t, "micro hc draft wide carry", gpu.h, cpu.h, ctrl.h, MICRO_CARRY_BAR_REL, why)
        t |> equal(pick, argmax_of(gpu.logits), "the device pick is the argmax of the logits it landed")
        delete gpu
        delete cpu
        delete ctrl
        delete head_rows
        delete head_keys
        delete h0
        delete prompt
    }
}

[test(description = "On micro-qwen4exp on the Vulkan home, behind a 3400-token prompt past the indexer's dense rows, one NextN draft through the resident head matches the CPU forward_mtp over the device's head rows and head keys within the draft bars, where the CPU draft over traded head keys is outside them: the device head attends over its picks")]
def test_gpu_resident_hc_micro_draft_picks(t : T?) {
    own_load("drops the model mid-cell: the device draft's carry, head rows, head keys and taped picks replayed on a CPU-home load of the same files in its own turn")
    t |> run("micro-qwen4exp: the device draft past the indexer's dense rows against the CPU forward_mtp over the same head keys") @(t : T?) {
        if (!micro_ready(t) || !vulkan_home_asked(t, "the draft head's indexer slot is the Vulkan tier's of the discrete homes")) return
        var tr <- load_micro_form(1l, 0l, QSA_CTX)
        tr.config.seq_len = min(tr.config.seq_len, QSA_CTX)   // the sessions size their host rows to the context the load asked
        t |> success(QSA_PAST > qsa_dense_rows(tr.config) + 1024l, "the {QSA_PAST}-token prompt runs well past the indexer's dense rows ({qsa_dense_rows(tr.config)})")
        micro_draft_vs_cpu(t, tr, QSA_PAST, true)
    }
}

let private HEAD_QSA_PAST = 160l   //! the head-picks cell's rows past the indexer's dense rows: forty whole blocks more than the head keeps

//! One draft of `MICRO_DRAFT_TOKEN` at the head's last row behind an `n`-token prompt on the CPU home, and the same draft once
//! the head slot's pooled keys trade places end for end: the two rows of logits, and the rows the head's slot holds after the first.
//! `split` > 0 prefills the first `split` rows with speculation off - rows the head never wrote
def private head_draft_keys_swapped(tc : Model; n, split : int64) : tuple<own : array<float>; swapped : array<float>; held : int64> {
    let c = tc.config
    var prompt <- resident_prompt(n)
    var sc <- create_session(tc, mirror_kv_dtype())
    if (split > 0l) {
        var rest <- [for (i in range64(split, n)); prompt[i]]
        set_mtp_spec(false)
        forward_prefill(tc, sc, prompt, split, 0l)
        set_mtp_spec(true)
        forward_prefill(tc, sc, rest, n - split, split)
        delete rest
    } else {
        forward_prefill(tc, sc, prompt, n, 0l)
    }
    sc.n_past = n
    var h0 <- [for (x in sc.mtp_h); x]
    let row = n - 1l
    var own <- draft_from(tc, sc, MICRO_DRAFT_TOKEN, row, h0)
    let held = sc.qsa_rows[sc.qsa_slot[c.n_layers]]
    swap_head_pooled_keys(c, sc, n)
    var swapped <- draft_from(tc, sc, MICRO_DRAFT_TOKEN, row, h0)
    var res = (own <- own.logits, swapped <- swapped.logits, held = held)
    delete own
    delete swapped
    delete h0
    delete sc
    delete prompt
    return <- res
}

[test(description = "On micro-qwen4exp on the CPU home the draft head's layer holds the indexer's last slot; behind a prompt 160 rows past the indexer's dense rows its draft changes when its slot's pooled keys trade places, behind a 64-row prompt the same trade changes no logit, and a head that never wrote the prompt's first half still drafts")]
def test_micro_head_attends_over_picks(t0 : T?) {
    own_load("the CPU home's load of the trunk and its pinned head: the cell reads and rewrites the session's indexer rows")
    t0 |> run("micro-qwen4exp on the CPU home: the draft head attends over its indexer's picks") @(t : T?) {
        if (!jit_model_available(t, path_join(models_dir(), MICRO_TRUNK)) || !model_available(t, path_join(models_dir(), MICRO_HEAD))) return
        let spec0 = get_mtp_spec()
        with_put_back($ {
            set_mtp_spec(spec0)
        }) {
            with_cpu_home_() {
                with_dasllama_jobque_() {
                    var tc <- load_micro()
                    let c = tc.config
                    let past = qsa_dense_rows(c) + HEAD_QSA_PAST
                    t |> success(layer_is_qsa(c, c.n_layers) && qsa_slot_count(c) == qsa_trunk_slots(c) + 1l,
                        "the head's layer is an indexer layer, its slot the one past the trunk's {qsa_trunk_slots(c)}")
                    set_mtp_spec(true)
                    var picked <- head_draft_keys_swapped(tc, past, 0l)
                    t |> equal(picked.held, past, "the head's slot holds a key for every row through its draft's")
                    t |> success(logits_maxdiff(picked.own, picked.swapped) > 0.0,
                        "past the dense rows the head's draft follows its slot's pooled keys: the traded keys move its logits by {logits_maxdiff(picked.own, picked.swapped)}")
                    var dense <- head_draft_keys_swapped(tc, 64l, 0l)
                    t |> equal(logits_maxdiff(dense.own, dense.swapped), 0.0, "under the dense rows the head attends to every key: the traded keys change no logit (the control)")
                    var holed <- head_draft_keys_swapped(tc, past, past / 2l)
                    t |> equal(holed.held, past, "a head that never wrote the prompt's first half drafts all the same, its slot marked through its draft's row")
                    delete picked
                    delete dense
                    delete holed
                    delete tc
                }
            }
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

//! the trunk through the resident load with the head pinned, `host_layers` routed layers' experts asked onto the host (0: the
//! plan's own form), on `regions` mirror regions (0: the driver's own count), the context asked whole at `ctx` positions (0: the
//! caller's own pins)
def private load_micro_form(host_layers : int64; regions : int64 = 0l; ctx : int64 = 0l) : Model {
    own_load("arms the driver in the cell's own form: the host layers and the mirror regions are the load's arguments")
    return <- with_mtp_head_path(path_join(models_dir(), MICRO_HEAD)) {
        return <- load_resident(path_join(models_dir(), MICRO_TRUNK), regions, ctx, host_layers)
    }
}

//! `prompt`'s row and the row of each of `toks` fed after it, on a fresh device session of `tr`
def private micro_rows(tr : Model; prompt, toks : array<int64>) : array<array<float>> {
    var s <- create_session(tr, mirror_kv_dtype())
    var rows <- feed_logits(tr, s, prompt, toks)
    delete s
    return <- rows
}

[test(description = "On micro-qwen4exp the plan holds every routed layer's expert stacks on the device with no ask, and that whole form holds the host form's logits over a 40-token prompt's row and eight fed steps within the routed forms' bar, each row one step off past it")]
def test_gpu_resident_hc_micro_whole_form(t : T?) {
    t |> run("micro-qwen4exp: the expert stacks on the device, in the prompt window and the token command, against the same stacks summed on the host") @(t : T?) {
        if (!micro_ready(t) || !vulkan_home_asked(t, "the chain's whole form - its routed experts on the device - is the Vulkan tier's")) return
        with_dasllama_jobque_() {
            var prompt <- resident_prompt(MICRO_PROMPT)
            var toks <- resident_feed(8l)
            t |> success(long_length(prompt) == 40l && long_length(toks) == 8l, "the feed is a 40-token prompt and eight fed steps ({long_length(prompt)}, {long_length(toks)})")
            var whole <- load_micro_form(0l)
            t |> success(moe_gpu_resident_active(), "the whole-model driver armed on the trunk (the load log names any decline)")
            t |> equal(gpu_resident_host_layers(), 0l, "with no ask the plan holds every routed layer's expert stacks on the device: the micro model fits any card whole")
            t |> equal(gpu_resident_hot_slots(), 0l, "the whole form arms no hot expert pool")
            t |> success(whole.router_f16 && whole.router_off < 0l && whole.shexp_gate_off < 0l,
                "the load read its router rows off the file as halves, its one router form: no f32 router row in the model")
            t |> success(empty(whole.router16blob), "... and the streamed load dropped them once the card held them ({long_length(whole.router16blob)} halves left on the host)")
            t |> success(!empty(whole.qsa16blob), "... and its indexer projection rows ({long_length(whole.qsa16blob)} halves)")
            let prefills0 = gpu_resident_prefills_()
            var got <- micro_rows(whole, prompt, toks)
            t |> equal(gpu_resident_prefills_() - prefills0, 1l, "the window chain served the whole form's prompt once, and the fed steps after it counted no window")
            served_every_call(t)
            delete whole
            var hosted <- load_micro_form(1l)
            t |> success(moe_gpu_resident_active(), "the whole-model driver armed under the host-layers ask (the load log names any decline)")
            t |> success(gpu_resident_host_layers() > 0l, "a host-layers ask keeps the host form: {gpu_resident_host_layers()} routed layers' experts on the host")
            var want <- micro_rows(hosted, prompt, toks)
            served_every_call(t)
            feed_steps_within(t, hosted, "micro whole form: ", MICRO_PROMPT, got, want, toks, FORMS_BAR_REL, "the whole form", "the host form")
            delete hosted
            delete got
            delete want
            delete toks
            delete prompt
        }
    }
}

let private PICKS_BAR_REL = 0.08   //! the host form under the whole form's picks against the whole form, of the row's max |logit|: the same experts summed on either side, so the forms' routing flips are gone - the rows read 4.0-5.5%, the host form on its own picks 25%, the tape one select off 144%

//! `tape` with every select's picks handed to the select after it: the control a replay must miss on
def private tape_one_select_off(tape : array<int64>; k : int64) : array<int64> {
    let n = long_length(tape)
    return <- [for (i in range64(n)); tape[(i + k) % n]]
}

//! the whole form's rows over `prompt` and `toks` into `got`, its landed picks into `tape`: false where a routed layer's slot of
//! the log landed none
def private whole_form_feed(t : T?; whole : Model; prompt, toks : array<int64>; var tape : array<int64>; var got : array<array<float>>) : bool {
    let vocab = whole.config.vocab_size
    var s <- create_session(whole, mirror_kv_dtype())
    forward_prefill(whole, s, prompt, long_length(prompt), 0l)
    got |> reserve(long_length(toks) + 1l)
    got |> emplace <| logits_of(s, vocab)
    var landed = landed_trunk_picks(whole, long_length(prompt), true, tape)
    for (st in range64(long_length(toks))) {
        forward(whole, s, toks[st], long_length(prompt) + st)
        got |> emplace <| logits_of(s, vocab)
        landed &&= landed_trunk_picks(whole, 1l, false, tape)
    }
    served_every_call(t)
    delete s
    return landed
}

//! the pick replay's control: the host form's rows on the picks one select off (`off_by_one`) miss the whole form's rows `got`
//! past the bar; its rows on its own picks (`free`) are logged beside them
def private picks_control(t : T?; off_by_one, free, got : array<array<float>>) {
    var worst, free_worst = 0.0
    var finite = true
    for (a, f, b in off_by_one, free, got) {
        finite &&= all_finite(a) && all_finite(f) && all_finite(b)
        worst = max(worst, logits_maxdiff(a, b) / max(live_maxabs(b), 1.0e-6))
        free_worst = max(free_worst, logits_maxdiff(f, b) / max(live_maxabs(b), 1.0e-6))
    }
    to_log(LOG_INFO, "micro pick log: the host form on its own picks sits {free_worst} of a row's max off the whole form, on the picks one select off {worst}\n")
    t |> success(finite, "control: every row the control reads is finite")
    t |> success(worst > PICKS_BAR_REL, "control: the same picks handed one select off miss the bar ({worst} of a row's max against {PICKS_BAR_REL})")
}

[test(description = "On micro-qwen4exp loaded under the pick log's seam, the whole form's routed blocks land their expert picks for the prompt window's rows and for each token command, a slot a routed layer, as many picks as the host form's own tape holds over the same feed; the host form replaying them holds the whole form's logits over a 40-token prompt's row and eight fed steps within 8% of the row's max, where the same tape handed one select off misses it")]
def test_gpu_resident_hc_micro_pick_log(t : T?) {
    t |> run("micro-qwen4exp: the whole form's landed picks replayed on the host form against the whole form's rows") @(t : T?) {
        if (!micro_ready(t) || !vulkan_home_asked(t, "the pick log reads the whole form's selects, and the whole form is the Vulkan tier's")) return
        static_if (typeinfo builtin_module_exists(vulkan)) {
            with_dasllama_jobque_() {
                var prompt <- resident_prompt(MICRO_PROMPT)
                var toks <- resident_feed(8l)
                t |> success(long_length(prompt) == 40l && long_length(toks) == 8l, "the feed is a 40-token prompt and eight fed steps ({long_length(prompt)}, {long_length(toks)})")
                let log_pin = vk_pick_log_()
                set_vk_pick_log_(true)   // the window's log plane is made at the first prompt: the seam stays up through the whole form's feed
                var whole <- load_micro_form(0l)
                t |> success(moe_gpu_resident_active(), "the whole-model driver armed on the trunk (the load log names any decline)")
                t |> equal(gpu_resident_host_layers(), 0l, "the plan holds every routed layer's expert stacks on the device: the device selects")
                let k = whole.config.n_expert_used
                let layers = whole.config.n_layers
                let ne = whole.config.n_expert
                var tape : array<int64>
                var got : array<array<float>>
                let landed = whole_form_feed(t, whole, prompt, toks, tape, got)
                delete whole
                set_vk_pick_log_(log_pin)
                let selects = (long_length(prompt) + long_length(toks)) * layers
                t |> success(landed, "every routed layer's slot of the log landed its rows' picks")
                t |> equal(long_length(tape), selects * k, "the log landed {k} picks a row of every routed layer: {long_length(prompt)} window rows and {long_length(toks)} token rows over {layers} layers")
                var past = 0l
                for (e in tape) {
                    past += e < 0l || e >= ne ? 1l : 0l
                }
                t |> equal(past, 0l, "every landed pick is an expert's id")
                var hosted <- load_micro_form(1l)
                t |> success(gpu_resident_host_layers() > 0l, "a host-layers ask keeps the host form: the host selects, and the tape pins its selects")
                var free, pinned, off_by_one : array<array<float>>
                var own : array<int64>
                var shifted <- tape_one_select_off(tape, k)
                var stats = (seen = 0l, miss = 0l)
                with_put_back($ {
                    moe_pick_tape(MoePickTape.off)
                }) {
                    moe_pick_tape(MoePickTape.record)
                    delete free
                    free <- micro_rows(hosted, prompt, toks)
                    delete own
                    own <- moe_pick_tape_picks()
                    moe_pick_tape(MoePickTape.off)
                    to_log(LOG_INFO, "micro pick log: the log landed {long_length(tape)} picks, the host form's own tape holds {long_length(own)}\n")
                    if (long_length(own) == long_length(tape)) {
                        moe_pick_tape_replay_from(tape)
                        delete pinned
                        pinned <- micro_rows(hosted, prompt, toks)
                        stats = moe_pick_tape_stats()
                        moe_pick_tape_replay_from(shifted)
                        delete off_by_one
                        off_by_one <- micro_rows(hosted, prompt, toks)
                    }
                }
                t |> equal(long_length(own), long_length(tape), "the host form's own tape over the same feed holds as many picks as the log landed")
                t |> equal(stats.seen, selects, "the replay pinned every select of the feed")
                to_log(LOG_INFO, "micro pick log: {stats.miss} of the host form's own {selects * k} picks sat off the device's\n")
                served_every_call(t)
                if (!empty(pinned)) {
                    feed_steps_within(t, hosted, "micro pick log, the host form under the whole form's picks: ", MICRO_PROMPT, pinned, got, toks, PICKS_BAR_REL, "the host form under the device's picks", "the whole form")
                    picks_control(t, off_by_one, free, got)
                }
                delete hosted
                delete shifted
                delete off_by_one
                delete pinned
                delete own
                delete free
                delete got
                delete tape
                delete toks
                delete prompt
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! two sessions on two mirror regions of `tr`, each prefilled and then stepped a row at a time in turn: every row of each what
//! the session reads alone on the same load, within the split bar, the row one step off past it
def private micro_two_regions(t : T?; tr : Model; form : string; na : int64 = MICRO_PROMPT; nb : int64 = 57l) {
    let vocab = tr.config.vocab_size
    var pa <- resident_prompt(na)
    var pb <- ramp_ids(nb, 0l, 3000l, 91l, 6000l)
    var fa <- resident_feed(4l)
    var fb <- ramp_ids(4l, 0l, 2500l, 71l, 4500l)
    var alone_a <- feed_alone(tr, mirror_kv_dtype(), pa, fa)
    var alone_b <- feed_alone(tr, mirror_kv_dtype(), pb, fb)
    var sa <- create_session(tr, mirror_kv_dtype())
    var sb <- create_session(tr, mirror_kv_dtype())
    var got_a, got_b : array<array<float>>
    got_a |> reserve(long_length(fa) + 1l)
    got_b |> reserve(long_length(fb) + 1l)
    forward_prefill(tr, sa, pa, long_length(pa), 0l)
    got_a |> emplace <| logits_of(sa, vocab)
    forward_prefill(tr, sb, pb, long_length(pb), 0l)
    got_b |> emplace <| logits_of(sb, vocab)
    t |> success(sa.rdec_region != sb.rdec_region, "{form}: the two sessions sit in different mirror regions ({sa.rdec_region}, {sb.rdec_region})")
    for (st in range64(long_length(fa))) {
        forward(tr, sa, fa[st], long_length(pa) + st)
        got_a |> emplace <| logits_of(sa, vocab)
        forward(tr, sb, fb[st], long_length(pb) + st)
        got_b |> emplace <| logits_of(sb, vocab)
    }
    served_every_call(t)
    feed_steps_within(t, tr, "{form}, session A beside B: ", long_length(pa), got_a, alone_a, fa, split_bar_rel(), "the session beside another", "the session alone")
    feed_steps_within(t, tr, "{form}, session B beside A: ", long_length(pb), got_b, alone_b, fb, split_bar_rel(), "the session beside another", "the session alone")
    delete sa
    delete sb
    delete got_a
    delete got_b
    delete alone_a
    delete alone_b
    delete fa
    delete fb
    delete pa
    delete pb
}

let private QSA_PAST = 3400l             //! a prompt well past the indexer's dense rows (2052 on the fixture): a query there drops four blocks in ten
let private QSA_CTX = 8192l              //! the context the carry cell's load asks whole: room for its prompts, the indexer planes bounded
let private QSA_STEPS = 6l
let private QSA_CARRY_BAR_REL = 1.0e-4   //! of a row's max: a moved session's rows against the rows of the session that never moved
let private QSA_KEY_ROWS = 512l          //! the positions whose raw keys the pool leg reads back, from position 0 and up to the prompt's end

//! `sa` prefilled with `pa`, the one region then taken by another session's prefill of `pb`, and `sa` stepped over `toks`: the
//! prompt's row and each step's, the first step taking the region back
def private indexer_rows_taken(t : T?; tr : Model; pa, pb, toks : array<int64>; what : string) : array<array<float>> {
    let vocab = tr.config.vocab_size
    let na = long_length(pa)
    var rows : array<array<float>>
    rows |> reserve(long_length(toks) + 1l)
    var sa <- create_session(tr, mirror_kv_dtype())
    var sb <- create_session(tr, mirror_kv_dtype())
    let stashes0 = moe_gpu_resident_stashes()
    forward_prefill(tr, sa, pa, na, 0l)
    rows |> emplace <| logits_of(sa, vocab)
    forward_prefill(tr, sb, pb, long_length(pb), 0l)
    t |> success(moe_gpu_resident_stashes() > stashes0, "{what}: the session's rows went down to its host as the other session took the region ({moe_gpu_resident_stashes() - stashes0} saves)")
    for (st in range64(long_length(toks))) {
        forward(tr, sa, toks[st], na + st)
        rows |> emplace <| logits_of(sa, vocab)
    }
    served_every_call(t)
    delete sa
    delete sb
    return <- rows
}

//! the largest gap of `got`'s rows off `want`'s, each of its own row's max
def private rows_gap_rel(got, want : array<array<float>>) : float {
    var worst = 0.0
    for (g, w in got, want) {
        worst = max(worst, logits_maxdiff(g, w) / max(logits_maxabs(w), 1.0e-6))
    }
    return worst
}

//! the selected region's raw indexer keys of positions [row0, row0 + n), a slot after a slot
def private region_keys(tr : Model; row0, n : int64) : array<uint16> {
    var keys : array<uint16>
    keys |> reserve_resize(qsa_slot_count(tr.config) * n * tr.config.indexer_head_size)
    rdec_qsa_rows(row0, n, unsafe(addr(keys[0])), false)
    return <- keys
}

//! a device-home session prefilled with `pa` goes down to a paged carrier, another session's prefill of `pb` overwrites the one
//! region, and the carrier comes up into a fresh session: the region's raw indexer keys at the prompt's start and at its end,
//! before the park (`first`) and after the import (`second`); empty where a move declined
def private indexer_keys_pooled(t : T?; tr : Model; pa, pb : array<int64>; what : string) : tuple<first : array<uint16>; second : array<uint16>> {
    let na = long_length(pa)
    var first, second : array<uint16>
    var down <- create_device_session(tr, gpu_device_session_dtype())
    forward_prefill(tr, down, pa, na, 0l)
    rdec_select_region(down.rdec_region)
    delete first
    first <- region_keys(tr, 0l, QSA_KEY_ROWS)
    first |> push_from(region_keys(tr, na - QSA_KEY_ROWS, QSA_KEY_ROWS))
    let claim = gpu_device_kv_park(down)
    delete down
    var pool <- create_kv_pool(tr, 64l, gpu_device_session_dtype())
    var carrier <- create_session(tr, pool)
    let went = gpu_device_kv_export(tr, claim, carrier, 0l, na)
    t |> success(went, "{what}: the prefix went down to the pool's pages")
    var other <- create_device_session(tr, gpu_device_session_dtype())
    forward_prefill(tr, other, pb, long_length(pb), 0l)
    gpu_device_kv_park(other)
    delete other
    var up <- create_device_session(tr, gpu_device_session_dtype())
    let came = went && gpu_device_kv_import(tr, up, carrier, na)
    t |> success(came, "{what}: and came up into a fresh session")
    if (came) {
        rdec_select_region(up.rdec_region)
        delete second
        second <- region_keys(tr, 0l, QSA_KEY_ROWS)
        second |> push_from(region_keys(tr, na - QSA_KEY_ROWS, QSA_KEY_ROWS))
    }
    gpu_device_kv_park(up)
    served_every_call(t)
    delete up
    delete carrier
    delete pool
    return (first <- first, second <- second)
}

//! a session whose rows went down with the carry off - its host holds no indexer keys - steps with the carry back on: the text of
//! the refusal its take of the region ends in, "" where the step went through
def private indexer_take_refusal(tr : Model; pa, pb : array<int64>; tok : int64) : string {
    var why = ""
    var sa <- create_session(tr, mirror_kv_dtype())
    var sb <- create_session(tr, mirror_kv_dtype())
    set_rdec_qsa_carry_probe(false)
    forward_prefill(tr, sa, pa, long_length(pa), 0l)
    forward_prefill(tr, sb, pb, long_length(pb), 0l)
    set_rdec_qsa_carry_probe(true)
    try {
        forward(tr, sa, tok, long_length(pa))
    } recover {
        why = this_context().last_exception
    }
    delete sa
    delete sb
    return why
}

[test(description = "On micro-qwen4exp on the Vulkan home at one mirror region, behind a 3400-token prompt past the indexer's dense rows: a session whose region another session takes reads, once it takes the region back, the rows the session that never moved reads over six steps within 1e-4 of a row's max, and a prefix that goes down to the pool's pages and comes up into a fresh session finds the raw indexer keys it left, bit for bit; with the carry switched off the first reads other rows and the second other keys, and a session whose rows went down with no keys is refused by name as it takes a region")]
def test_gpu_resident_hc_micro_indexer_rows(t0 : T?) {
    t0 |> run("micro-qwen4exp: a session's raw indexer keys ride its K/V rows' moves") @(t : T?) {
        if (!micro_ready(t) || !vulkan_home_asked(t, "the indexer's device seat is the Vulkan tier's")) return
        with_dasllama_jobque_() {
            var tr <- load_micro_form(0l, 1l, QSA_CTX)
            t |> success(moe_gpu_resident_active(), "the whole-model driver armed on one mirror region (the load log names any decline)")
            if (moe_gpu_resident_active()) {
                tr.config.seq_len = min(tr.config.seq_len, QSA_CTX)   // the sessions size their host rows to the context the load asked
                t |> success(QSA_PAST == 3400l && QSA_STEPS == 6l && QSA_PAST > qsa_dense_rows(tr.config) + 1024l,
                    "the 3400-token prompt runs well past the indexer's dense rows ({qsa_dense_rows(tr.config)}), six steps after it")
                var pa <- resident_prompt(QSA_PAST)
                var pb <- ramp_ids(QSA_PAST, 0l, 3000l, 91l, 6000l)
                var toks <- resident_feed(QSA_STEPS)
                var want <- feed_alone(tr, mirror_kv_dtype(), pa, toks)
                let carry0 = rdec_qsa_carry_probe()
                with_put_back($ {
                    set_rdec_qsa_carry_probe(carry0)
                }) {
                    set_rdec_qsa_carry_probe(true)
                    var moved <- indexer_rows_taken(t, tr, pa, pb, toks, "the carry on")
                    let gap = rows_gap_rel(moved, want)
                    t |> success(all_finite(moved[0]) && gap <= QSA_CARRY_BAR_REL, "a session that took its region back reads the rows of the session that never moved ({gap} of a row's max against {QSA_CARRY_BAR_REL})")
                    feed_steps_within(t, tr, "micro indexer rows, the region taken back: ", QSA_PAST, moved, want, toks, QSA_CARRY_BAR_REL, "the moved session", "the session that never moved")
                    var keys <- indexer_keys_pooled(t, tr, pa, pb, "the carry on")
                    if (!empty(keys.second)) {
                        t |> equal(mismatch_exact(keys.second, keys.first), 0, "the prefix found the raw indexer keys it left, at its start and at its end, bit for bit ({length(keys.first)} halves)")
                    }
                    set_rdec_qsa_carry_probe(false)
                    var left <- indexer_rows_taken(t, tr, pa, pb, toks, "the carry off")
                    let left_gap = rows_gap_rel(left, want)
                    to_log(LOG_INFO, "micro indexer rows: the moved session sits {gap} of a row's max off the session that never moved with the carry on, {left_gap} with it off\n")
                    t |> success(all_finite(left[0]) && left_gap > 10.0 * QSA_CARRY_BAR_REL, "control: with the keys left behind the moved session reads other rows ({left_gap} of a row's max)")
                    var stale <- indexer_keys_pooled(t, tr, pa, pb, "the carry off")
                    if (!empty(stale.second)) {
                        to_log(LOG_INFO, "micro indexer rows: of {length(stale.first)} raw key halves the fresh session finds {mismatch_exact(stale.second, stale.first)} changed with the carry off\n")
                        t |> success(mismatch_exact(stale.second, stale.first) > 0, "control: with the keys left behind the fresh session finds another session's keys ({mismatch_exact(stale.second, stale.first)} halves differ)")
                    }
                    let why = indexer_take_refusal(tr, pa, pb, toks[0])
                    t |> success(find(why, "brings no indexer rows of its own") >= 0, "a session whose rows went down with no indexer keys is refused by name as it takes a region: '{why}'")
                    delete moved
                    delete left
                    delete keys
                    delete stale
                }
                delete want
                delete pa
                delete pb
                delete toks
            }
            delete tr
            moe_gpu_drop_model()
        }
    }
}

//! micro-qwen4exp on one region of `QSA_CTX` positions with an indexer key plane held to `range_bytes`, and the indexer's
//! device buffer `no_room_at` (from 1; 0 = none) finding no room: whether the driver armed, the model's indexer layers, and the
//! text the load failed with
def private indexer_under_probe(range_bytes : int64; no_room_at : int64 = 0l) : tuple<armed : bool; layers : int64; why : string> {
    var armed = false
    var layers = 0l
    var why : string
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let was = vk_qsa_probe()
        set_vk_qsa_probe(range_bytes, no_room_at)
        why = panic_text() $ {
            var tr <- load_micro_form(0l, 1l, QSA_CTX)
            armed = moe_gpu_resident_active()
            layers = qsa_slot_count(tr.config)
            delete tr
        }
        set_vk_qsa_probe(was.range_bytes, was.no_room_at)
        moe_gpu_drop_model()
    }
    return (armed = armed, layers = layers, why = why)
}

[test(description = "On micro-qwen4exp on the Vulkan home every indexer layer's keys have a storage range of their own: with the range pinned at one layer's raw-key plane - a quarter of the four indexer layers' keys - the driver arms, and a byte under it, or with no room for one of the indexer's buffers - the first layer's raw keys, the first pooled keys, the projection weights, the rope's frequencies - the load fails by the indexer's name, and the model drop leaves no device byte counted")]
def test_gpu_resident_hc_micro_indexer_range(t0 : T?) {
    return if (!family_on(t0, "qwen4exp"))
    t0 |> run("micro-qwen4exp: an indexer layer's key plane is its own storage range") @(t : T?) {
        if (!micro_ready(t) || !vulkan_home_asked(t, "the indexer's key planes are the Vulkan tier's")) return
        if (g_env_vulkan.vk_kv32 != 0l) {
            t |> skip("DASLLAMA_VK_KV32=1 arms the f32 mirror, which the indexer declines - the cell needs it unset")
            return
        }
        with_dasllama_jobque_() {
            let layer_bytes = QSA_CTX * 128l * 2l   // a 128-wide key of halves a position
            let held = indexer_under_probe(layer_bytes)
            var bufs = 0l   // the buffers the armed indexer asked
            static_if (typeinfo builtin_module_exists(vulkan)) {
                bufs = vk_qsa_buf_count()
            }
            t |> success(held.armed, "a range of one layer's {layer_bytes} raw-key bytes holds the indexer ('{held.why}')")
            t |> equal(held.layers, 4l, "... whose keys take four layers")
            let short = indexer_under_probe(layer_bytes - 1l)
            t |> success(!short.armed && find(short.why, "the QSA indexer's seats declined") >= 0, "a byte under it fails the load by name: '{short.why}'")
            static_if (typeinfo builtin_module_exists(vulkan)) {
                for (at in fixed_array(1l, held.layers + 1l, bufs - 2l, bufs)) {   // a raw-key plane, a pooled-key plane, the projection weights, the frequencies
                    let full = indexer_under_probe(0l, at)
                    t |> success(!full.armed && find(full.why, "the QSA indexer's seats declined") >= 0, "no room for buffer {at} of {bufs} fails the load by name: '{full.why}'")
                    t |> equal(vk_qsa_buf_count(), at, "... with no buffer asked after it")
                    t |> equal(g_gpu.own_dev_bytes, 0l, "... and the drop after it leaves no device byte counted against this context")
                }
            }
        }
    }
}

let private QSA_DEEP_CTX = 131072l    //! a context whose score rows take five parts
let private QSA_DEEP_PROMPT = 99000l  //! ... and a prompt whose last windows see past three of them
let private QSA_DEEP_BAR_REL = 1.0e-6 //! the logged compare's bar, under the bit-for-bit one: the row one step off has to land past it

struct private QsaDeepWalk {
    rows : array<array<float>>   //! the prompt's row, then a row a fed token
    ctx : int64                  //! the context the load took
    layers : int64               //! the trunk's indexer layers
    window : int64               //! the recordings of the parts' first stamp by the prompt
    steps : int64                //! ... and by the fed steps, whose one command replays
}

//! micro-qwen4exp at a `QSA_DEEP_CTX` context, its indexer held to one workgroup a row under `one_wg`: `prompt` and `toks` fed after it
[cold_path]
def private indexer_deep_walk(t : T?; prompt, toks : array<int64>; one_wg : bool) : QsaDeepWalk {
    var walk : QsaDeepWalk
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let was = vk_qsa_one_wg_probe()
        with_put_back($ {
            set_vk_qsa_one_wg_probe(was)
        }) {
            set_vk_qsa_one_wg_probe(one_wg)
            var tr <- load_micro_form(0l, 1l, QSA_DEEP_CTX)
            t |> success(moe_gpu_resident_active(), "the whole-model driver armed at a {QSA_DEEP_CTX} context (the load log names any decline)")
            if (moe_gpu_resident_active()) {
                walk.ctx = min(tr.config.seq_len, gpu_device_session_ctx_())
                walk.layers = qsa_trunk_slots(tr.config)
                tr.config.seq_len = walk.ctx
                let key = "qsa_selp1_cls_spv"
                let c0 = max(census(key), 0l)
                var c1 = c0
                var s <- create_session(tr, mirror_kv_dtype())
                walk.rows <- feed_logits(tr, s, prompt, toks) $ {
                    c1 = max(census(key), 0l)
                }
                walk.window = c1 - c0
                walk.steps = max(census(key), 0l) - c1
                served_every_call(t)
                delete s
            }
            delete tr
            moe_gpu_drop_model()
        }
    }
    return <- walk
}

//! whether this run's Vulkan device serves the indexer's selection in parts, its skip registered where not
def private qsa_parts_ready(t : T?) : bool {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (g_env_vulkan.vk_kv32 != 0l) {
            t |> skip("DASLLAMA_VK_KV32=1 arms the f32 mirror, which the indexer declines - the cell needs it unset")
            return false
        }
        if (!vk_moe_init()) {
            t |> skip("no Vulkan device")
            return false
        }
        if (!qsa_select_parts_device_fits()) {
            t |> skip("the selection in parts needs 1,024-thread workgroups in subgroups of 32 ({g_gpu.max_wg_invocations} invocations, subgroups of {g_gpu.subgroup_size} here)")
            return false
        }
        return true
    } else {
        return false
    }
}

[test(description = "Driver against itself, on micro-qwen4exp on the Vulkan home at a 131072-position context behind a 99000-token prompt: the indexer's selection in parts serves the deep windows and every indexer layer of the fed steps' command - none with the probe holding the load to one workgroup a row - and the prompt's row and six fed steps' rows are the one-workgroup load's bit for bit, each a step off another row of it")]
def test_gpu_resident_hc_micro_indexer_deep(t0 : T?) {
    return if (!family_on(t0, "qwen4exp"))
    t0 |> run("micro-qwen4exp: the selection in parts behind a 99000-token prompt") @(t : T?) {
        if (!micro_ready(t) || !vulkan_home_asked(t, "the one-workgroup probe is the Vulkan tier's") || !qsa_parts_ready(t)) return
        with_dasllama_jobque_() {
            var pa <- resident_prompt(QSA_DEEP_PROMPT)
            var toks <- resident_feed(QSA_STEPS)
            t |> equal(long_length(pa), 99000l, "the prompt is 99000 tokens")
            t |> equal(long_length(toks), 6l, "six steps are fed after it")
            var want <- indexer_deep_walk(t, pa, toks, true)
            var got <- indexer_deep_walk(t, pa, toks, false)
            t |> equal(got.ctx, 131072l, "the load took the 131072-position context")
            t |> equal(want.window + want.steps, 0l, "control: the one-workgroup load records no part")
            t |> success(got.window > 0l && got.window <= got.layers * 8l, "the windows past 98304 positions, where a row takes four parts, select in parts and the ones under it do not ({got.window} recorded over {got.layers} layers)")
            t |> equal(got.steps, got.layers, "every indexer layer of the fed steps' one command selects in parts")
            t |> equal(long_length(got.rows), 7l, "the prompt's row and six steps' rows landed")
            if (long_length(got.rows) == 7l && long_length(want.rows) == 7l) {
                feed_steps_within(t, "micro indexer deep: ", QSA_DEEP_PROMPT, got.rows, want.rows, toks, QSA_DEEP_BAR_REL, "the load in parts", "the one-workgroup load")
                for (st, g, w in count(), got.rows, want.rows) {
                    t |> success(all_finite(g), "row {st} is finite")
                    t |> equal(mismatch_exact(g, w), 0, "row {st} is the one-workgroup load's bit for bit")
                }
            }
            delete got
            delete want
            delete pa
            delete toks
        }
    }
}

let private QSA_CODEC_BAR_REL = 0.3   //! of a row's max: a block-codec load's rows against the f16 load's on the same ids (reads 0.16 to 0.21; a step back 0.75)

//! the census key of an indexer layer's pick-list row stamp over a mirror in codec `kv`
def private qsa_stamp_key(kv : KVDtype) : string {
    return "da_attn_q8_qsa_cls_spv" if (kv == KVDtype.q8_0)
    return "da_attn_tq4_qsa_cls_spv" if (kv == KVDtype.tq4)
    return "da_attn_nv4_qsa_cls_spv" if (kv == KVDtype.nvfp4)
    return "da_attn_f16_qsa_cls_spv"
}

//! the indexer's window tiles over a float mirror and (`blk`) over a block codec's: the gather tiles, then the masked ones
let private QSA_GATHER_TILES = fixed_array("fa_gather_h256_g_cls_spv", "fa_gather_h256_g_f16_cls_spv")
let private QSA_GATHER_TILES_BLK = fixed_array("fa_gather_h256_g_blk_cls_spv", "fa_gather_h256_g_f16_blk_cls_spv")
let private QSA_MASKED_TILES = fixed_array("fa_khr_h256_g_qsa_cls_spv", "fa_khr_h256_g_f16_qsa_cls_spv", "fa_khr_h256_qsa_cls_spv",
    "fa_cm2_h256_g_qsa_cls_spv", "fa_cm2_h256_g_f16_qsa_cls_spv", "fa_cm2_h256_qsa_cls_spv")
let private QSA_MASKED_TILES_BLK = fixed_array("fa_khr_h256_g_qsa_blk_cls_spv", "fa_khr_h256_g_f16_qsa_blk_cls_spv", "fa_khr_h256_qsa_blk_cls_spv",
    "fa_cm2_h256_g_qsa_blk_cls_spv", "fa_cm2_h256_g_f16_qsa_blk_cls_spv", "fa_cm2_h256_qsa_blk_cls_spv")

def private census_of(keys) : int64 {
    var n = 0l
    for (key in keys) {
        n += max(census(key), 0l)
    }
    return n
}

//! the dispatches counted so far on the indexer's window tiles: `gather` and `masked` on the stamps of the mirror asked, `other` on
//! the stamps of the other kind of mirror
def private qsa_window_census(blk : bool) : tuple<gather : int64; masked : int64; other : int64> {
    let float_gather = census_of(QSA_GATHER_TILES)
    let float_masked = census_of(QSA_MASKED_TILES)
    let blk_gather = census_of(QSA_GATHER_TILES_BLK)
    let blk_masked = census_of(QSA_MASKED_TILES_BLK)
    return (gather = blk ? blk_gather : float_gather, masked = blk ? blk_masked : float_masked, other = blk ? float_gather + float_masked : blk_gather + blk_masked)
}

//! the knobs the window's gather pick reads, named for an assert's text
def private gather_knobs : string {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        return "DASLLAMA_VK_QSA_GATHER={g_env_vulkan.vk_qsa_gather}, cm2 flash {cm2_fa_on()}"
    } else {
        return ""
    }
}

//! whether a window of picking rows alone gathers on this device and setting, the engine's pick: on a cm2 device under
//! DASLLAMA_VK_QSA_GATHER, on a KHR-only one always; under tq4 the window's tiles carry no gate and it never does
def private qsa_gather_on(kv : KVDtype) : bool {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        return false if (kv == KVDtype.tq4 || !khr_kq_tile_on())
        return !cm2_fa_on() || g_env_vulkan.vk_qsa_gather
    } else {
        return false
    }
}

//! whether a window past the dense rows takes the indexer's tiles on this device and setting: flash attention on and a
//! cooperative-matrix tile path
def private qsa_window_tiles_on() : bool {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        return vk_fa_on() && (cm2_fa_on() || khr_kq_tile_on())
    } else {
        return false
    }
}

struct private QsaCodecWalk {
    rows : array<array<float>>     //! the prompt's row, then a row a fed token; empty where the load did not serve the codec
    pieces : table<int64; string>  //! each row's argmax, decoded by the load
    own : int64                    //! the dispatches on the codec's pick-list stamp
    f16 : int64                    //! ... on the f16 one
    codecs : int64                 //! ... on the three block codecs' pick-list stamps together
    gather : int64                 //! ... on the mirror's own gather tiles
    masked : int64                 //! ... on the mirror's own masked tiles
    other : int64                  //! ... on the window tiles of the other kind of mirror, float or block codec
    short_window : int64           //! ... on the window tiles over a prompt of `MICRO_PROMPT` rows, under the dense rows
    dense_rows : int64             //! the indexer's dense rows on the load
}

let private QSA_CODECS = fixed_array(KVDtype.q8_0, KVDtype.tq4, KVDtype.nvfp4)

//! the dispatches counted so far on the three block codecs' pick-list stamps
def private qsa_codec_census() : int64 {
    var n = 0l
    for (kv in QSA_CODECS) {
        n += max(census(qsa_stamp_key(kv)), 0l)
    }
    return n
}

//! micro-qwen4exp loaded at one region under mirror codec `kv`: `prompt`'s row and the row of each of `toks` fed after it, with
//! what the walk counted on the pick-list stamps and the window tiles, then a short prompt's window on the same load
def private micro_codec_walk(t : T?; kv : KVDtype; prompt, toks : array<int64>) : QsaCodecWalk {
    var walk : QsaCodecWalk
    let rows_before = pf_window_rows_pin()
    set_pf_window_rows_pin(1024l)   // the window at 2048 holds the first picking row, so it masks; the one at 3072 holds picking rows alone, so it gathers
    with_put_back($ {
        set_pf_window_rows_pin(rows_before)
    }) {
        micro_codec_load(t, walk, kv, prompt, toks)
    }
    return <- walk
}

def private micro_codec_load(t : T?; var walk : QsaCodecWalk&; kv : KVDtype; prompt, toks : array<int64>) {
    with_gpu_kv_dtype(t, kv) {
        var tr <- load_micro_form(0l, 1l, QSA_CTX)
        t |> success(moe_gpu_resident_active(), "the whole-model driver armed under a {kv} mirror (the load log names any decline)")
        t |> equal(mirror_kv_dtype(), kv, "an indexer model's sessions take the {kv} mirror asked")
        if (moe_gpu_resident_active() && mirror_kv_dtype() == kv) {
            tr.config.seq_len = min(tr.config.seq_len, QSA_CTX)
            walk.dense_rows = qsa_dense_rows(tr.config)
            let own0 = census(qsa_stamp_key(kv))
            let f16_0 = census(qsa_stamp_key(KVDtype.f16))
            let codecs0 = qsa_codec_census()
            let blk = kv_block_codec(kv)
            let window0 = qsa_window_census(blk)
            walk.rows <- feed_alone(tr, kv, prompt, toks)
            walk.own = census(qsa_stamp_key(kv)) - own0
            walk.f16 = census(qsa_stamp_key(KVDtype.f16)) - f16_0
            walk.codecs = qsa_codec_census() - codecs0
            let window1 = qsa_window_census(blk)
            walk.gather = window1.gather - window0.gather
            walk.masked = window1.masked - window0.masked
            walk.other = window1.other - window0.other
            for (r in walk.rows) {
                let id = argmax_of(r)
                walk.pieces[id] = decode_(tr, [id])
            }
            let none : array<int64>
            var short_prompt <- resident_prompt(MICRO_PROMPT)
            let short0 = qsa_window_census(blk)
            var short_rows <- feed_alone(tr, kv, short_prompt, none)
            let short1 = qsa_window_census(blk)
            walk.short_window = short1.gather + short1.masked + short1.other - short0.gather - short0.masked - short0.other
            delete short_rows
            delete short_prompt
        }
        delete tr
        moe_gpu_drop_model()
    }
}

//! the window tiles load `kv` ran: the masked ones for the window that holds the first picking row, the gather ones for the window past
//! it where the device gathers, none of the other kind of mirror's
def private check_window_tiles(t : T?; kv : KVDtype; walk : QsaCodecWalk; tiles : bool) {
    return if (!tiles)
    t |> success(walk.masked > 0l, "the {kv} load's window on the first picking row took its own masked tile ({walk.masked} dispatches)")
    let knobs = gather_knobs()
    t |> equal(walk.gather > 0l, qsa_gather_on(kv), "the {kv} load's window of picking rows alone took its own gather tile where the device gathers ({walk.gather} dispatches; {knobs})")
    t |> equal(walk.masked + walk.gather, 6l, "the {kv} load's two 1024-row windows past the dense rows took 6 window tiles ({walk.masked} masked, {walk.gather} gather)")
    t |> equal(walk.other, 0l, "control: the {kv} load ran no window tile of the other kind of mirror")
}

[test(description = "On micro-qwen4exp on the Vulkan home at one mirror region, behind a 3400-token prompt past the indexer's dense rows, a load under each block codec - q8_0, tq4, nvfp4 - serves the codec asked on an indexer model, lands the prompt's row and six fed steps within 0.3 of a row's max of the f16 load's rows on the same ids, each row's f16 neighbour one step off outside that bar, counts its steps on the codec's own pick-list stamp and none on the f16 one or another codec's, the f16 load none on any codec's, and its 1024-row windows attend over their picks on the mirror's own tiles - the masked one on the window with the first picking row, the gather one past it (tq4's masked too) - a 40-token prompt under the dense rows on none")]
def test_gpu_resident_hc_micro_indexer_codecs(t0 : T?) {
    t0 |> run("micro-qwen4exp: the indexer's rows over a block-codec mirror") @(t : T?) {
        if (!micro_ready(t) || !vulkan_home_asked(t, "the cell holds the Vulkan tier's indexer seats over a block codec")) return
        if (g_env_vulkan.vk_kv32 != 0l) {
            t |> skip("DASLLAMA_VK_KV32=1 arms the f32 mirror over every codec the cell asks - the cell needs it unset")
            return
        }
        with_dasllama_jobque_() {
            var pa <- resident_prompt(QSA_PAST)
            var toks <- resident_feed(QSA_STEPS)
            t |> equal(long_length(pa), 3400l, "the prompt is 3400 tokens")
            var f16 <- micro_codec_walk(t, KVDtype.f16, pa, toks)
            t |> equal(long_length(f16.rows), 7l, "the f16 load landed the prompt's row and six fed steps' rows")
            t |> success(long_length(pa) > f16.dense_rows + 1024l && MICRO_PROMPT < f16.dense_rows,
                "the prompt runs past the indexer's dense rows ({f16.dense_rows}) and the short prompt ({MICRO_PROMPT}) sits under them")
            let tiles = qsa_window_tiles_on()
            if (!tiles) {
                t |> skip("the window's indexer tiles need flash attention (DASLLAMA_VK_FA) and a cooperative-matrix tile path: this load's window attends densely, and the tile counts are not read")
            }
            t |> success(f16.own > 0l, "the f16 load's steps took the pick-list stamp ({f16.own})")
            check_window_tiles(t, KVDtype.f16, f16, tiles)
            t |> equal(f16.codecs, 0l, "control: the f16 load's steps took no block codec's pick-list stamp")
            t |> equal(f16.short_window, 0l, "control: the f16 load's {MICRO_PROMPT}-token window, under the dense rows, took no indexer tile")
            for (kv in QSA_CODECS) {
                var got <- micro_codec_walk(t, kv, pa, toks)
                if (!empty(got.rows) && !empty(f16.rows)) {
                    t |> equal(long_length(got.rows), 7l, "the {kv} load landed the prompt's row and six fed steps' rows")
                    feed_steps_within(t, "micro indexer codecs, the {kv} load: ", QSA_PAST, got.rows, f16.rows, toks, QSA_CODEC_BAR_REL,
                            "the {kv} load", "the f16 load") $(id) {
                        return got.pieces?[id] ?? (f16.pieces?[id] ?? "")
                    }
                    to_log(LOG_INFO, "micro indexer codecs: the {kv} load: {got.own} pick-list dispatches, {got.gather} gather and {got.masked} masked window tiles\n")
                    t |> success(got.own > 0l && got.f16 == 0l && got.codecs == got.own,
                        "the {kv} load's steps ran on its own pick-list stamp ({got.own}) and none on the f16 one ({got.f16}) or another codec's ({got.codecs - got.own})")
                    check_window_tiles(t, kv, got, tiles)
                    t |> equal(got.short_window, 0l, "control: the {kv} load's {MICRO_PROMPT}-token window, under the dense rows, took no indexer tile")
                }
                delete got
            }
            delete f16
            delete pa
            delete toks
        }
    }
}

[test(description = "On micro-qwen4exp loaded at two mirror regions the driver arms in the whole form and under a host-layers ask, and two sessions stepped in turn each read what they read alone, the n-gram ring and the recurrent state a region's own")]
def test_gpu_resident_hc_micro_two_regions(t : T?) {
    t |> run("micro-qwen4exp on two mirror regions: two sessions in turn, each against itself alone, in both forms") @(t : T?) {
        if (!micro_ready(t) || !vulkan_home_asked(t, "the chain's whole form - its routed experts on the device - is the Vulkan tier's")) return
        with_dasllama_jobque_() {
            for (host_layers in [0l, 1l]) {
                let form = host_layers == 0l ? "the whole form" : "the host form"
                var tr <- load_micro_form(host_layers, 2l)
                t |> success(moe_gpu_resident_active(), "{form}: the whole-model driver armed at two mirror regions (the load log names any decline)")
                t |> equal(gpu_resident_host_layers() > 0l, host_layers > 0l, "{form}: the plan's host layers are the form's ({gpu_resident_host_layers()})")
                if (moe_gpu_resident_active()) {
                    micro_two_regions(t, tr, form)
                }
                delete tr
            }
        }
    }
}

//! `blk` with the device's alternate stamps pinned off, the pin put back after: the row command and the rows command then
//! ride like tiles, where under the alternates the two round apart and the fixture's random experts flip a near-tie
def private with_like_tiles(blk : block<() : void>) {
    let stamps = vk_alt_stamps()
    set_vk_alt_stamps(0l)
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let rules = vk_alt_device_rules_()
        set_vk_alt_device_rules_(false)   // an AMD device's own rule would hold its alternates on
        with_put_back($ {
            set_vk_alt_device_rules_(rules)
            set_vk_alt_stamps(stamps)
        }) {
            invoke(blk)
        }
    } else {
        with_put_back($ {
            set_vk_alt_stamps(stamps)
        }) {
            invoke(blk)
        }
    }
}

[test(description = "On micro-qwen4exp, the device's alternate stamps pinned off, a batched step over two sessions on two mirror regions reads each row as its session reads it alone within the split bar of like tiles: every row served on the device, each with its own session's n-gram side row")]
def test_gpu_resident_hc_micro_batched_step(t : T?) {
    t |> run("micro-qwen4exp, a batched step over two sessions: each row against its session alone") @(t : T?) {
        if (!micro_ready(t) || !vulkan_home_asked(t, "several streams' rows in one command need the chain's whole form, the Vulkan tier's")) return
        with_like_tiles() {
            micro_batched_step(t)
        }
    }
}

[test(description = "On micro-qwen4exp loaded at two mirror regions on the Vulkan home, behind prompts of 3400 and 3000 tokens past the indexer's dense rows, two sessions stepped in turn and then in batched steps each read what they read alone: a session's raw and pooled indexer keys are its own region's")]
def test_gpu_resident_hc_micro_regions_past_dense(t0 : T?) {
    return if (!family_on(t0, "qwen4exp"))
    t0 |> run("micro-qwen4exp on two mirror regions, both prompts past the indexer's dense rows") @(t : T?) {
        if (!micro_ready(t) || !vulkan_home_asked(t, "the indexer's device seat is the Vulkan tier's")) return
        with_like_tiles() {
            with_dasllama_jobque_() {
                var tr <- load_micro_form(0l, 2l, QSA_CTX)
                t |> success(moe_gpu_resident_active(), "the whole-model driver armed at two mirror regions (the load log names any decline)")
                if (moe_gpu_resident_active()) {
                    tr.config.seq_len = min(tr.config.seq_len, QSA_CTX)   // the sessions size their host rows to the context the load asked
                    t |> success(3000l > qsa_dense_rows(tr.config) + 512l, "both prompts run well past the indexer's dense rows ({qsa_dense_rows(tr.config)})")
                    micro_two_regions(t, tr, "past the dense rows", QSA_PAST, 3000l)
                    micro_batched_rows(t, tr, QSA_PAST, 3000l)
                }
                delete tr
            }
        }
    }
}

def private micro_batched_step(t : T?) {
    with_dasllama_jobque_() {
        var tr <- load_micro_form(0l, 2l)
        micro_batched_rows(t, tr, MICRO_PROMPT, 57l)
        delete tr
    }
}

//! two sessions on two mirror regions of `tr`, prefilled with `na` and `nb` tokens and stepped in batched steps: every row of each
//! what the session reads alone on the same load
def private micro_batched_rows(t : T?; tr : Model; na, nb : int64) {
    t |> success(moe_gpu_resident_active(), "the whole-model driver armed at two mirror regions (the load log names any decline)")
    t |> equal(vk_alt_stamps(), 0l, "the load left the alternate stamps pinned off: the row command and the rows command ride like tiles")
    let vocab = tr.config.vocab_size
    var pa <- resident_prompt(na)
    var pb <- ramp_ids(nb, 0l, 3000l, 91l, 6000l)
    var fa <- resident_feed(4l)
    var fb <- ramp_ids(4l, 0l, 2500l, 71l, 4500l)
    var alone_a <- feed_alone(tr, mirror_kv_dtype(), pa, fa)
    var alone_b <- feed_alone(tr, mirror_kv_dtype(), pb, fb)
    var sa <- create_session(tr, mirror_kv_dtype())
    var sb <- create_session(tr, mirror_kv_dtype())
    var got_a, got_b : array<array<float>>
    eval(tr, sa, pa)   // `eval` advances `n_past`, the position a batched step reads
    got_a |> emplace <| logits_of(sa, vocab)
    eval(tr, sb, pb)
    got_b |> emplace <| logits_of(sb, vocab)
    with_batch_rows(tr, sa, sb) $(var ws; var sess) {
        for (st in range64(long_length(fa))) {
            var toks <- [fa[st], fb[st]]
            eval_batch(tr, ws, sess, toks)
            delete toks
            got_a |> emplace <| logits_of(sa, vocab)
            got_b |> emplace <| logits_of(sb, vocab)
        }
    }
    served_every_call(t)
    feed_steps_within(t, tr, "batched step, row A: ", long_length(pa), got_a, alone_a, fa, SPLIT_BAR_REL, "the batched row", "the session alone")
    feed_steps_within(t, tr, "batched step, row B: ", long_length(pb), got_b, alone_b, fb, SPLIT_BAR_REL, "the batched row", "the session alone")
    delete sa
    delete sb
    delete got_a
    delete got_b
    delete alone_a
    delete alone_b
    delete fa
    delete fb
    delete pa
    delete pb
}

let private JOINT_TOKENS = 12l

//! `blk` with the decode attention's wave pinned to the joint verify's rows' workgroups at the split form's pieces, the device's
//! put back after: a stream's own verify and the two streams' joint verify then take every layer's full split, and the
//! precondition fails by name where they do not
def private with_like_split(t : T?; tr : Model; blk : block<() : void>) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let own_rows = DEPTH + 1l
        let joint_rows = 2l * own_rows
        let row_wgs = da_attn_row_wgs(tr.config.n_heads, tr.config.n_heads / tr.config.n_kv_heads, 1l)
        let wave = row_wgs * joint_rows * RD_SPLIT_PIECES   //! holds the 4-row and the 8-row verify to one count of key pieces
        with_vk_attn_wave_(int(wave)) {
            if (!(t |> success(vk_rdec_row_counts_split_alike(own_rows, joint_rows), "the split is not alike at {own_rows} and {joint_rows} rows under a wave of {wave}: the stream's own verify and the joint verify would sum the keys in two orders"))) return
            invoke(blk)
        }
    } else {
        invoke(blk)
    }
}

//! `prompts`' greedy replies of `max_new` tokens under the NextN rounds, every prompt a stream of one scheduler
def private micro_spec_replies(tr : Model; prompts : array<array<int64>>; max_new : int64) : array<array<int64>> {
    var got <- sched_replies(tr, prompts, max_new, mirror_kv_dtype(), true)
    return <- got.ids
}

[test(description = "On micro-qwen4exp at two mirror regions two greedy streams whose NextN rounds verify together - both streams' rows in one command - emit the tokens each emits under its own rounds, the attention wave pinned so the two verifies split the keys alike, the joint verify served and a stream's rejected rows rolled back on the device")]
def test_gpu_resident_hc_micro_joint_round(t : T?) {
    t |> run("micro-qwen4exp, two streams' rounds as one verify: each stream against its own rounds") @(t : T?) {
        if (!micro_ready(t) || !vulkan_home_asked(t, "the streams' joint verify is the Vulkan tier's")) return
        let depth_pin = mtp_depth_pin()
        let cut_pin = mtp_chain_min_p_pin()
        set_mtp_chain_min_p(0.0)   // whole-depth chains: the random head would end each at its first doubted draft
        set_mtp_depth(DEPTH)
        with_dasllama_jobque_() {
            var tr <- load_micro_form(0l, 2l)
            t |> success(moe_gpu_resident_active(), "the whole-model driver armed at two mirror regions (the load log names any decline)")
            if (moe_gpu_resident_active()) {
                micro_joint_round(t, tr)
            }
            delete tr
        }
        restore_mtp_chain_min_p(cut_pin)
        restore_mtp_depth(depth_pin)
    }
}

def private micro_joint_round(t : T?; tr : Model) {
    with_like_split(t, tr) {
        let spec0 = get_mtp_spec()
        set_mtp_spec(true)
        t |> equal(rdec_tick_streams(), 2l, "the tier's rounds carry two streams on the armed chain")
        var pa <- resident_prompt(MICRO_PROMPT)
        var pb <- ramp_ids(57l, 0l, 3000l, 91l, 6000l)
        var only_a, only_b, both : array<array<int64>>
        only_a |> push_clone(pa)
        only_b |> push_clone(pb)
        both |> push_clone(pa)
        both |> push_clone(pb)
        let joint0 = moe_gpu_resident_joint_verifies()
        var ref_a <- micro_spec_replies(tr, only_a, JOINT_TOKENS)
        var ref_b <- micro_spec_replies(tr, only_b, JOINT_TOKENS)
        t |> equal(moe_gpu_resident_joint_verifies(), joint0, "control: a lone stream's rounds join nothing")
        let roll0 = moe_gpu_resident_rollbacks()
        var got <- micro_spec_replies(tr, both, JOINT_TOKENS)
        set_mtp_spec(spec0)
        t |> success(moe_gpu_resident_joint_verifies() > joint0, "the two streams' rows verified in one command ({moe_gpu_resident_joint_verifies() - joint0} joint verifies)")
        t |> success(moe_gpu_resident_rollbacks() > roll0, "a stream's rejected rows rolled back on the device ({moe_gpu_resident_rollbacks() - roll0} rollbacks)")
        t |> equal(long_length(got[0]), JOINT_TOKENS, "stream A emitted its tokens")
        t |> success(ids_equal(got[0], ref_a[0]), "stream A beside B emits what it emits under its own rounds: {got[0]} against {ref_a[0]}")
        t |> success(ids_equal(got[1], ref_b[0]), "stream B beside A emits what it emits under its own rounds: {got[1]} against {ref_b[0]}")
        delete got
        delete ref_a
        delete ref_b
        delete only_a
        delete only_b
        delete both
        delete pa
        delete pb
    }
}

[test(description = "With the transfer queue off a child arms the whole-model driver on micro-qwen4exp, announces no transfer queue, and prefills and steps on the compute timeline alone")]
def test_gpu_resident_hc_micro_single_queue(t : T?) {
    t |> run("micro-qwen4exp with the transfer queue off (DASLLAMA_VK_XFERQ=0): the host-experts form's streamed bundles and token command run on the compute timeline alone - a child loads, prefills and steps") @(t : T?) {
        if (!micro_ready(t)) return
        var out : string
        let rc = run_child(child_verb_cmd("resident-load", [(name = "DASLLAMA_VK_XFERQ", value = "0"), (name = "DASLLAMA_GPU_HOST_LAYERS", value = "1"), (name = "DAS_LOG_LEVEL", value = "info")],
            "\"{path_join(models_dir(), MICRO_TRUNK)}\" 0 step"), out)
        t |> equal(rc, 0, "the single-queue child ran to its end:\n{out}")
        t |> success(find(out, "RESIDENT_LOAD active=true") >= 0, "the whole-model driver armed without a transfer family:\n{out}")
        t |> success(find(out, "RESIDENT_LOAD active=true host_layers=0") < 0, "the child's host-layers ask kept the host form, whose bundles and split command the queue serves:\n{out}")
        t |> success(find(out, "transfer queue armed") < 0, "no transfer queue served the child:\n{out}")
        t |> success(find(out, "RESIDENT_STEP prefill=") >= 0, "the child's prefill and token step ran on the compute timeline alone:\n{out}")
    }
}

[test(description = "On micro-qwen4exp's trunk the window chain and the split token command on the asked home, the CPU chain replaying the device's taped expert picks, hold the prompt's row and every fed step's within the routed bar of the CPU chain, the one-step-off control past it, every position served by the driver; on the CUDA home the prompt window records no one-launch mixer site and no fused recurrent step, and the token steps record the one launch where a site's planes have a stamp and their recurrent steps on the stamps of the one element type the load keeps its state in")]
def test_gpu_resident_hc_micro_feed(t : T?) {
    own_load("drops the model mid-cell: the device arm's taped expert picks replayed on the CPU chain of a CPU-home load of the same file in its own turn")
    t |> run("micro-qwen4exp's trunk: the hyper-connection window chain and split token command (the mixers, the n-gram side input, the sigmoid out-gate on the device, the routed experts on the host) against the CPU chain") @(t : T?) {
        let path = path_join(models_dir(), MICRO_TRUNK)
        if (!resident_ready(t, path)) return
        var tr <- on_host_form() {
            return <- with_mtp_head_path("") {
                return <- load_model_(path, QuantMode.q8)
            }
        }
        let c = tr.config
        t |> success(c.hyper_conn && has_ple_ngram(c) && c.n_expert > 0l && c.n_layer_nextn == 0l, "the trunk alone is the hyper-connection MoE with the n-gram side input, no NextN head")
        t |> success(moe_gpu_resident_active(), "the whole-model driver armed on the trunk (the load log names any decline)")
        t |> success(gpu_resident_host_layers() > 0l, "the host-layers ask keeps the routed experts on the host: the tape records the device arm's selects")
        with_dasllama_jobque_() {
            var prompt <- resident_prompt(MICRO_PROMPT)
            var toks <- resident_feed(MICRO_FEED_STEPS)
            let served0 = gpu_resident_prefills_()
            let c0 = cuda_positions_served()
            let forms0 = cuda_step_census()
            var forms_window = forms0
            var sg <- create_session(tr, mirror_kv_dtype())
            moe_pick_tape(MoePickTape.record)
            var gpu <- feed_logits(tr, sg, prompt, toks) $ {
                forms_window = cuda_step_census()
            }
            moe_pick_tape(MoePickTape.off)
            t |> equal(gpu_resident_prefills_(), served0 + 1l, "the window chain served the prompt (its hyper-connection form)")
            cuda_served_since(t, c0, MICRO_PROMPT + MICRO_FEED_STEPS, "the micro feed")
            cuda_step_forms_held(t, tr, forms0, forms_window)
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

//! the trunk alone at q8 under `fault` on the CUDA home's pool seat, a routed layer's experts asked onto the host - the card
//! holds the micro trunk whole, and a layer whose experts ride the device has no pool: the panic's words, empty where the load
//! armed, then the pool's slots and the plan's host layers of the model's `routed` layers (the model dropped either way)
def private pool_fault_load(path : string; fault : bool) : tuple<why : string; slots : int64; hosted : int64; routed : int64> {
    var why = ""
    var slots = 0l
    var hosted = 0l
    var routed = 0l
    static_if (typeinfo builtin_module_exists(cuda)) {
        let was = set_cuda_hot_fault_(fault)
        let hosts = gpu_host_layers_pin()
        set_gpu_host_layers(1l)
        try {
            var tr <- with_mtp_head_path("") {
                return <- load_model_(path, QuantMode.q8)
            }
            slots = gpu_resident_hot_slots()
            hosted = gpu_resident_host_layers()
            for (l in range64(tr.config.n_layers)) {
                routed += layer_is_moe(tr, l) ? 1l : 0l
            }
            delete tr
        } recover {
            why = this_context().last_exception
        }
        set_gpu_host_layers(hosts)
        set_cuda_hot_fault_(was)
        moe_gpu_drop_model()
    }
    return (why = why, slots = slots, hosted = hosted, routed = routed)
}

[test(description = "On micro-qwen4exp's trunk on the CUDA home, a routed layer's experts asked onto the host - the ask that keeps the chain's host form, every routed layer's experts there - a hot pool finding no room fails the load naming the pool and the plan that charged it, and with the seat back the same load arms the pool")]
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
        t |> success(plain.routed > 0l && plain.hosted == plain.routed,
            "control: ... the host-layers ask keeping the chain's host form: all {plain.routed} routed layers' experts on the host ({plain.hosted}), the split at every routed block whatever count is asked")
    }
}

//! the trunk alone at q8 under the token table's home `home`, the word found put back and the model dropped: whether the
//! driver armed, whether its N-row command gathers the rows on the card, and the load's decline or its panic's words
def private token_table_load(path, home : string) : tuple<armed : bool; gathers : bool; why : string> {
    var armed = false
    var gathers = false
    var why = ""
    try {
        with_token_table(home) {
            var tr <- load_resident(path)
            armed = moe_gpu_resident_active()
            gathers = gpu_resident_hc_rows_gather()
            why = gpu_resident_decline()
            delete tr
        }
    } recover {
        why = this_context().last_exception
    }
    moe_gpu_drop_model()
    return (armed = armed, gathers = gathers, why = why)
}

[test(description = "On micro-qwen4exp's trunk on the CUDA home, whose untied F16 token table a q8 load mints as q8 rows of its own: the table's home `host` arms the driver with the host embedding the rows, and `auto` and `card` arm it with the N-row command gathering them on the card")]
def test_gpu_resident_hc_micro_token_table(t : T?) {
    return if (!family_on(t, "qwen4exp"))
    own_load("asserts on the load itself: what each of the token table's homes arms")
    t |> run("micro-qwen4exp's trunk on the CUDA home: the token table's three homes") @(t : T?) {
        let path = path_join(models_dir(), MICRO_TRUNK)
        if (!resident_ready(t, path) || !cuda_home_asked(t)) return
        for (home in fixed_array("host", "auto", "card")) {
            let leg = token_table_load(path, home)
            t |> success(leg.armed, "`{home}`: the driver arms (the load's decline: '{leg.why}')")
            t |> equal(leg.gathers, home != "host", "`{home}`: the card gathers the rows off the table's q8 plane, the host embeds them only where asked ('{leg.why}')")
        }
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

//! one load of the trunk on the armed discrete home under the n-gram table's home `word` and the gather's pins `pins`
struct private NgramArm {
    dev : bool                     //! the gather armed on the device (`rdec_ngram_device`)
    why : string                   //! the reason the load kept the host's gather (`rdec_ngram_decline`), "" where it armed
    shards : int64                 //! the Vulkan home's table shards, 0 elsewhere
    gathers : int64                //! under `feed` the gather stamps' dispatches over the prompt and the fed steps
    rows : array<array<float>>     //! under `feed` the prompt's last row and every fed step's logits
    rb : int64                     //! the table's row bytes, and its widest head's rows: the shard caps a cell pins
    widest : int64
}

//! the armed home's dispatches of the gather's three stamps so far
def private ngram_gather_census() : int64 {
    var n = 0l
    for (key in fixed_array("ngram_gather_f8_cls_spv", "ngram_gather_f16_cls_spv", "ngram_gather_nl4_cls_spv")) {
        n += max(census(key), 0l)
    }
    return n
}

//! the trunk loaded with the table's home named `word` and the gather pinned by `pins` - the word and the pins put back at the
//! values read before, however the load leaves - read for the gather's verdict, and under `feed` its logits over the prompt and
//! the fed steps
def private ngram_arm(path, word : string; pins : NgramGatherPins; feed : bool) : NgramArm {
    var arm : NgramArm
    let named0 = ngram_table_named()
    let pins0 = ngram_gather_pins_()
    with_put_back($ {
        verify(set_ngram_table_(named0), "the table's home read before the load is a word the setter takes")
        set_ngram_gather_pins(pins0)
    }) {
        verify(set_ngram_table_(word), "the word names the table's home")
        set_ngram_gather_pins(pins)
        var tr <- with_mtp_head_path("") {
            return <- load_model_(path, QuantMode.q8)
        }
        arm.dev = rdec_ngram_device()
        arm.why = rdec_ngram_decline()
        static_if (typeinfo builtin_module_exists(vulkan)) {
            arm.shards = vk_rdec_ngram_shard_count()
        }
        arm.rb = tr.ngram_row_bytes
        for (v in tr.ple_head_vocab) {
            arm.widest = max(arm.widest, v)
        }
        if (feed) {
            with_dasllama_jobque_() {
                var prompt <- resident_prompt(MICRO_PROMPT)
                var toks <- resident_feed(MICRO_FEED_STEPS)
                let g0 = ngram_gather_census()
                var sg <- create_device_session(tr, gpu_device_session_dtype())   //! the ctx words go to the device for a device-home session alone
                arm.rows <- feed_logits(tr, sg, prompt, toks)
                arm.gathers = ngram_gather_census() - g0
                delete sg
                delete toks
                delete prompt
            }
        }
        delete tr
    }
    return <- arm
}

//! `got`'s rows bit for bit `want`'s, each row's largest difference logged; the control: every row against `want`'s next row
//! lands apart, every value it reads finite
def private ngram_rows_held(t : T?; tag : string; got, want : array<array<float>>) {
    t |> equal(length(got), length(want), "{tag}: the rows of both loads")
    for (g, w, i in got, want, count()) {
        let d = logits_maxdiff(g, w)
        to_log(LOG_INFO, "{tag}: row {i}'s largest difference {d}\n")
        t |> success(all_finite(g) && d == 0.0, "{tag}: row {i} bit for bit (largest difference {d})")
        if (i + 1 < length(want)) {
            let ctrl = logits_maxdiff(g, want[i + 1])
            t |> success(all_finite(want[i + 1]) && ctrl > 0.0, "{tag}: control - row {i} against the next row lands apart ({ctrl})")
        }
    }
}

[test(description = "On micro-qwen4exp's trunk on the armed discrete home a device-home session's n-gram side input gathers on the device under the table's home `card` - the gather stamp dispatched - its rows the host gather's bit for bit over the prompt and six fed steps; the host keeps the gather under `host`, dispatching none, and under each pinned decline - a table the gather does not stamp, no room, on Vulkan no 64-bit shader integers and a prompt window wider than a dispatch, on CUDA a table past the gather's reach - naming that reason; on Vulkan a shard cap of the widest head's rows cuts the table into several shards whose rows are the one-shard load's bit for bit, a cap under that head keeps the host's gather by name, and a dispatch capped at a 128-row window's rows gathers the heads in more dispatches with the same rows")]
def test_gpu_resident_hc_micro_ngram_gather(t : T?) {
    own_load("asserts on the load itself: whether the n-gram gather arms on the device at each load, the reason it declines, and the shards it takes")
    t |> run("micro-qwen4exp's trunk: the n-gram gather's verdict at each load, and the device's rows against the host's") @(t : T?) {
        let path = path_join(models_dir(), MICRO_TRUNK)
        if (!resident_ready(t, path)) return
        let cuda = gpu_want_cuda()
        let none = NgramGatherPins()
        var card <- ngram_arm(path, "card", none, true)
        if (!cuda && !card.dev && card.why == NGRAM_DECLINE_INT64) {
            t |> skip("the device reports no 64-bit shader integers (shaderInt64): the host keeps the gather by name, and the device gather's cases need them")
            delete card
            return
        }
        t |> success(card.dev && card.why == "", "the table's home `card` gathers on the device ('{card.why}')")
        t |> success(card.gathers > 0l, "the card load's prompt and fed steps dispatched the gather ({card.gathers} dispatches)")
        if (!cuda) {
            t |> equal(card.shards, 1l, "the micro table rides one shard under the default cap")
        }
        var host <- ngram_arm(path, "host", none, true)
        t |> success(!host.dev && host.why == NGRAM_DECLINE_HOST, "the table's home `host` keeps the host's gather by name ('{host.why}')")
        t |> equal(host.gathers, 0l, "control: the host load dispatched no gather")
        ngram_rows_held(t, "the device gather against the host's", card.rows, host.rows)
        var declines <- [(pins = NgramGatherPins(no_form = true), why = NGRAM_DECLINE_FORM), (pins = NgramGatherPins(no_room = true), why = NGRAM_DECLINE_ROOM)]
        if (cuda) {
            declines |> push((pins = NgramGatherPins(reach = card.rb), why = NGRAM_DECLINE_REACH))
        } else {
            declines |> push((pins = NgramGatherPins(no_int64 = true), why = NGRAM_DECLINE_INT64))
            declines |> push((pins = NgramGatherPins(wg_count = 1l), why = NGRAM_DECLINE_WINDOW))
        }
        for (d in declines) {
            var arm <- ngram_arm(path, "card", d.pins, false)
            t |> success(!arm.dev && arm.why == d.why, "the pinned decline `{d.why}` keeps the host's gather by name ('{arm.why}')")
            delete arm
        }
        if (!cuda) {
            let cap = ((card.widest * card.rb) + 15l) & ~15l
            var cut <- ngram_arm(path, "card", NgramGatherPins(shard_cap = cap), true)
            t |> success(cut.dev && cut.shards >= 2l, "a cap of the widest head's rows ({cap} bytes) cuts the table into several shards ({cut.shards})")
            t |> success(cut.gathers > card.gathers, "the sharded load dispatched a gather a shard ({cut.gathers} over the one-shard load's {card.gathers})")
            ngram_rows_held(t, "the sharded gather against the one-shard load", cut.rows, card.rows)
            let window0 = pf_window_rows_pin()
            with_put_back($ {
                set_pf_window_rows_pin(window0)
            }) {
                set_pf_window_rows_pin(PF_WINDOW_MIN)   //! a window of 128 rows: a dispatch cap at it arms, and the prompt's rows times the heads pass it
                var whole <- ngram_arm(path, "card", none, true)
                var split <- ngram_arm(path, "card", NgramGatherPins(wg_count = PF_WINDOW_MIN), true)
                t |> success(whole.dev && split.dev, "under a {PF_WINDOW_MIN}-row window the gather arms with and without the dispatch cap ('{whole.why}', '{split.why}')")
                t |> success(split.gathers > whole.gathers,
                    "a dispatch of {PF_WINDOW_MIN} workgroups at the most gathers the window's heads in more dispatches ({split.gathers} over {whole.gathers})")
                ngram_rows_held(t, "the gather under a dispatch cap against the uncapped load", split.rows, whole.rows)
                delete whole
                delete split
            }
            var short <- ngram_arm(path, "card", NgramGatherPins(shard_cap = cap - 16l), false)
            t |> success(!short.dev && short.why == NGRAM_DECLINE_SHARD, "a cap under the widest head's rows keeps the host's gather by name ('{short.why}')")
            delete cut
            delete short
        }
        delete declines
        delete card
        delete host
    }
}
