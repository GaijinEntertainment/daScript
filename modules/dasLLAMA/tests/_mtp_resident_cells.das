// The NextN head's cells on the whole-model resident driver, one body for every discrete home: the MTP carrier's block in
// `test_gpu_resident_hybrid.das` loads Qwen3.5-0.8B-MTP Q8_0 once a form and runs them on the home the run arms - the
// speculative carry the driver lands, the draft through the head the driver homes against the CPU `forward_mtp`, the
// same-slab verify rows against one-row steps, the rejected verify's device rollback, the head's prompt warm on the window
// chain, six speculative rounds against the CPU round, and the gates around the round (a NaN carry, the pass arms, a rewind,
// a head kept off the device). A cell that runs on one form takes the carrier that form loaded and asserts on it; a cell
// that holds the device to the CPU chain collects its device rows (`*_rows`), the CPU form's (`*_cpu_rows`), and holds the
// two after the block (`*_within`).

options gen2
options stack = 524288
options _dasllama_internal = true

module _mtp_resident_cells shared public

//! the NextN head's cells on the resident driver, on a form its caller loaded; no entry loads a model

require dasllama/dasllama_lint public
require dastest/testing_boost public
require dasllama/dasllama_transformer   // nolint:STYLE029,LINT019 — the umbrella's [init] registrations arm the qwen35 arch
require dasllama/dasllama   // create_session, moe_gpu_drop_model
require dasllama/dasllama_common
require daslib/jobque_boost
require daslib/strings_boost
require dasllama/dasllama_math   // with_dasllama_jobque_ (the engine-standard jobque config)
require dasllama/dasllama_sampling
require dasllama/dasllama_gpu_tier
require dasllama/dasllama_gpu_resident   // the driver's counters: drafts, verifies, rollbacks, head rows
require dasllama/dasllama_kv_dtype
require ?vulkan dasllama/dasllama_vulkan_decode   // vk_rdec_head_embed_gathered: the head's rows gathered off their ids, where the module exists
require ?cuda dasllama/dasllama_cuda_decode   // cuda_head_warm_declined, the head's embed-gather counters: the CUDA driver's words, where the module exists
require _model_tier
require _resident_feed
require _compares
require _deltanet_cells public   // DN_LOGIT_BAR_REL: the deltanet bar the cells hold the device rows to

let MTP_WINDOW = 512l   //! the cells' prompt window (the file pins it before every load): the two-window warm cell reads the seam

//! the head's K row is the f16-stored projection of a trunk hidden row that already sits within DN_LOGIT_BAR_REL of the CPU chain's, so the row's own rounding stacks on the trunk's; the bar holds the widest of a warm's rows - six hundred over two windows, their mean miss under a third of it: an eighth of the row's max
let private HEAD_K_BAR_REL = 0.125
//! the CPU row one down misses a device row by at least this many bars, or the bar is too wide to tell the row from its neighbour
let private HEAD_K_CONTROL_BARS = 2.0

let MTP_CARRY_FILE = "Qwen3.5-0.8B-MTP-Q8_0.gguf"   //! the hybrid's NextN-headed twin: the driver lands the carry only on a model whose head reads it
let private CARRY_STEPS = 4l
let CARRY_RIG_CTX = 4096l   //! the host sessions' context: the file's 262144 would size every session's K/V cache in gigabytes

//! the speculative carry a session holds: `mtp_h`, the post-final-norm hidden of its last row, and `mtp_h_pos1`, that row's position plus one
struct MtpCarry {
    h : array<float>
    pos1 : int64
}

def private carry_of(s : Session) : MtpCarry => <- MtpCarry(h <- [for (x in s.mtp_h); x], pos1 = s.mtp_h_pos1)

//! `prompt` then `toks` through a fresh session a row at a time under the speculative gate `spec`, the carry kept after the
//! prefill and after each step; the gate goes back where it stood
def private carries_alone(tr : Model; kv : KVDtype; prompt, toks : array<int64>; spec : bool = true) : array<MtpCarry> {
    let spec0 = get_mtp_spec()
    set_mtp_spec(spec)
    var s <- create_session(tr, kv)
    let n = long_length(prompt)
    var out : array<MtpCarry>
    out |> reserve(long_length(toks) + 1l)
    forward_prefill(tr, s, prompt, n, 0l)
    out |> emplace <| carry_of(s)
    for (st in range64(long_length(toks))) {
        forward(tr, s, toks[st], n + st)
        out |> emplace <| carry_of(s)
    }
    delete s
    set_mtp_spec(spec0)
    return <- out
}

def private hidden_rows(cs : array<MtpCarry>) : array<array<float>> {
    var out : array<array<float>>
    out |> reserve(long_length(cs))
    for (c in cs) {
        out |> emplace <| clone_to_move(c.h)
    }
    return <- out
}

//! every resident carry's watermark at its row's position plus one (the CPU chain's too), one hidden row a side, and the hidden
//! within the deltanet bar of the CPU chain's with the CPU chain's previous carry as the one-step-off control
def private carries_within(t : T?; what : string; nprompt : int64; gpu, cpu : array<MtpCarry>) {
    for (st in range64(long_length(cpu))) {
        let tag = what + (st == 0l ? " prefill ({nprompt} tokens)" : " step {st - 1l}")
        t |> equal(gpu[st].pos1, nprompt + st, "{tag}: the resident carry's watermark is its row's position plus one")
        t |> equal(cpu[st].pos1, nprompt + st, "{tag}: the CPU chain's watermark")
        t |> equal(long_length(gpu[st].h), long_length(cpu[st].h), "{tag}: one hidden row a side")
    }
    var g <- hidden_rows(gpu)
    var c <- hidden_rows(cpu)
    rows_within_control(t, "{what} carry", g, c, DN_LOGIT_BAR_REL, -1l, 1.0, $(st) => (st == 0l ? "prefill ({nprompt} tokens)" : "step {st - 1l}"))
    delete g
    delete c
}

//! the -MTP- carrier as a block's form loaded it carries its NextN
//! head
def mtp_carrier_held(t : T?; tr : Model) {
    t |> equal(tr.config.n_layer_nextn, 1l, "the -MTP- file carries its NextN head")
}

//! `body`, a cell's device rows on the carrier, then the CUDA home's
//! witness: it served at least one position over them - every cell
//! prefills its prompt on the driver at the least
def mtp_cell_served(t : T?; body : block<void>) {
    let c0 = cuda_positions_served()
    invoke(body)
    cuda_served_since(t, c0, 1l, "the cell's device rows")
}

//! a sampled stream (temp 0.7, top-p 0.9) at depth 2 through the device's selection landing against the rows-landed stream, token
//! for token, every step's selection served; the plain stream's selection a step with the round off first
[cold_path]
def mtp_sampled_selection_cell(t : T?; var tr : Model) {
    unsafe {
        t |> run("Qwen3.5-0.8B-MTP at depth 2: a sampled stream (temp 0.7, top-p 0.9) through the device's selection decodes the rows-landed stream token for token, every step's selection served") @capture(& tr)(t : T ?) {
            mtp_cell_served(t) $ {
                t |> equal(rdec_verify_rows(), 3l, "the driver was prepared for the depth-2 verify's three rows")
                var prompt <- encode(tr, "Count from one to twenty: one, two, three,", true, false)
                var sp = SamplingParams(temp = 0.7, top_p = 0.9)
                let sel0 = get_select_landing()
                set_select_landing(false)
                var rows <- sampled_stream(tr, prompt, 40l, sp, 4242)
                set_select_landing(true)
                // a plain sampled stream first, the round off: the one-row selection twin records with the carry off and re-records on the carry flip, so the round's drafts still land their hidden
                let spec0 = get_mtp_spec()
                set_mtp_spec(false)
                var p <- create_session(tr, mirror_kv_dtype())
                let np = long_length(prompt)
                forward_prefill(tr, p, prompt, np, 0l)
                p.spec_params = unsafe(addr(sp))
                let sel_plain0 = sel_selections()
                for (i in range64(6l)) {
                    forward(tr, p, sample_(p, sp), np + i)
                }
                t |> equal(sel_selections() - sel_plain0, 6l, "the plain sampled stream landed a selection a step with the round off")
                p.spec_params = null
                delete p
                set_mtp_spec(spec0)
                var sel <- sampled_stream(tr, prompt, 40l, sp, 4242)
                set_select_landing(sel0)
                selection_agrees(t, tr, "0.8b", rows, sel)
                delete rows
                delete sel
                delete prompt
            }
        }
    }
}

//! the greedy walk of `reply` tokens over the counting prompt on the carrier as its form loaded it - the driver prepared at
//! the form's depth: the rows the driver prepared, the walk's tokens and the plain decode's, its drafts, and the device
//! verifies and `verify_rows` passes it took
struct private DeepWalk {
    ids : array<int64>
    plain : array<int64>
    drafted : int64
    verifies : int64
    verify_rows_passes : int64
    prepared_rows : int64
}

def private deep_walk(t : T?; tr : Model; reply : int64) : DeepWalk {
    var r : DeepWalk
    r.prepared_rows = rdec_verify_rows()
    var prompt <- encode(tr, "Count from one to twenty: one, two, three,", true, false)
    let total = long_length(prompt) - 1l + reply
    let verifies0 = moe_gpu_resident_verifies()
    let rows0 = pass_count("verify_rows")
    let c0 = cuda_positions_served()
    var s <- create_session(tr, mirror_kv_dtype())
    var na = 0l
    r.ids <- generate_mtp_greedy(tr, s, prompt, total, r.drafted, na)
    delete s
    cuda_served_since(t, c0, long_length(prompt), "the walk on a driver prepared for {r.prepared_rows} verify rows")
    r.verifies = moe_gpu_resident_verifies() - verifies0
    r.verify_rows_passes = pass_count("verify_rows") - rows0
    var p <- create_session(tr, mirror_kv_dtype())
    r.plain <- generate(tr, p, prompt, int(total))
    delete p
    log_gen_texts(tr, "the walk on a driver prepared for {r.prepared_rows} verify rows: plain, speculative", r.plain, r.ids)
    delete prompt
    return <- r
}

//! the carrier's greedy walk of `reply` tokens on a driver prepared for the widest verify: the nine rows past the leaves'
//! eight columns, the walk the plain decode's, every round's verify on the device and none passed as `verify_rows`;
//! `deep` where a round drafts more than one token
def private wide_verify_cell(t : T?; var tr : Model; name : string; reply : int64; deep : bool) {
    unsafe {
        t |> run(name) @capture(& tr)(t : T ?) {
            var walk <- deep_walk(t, tr, reply)
            t |> equal(walk.prepared_rows, MTP_MAX_ROWS, "the driver was prepared for the widest round's verify rows")
            t |> success(ids_equal(walk.ids, walk.plain), "the walk emits the plain greedy decode token for token")
            t |> success(walk.drafted > 0l && walk.verifies > 0l, "the walk drafted ({walk.drafted}) and verified on the device ({walk.verifies} verifies)")
            if (deep) {
                t |> success(walk.drafted > walk.verifies, "a round drafts more than one token ({walk.drafted} drafts over {walk.verifies} verifies)")
                to_log(LOG_INFO, "deep walk: {walk.drafted} drafts over {walk.verifies} device verifies for {length(walk.ids)} ids\n")
            }
            t |> equal(walk.verify_rows_passes, 0l, "no verify passed to the CPU as verify_rows")
            delete walk
        }
    }
}

//! the -MTP- carrier loaded under the depth-8 knob; the depth-1 form's `mtp_depth1_cell` is its control
[cold_path]
def mtp_depth8_cell(t : T?; var tr : Model) {
    wide_verify_cell(t, tr, "Qwen3.5-0.8B-MTP under the depth-8 knob: the driver prepares nine verify rows, and its walk serves on the device", 32l, true)
}

//! the -MTP- carrier loaded under the block-rounds ask and no depth: the head's own walk on the widest verify
[cold_path]
def mtp_block_rounds_cell(t : T?; var tr : Model) {
    wide_verify_cell(t, tr, "Qwen3.5-0.8B-MTP under the block-rounds ask: the driver prepares a block drafter's widest round, and the head's walk serves on the device", 16l, false)
}

//! the depth-8 cell's control on the carrier loaded at depth 1: the driver prepares two verify rows, and a round drafts one
//! token a verify, so the drafts-over-verifies bound lands outside it
[cold_path]
def mtp_depth1_cell(t : T?; var tr : Model) {
    unsafe {
        t |> run("Qwen3.5-0.8B-MTP under the depth-1 knob, the depth-8 cell's control: the driver prepares two verify rows, and a round drafts one token a verify") @capture(& tr)(t : T ?) {
            var ctrl <- deep_walk(t, tr, 4l)
            t |> equal(ctrl.prepared_rows, 2l, "control: the driver prepared for depth 1 holds two verify rows")
            t |> equal(ctrl.drafted, ctrl.verifies, "control: at depth 1 a round drafts one token a verify, so the drafts-over-verifies bound lands outside at depth 1 ({ctrl.drafted} drafts over {ctrl.verifies} verifies)")
            delete ctrl
        }
    }
}

//! `body` on the carrier and a fresh session holding `resident_prompt(DRAFT_PROMPT)` through `prefill_warm`, the session and
//! the prompt deleted after
def with_warm_carrier(t : T?; tr : Model; body : block<(prompt : array<int64>; var s : Session) : void>) {
    mtp_cell_served(t) $ {
        var prompt <- resident_prompt(DRAFT_PROMPT)
        var s <- create_session(tr, mirror_kv_dtype())
        prefill_warm(tr, s, prompt)
        invoke(body, prompt, s)
        delete s
        delete prompt
    }
}

//! the prefill's logits, then each fed step's, through a fresh session under the speculative gate `spec` (put back after)
def private feed_under_spec(tr : Model; prompt, toks : array<int64>; spec : bool) : array<array<float>> {
    let spec0 = get_mtp_spec()
    set_mtp_spec(spec)
    var out <- feed_alone(tr, mirror_kv_dtype(), prompt, toks)
    set_mtp_spec(spec0)
    return <- out
}

//! the carry cell's halves: the resident prefill's and each step's carry on the one-region form, its reads held (`h`), and
//! the CPU form's carries of the same tokens (`mtp_carry_cpu_rows`), held together after the block (`mtp_carry_within`)
struct MtpCarryRows {
    ran : bool
    h : Held
    gpu : array<MtpCarry>
    cpu : array<MtpCarry>
}

def mtp_carry_rows(var c : MtpCarryRows; tr : Model) {
    let c0 = cuda_positions_served()
    var prompt <- resident_prompt(40l)
    var toks <- resident_feed(CARRY_STEPS)
    let served0 = gpu_resident_prefills_()
    delete c.gpu
    c.gpu <- carries_alone(tr, mirror_kv_dtype(), prompt, toks)
    c.h |> held_equal(gpu_resident_prefills_(), served0 + 1l, "the resident window chain served the prompt")
    c.h |> held_served()
    c.h |> held_cuda_served(c0, 1l, "the cell's device rows")
    c.ran = true
    delete prompt
    delete toks
}

//! the carry cell's CPU half on sessions of `kv`
def mtp_carry_cpu_rows(var c : MtpCarryRows; tr : Model; kv : KVDtype) {
    return if (!c.ran)
    var prompt <- resident_prompt(40l)
    var toks <- resident_feed(CARRY_STEPS)
    delete c.cpu
    c.cpu <- carries_alone(tr, kv, prompt, toks)
    delete prompt
    delete toks
}

def mtp_carry_within(t : T?; c : MtpCarryRows) {
    return if (!c.ran)
    unsafe {
        t |> run("Qwen3.5-0.8B-MTP: the resident prefill and each step land the post-norm hidden as the speculative carry, against the CPU chain's") @capture(& c)(t : T ?) {
            held_within(t, c.h)
            t |> equal(length(c.cpu), length(c.gpu), "the CPU form's carries answer the device's, a row each")
            carries_within(t, "one row:", 40l, c.gpu, c.cpu)
        }
    }
}

//! the second batched session's prompt and fed tokens
def private carry_prompt_b() : array<int64> => <- [for (i in range64(57l)); 3000l + (i * 91l) % 6000l]
def private carry_feed_b() : array<int64> => <- [for (i in range64(CARRY_STEPS)); 2500l + (i * 71l) % 4500l]

//! the batched carry cell's halves: two sessions' carries through the N-row command on the two-region form, its reads held,
//! and the CPU form's carries of each session alone
struct MtpBatchedRows {
    ran : bool
    h : Held
    gpu_a : array<MtpCarry>
    gpu_b : array<MtpCarry>
    cpu_a : array<MtpCarry>
    cpu_b : array<MtpCarry>
}

def mtp_carry_batched_rows(var c : MtpBatchedRows; tr : Model) {
    let c0 = cuda_positions_served()
    var pa <- resident_prompt(40l)
    var pb <- carry_prompt_b()
    var fa <- resident_feed(CARRY_STEPS)
    var fb <- carry_feed_b()
    let spec0 = get_mtp_spec()
    set_mtp_spec(true)
    var sa <- create_session(tr, mirror_kv_dtype())
    var sb <- create_session(tr, mirror_kv_dtype())
    eval(tr, sa, pa)   // `eval` advances `n_past`, the position a batched step reads
    eval(tr, sb, pb)
    c.gpu_a |> emplace <| carry_of(sa)
    c.gpu_b |> emplace <| carry_of(sb)
    let steps0 = rdec_nrow_steps()
    with_batch_rows(tr, sa, sb) $(var ws; var sess) {
        for (st in range64(CARRY_STEPS)) {
            var inscope toks <- [fa[st], fb[st]]
            eval_batch(tr, ws, sess, toks)
            delete toks
            c.gpu_a |> emplace <| carry_of(sa)
            c.gpu_b |> emplace <| carry_of(sb)
        }
    }
    c.h |> held_equal(rdec_nrow_steps() - steps0, CARRY_STEPS, "every batched step went through the N-row command")
    c.h |> held_served()
    set_mtp_spec(spec0)
    delete sa
    delete sb
    c.h |> held_cuda_served(c0, 1l, "the cell's device rows")
    c.ran = true
    delete pa
    delete pb
    delete fa
    delete fb
}

//! the batched carry cell's CPU half on sessions of `kv`: each session alone
def mtp_carry_batched_cpu_rows(var c : MtpBatchedRows; tr : Model; kv : KVDtype) {
    return if (!c.ran)
    var pa <- resident_prompt(40l)
    var pb <- carry_prompt_b()
    var fa <- resident_feed(CARRY_STEPS)
    var fb <- carry_feed_b()
    delete c.cpu_a
    delete c.cpu_b
    c.cpu_a <- carries_alone(tr, kv, pa, fa)
    c.cpu_b <- carries_alone(tr, kv, pb, fb)
    delete pa
    delete pb
    delete fa
    delete fb
}

def mtp_carry_batched_within(t : T?; c : MtpBatchedRows) {
    return if (!c.ran)
    unsafe {
        t |> run("Qwen3.5-0.8B-MTP: two sessions batched through the N-row command land each row's carry, against each session alone on the CPU chain") @capture(& c)(t : T ?) {
            held_within(t, c.h)
            t |> equal(length(c.cpu_a), length(c.gpu_a), "the CPU form's carries answer batched row A's, a row each")
            t |> equal(length(c.cpu_b), length(c.gpu_b), "the CPU form's carries answer batched row B's, a row each")
            carries_within(t, "batched row A:", 40l, c.gpu_a, c.cpu_a)
            carries_within(t, "batched row B:", 57l, c.gpu_b, c.cpu_b)
        }
    }
}

[cold_path]
def mtp_carry_gate_cell(t : T?; var tr : Model) {
    unsafe {
        t |> run("Qwen3.5-0.8B-MTP: with speculation off the NextN-headed hybrid lands no carry - the watermark stays 0 after the resident prefill and every step - and its logits sit within the deltanet bar of the spec-on run's at every row, the one-step-off control past it") @capture(& tr)(t : T ?) {
            mtp_cell_served(t) $ {
                var prompt <- resident_prompt(40l)
                var toks <- resident_feed(CARRY_STEPS)
                let served0 = gpu_resident_prefills_()
                var off <- carries_alone(tr, mirror_kv_dtype(), prompt, toks, false)
                t |> equal(gpu_resident_prefills_(), served0 + 1l, "the resident window chain served the prompt with speculation off")
                for (st in range64(long_length(off))) {
                    let what = st == 0l ? "prefill" : "step {st - 1l}"
                    t |> equal(off[st].pos1, 0l, "{what}: speculation off, the resident driver lands no carry - the watermark stays 0")
                }
                var on <- carries_alone(tr, mirror_kv_dtype(), prompt, toks, true)
                t |> equal(on[CARRY_STEPS].pos1, long_length(prompt) + CARRY_STEPS, "speculation on, the same driver lands the carry: the watermark at the last step's row plus one")
                var off_logits <- feed_under_spec(tr, prompt, toks, false)
                var on_logits <- feed_under_spec(tr, prompt, toks, true)
                served_every_call(t)
                feed_steps_within(t, tr, "carry gate: ", long_length(prompt), off_logits, on_logits, toks, DN_LOGIT_BAR_REL, "spec-off", "the spec-on run")
                delete off_logits
                delete on_logits
                delete off
                delete on
                delete prompt
                delete toks
            }
        }
    }
}


let DRAFT_PROMPT = 40l
let DRAFT_TOKEN = 2000l
let private ROUNDS = 6l   //! the speculative rounds the device-vs-CPU cells run, one fed token each

//! `prompt` through the prefill at `start_pos` with the speculative warm on, so the head's host rows the draft hydrates hold history;
//! a continuation (`start_pos` past 0) leaves the recurrent state and the carry at its end on whichever rail serves it
def prefill_warm(tr : Model; var s : Session; prompt : array<int64>; start_pos : int64 = 0l) {
    let spec0 = get_mtp_spec()
    set_mtp_spec(true)
    forward_prefill(tr, s, prompt, long_length(prompt), start_pos)
    set_mtp_spec(spec0)
    s.n_past = start_pos + long_length(prompt)
}

//! a NextN draft's device half and its CPU half on a CPU-home load: the device draft's logits, hidden and pick; the CPU
//! draft from the CPU prompt's own carry, and one row back (the control past the bar); where the device cell kept the carry
//! it drafted from (`dev_h0`), the CPU head's draft and control off that same carry too (`head`, `head_back`), and the CPU
//! prompt's own carry (`cpu_h0`)
struct MtpDraftRows {
    ran : bool
    gpu : Draft
    scored : int64   //! the classifier rows the device's draft scored: every row, or the home's draft cut
    pick : int64
    cpu : Draft
    back : Draft
    cpu_ran : bool
    dev_h0 : array<float>
    cpu_h0 : array<float>
    head : Draft
    head_back : Draft
}

[cold_path]
def mtp_draft_cell(t : T?; var tr : Model; var r : MtpDraftRows) {
    unsafe {
        t |> run("Qwen3.5-0.8B-MTP: one NextN draft through the resident head on the device, its pick the argmax of the logits it landed") @capture(& tr, & r)(t : T ?) {
            with_warm_carrier(t, tr) $(prompt; var s) {
                t |> equal(s.mtp_h_pos1, DRAFT_PROMPT, "the resident prefill landed the carry at the prompt's end")
                var inscope h0 <- [for (x in s.mtp_h); x]
                let row = DRAFT_PROMPT - 1l   // the head's row pos - 1: the round's draft at position pos
                let drafts0 = moe_gpu_resident_drafts()
                r.gpu <- draft_from(tr, s, DRAFT_TOKEN, row, h0)
                r.scored = home_draft_rows(long_length(r.gpu.logits))
                t |> equal(moe_gpu_resident_drafts(), drafts0 + 1l, "the resident head drafted")
                t |> equal(rdec_tick_streams(), 0l, "off a hyper-connection chain the tier has no word on a tick's streams: its rounds run every stream")
                t |> equal(s.mtp_h_pos1, 0l, "the draft's hidden is the head's own: its watermark stays 0")
                r.pick = moe_gpu_resident_draft_pick()
                t |> equal(r.pick, argmax_of(r.gpu.logits), "the device pick is the argmax of the logits it landed")
                served_every_call(t)
                r.ran = true
            }
        }
    }
    unsafe {
        t |> run("Qwen3.5-0.8B-MTP: with the draft seat unset the speculative round fails naming that no host plane can serve the draft, and with it back the round drafts on the device") @capture(& tr)(t : T ?) {
            with_warm_carrier(t, tr) $(prompt; var s) {
                let spec0 = get_mtp_spec()
                set_mtp_spec(true)
                let drafts0 = moe_gpu_resident_drafts()
                let seat = unset_rdec_draft()
                var acc = 0l
                let why = panic_text() $ {
                    mtp_spec_eval(tr, s, DRAFT_TOKEN, acc)
                }
                reinstall_rdec_draft(seat)
                t |> success(fails_by_name(why, "NextN draft step"), "the unseated round fails naming the draft and the missing host plane: '{why}'")
                t |> equal(moe_gpu_resident_drafts(), drafts0, "the refused round drafted nothing on the device")
                var inscope fresh <- create_session(tr, mirror_kv_dtype())
                prefill_warm(tr, fresh, prompt)
                mtp_spec_eval(tr, fresh, DRAFT_TOKEN, acc)
                set_mtp_spec(spec0)
                t |> equal(fresh.mtp_drafted, 1l, "the round with the seat back drafted")
                t |> equal(moe_gpu_resident_drafts(), drafts0 + 1l, "the round with the seat back drafted on the device")
            }
        }
    }
}

//! the draft cell's CPU half on sessions of `kv`: the carry of a `prompt_len`-token prompt drafts the device's `token` at its
//! row, and one row back
def mtp_draft_cpu_rows(var r : MtpDraftRows; tr : Model; kv : KVDtype; prompt_len : int64 = DRAFT_PROMPT; token : int64 = DRAFT_TOKEN) {
    return if (!r.ran)
    var inscope prompt <- resident_prompt(prompt_len)
    var inscope s <- create_session(tr, kv)
    prefill_warm(tr, s, prompt)
    var inscope h0 <- [for (x in s.mtp_h); x]
    let row = prompt_len - 1l
    r.cpu <- draft_from(tr, s, token, row, h0)
    r.back <- draft_from(tr, s, prompt[row], row - 1l, h0)
    if (!empty(r.dev_h0)) {
        r.cpu_h0 := h0
        r.head <- draft_from(tr, s, token, row, r.dev_h0)
        r.head_back <- draft_from(tr, s, prompt[row], row - 1l, r.dev_h0)
    }
    r.cpu_ran = true
}

//! the device's draft in `r` within `bar` of the CPU draft `ref` over the rows the device scored, the CPU draft `off` past it as
//! the control `tail` names; the hidden too where `hidden`
def private draft_within_ref(t : T?; r : MtpDraftRows; ref, off : Draft; bar : float; hidden : bool; tail : string) {
    var inscope dev <- lead_rows(r.gpu.logits, r.scored)
    var inscope cpu <- lead_rows(ref.logits, r.scored)
    var inscope back <- lead_rows(off.logits, r.scored)
    row_within_ctrl(t, "draft logits", dev, cpu, back, bar, tail)
    if (hidden) {
        row_within_ctrl(t, "draft hidden", r.gpu.h, ref.h, off.h, bar, tail)
    }
    pick_agrees(t, "draft (row {DRAFT_PROMPT - 1l}, token {DRAFT_TOKEN})", r.pick, ref.logits, bar) $(id) => "{id}"
}

//! the device's draft in `r` against the CPU form's on `file` within `bar` of the CPU row, its hidden too where `hidden`; where
//! the device cell kept its carry the bar holds the head alone - both heads drafted off the device's carry - and the carry's
//! miss and the end-to-end draft's (each head off its own trunk's carry) are logged beside it
def mtp_draft_within(t : T?; tag : string; r : MtpDraftRows; file : string = "Qwen3.5-0.8B-MTP"; bar : float = DN_LOGIT_BAR_REL;
                     hidden : bool = true) {
    return if (!r.ran)
    if (!r.cpu_ran) {
        t |> failure("{tag}the device drafted, and the CPU form collected no draft to compare it against")
        return
    }
    unsafe {
        t |> run("{tag}{file}: the device's NextN draft against a CPU-home load's forward_mtp on the same token and row, one row back the control") @capture(& r)(t : T ?) {
            t |> success(r.scored > 0l, "the device cell recorded the classifier rows its draft scored")
            t |> equal(scored_past(r.gpu.logits, r.scored), 0l, "the device scored no row past its {r.scored} ({home_draft_rows_label()}): each holds the undrafted mark")
            let head_only = !empty(r.dev_h0)
            if (head_only) {
                var inscope dev <- lead_rows(r.gpu.logits, r.scored)
                var inscope e2e <- lead_rows(r.cpu.logits, r.scored)
                var inscope head <- lead_rows(r.head.logits, r.scored)
                var inscope back <- lead_rows(r.head_back.logits, r.scored)
                let carry = span_maxdiff(r.dev_h0, r.cpu_h0, 0, 0, length(r.dev_h0)).diff
                to_log(LOG_INFO, "{file} draft split over the {r.scored} scored rows: the carry's miss {carry} (CPU carry max {logits_maxabs(r.cpu_h0)}); head alone, both off the device's carry, {span_maxdiff(dev, head, 0, 0, length(dev)).diff}; end to end, each off its own trunk's carry, {span_maxdiff(dev, e2e, 0, 0, length(dev)).diff}; the control one row back {span_maxdiff(dev, back, 0, 0, length(dev)).diff}\n")
                draft_within_ref(t, r, r.head, r.head_back, bar, hidden, "(the CPU head off the device's carry one row back as the control)")
            } else {
                draft_within_ref(t, r, r.cpu, r.back, bar, hidden, "(the CPU row one away as the control)")
            }
        }
    }
}

[cold_path]
def mtp_draft_upload_cell(t : T?; var tr : Model) {
    unsafe {
        t |> run("Qwen3.5-0.8B-MTP: a draft with the seat unset fails naming the missing host plane and moves neither copy of the head's rows; the head's device rows below a row come down to the host on the cell's read, and a device draft past them reads its own") @capture(& tr)(t : T ?) {
            with_warm_carrier(t, tr) $(prompt; var s) {
                let pos = DRAFT_PROMPT
                var inscope h0 <- [for (x in s.mtp_h); x]
                let dev0 = moe_gpu_resident_head_rows(s)
                let host0 = moe_gpu_resident_head_host_rows(s)
                let why = refused_draft(tr, s, DRAFT_TOKEN, pos - 1l)
                t |> success(fails_by_name(why, "NextN draft step"), "the unseated draft fails naming the missing host plane: '{why}'")
                t |> equal(moe_gpu_resident_head_rows(s), dev0, "the refused draft moved no device head row")
                t |> equal(moe_gpu_resident_head_host_rows(s), host0, "... and no host head row")
                moe_gpu_resident_head_down(tr, s, dev0)
                t |> equal(moe_gpu_resident_head_host_rows(s), dev0, "the device's head rows came down: the host holds every row the device does")
                var inscope stale_row <- head_k_row_marked(tr, s, pos - 1l)
                let drafts0 = moe_gpu_resident_drafts()
                var inscope gpu <- draft_from(tr, s, DRAFT_TOKEN, pos - 1l, h0)
                t |> equal(moe_gpu_resident_drafts(), drafts0 + 1l, "the device drafted row {pos - 1l}")
                t |> equal(moe_gpu_resident_head_rows(s), pos, "the device holds every row through the draft's")
                t |> equal(moe_gpu_resident_head_host_rows(s), pos - 1l, "the host's copy stops below the draft's row")
                moe_gpu_resident_head_down(tr, s, pos)
                var inscope landed_row <- head_k_row_bytes(tr, s, pos - 1l)
                t |> success(mismatch_exact(landed_row, stale_row) > 0, "the draft's K row {pos - 1l} came down on the read: the host row moved")
                served_every_call(t)
            }
        }
    }
}

//! a prompt prefilled with the round off warms no head row, and the draft over it reads rows the prefill stored as zeros: under
//! the poison start, where a row nothing wrote is NaN, the head's host rows read zero and the device draft lands finite logits
[cold_path]
def mtp_draft_unwarmed_cell(t : T?; var tr : Model) {
    unsafe {
        t |> run("Qwen3.5-0.8B-MTP: a prompt prefilled with the round off stores its head rows as zeros, and a device draft over them lands finite logits under the poison K/V start") @capture(& tr)(t : T ?) {
            with_warm_carrier(t, tr) $(prompt; var warm) {
                var h0 <- [for (x in warm.mtp_h); x]
                let pin = kv_init_pin()
                set_kv_init(KvInit.poison)
                var s <- create_session(tr, mirror_kv_dtype())
                restore_kv_init(pin)
                var poisoned <- head_k_row_bytes(tr, s, 0l)
                t |> success(mismatch_exact(poisoned, [for (_b in poisoned); 0xFFu8]) == 0, "control: the fresh session's head row is poison before the prompt")
                let spec0 = get_mtp_spec()
                set_mtp_spec(false)
                forward_prefill(tr, s, prompt, DRAFT_PROMPT, 0l)
                set_mtp_spec(spec0)
                s.n_past = DRAFT_PROMPT
                t |> equal(moe_gpu_resident_head_rows(s), 0l, "the round off, the prompt warmed no head row on the device")
                for (row in [0l, DRAFT_PROMPT - 2l]) {
                    var stored <- head_k_row_bytes(tr, s, row)
                    t |> success(mismatch_exact(stored, [for (_b in stored); 0u8]) == 0, "the prompt's head row {row} is stored as zeros on the host")
                    delete stored
                }
                let drafts0 = moe_gpu_resident_drafts()
                var d <- draft_from(tr, s, DRAFT_TOKEN, DRAFT_PROMPT - 1l, h0)
                t |> equal(moe_gpu_resident_drafts(), drafts0 + 1l, "the device drafted over the uploaded rows")
                let bad = length([for (x in d.logits); x; where !is_finite(x)])
                t |> equal(bad, 0, "the draft's logits are finite: it read no row nothing wrote")
                served_every_call(t)
                delete d
                delete poisoned
                delete s
                delete h0
            }
        }
    }
}

//! the device draft of `DRAFT_TOKEN` at the prompt's last row on a fresh session over `prompt`: the landed logits, the device pick
def private device_draft(tr : Model; prompt : array<int64>) : tuple<logits : array<float>; pick : int64> {
    var s <- create_session(tr, mirror_kv_dtype())
    prefill_warm(tr, s, prompt)
    var h0 <- [for (x in s.mtp_h); x]
    var d <- draft_from(tr, s, DRAFT_TOKEN, DRAFT_PROMPT - 1l, h0)
    let pick = moe_gpu_resident_draft_pick()
    var res : tuple<logits : array<float>; pick : int64>
    res.logits <- d.logits
    res.pick = pick
    delete d
    delete h0
    delete s
    return <- res
}

[cold_path]
def mtp_draft_suppressed_cell(t : T?; var tr : Model) {
    unsafe {
        t |> run("Qwen3.5-0.8B-MTP re-armed with the head draft's own pick among the suppressed ids: the device draft pins it and picks another") @capture(& tr)(t : T ?) {
            mtp_cell_served(t) $ {
                var prompt <- resident_prompt(DRAFT_PROMPT)
                var free <- device_draft(tr, prompt)
                t |> equal(free.pick, argmax_of(free.logits), "control: with no suppressed id the device pick is the argmax of the logits it landed")
                var slot = gpu_model_marks_init()
                gpu_slot_capture(slot)
                moe_gpu_drop_model()
                tr.suppress <- [free.pick]
                moe_gpu_model_marks_restore(slot)
                let armed = gpu_slot_rearm(g_gpu_want, tr)
                t |> equal(armed, "gpu:resident", "the whole-model driver re-armed with the suppressed id")
                let drafts0 = moe_gpu_resident_drafts()
                var held <- device_draft(tr, prompt)
                t |> equal(moe_gpu_resident_drafts(), drafts0 + 1l, "the resident head drafted")
                let ag = argmax_of(held.logits)
                to_log(LOG_INFO, "draft before the suppression: pick {free.pick} '{decode_(tr, [free.pick])}' ({free.logits[free.pick]}); after: pick {held.pick} '{decode_(tr, [held.pick])}', the suppressed id's logit {held.logits[free.pick]}\n")
                t |> success(held.pick != free.pick, "the device draft never picks the suppressed id {free.pick}")
                t |> success(held.logits[free.pick] <= SUPPRESSED_LOGIT * 0.1, "the suppressed id's draft logit is pinned ({held.logits[free.pick]})")
                t |> equal(held.pick, ag, "the device pick is the argmax of the logits it landed")
                served_every_call(t)
                delete free
                delete held
                delete prompt
            }
        }
    }
}

//! the verify rows ride the N-row command's tiles where the one-row step takes the GEMVs, so the two part by the
//! tiles' rounding (0.26 of a logit on the RTX PRO 4500, every element) and not by a token: twice the deltanet bar
let private VERIFY_BAR_REL = 2.0 * DN_LOGIT_BAR_REL

//! a verify row against the one-row step of the same token, within `VERIFY_BAR_REL` of the step's scale: its logits and
//! its post-norm hidden, the argmax both sides read logged and asserted the same, and the step one row off (the other
//! row's) as the control past the bar
def private verify_row_is_step(t : T?; tr : Model; row : int64; vlog, vhid : array<float>; step_log, step_h, off_log, off_h : array<float>) {
    let ag = argmax_of(vlog)
    let ac = argmax_of(step_log)
    to_log(LOG_INFO, "verify row {row}: logits {mismatch_exact(vlog, step_log)} apart (maxdiff {logits_maxdiff(vlog, step_log)}), hidden {mismatch_exact(vhid, step_h)} apart (maxdiff {logits_maxdiff(vhid, step_h)}); argmax verify {ag} '{decode_(tr, [ag])}', step {ac} '{decode_(tr, [ac])}'\n")
    row_within_ctrl(t, "verify row {row}'s logits against the one-row step's", vlog, step_log, off_log, VERIFY_BAR_REL, "(the other row's step as the control)")
    row_within_ctrl(t, "verify row {row}'s post-norm hidden against the one-row step's", vhid, step_h, off_h, VERIFY_BAR_REL, "(the other row's step as the control)")
}

let private VERIFY_ROWS = 2l   //! the CPU round's depth-1 verify: the committed token and its draft

//! a run of one-row steps: each step's logits and carry
struct private StepRows {
    logits : array<array<float>>
    h : array<array<float>>
}

//! `prompt` then `toks` through a fresh session a row at a time on the resident driver
def private steps_alone(tr : Model; prompt, toks : array<int64>) : StepRows {
    var s <- create_session(tr, mirror_kv_dtype())
    prefill_warm(tr, s, prompt)
    var out : StepRows
    let n = long_length(prompt)
    out.logits |> reserve(long_length(toks))
    out.h |> reserve(long_length(toks))
    let spec0 = get_mtp_spec()
    set_mtp_spec(true)   // the carry lands only while the round is on: the steps are the round's rows, so they run under its knob
    for (st in range64(long_length(toks))) {
        forward(tr, s, toks[st], n + st)
        out.logits |> emplace <| [for (x in s.logits); x]
        out.h |> emplace <| [for (x in s.mtp_h); x]
    }
    set_mtp_spec(spec0)
    delete s
    return <- out
}

//! a draft of `tok` at head row `row` from the session's carry through whichever seat serves, its logits answered; the carry
//! and its watermark are put back, so the round that follows drafts from the same state
def private draft_ahead(tr : Model; var s : Session; tok, row : int64) : array<float> {
    var h0 <- [for (x in s.mtp_h); x]
    let pos1 = s.mtp_h_pos1
    forward_mtp(tr, s, tok, row)
    var out <- [for (x in s.logits); x]
    copy_floats(h0, 0l, s.mtp_h, 0l, long_length(h0))
    s.mtp_h_pos1 = pos1
    delete h0
    return <- out
}

//! a draft with the seat unset for the call: no host plane serves it, so it fails; the panic's text answered, the seat and the
//! carry put back
def private refused_draft(tr : Model; var s : Session; tok, row : int64) : string {
    var inscope h0 <- [for (x in s.mtp_h); x]
    let pos1 = s.mtp_h_pos1
    let seat = unset_rdec_draft()
    let why = panic_text() $ {
        forward_mtp(tr, s, tok, row)
    }
    reinstall_rdec_draft(seat)
    copy_floats(h0, 0l, s.mtp_h, 0l, long_length(h0))
    s.mtp_h_pos1 = pos1
    return why
}

//! one speculative round's record: the draft the round verified, whether it accepted it, the position it left, the token the
//! caller's sample_ took after it (-1 where none was taken), the CPU draft's logits where the reference kept them, and the verify's
//! row 0 logits where they landed
struct RoundRec {
    draft : int64
    hit : bool
    n_past : int64
    next : int64
    draft_logits : array<float>
    verify0 : array<float>
}

//! a device round and the CPU round on one draft: both accepted or both rejected, at one position - or, where the accepts part, the
//! draft a near-tie of the CPU verify row 0's argmax (the accept is that row's argmax, which the two chains round apart); false where
//! they parted, so the rounds after are not the same round
def private accepts_agree(t : T?; what : string; dev, cpu : RoundRec; piece : block<(id : int64) : string>) : bool {
    if (dev.hit != cpu.hit) {
        pick_agrees(t, "{what}: the draft against the CPU verify row 0 (the accepts part)", dev.draft, cpu.verify0, DN_LOGIT_BAR_REL, piece)
        return false
    }
    t |> equal(dev.n_past, cpu.n_past, "{what}: both rounds left the session at one position")
    return true
}

//! one speculative round of `s` a token of `toks`: `ask` sets the caller's pick ask before every round; under `chain` the
//! token after the first is the one sample_ took after the previous round; `draft_ref` keeps each round's draft logits (the
//! head drafted once ahead of the round from the same carry) for the tie-aware compare; the speculative gate put back after
def private spec_rounds(tr : Model; var s : Session; toks : array<int64>; ask : bool = false; chain : bool = false; draft_ref : bool = false) : array<RoundRec> {
    var out : array<RoundRec>
    out |> reserve(long_length(toks))
    let spec0 = get_mtp_spec()
    set_mtp_spec(true)
    var tok = toks[0]
    for (fed in toks) {
        if (!chain) {
            tok = fed
        }
        var rec : RoundRec
        if (draft_ref) {
            rec.draft_logits <- draft_ahead(tr, s, tok, s.n_past - 1l)
        }
        s.pick_asked = ask
        var acc = 0l
        rec.hit = mtp_spec_eval(tr, s, tok, acc)
        s.pick_asked = false
        rec.draft = s.mtp_vbatch[1]
        rec.n_past = s.n_past
        rec.verify0 := s.mtp_logits
        rec.next = chain ? sample_(s, SamplingParams()) : -1l
        tok = rec.next
        out |> emplace(rec)
    }
    set_mtp_spec(spec0)
    return <- out
}

def private head_gathers() : int2 {
    static_if (typeinfo builtin_module_exists(cuda)) {
        return int2(int(cud_rdec_head_embed_gathered()), int(cud_rdec_nrow_embed_gathered())) if (gpu_want_cuda())
    }
    static_if (typeinfo builtin_module_exists(vulkan)) {
        return int2(int(vk_rdec_head_embed_gathered()), int(vk_rdec_nrow_embed_gathered()))
    }
    return int2(0, 0)
}

def private home_token_gather_on() : bool {
    static_if (typeinfo builtin_module_exists(cuda)) {
        return cud_rdec_token_gather_on() if (gpu_want_cuda())
    }
    static_if (typeinfo builtin_module_exists(vulkan)) {
        return vk_rdec_token_gather_on()
    }
    return false
}

//! since `g0`: `head` NextN head rows and `trunk` verify trunk rows gathered off their ids where the driver holds the table (the
//! draft's embed half, the re-warm's halves and the verify's trunk rows), none where the host embeds them - the asked home's counters
def private head_gathers_held(t : T?; g0 : int2; head, trunk : int64) {
    let on = home_token_gather_on()
    let d = head_gathers() - g0
    t |> equal(int64(d.x), on ? head : 0l, "the head's embed halves gathered off their ids on the device ({d.x}; the table {on ? "on" : "off"} the device)")
    t |> equal(int64(d.y), on ? trunk : 0l, "the verify's trunk rows gathered off their ids on the device ({d.y})")
}

[cold_path]
def mtp_verify_cell(t : T?; var tr : Model) {
    unsafe {
        t |> run("Qwen3.5-0.8B-MTP: the round's two verify rows as same-slab rows through the resident seat, within twice the deltanet bar of the two one-row steps of the same tokens, the argmax the same; the head's rows stay on the device and come down on the cell's read, the re-warm's row bit for bit the draft's") @capture(& tr)(t : T ?) {
            mtp_cell_served(t) $ {
                let c = tr.config
                var prompt <- resident_prompt(DRAFT_PROMPT)
                var s <- create_session(tr, mirror_kv_dtype())
                prefill_warm(tr, s, prompt)
                let pos = DRAFT_PROMPT
                t |> equal(moe_gpu_resident_head_host_rows(s), pos - 1l, "the prompt warm's rows came down with the chain: the host holds the head's rows below the prompt's last")
                var head_row0 <- head_k_row_marked(tr, s, pos - 1l)
                var h0 <- [for (x in s.mtp_h); x]
                let drafts0 = moe_gpu_resident_drafts()
                forward_mtp(tr, s, DRAFT_TOKEN, pos - 1l)
                t |> equal(moe_gpu_resident_drafts(), drafts0 + 1l, "the device drafted row {pos - 1l}")
                t |> equal(moe_gpu_resident_head_rows(s), pos, "the device holds the head's rows through the draft's")
                t |> equal(moe_gpu_resident_head_host_rows(s), pos - 1l, "the host's copy stops below the draft's row: nothing came down")
                copy_floats(h0, 0l, s.mtp_h, 0l, c.dim)
                s.mtp_h_pos1 = pos
                moe_gpu_resident_head_down(tr, s, pos)
                t |> equal(moe_gpu_resident_head_host_rows(s), pos, "the read brought the device's rows down: the host holds every row through the draft's")
                var draft_row <- head_k_row_bytes(tr, s, pos - 1l)
                t |> success(mismatch_exact(head_row0, draft_row) > 0, "the draft's K row {pos - 1l} came down on the read: the host row moved")
                let spec0 = get_mtp_spec()
                set_mtp_spec(true)
                let verifies0 = moe_gpu_resident_verifies()
                let gathers0 = head_gathers()
                var acc = 0l
                let hit = mtp_spec_eval(tr, s, DRAFT_TOKEN, acc)
                set_mtp_spec(spec0)
                t |> equal(moe_gpu_resident_verifies(), verifies0 + 1l, "the round's verify ran on the device")
                t |> equal(moe_gpu_resident_drafts(), drafts0 + 2l, "the round's draft ran on the device")
                head_gathers_held(t, gathers0, 1l + VERIFY_ROWS, VERIFY_ROWS)
                served_every_call(t)
                let d = s.mtp_vbatch[1]
                t |> equal(long_length(s.mtp_logits_b), VERIFY_ROWS * c.vocab_size, "every verify row's logits landed: no pick was asked")
                t |> equal(long_length(s.mtp_hrows), VERIFY_ROWS * c.dim, "every verify row's hidden landed")
                t |> success(!s.pick_ready, "no pick was asked, so none was published")
                var vlog0 <- copy_span(s.mtp_logits_b, 0l, c.vocab_size)
                var vlog1 <- copy_span(s.mtp_logits_b, c.vocab_size, c.vocab_size)
                var vhid0 <- copy_span(s.mtp_hrows, 0l, c.dim)
                var vhid1 <- copy_span(s.mtp_hrows, c.dim, c.dim)
                t |> equal(moe_gpu_resident_verify_pick(0l), argmax_of(vlog0), "row 0's device pick is the argmax of the logits it landed")
                t |> equal(moe_gpu_resident_verify_pick(1l), argmax_of(vlog1), "row 1's device pick is the argmax of the logits it landed")
                t |> equal(s.n_past, pos + (hit ? VERIFY_ROWS : 1l), "the round committed the draft on an accept, the token alone on a reject")
                t |> equal(moe_gpu_resident_rows(s), s.n_past, "the region's rows end at the session's position ({hit ? "an accept keeps both verify rows" : "the reject's replay rewrote row pos"})")
                t |> equal(moe_gpu_resident_head_host_rows(s), pos - 1l, "the round's head rows stayed on the device: the host's copy stops below the draft's row again")
                moe_gpu_resident_head_down(tr, s, s.n_past)
                t |> equal(moe_gpu_resident_head_host_rows(s), moe_gpu_resident_head_rows(s), "the read brought the round's head rows down: the host holds every row the device does")
                var warm_row <- head_k_row_bytes(tr, s, pos - 1l)
                t |> success(mismatch_exact(warm_row, draft_row) * 100 <= length(warm_row), "the re-warm's K row {pos - 1l} - the store-only pass over the k heads - is the draft command's row but for a quant on a rounding edge: the same [enorm(token) ; hnorm(carry)] input ({mismatch_exact(warm_row, draft_row)} of {length(warm_row)} bytes apart)")
                delete s
                var toks <- [DRAFT_TOKEN, d]
                var steps <- steps_alone(tr, prompt, toks)
                verify_row_is_step(t, tr, 0l, vlog0, vhid0, steps.logits[0], steps.h[0], steps.logits[1], steps.h[1])
                verify_row_is_step(t, tr, 1l, vlog1, vhid1, steps.logits[1], steps.h[1], steps.logits[0], steps.h[0])
                delete steps
                delete toks
                delete vlog0
                delete vlog1
                delete vhid0
                delete vhid1
                delete warm_row
                delete draft_row
                delete head_row0
                delete h0
                delete prompt
            }
        }
    }
}

[cold_path]
def mtp_verify_asked_cell(t : T?; var tr : Model) {
    unsafe {
        t |> run("Qwen3.5-0.8B-MTP: six rounds under the caller's pick ask - the picks alone landed, the committed row's pick published for sample_ - token for token the rounds with the logits landing") @capture(& tr)(t : T ?) {
            mtp_cell_served(t) $ {
                var prompt <- resident_prompt(DRAFT_PROMPT)
                var sa <- create_session(tr, mirror_kv_dtype())
                var sb <- create_session(tr, mirror_kv_dtype())
                prefill_warm(tr, sa, prompt)
                prefill_warm(tr, sb, prompt)
                let spec0 = get_mtp_spec()
                set_mtp_spec(true)
                let verifies0 = moe_gpu_resident_verifies()
                let drafts0 = moe_gpu_resident_drafts()
                var chain <- [for (_r in range64(ROUNDS)); DRAFT_TOKEN]   // the first token alone is fed: the rounds chain through sample_
                var asked <- spec_rounds(tr, sa, chain, true, true)
                var landed <- spec_rounds(tr, sb, chain, false, true)
                set_mtp_spec(spec0)
                t |> equal(moe_gpu_resident_verifies(), verifies0 + 2l * ROUNDS, "every round of both sessions verified on the device")
                t |> equal(moe_gpu_resident_drafts(), drafts0 + 2l * ROUNDS, "every round of both sessions drafted on the device")
                served_every_call(t)
                for (r in range64(ROUNDS)) {
                    to_log(LOG_INFO, "asked round {r}: draft {asked[r].draft} '{decode_(tr, [asked[r].draft])}' hit {asked[r].hit} at {asked[r].n_past} next {asked[r].next} '{decode_(tr, [asked[r].next])}'; landed round: draft {landed[r].draft} '{decode_(tr, [landed[r].draft])}' hit {landed[r].hit} at {landed[r].n_past} next {landed[r].next} '{decode_(tr, [landed[r].next])}'\n")
                    t |> equal(asked[r].draft, landed[r].draft, "round {r}: the pick-asked round drafts the token the logits-landing round drafts")
                    t |> equal(asked[r].hit, landed[r].hit, "round {r}: both rounds accepted or both rejected")
                    t |> equal(asked[r].n_past, landed[r].n_past, "round {r}: both rounds left the session at one position")
                    t |> equal(asked[r].next, landed[r].next, "round {r}: the pick the asked round published is the argmax of the logits the other round landed")
                }
                t |> success(mismatch_exact(sa.logits, sb.logits) > 0, "the asked session's logits row is not the round's: the rounds landed picks alone (its row misses the landing session's)")
                delete chain
                delete asked
                delete landed
                delete sa
                delete sb
                delete prompt
            }
        }
    }
}

//! the session's deltanet state and conv history as the host holds them once the device's copies come home
struct private DnHost {
    state : array<float>
    conv : array<float>
}

def private dn_host(var s : Session) : DnHost {
    dn_flush_all(s)
    var state <- [for (x in s.dn_state); x]
    var conv <- [for (x in s.dn_conv_state); x]
    return <- DnHost(state <- state, conv <- conv)
}

//! a fresh session stepped a row at a time: its deltanet state after `toks`, and the logits of one more step of `next`
struct private StateRun {
    dn : DnHost
    next_logits : array<float>
}

def private state_after_steps(tr : Model; prompt, toks : array<int64>; next : int64) : StateRun {
    var s <- create_session(tr, mirror_kv_dtype())
    prefill_warm(tr, s, prompt)
    let n = long_length(prompt)
    for (st in range64(long_length(toks))) {
        forward(tr, s, toks[st], n + st)
    }
    var dn <- dn_host(s)
    forward(tr, s, next, n + long_length(toks))
    var next_logits <- [for (x in s.logits); x]
    delete s
    return <- StateRun(dn <- dn, next_logits <- next_logits)
}

[cold_path]
def mtp_verify_reject_cell(t : T?; var tr : Model) {
    unsafe {
        t |> run("Qwen3.5-0.8B-MTP: a rejected device verify rolls the region back on the device - no snapshot and no replayed step; the live deltanet slots and the next step within twice the deltanet bar of a one-row session's, the rows, head rows, dn_pos and carry at the token's row, the next round on the device again") @capture(& tr)(t : T ?) {
            mtp_cell_served(t) $ {
                let c = tr.config
                var prompt <- resident_prompt(DRAFT_PROMPT)
                var s <- create_session(tr, mirror_kv_dtype())
                prefill_warm(tr, s, prompt)
                let pos = DRAFT_PROMPT
                let spec0 = get_mtp_spec()
                set_mtp_spec(true)
                let verifies0 = moe_gpu_resident_verifies()
                let rollbacks0 = moe_gpu_resident_rollbacks()
                let hit = forced_reject_round(tr, s, DRAFT_TOKEN)
                t |> success(!hit, "the forced reject rejected the draft")
                t |> equal(moe_gpu_resident_verifies(), verifies0 + 1l, "the rejected round's verify ran on the device")
                t |> equal(moe_gpu_resident_rollbacks(), rollbacks0 + 1l, "the reject rolled back on the device")
                t |> equal(long_length(s.mtp_snap.conv), 0l, "the round took no snapshot: its buffers were never sized")
                t |> equal(s.n_past, pos + 1l, "the reject committed the token alone")
                t |> equal(moe_gpu_resident_rows(s), pos + 1l, "the rollback cut the region's rows to the token's")
                t |> equal(moe_gpu_resident_head_rows(s), pos, "the region holds {pos} head rows after the reject: row {pos} held the rejected draft's input, and the next draft rewrites it")
                t |> equal(s.dn_pos, pos + 1l, "the recurrent state's position sits at the token's row")
                t |> equal(s.mtp_h_pos1, pos + 1l, "the carry sits at the token's row")
                let d = s.mtp_vbatch[1]
                var vlog0 <- copy_span(s.mtp_logits_b, 0l, c.vocab_size)
                var vhid0 <- copy_span(s.mtp_hrows, 0l, c.dim)
                var kept_log <- [for (x in s.logits); x]
                var kept_h <- [for (x in s.mtp_h); x]
                t |> equal(mismatch_exact(kept_log, vlog0), 0, "the reject kept verify row 0's logits as the session's")
                t |> equal(mismatch_exact(kept_h, vhid0), 0, "the reject re-seeded the carry from verify row 0's hidden")
                let next = argmax_of(kept_log)
                var rolled <- dn_host(s)
                forward(tr, s, next, pos + 1l)
                s.n_past = pos + 2l   // a plain step moves no position; the round reads its position from here, and a stale one steps the recurrent state back
                var next_log <- [for (x in s.logits); x]
                var acc = 0l
                mtp_spec_eval(tr, s, argmax_of(s.logits), acc)
                set_mtp_spec(spec0)
                t |> equal(moe_gpu_resident_verifies(), verifies0 + 2l, "the round after the reject verified on the device again")
                t |> equal(moe_gpu_resident_rows(s), s.n_past, "the region's rows end at the session's position after the next round")
                served_every_call(t)
                delete s
                var one <- state_after_steps(tr, prompt, [DRAFT_TOKEN], next)
                var two <- state_after_steps(tr, prompt, [DRAFT_TOKEN, d], next)
                let state_off = mismatch_exact(rolled.state, one.dn.state)
                let conv_off = mismatch_exact(rolled.conv, one.dn.conv)
                let logits_off = mismatch_exact(next_log, one.next_logits)
                to_log(LOG_INFO, "rollback: state {state_off} apart, conv history {conv_off} apart, next step's logits {logits_off} apart (maxdiff {logits_maxdiff(next_log, one.next_logits)}); argmax rolled {argmax_of(next_log)} '{decode_(tr, [argmax_of(next_log)])}', one-row session {argmax_of(one.next_logits)} '{decode_(tr, [argmax_of(one.next_logits)])}'; the two-row control {mismatch_exact(two.dn.state, one.dn.state)} state elements apart\n")
                // the state and the history move little over one row, so the two-row session's are no control past the bar: the rolled-back ones hold the bar, and the two-row ones differ from the one-row session's at all
                row_within(t, "the rolled-back deltanet state against the one-row session's", rolled.state, one.dn.state, row_bar(one.dn.state, VERIFY_BAR_REL))
                row_within(t, "the rolled-back conv history against the one-row session's", rolled.conv, one.dn.conv, row_bar(one.dn.conv, VERIFY_BAR_REL))
                t |> success(mismatch_exact(two.dn.state, one.dn.state) > 0, "control: the state after the verify's two rows misses the one-row session's")
                row_within_ctrl(t, "the next plain step's logits against the one-row session's next step", next_log, one.next_logits, two.next_logits, VERIFY_BAR_REL, "(the two-row session's next step as the control)")
                delete two
                delete one
                delete rolled
                delete next_log
                delete kept_h
                delete kept_log
                delete vhid0
                delete vlog0
                delete prompt
            }
        }
    }
}

[cold_path]
def mtp_verify_reject_asked_cell(t : T?; var tr : Model) {
    unsafe {
        t |> run("Qwen3.5-0.8B-MTP: a rejected device verify under the caller's pick ask publishes verify row 0's pick - the one-row step's argmax - in place of its logits, the carry re-seeded from its hidden") @capture(& tr)(t : T ?) {
            mtp_cell_served(t) $ {
                let c = tr.config
                var prompt <- resident_prompt(DRAFT_PROMPT)
                var s <- create_session(tr, mirror_kv_dtype())
                prefill_warm(tr, s, prompt)
                let pos = DRAFT_PROMPT
                var before <- [for (x in s.logits); x]
                let spec0 = get_mtp_spec()
                set_mtp_spec(true)
                let rollbacks0 = moe_gpu_resident_rollbacks()
                s.pick_asked = true
                let hit = forced_reject_round(tr, s, DRAFT_TOKEN)
                s.pick_asked = false
                set_mtp_spec(spec0)
                t |> success(!hit, "the forced reject rejected the draft")
                t |> equal(moe_gpu_resident_rollbacks(), rollbacks0 + 1l, "the reject rolled back on the device")
                served_every_call(t)
                t |> success(s.pick_ready, "the reject published a pick for the caller's sample_")
                t |> equal(s.pick_tok, moe_gpu_resident_verify_pick(0l), "the published pick is verify row 0's device pick")
                t |> equal(mismatch_exact(s.logits, before), 0, "the pick-asked round landed no logits: the session's row is the prefill's still")
                var vhid0 <- copy_span(s.mtp_hrows, 0l, c.dim)
                var kept_h <- [for (x in s.mtp_h); x]
                t |> equal(mismatch_exact(kept_h, vhid0), 0, "the reject re-seeded the carry from verify row 0's hidden, which lands under the pick ask")
                t |> equal(s.mtp_h_pos1, pos + 1l, "the carry sits at the token's row")
                let next = sample_(s, SamplingParams())
                t |> equal(next, s.pick_tok, "sample_ returns the published pick")
                t |> success(!s.pick_ready, "... and consumes it")
                delete s
                var steps <- steps_alone(tr, prompt, [DRAFT_TOKEN])
                let ac = argmax_of(steps.logits[0])
                to_log(LOG_INFO, "pick-asked reject: published {next} '{decode_(tr, [next])}', the one-row step's argmax {ac} '{decode_(tr, [ac])}'\n")
                t |> equal(next, ac, "the published pick is the one-row step's argmax over the same token")
                delete steps
                delete kept_h
                delete vhid0
                delete before
                delete prompt
            }
        }
    }
}

let NAN_BITS = 0x7FC00000u   //! a quiet NaN's bits: the poison the cells plant

//! the NextN head's K row `row` of the session's cache as floats, whichever codec the session carries (a tq4 row stays in its rotated basis)
def private head_k_row_f32(tr : Model; var s : Session; row : int64) : array<float> {
    let c = tr.config
    let kvd = layer_kv_dim(c, c.n_layers)
    let kp = kv_layer_kbase(s, c.n_layers, c.seq_len)
    var out : array<float>
    out |> resize(kvd)
    kv_load_row(kp, s.kv_dtype_k, kvd, row, 0l, kvd, unsafe(addr(out[0])))
    return <- out
}

def private head_k_rows_f32(tr : Model; var s : Session; n : int64) : array<array<float>> {
    var out : array<array<float>>
    out |> reserve(n)
    for (r in range64(n)) {
        out |> emplace <| head_k_row_f32(tr, s, r)
    }
    return <- out
}

//! every byte of the head's host K and V rows [0, n) set, so any row the CPU head reads is NaN
def private poison_head_rows(tr : Model; var s : Session; n : int64) {
    let c = tr.config
    let kvd = layer_kv_dim(c, c.n_layers)
    let kb = kv_row_bytes(s.kv_dtype_k, kvd) * n
    let vb = kv_row_bytes(s.kv_dtype_v, kvd) * n
    var kp = kv_layer_kbase(s, c.n_layers, c.seq_len)
    var vp = kv_layer_vbase(s, c.n_layers, c.seq_len)
    unsafe {
        for (i in range64(kb)) {
            kp[i] = uint8(0xFF)
        }
        for (i in range64(vb)) {
            vp[i] = uint8(0xFF)
        }
    }
}

//! the session's residual rows sized for `n` positions and every float NaN before the prefill sizes them (the size holds, the fill stays)
def private poison_residual_rows(var s : Session; n : int64) {
    let nan = unsafe(reinterpret<float>(NAN_BITS))
    s.x_b |> reserve(n)
    s.x_b |> resize(n)
    for (i in range64(n)) {
        s.x_b[i] = nan
    }
}

//! the head's K rows on `gpu` against the CPU warm's within `HEAD_K_BAR_REL` of each CPU row's max, the CPU row one down as the
//! control missing every device row by `HEAD_K_CONTROL_BARS` bars
def private head_rows_within(t : T?; what : string; gpu, cpu : array<array<float>>) {
    rows_within_control(t, what, gpu, cpu, HEAD_K_BAR_REL, 1l, HEAD_K_CONTROL_BARS, $(r) => "head K row {r}")
}

[cold_path]
def mtp_xb_poison_cell(t : T?; var tr : Model) {
    unsafe {
        t |> run("Qwen3.5-0.8B-MTP: the host residual rows poisoned with NaN before a resident prefill leave the device draft bit for bit the clean prefill's - the head's prompt rows warm on the device, off no host row") @capture(& tr)(t : T ?) {
            mtp_cell_served(t) $ {
                var prompt <- resident_prompt(DRAFT_PROMPT)
                let row = DRAFT_PROMPT - 1l
                var clean <- create_session(tr, mirror_kv_dtype())
                prefill_warm(tr, clean, prompt)
                t |> equal(moe_gpu_resident_head_rows(clean), DRAFT_PROMPT - 1l, "the region holds {DRAFT_PROMPT - 1l} head rows after the prompt warm: one per prompt row but the last, whose next token is not known yet")
                var h0 <- [for (x in clean.mtp_h); x]
                var want <- draft_from(tr, clean, DRAFT_TOKEN, row, h0)
                let pick_clean = moe_gpu_resident_draft_pick()
                delete clean
                var s <- create_session(tr, mirror_kv_dtype())
                poison_residual_rows(s, DRAFT_PROMPT * tr.config.dim)
                prefill_warm(tr, s, prompt)
                t |> equal(mismatch_exact(s.mtp_h, h0), 0, "the poisoned prefill lands the clean prefill's carry bit for bit")
                let drafts0 = moe_gpu_resident_drafts()
                var got <- draft_from(tr, s, DRAFT_TOKEN, row, h0)
                t |> equal(moe_gpu_resident_drafts(), drafts0 + 1l, "the resident head drafted")
                served_every_call(t)
                let ag = argmax_of(got.logits)
                let aw = argmax_of(want.logits)
                to_log(LOG_INFO, "poisoned x_b draft: argmax {ag} '{decode_(tr, [ag])}' ({got.logits[ag]}), the clean prefill's {aw} '{decode_(tr, [aw])}' ({want.logits[aw]}); logits maxdiff {logits_maxdiff(got.logits, want.logits)}, hidden maxdiff {logits_maxdiff(got.h, want.h)}\n")
                t |> success(all_finite(got.logits), "every landed logit is finite")
                t |> equal(mismatch_exact(got.logits, want.logits), 0, "the poisoned prefill's draft logits are the clean prefill's bit for bit ({mismatch_exact(got.logits, want.logits)} elements apart)")
                t |> equal(mismatch_exact(got.h, want.h), 0, "the poisoned prefill's draft hidden is the clean prefill's bit for bit")
                t |> equal(moe_gpu_resident_draft_pick(), pick_clean, "the device pick is the clean prefill's")
                var one_row_back <- draft_from(tr, s, prompt[row], row - 1l, h0)
                t |> success(mismatch_exact(one_row_back.logits, want.logits) > 0, "control: the draft one row back misses the clean draft's logits")
                delete one_row_back
                delete got
                delete want
                delete h0
                delete s
                delete prompt
            }
        }
    }
}

//! one head-warm cell's halves at an `nprompt`-token prompt: the head's K rows [0, nprompt - 1) the window chain warmed, read
//! back to the host, its reads held, and the CPU warm's rows on the same prompt - the two held within the head-row bar after
//! the block, the CPU row one down as the control
struct MtpWarmRows {
    nprompt : int64
    ran : bool
    h : Held
    gpu : array<array<float>>
    cpu : array<array<float>>
}

//! the warm cells' prompts: one window, and one window plus 88 rows - the second window's carry row is its row 0, the
//! head's rope a row behind the trunk's
def mtp_head_warm_rows(var warms : array<MtpWarmRows>; tr : Model) {
    warms |> reserve(2)
    for (nprompt in [DRAFT_PROMPT, MTP_WINDOW + 88l]) {
        var w = MtpWarmRows(nprompt = nprompt)
        if (nprompt == DRAFT_PROMPT || held_pf_window(w.h, MTP_WINDOW)) {
            head_warm_device(w, tr)
        }
        warms |> emplace(w)
    }
}

def private head_warm_device(var w : MtpWarmRows; tr : Model) {
    let c0 = cuda_positions_served()
    var prompt <- resident_prompt(w.nprompt)
    let n = w.nprompt - 1l
    var s <- create_session(tr, mirror_kv_dtype())
    let served0 = gpu_resident_prefills_()
    prefill_warm(tr, s, prompt)
    w.h |> held_equal(gpu_resident_prefills_(), served0 + 1l, "the resident window chain served the {w.nprompt}-token prompt")
    w.h |> held_equal(moe_gpu_resident_head_rows(s), n, "the region holds {n} head rows after the prompt warm: one per prompt row but the last, whose next token is not known yet")
    w.h |> held_served()
    w.gpu <- head_k_rows_f32(tr, s, n)
    delete s
    w.h |> held_cuda_served(c0, 1l, "the cell's device rows")
    w.ran = true
    delete prompt
}

//! the warm cells' CPU half on sessions of `kv`: the CPU warm's head rows over each prompt whose device half ran
def mtp_head_warm_cpu_rows(var warms : array<MtpWarmRows>; tr : Model; kv : KVDtype) {
    for (w in warms) {
        continue if (!w.ran)
        var prompt <- resident_prompt(w.nprompt)
        var c <- create_session(tr, kv)
        prefill_warm(tr, c, prompt)
        delete w.cpu
        w.cpu <- head_k_rows_f32(tr, c, w.nprompt - 1l)
        delete c
        delete prompt
    }
}

//! whether the armed CUDA driver says the NextN head's prompt warm declined; false on a build that carries no CUDA home
def mtp_head_warm_declined() : bool {
    static_if (typeinfo builtin_module_exists(cuda)) {
        return cuda_head_warm_declined()
    } else {
        return false
    }
}

//! the head-warm fault form: the CUDA window chain serves and the head's warm declines
[cold_path]
def mtp_head_warm_declined_cell(t : T?; tr : Model) {
    unsafe {
        t |> run("Qwen3.5-0.8B-MTP: the head warm's planes found no room - the window serves, the warm declines by name, no head row lands on the device") @capture(& tr)(t : T ?) {
            var inscope prompt <- resident_prompt(DRAFT_PROMPT)
            var s <- create_session(tr, mirror_kv_dtype())
            let served0 = gpu_resident_prefills_()
            prefill_warm(tr, s, prompt)
            t |> success(gpu_resident_prefills_() == served0 + 1l, "the resident window chain served the prompt")
            t |> success(mtp_head_warm_declined(), "the driver says the head's prompt warm declined")
            t |> equal(moe_gpu_resident_head_rows(s), 0l, "no head row was warmed on the device")
            delete s
        }
    }
}

def mtp_head_warm_within(t : T?; tag : string; warms : array<MtpWarmRows>) {
    return if (empty(warms))
    let labels = fixed_array("the head's K rows the window chain warmed, read back to the host, against the CPU warm's rows on the same prompt within an eighth of the row's max, the row one down past it",
        "the same over two windows - the second window's carry row is its row 0, the head's rope a row behind the trunk's - every head K row of a prompt one window plus 88 rows long against the CPU warm's")
    for (w, name in warms, labels) {
        unsafe {
            t |> run("{tag}{name}") @capture(& w)(t : T ?) {
                held_within(t, w.h)
                return if (!w.ran)
                let n = w.nprompt - 1l
                t |> equal(long_length(w.gpu), n, "{n} device head rows read back")
                t |> equal(long_length(w.cpu), n, "{n} CPU warm head rows read back")
                head_rows_within(t, "head warm ({w.nprompt} tokens)", w.gpu, w.cpu)
            }
        }
    }
}

//! the device's hydrated head rows against the CPU session's over the first `agreed_rows` rows - past a round whose draft a
//! near-tie flipped, the two sessions hold different tokens
def private agreed_rows_within(t : T?; hydrated, crows : array<array<float>>; agreed_rows : int64) {
    let nrows = long_length(hydrated)
    t |> success(agreed_rows >= DRAFT_PROMPT - 1l, "at least the prompt's head rows are compared ({agreed_rows} of {nrows})")
    var inscope got <- [for (i in range64(agreed_rows)); clone_to_move(hydrated[i])]
    var inscope want <- [for (i in range64(agreed_rows)); clone_to_move(crows[i])]
    head_rows_within(t, "six rounds, hydrated ({agreed_rows} of {nrows} rows)", got, want)
}

//! the rounds cell's halves: six device rounds from one prompt, the head's rows brought down to the host, then two more device
//! rounds, its reads held; the CPU form's rounds from the same prompt
//! (each keeping its CPU draft's logits), the CPU session's head rows, its seventh round, and its eighth over poisoned head
//! rows (the control), every id the compares log decoded
struct MtpRoundsRows {
    ran : bool
    h : Held
    nrows : int64
    gpu : array<RoundRec>
    round7 : array<RoundRec>
    round8 : array<RoundRec>
    hydrated : array<array<float>>
    cpu : array<RoundRec>
    cpu_npast : int64
    crows : array<array<float>>
    c7 : array<RoundRec>
    c8 : array<RoundRec>
    c8_finite : bool
    pieces : table<int64; string>
}

def mtp_rounds_rows(var r : MtpRoundsRows; tr : Model) {
    let c0 = cuda_positions_served()
    var prompt <- resident_prompt(DRAFT_PROMPT)
    var toks <- resident_feed(ROUNDS + 2l)
    var fed <- [for (i in range64(ROUNDS)); toks[i]]
    var s <- create_session(tr, mirror_kv_dtype())
    prefill_warm(tr, s, prompt)
    let drafts0 = moe_gpu_resident_drafts()
    let verifies0 = moe_gpu_resident_verifies()
    r.gpu <- spec_rounds(tr, s, fed)
    r.h |> held_equal(moe_gpu_resident_drafts(), drafts0 + ROUNDS, "every round drafted on the device")
    r.h |> held_equal(moe_gpu_resident_verifies(), verifies0 + ROUNDS, "every round verified on the device")
    r.h |> held_served()
    r.nrows = s.n_past - 1l
    let nrows = r.nrows
    r.h |> held_equal(moe_gpu_resident_head_rows(s), nrows, "the region holds {nrows} head rows after six rounds, the session's position {s.n_past} less one: head row i needs the token at i + 1, the last committed token sits at {s.n_past - 1l}, so rows 0 .. {s.n_past - 2l} exist - a reject cuts the count to pos + a, an accept counts pos + 1, both the position less one")
    r.h |> held_fact(moe_gpu_resident_head_host_rows(s) < nrows, "the rounds' head rows stayed on the device: the host's copy stops short of them ({moe_gpu_resident_head_host_rows(s)} of {nrows} rows)")
    moe_gpu_resident_head_down(tr, s, nrows)
    r.hydrated <- head_k_rows_f32(tr, s, nrows)
    r.round7 <- spec_rounds(tr, s, [toks[ROUNDS]])
    r.h |> held_equal(moe_gpu_resident_drafts(), drafts0 + ROUNDS + 1l, "the seventh round's draft ran on the device over the rows that came down")
    r.h |> held_equal(moe_gpu_resident_verifies(), verifies0 + ROUNDS + 1l, "... and its verify on the device")
    r.round8 <- spec_rounds(tr, s, [toks[ROUNDS + 1l]])
    r.h |> held_served()
    delete s
    r.h |> held_cuda_served(c0, 1l, "the cell's device rows")
    r.ran = true
    delete fed
    delete toks
    delete prompt
}

//! every id `recs` drafts or picks, decoded into `pieces`
def private keep_pieces(var pieces : table<int64; string>; tr : Model; recs : array<RoundRec>) {
    for (rec in recs) {
        keep_piece(pieces, tr, rec.draft)
        if (!empty(rec.draft_logits)) {
            keep_piece(pieces, tr, argmax_of(rec.draft_logits))
        }
        if (!empty(rec.verify0)) {
            keep_piece(pieces, tr, argmax_of(rec.verify0))
        }
    }
}

//! the rounds cell's CPU half on sessions of `kv`
def mtp_rounds_cpu_rows(var r : MtpRoundsRows; tr : Model; kv : KVDtype) {
    return if (!r.ran)
    var prompt <- resident_prompt(DRAFT_PROMPT)
    var toks <- resident_feed(ROUNDS + 2l)
    var fed <- [for (i in range64(ROUNDS)); toks[i]]
    var c <- create_session(tr, kv)
    prefill_warm(tr, c, prompt)
    r.cpu <- spec_rounds(tr, c, fed, false, false, true)
    r.cpu_npast = c.n_past
    r.crows <- head_k_rows_f32(tr, c, r.nrows)   //! the device's row count: the compare cuts both to the rows the rounds agreed on
    r.c7 <- spec_rounds(tr, c, [toks[ROUNDS]], false, false, true)
    poison_head_rows(tr, c, c.n_past - 1l)
    r.c8 <- spec_rounds(tr, c, [toks[ROUNDS + 1l]])
    r.c8_finite = all_finite(c.mtp_logits)
    keep_pieces(r.pieces, tr, r.gpu)
    keep_pieces(r.pieces, tr, r.round7)
    keep_pieces(r.pieces, tr, r.round8)
    keep_pieces(r.pieces, tr, r.cpu)
    keep_pieces(r.pieces, tr, r.c7)
    keep_pieces(r.pieces, tr, r.c8)
    delete c
    delete fed
    delete toks
    delete prompt
}

def mtp_rounds_within(t : T?; tag : string; r : MtpRoundsRows) {
    return if (!r.ran)
    unsafe {
        t |> run("{tag}Qwen3.5-0.8B-MTP: six speculative rounds on the resident driver against the CPU round from the same prompt - every round's draft the CPU round's or a near-tie of it, accept and position equal while the drafts agree; then the head's rows brought down from the device within an eighth of the row's max of the CPU session's, and two more device rounds against the CPU rounds, the CPU round on poisoned head rows as the control") @capture(& r)(t : T ?) {
            held_within(t, r.h)
            t |> equal(length(r.cpu), length(r.gpu), "the CPU form ran as many rounds as the device")
            return if (length(r.cpu) != length(r.gpu) || empty(r.c7) || empty(r.c8))
            let nrows = r.nrows
            var agreed = true   // once a near-tie flips a draft the two sessions part, and the rounds after it are no longer the same round
            var agreed_head_rows = nrows
            for (k in range64(ROUNDS)) {
                        to_log(LOG_INFO, "round {k}: device draft {r.gpu[k].draft} '{r.pieces?[r.gpu[k].draft] ?? ""}' hit {r.gpu[k].hit} at {r.gpu[k].n_past}, CPU draft {r.cpu[k].draft} '{r.pieces?[r.cpu[k].draft] ?? ""}' hit {r.cpu[k].hit} at {r.cpu[k].n_past}\n")
                if (!agreed) {
                    to_log(LOG_INFO, "round {k}: an earlier near-tie parted the sessions - the accept and position are not compared\n")
                    continue
                }
                agreed = pick_agrees(t, "round {k} draft", r.gpu[k].draft, r.cpu[k].draft_logits, DN_LOGIT_BAR_REL) $(id) => r.pieces?[id] ?? ""
                if (agreed) {
                    agreed = accepts_agree(t, "round {k}", r.gpu[k], r.cpu[k]) $(id) => r.pieces?[id] ?? ""
                }
                if (!agreed) {
                    agreed_head_rows = (k == 0l ? DRAFT_PROMPT : r.cpu[k - 1l].n_past) - 1l
                }
            }
            if (agreed) {
                t |> equal(r.cpu_npast - 1l, nrows, "the CPU rounds left the session where the device rounds did")
            }
            t |> equal(long_length(r.hydrated), nrows, "{nrows} hydrated head rows read back")
            agreed_rows_within(t, r.hydrated, r.crows, agreed_head_rows)
                    to_log(LOG_INFO, "round 6 (after the head's rows came down): the device drafts {r.round7[0].draft} '{r.pieces?[r.round7[0].draft] ?? ""}' hit {r.round7[0].hit} at {r.round7[0].n_past}, the CPU round {r.c7[0].draft} '{r.pieces?[r.c7[0].draft] ?? ""}' hit {r.c7[0].hit} at {r.c7[0].n_past}\n")
            if (agreed) {
                let picked = pick_agrees(t, "round 6 draft (the device, after the head's rows came down)", r.round7[0].draft, r.c7[0].draft_logits, DN_LOGIT_BAR_REL) $(id) => r.pieces?[id] ?? ""
                if (picked) {
                    accepts_agree(t, "round 6", r.round7[0], r.c7[0]) $(id) => r.pieces?[id] ?? ""
                }
            }
            let d8 = r.round8[0].draft
            let c8 = r.c8[0].draft
            to_log(LOG_INFO, "control round: the device's draft {d8} '{r.pieces?[d8] ?? ""}', the CPU draft over poisoned head rows {c8} '{r.pieces?[c8] ?? ""}' (its verify row 0 finite {r.c8_finite})\n")
            t |> success(d8 != c8 || !r.c8_finite, "control: the CPU round over poisoned head rows drafts another token or lands non-finite rows")
        }
    }
}

[cold_path]
def mtp_nonfinite_cell(t : T?; var tr : Model) {
    unsafe {
        t |> run("Qwen3.5-0.8B-MTP: a NaN carry through the resident head lands non-finite logits, and the draft panics naming the row instead of landing a pick") @capture(& tr)(t : T ?) {
            with_warm_carrier(t, tr) $(prompt; var s) {
                let row = DRAFT_PROMPT - 1l
                let nan = unsafe(reinterpret<float>(NAN_BITS))
                for (i in range64(long_length(s.mtp_h))) {
                    s.mtp_h[i] = nan
                }
                let drafts0 = moe_gpu_resident_drafts()
                let why = panic_text() $ {
                    forward_mtp(tr, s, DRAFT_TOKEN, row)
                }
                to_log(LOG_INFO, "NaN carry draft at row {row}: {empty(why) ? "no panic" : why}\n")
                t |> success(contains(why, "landed non-finite logits") && contains(why, "resident draft") && contains(why, "row {row}"), "the draft panics on the non-finite row it landed, naming the row: '{why}'")
                t |> equal(moe_gpu_resident_drafts(), drafts0, "no draft was counted: the panic fired before the pick landed")
            }
        }
    }
}

//! a session prefilled on the device with the speculative warm on, its position and the pass counters of `reason` and the
//! device counters read before a round; the round of `tok` then runs with the speculative gate on
//! one speculative round of `tok` on `s`, any panic's text answered (the round's outcome logged decoded)
def private pass_arm_round(tr : Model; var s : Session; tok : int64) : string {
    let spec0 = get_mtp_spec()
    set_mtp_spec(true)
    var hit = false
    let why = panic_text() $ {
        var acc = 0l
        hit = mtp_spec_eval(tr, s, tok, acc)
    }
    set_mtp_spec(spec0)
    let d = s.mtp_vbatch[1]
    to_log(LOG_INFO, "round of {tok} '{decode_(tr, [tok])}': draft {d} '{decode_(tr, [d])}' hit {hit} at {s.n_past}; {empty(why) ? "no panic" : why}\n")
    return why
}

//! a call the driver passes to the CPU rails, refused: the text names the missing host plane, and the device ran no draft or verify
def private pass_refused(t : T?; what, why : string; drafts0, verifies0 : int64) {
    t |> success(fails_by_name(why), "{what} fails naming the missing host plane: '{why}'")
    t |> equal(moe_gpu_resident_drafts(), drafts0, "{what}: no device draft ran")
    t |> equal(moe_gpu_resident_verifies(), verifies0, "{what}: no device verify ran")
}

//! a prefill of `toks` from `start` under the server's prefill pin (the call passes off the device as pinned_off), the pin
//! put back whether the call panics or not; the panic's text answered
def private pinned_prefill(tr : Model; var s : Session; toks : array<int64>; start : int64) : string {
    let allowed0 = resident_prefill_allowed()
    set_resident_prefill_allowed(false)
    let why = panic_text() $ {
        prefill_warm(tr, s, toks, start)
    }
    set_resident_prefill_allowed(allowed0)
    return why
}

let private GAP_ROWS = 5l   //! the continuation's rows past the region's, so the round's position is past the mirror's

[cold_path]
def mtp_pass_arms_cell(t : T?; var tr : Model) {
    unsafe {
        t |> run("Qwen3.5-0.8B-MTP: on a model with no host plane every call the driver passes off the device fails naming it - an f32 session's round under the f16 mirror, a prompt under the server's prefill pin, a continuation past the region's rows under the pin; the region's rows stay at the prompt") @capture(& tr)(t : T ?) {
            if (mirror_kv_dtype() != KVDtype.f16) {
                t |> skip("the codec arm shapes an f32 session under the f16 mirror; under DASLLAMA_VK_KV32=1 the mirror is f32")
                return
            }
            var inscope prompt <- resident_prompt(DRAFT_PROMPT)
            let drafts0 = moe_gpu_resident_drafts()
            let verifies0 = moe_gpu_resident_verifies()
            {
                var inscope s <- create_session(tr, KVDtype.f32)
                let why = panic_text() $ {
                    prefill_warm(tr, s, prompt)
                }
                pass_refused(t, "an f32 session's prompt under the f16 mirror (codec)", why, drafts0, verifies0)
            }
            {
                var inscope s <- create_session(tr, mirror_kv_dtype())
                let why = pinned_prefill(tr, s, prompt, 0l)
                pass_refused(t, "a prompt under the server's prefill pin (pinned_off)", why, drafts0, verifies0)
                t |> equal(moe_gpu_resident_rows(s), -1l, "the refused prompt left the session with no mirror region")
            }
            {
                var inscope more <- [for (i in range64(GAP_ROWS)); 3000l + (i * 61l) % 4000l]
                var inscope s <- create_session(tr, mirror_kv_dtype())
                prefill_warm(tr, s, prompt)
                t |> equal(moe_gpu_resident_rows(s), DRAFT_PROMPT, "control: the unpinned prompt prefilled on the device")
                let d1 = moe_gpu_resident_drafts()
                let why = pinned_prefill(tr, s, more, DRAFT_PROMPT)
                pass_refused(t, "a continuation under the server's prefill pin (pinned_off)", why, d1, verifies0)
                t |> equal(moe_gpu_resident_rows(s), DRAFT_PROMPT, "the region's rows still end at the prompt")
            }
        }
    }
}

[cold_path]
def mtp_rewind_refused_cell(t : T?; var tr : Model) {
    unsafe {
        t |> run("Qwen3.5-0.8B-MTP: a round off the recurrent state's position - the draft, which has no rewind arm, serves on the device; the verify passes as rewind and fails naming the forward-only state and the missing host plane, the recurrent state forward-only on every rail") @capture(& tr)(t : T ?) {
            with_warm_carrier(t, tr) $(prompt; var s) {
                t |> equal(s.dn_pos, DRAFT_PROMPT, "the recurrent state sits at the prompt's end")
                s.dn_pos = DRAFT_PROMPT - 1l
                let passes0 = pass_count("rewind")
                let drafts0 = moe_gpu_resident_drafts()
                let verifies0 = moe_gpu_resident_verifies()
                let why = pass_arm_round(tr, s, DRAFT_TOKEN)
                t |> success(fails_by_name(why, "forward-only"), "the verify's rewind pass fails naming the forward-only state and the missing host plane: '{why}'")
                t |> success(pass_count("rewind") - passes0 >= 1l, "the verify passed as rewind ({pass_count("rewind") - passes0} counted)")
                t |> equal(moe_gpu_resident_drafts() - drafts0, 1l, "the draft, which has no rewind arm, served on the device")
                t |> equal(moe_gpu_resident_verifies() - verifies0, 0l, "no device verify ran")
            }
        }
    }
}

