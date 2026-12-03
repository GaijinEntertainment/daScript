options gen2
options _dasllama_internal = true

module _segment_cells shared public

//! the segmented window's cells on a two-region form its caller loaded; no entry loads a model

require dastest/testing_boost public
require dasllama/dasllama
require dasllama/dasllama_common   // nolint:STYLE030,LINT019 - eval_segments_, forward_prefill, forward
require daslib/jobque_boost
require dasllama/dasllama_math
require dasllama/dasllama_gpu_tier
require dasllama/dasllama_gpu_resident
require ?vulkan dasllama/dasllama_vulkan_prefill   // nolint:STYLE030,LINT019 - vk_rdec_prefill_segment_windows, read in the vulkan half
require dasllama/dasllama_cuda_decode
require dasllama/dasllama_env
require _model_tier
require _resident_feed
require strings   // find: the refusal's words
require daslib/rtti   // this_context().last_exception: the host-embedded call's refusal
require dasllama/dasllama_ple   // ple_host_gather_rows: the host-embedded window's per-layer witness

// The segmented window's cells on a model the caller loaded - a form at two regions on the `SEG_WINDOW`-row window of the
// llama, E2B, hybrid and qwen35moe cut's blocks (`test_gpu_resident_llama.das`, `test_gpu_resident_gemma4_e2b.das`,
// `test_gpu_resident_hybrid.das`, `test_gpu_resident_qwen_moe.das`): two host-cached sessions' chunks as
// ONE window chain against the same chunks as two one-session windows on the same driver, and on
// a recurrent model the checkpoint stops one segmented call captures.

let SEG_OPEN_ROWS = 40l
let SEG_TAIL_A = 23l
let SEG_TAIL_B = 31l
let SEG_WINDOW = 512l   //! the segment forms' prompt window (`pf_window_rows`): two SEG_LONG_TAILs run past it, so the segmented call runs two windows, the second holding B's rows alone
let SEG_LONG_TAIL = 300l

let SEG_STEPS = 8l
//! the bar a segment's rows hold against its solo window: the split bar, the routed bar on a routed model - its windows' expert
//! tiles schedule other row counts than the solo window's, and the router's near-ties part the two (the 35B reads 0.56-0.88 of a
//! 9-12 max logit, 0.09 at its widest, the one-step-off control far past)
var g_seg_bar_rel = SPLIT_BAR_REL

//! the segmented windows the armed driver counted so far - the CUDA home's under DASLLAMA_CUDA=1, else the Vulkan driver's; 0 with
//! no vulkan module (the cells then skip on the tier)
def segment_windows : int64 {
    if (gpu_want_cuda()) return cud_rdec_prefill_segment_windows()
    static_if (typeinfo builtin_module_exists(vulkan)) {
        return vk_rdec_prefill_segment_windows()
    } else {
        return 0l
    }
}

//! which driver's counter `segment_windows` reads, named in every assert on it
def seg_counter : string => gpu_want_cuda() ? " [the CUDA home's counter, DASLLAMA_CUDA=1]" : " [the Vulkan driver's counter, DASLLAMA_CUDA unset]"

def seg_open_session(tr : Model; var s : Session; opening : array<int64>) {
    eval_(tr, s, opening)
}

def seg_solo_rows(tr : Model; opening, tail, toks : array<int64>) : array<array<float>> {
    var s <- create_session(tr, mirror_kv_dtype())
    seg_open_session(tr, s, opening)
    eval_(tr, s, tail)
    var rows <- steps_after(tr, s, toks)
    delete s
    return <- rows
}

//! the two sessions' rows held to their solo forms: every row within the bar, the row one step off past it
def seg_hold_rows(t : T?; what : string; got, want : array<array<float>>) {
    rows_within_control(t, what, got, want, g_seg_bar_rel, 1l, 1.0, $(r) => r == 0l ? "the prefill's row" : "step {r}")
}

//! the windows of a segmented call that hold both segments - the one the boundary between A and B falls in; 0 with no vulkan
//! module and the CUDA home not asked for
def shared_windows(ta : int64) : int64 {
    if (gpu_want_cuda()) return ta % pf_window_rows() != 0l ? 1l : 0l
    static_if (typeinfo builtin_module_exists(vulkan)) {
        return ta % pf_window_rows() != 0l ? 1l : 0l
    } else {
        return 0l
    }
}

//! two host-cached sessions' tails of `ta` and `tb` rows after their openings as ONE segmented call, then `SEG_STEPS` fed steps
//! each, against the same tails as two one-session windows: a call past one window runs its segments across windows, the
//! first segment ending in an earlier window than the last
def tails_as_segments(t : T?; tr : Model; ta, tb : int64; what : string) {
    var open_a <- resident_prompt(SEG_OPEN_ROWS, 0l)
    var open_b <- resident_prompt(SEG_OPEN_ROWS, 7l)
    var tail_a <- ramp_ids(ta, 3l, 2000l, 53l, 4000l)
    var tail_b <- ramp_ids(tb, 11l, 2000l, 53l, 4000l)
    let toks <- resident_feed(SEG_STEPS)
    let want_a <- seg_solo_rows(tr, open_a, tail_a, toks)
    let want_b <- seg_solo_rows(tr, open_b, tail_b, toks)
    var sa <- create_session(tr, mirror_kv_dtype())
    var sb <- create_session(tr, mirror_kv_dtype())
    seg_open_session(tr, sa, open_a)
    seg_open_session(tr, sb, open_b)
    let sw0 = segment_windows()
    let pf0 = gpu_resident_prefills_()
    var sess <- [unsafe(addr(sa)), unsafe(addr(sb))]
    var chunks : array<array<int64>>
    chunks |> reserve(2l)
    chunks |> push_clone(tail_a)
    chunks |> push_clone(tail_b)
    eval_segments_(tr, sess, chunks)
    sess |> clear()
    t |> equal(segment_windows() - sw0, shared_windows(ta), "{what}: the two tails rode one segmented call, {shared_windows(ta)} window holding both segments at the {pf_window_rows()}-row window{seg_counter()}")
    t |> equal(gpu_resident_prefills_() - pf0, 2l, "{what}: the driver counted a prefill a segment")
    t |> equal(sa.n_past, SEG_OPEN_ROWS + ta, "{what}: session A's position moved by its tail")
    t |> equal(sb.n_past, SEG_OPEN_ROWS + tb, "{what}: session B's position moved by its tail")
    let got_a <- steps_after(tr, sa, toks)
    let got_b <- steps_after(tr, sb, toks)
    seg_hold_rows(t, "{what}: session A, the tail as a segment", got_a, want_a)
    seg_hold_rows(t, "{what}: session B, the tail as a segment", got_b, want_b)
    log_argmax_rows(tr, "{what}: session A: solo window, then the tail as a segment", got_a, want_a)
    log_argmax_rows(tr, "{what}: session B: solo window, then the tail as a segment", got_b, want_b)
    delete sa
    delete sb
    delete open_a
    delete open_b
}

def segments_cell(t : T?; tr : Model) {
    tails_as_segments(t, tr, SEG_TAIL_A, SEG_TAIL_B, "short tails")
    var open_a <- resident_prompt(SEG_OPEN_ROWS, 0l)
    var open_b <- resident_prompt(SEG_OPEN_ROWS, 7l)
    var ca <- create_session(tr, mirror_kv_dtype())
    var cb <- create_session(tr, mirror_kv_dtype())
    var sess0 <- [unsafe(addr(ca)), unsafe(addr(cb))]
    var opens : array<array<int64>>
    opens |> reserve(2l)
    opens |> push_clone(open_a)
    opens |> push_clone(open_b)
    let sw1 = segment_windows()
    eval_segments_(tr, sess0, opens)
    sess0 |> clear()
    t |> equal(segment_windows() - sw1, 1l, "the two openings rode one segmented window from position zero{seg_counter()}")
    let g0 <- [ <- logits_of(ca, tr.config.vocab_size), <- logits_of(cb, tr.config.vocab_size)]
    delete ca   //! the two regions go free before the references take them: a live host-cached session's region is never taken
    delete cb
    var ra <- create_session(tr, mirror_kv_dtype())
    var rb <- create_session(tr, mirror_kv_dtype())
    seg_open_session(tr, ra, open_a)
    seg_open_session(tr, rb, open_b)
    let w0 <- [ <- logits_of(ra, tr.config.vocab_size), <- logits_of(rb, tr.config.vocab_size)]
    rows_within_control(t, "the openings as one window", g0, w0, g_seg_bar_rel, 1l, 1.0, $(r) => r == 0l ? "session A's last row (B's as the control)" : "session B's last row")
    log_argmax_rows(tr, "the openings as one window: the solo rows, then the segmented rows", g0, w0)
    served_every_call(t)
    delete ra
    delete rb
}


//! a fresh device-home session adopts `claim` at `at` - a checkpoint row's position - continues the tail past it and takes `SEG_STEPS`
//! fed steps, held to the solo form; its own parked claim comes back for the next adoption
def adopt_at_row(t : T?; tr : Model; claim, at : int64; opening, tail, toks : array<int64>; want : array<array<float>>; what : string) : int64 {
    var s <- create_device_session(tr, gpu_device_session_dtype())
    t |> success(gpu_device_kv_adopt(s, claim, at), "{what}: a fresh session adopts the claim at the checkpoint row ({at})")
    let from = at - long_length(opening)
    var rest <- [for (i in range64(long_length(tail) - from)); tail[from + i]]
    eval_(tr, s, rest)
    var got <- steps_after(tr, s, toks)
    seg_hold_rows(t, "{what}: the continuation off the checkpoint row", got, want)
    log_argmax_rows(tr, "{what}: solo window, then the continuation off the checkpoint row", got, want)
    let next = gpu_device_kv_park(s)
    delete s
    delete got
    delete rest
    return next
}

def private rows_are(rows : array<int64>; a, b : int64) : bool =>
    long_length(rows) == 2l && ((rows[0] == a && rows[1] == b) || (rows[0] == b && rows[1] == a))

//! two device-home sessions' tails with checkpoint stops inside them as ONE segmented call, session A's region already keeping
//! a checkpoint row at its opening, so the two segments' captures plan different rows of their regions: every stop's row adopts
//! and continues as the solo form does - a stop's capture lands
//! on its own segment's row, not the first free row
def captures_cell(t : T?; tr : Model) {
    if (g_env_gpu.gpu_dn_snaps == 1l) {   // a region here holds an opening's row and a stop's, or two stops'
        t |> skip("captures: DASLLAMA_GPU_DN_SNAPS=1 keeps one checkpoint row a region, the cell plants two")
        return
    }
    var open_a <- resident_prompt(SEG_OPEN_ROWS, 0l)
    var open_b <- resident_prompt(SEG_OPEN_ROWS, 7l)
    var tail_a <- ramp_ids(SEG_TAIL_A, 3l, 2000l, 53l, 4000l)
    var tail_b <- ramp_ids(SEG_TAIL_B, 11l, 2000l, 53l, 4000l)
    let toks <- resident_feed(SEG_STEPS)
    var want_a <- seg_solo_rows(tr, open_a, tail_a, toks)
    var want_b <- seg_solo_rows(tr, open_b, tail_b, toks)
    var sa <- create_device_session(tr, gpu_device_session_dtype())
    var sb <- create_device_session(tr, gpu_device_session_dtype())
    eval_(tr, sa, open_a)
    eval_(tr, sb, open_b)
    t |> success(gpu_device_kv_checkpoint(sa), "captures: session A's region keeps a checkpoint row at its opening ({SEG_OPEN_ROWS})")
    let stop_a = SEG_OPEN_ROWS + 10l
    let stop_b0 = SEG_OPEN_ROWS + 8l
    let stop_b1 = SEG_OPEN_ROWS + 20l
    sa.dn_stops <- [stop_a]
    sb.dn_stops <- [stop_b0, stop_b1]
    let pf0 = gpu_resident_prefills_()
    var sess <- [unsafe(addr(sa)), unsafe(addr(sb))]
    var chunks : array<array<int64>>
    chunks |> reserve(2l)
    chunks |> push_clone(tail_a)
    chunks |> push_clone(tail_b)
    eval_segments_(tr, sess, chunks)
    sess |> clear()
    t |> equal(gpu_resident_prefills_() - pf0, 2l, "captures: the driver counted a prefill a segment")
    t |> equal(long_length(sa.dn_captures), 1l, "captures: session A's stop captured inside the segmented call")
    t |> equal(long_length(sb.dn_captures), 2l, "captures: session B's two stops captured inside the segmented call")
    sa.dn_captures |> resize(0)
    sb.dn_captures |> resize(0)
    let claim_a = gpu_device_kv_park(sa)
    let claim_b = gpu_device_kv_park(sb)
    var rows_a <- gpu_device_kv_checkpoints(claim_a)
    var rows_b <- gpu_device_kv_checkpoints(claim_b)
    t |> success(rows_are(rows_a, SEG_OPEN_ROWS, stop_a), "captures: region A keeps its opening's row and the stop's ({rows_a})")
    t |> success(rows_are(rows_b, stop_b0, stop_b1), "captures: region B keeps both stops' rows ({rows_b})")
    let claim_b2 = adopt_at_row(t, tr, claim_b, stop_b1, open_b, tail_b, toks, want_b, "captures: session B's second stop")   //! the later stop first: an adoption keeps the rows at or under its position
    let claim_a2 = adopt_at_row(t, tr, claim_a, stop_a, open_a, tail_a, toks, want_a, "captures: session A's stop")
    let claim_b3 = adopt_at_row(t, tr, claim_b2, stop_b0, open_b, tail_b, toks, want_b, "captures: session B's first stop")
    t |> success(claim_a2 != 0l && claim_b3 != 0l, "captures: every adopter parked its claim")
    var over <- create_device_session(tr, gpu_device_session_dtype())
    over.dn_stops <- [for (i in range64(int64(RDEC_DN_SNAPS) + 1l)); 4l + 4l * i]   // one stop past the most rows a region keeps
    let why = panic_text() $ {
        eval_(tr, over, tail_a)
    }
    t |> success(find(why, "checkpoint stops inside one call") >= 0 && find(why, "rows a region keeps") >= 0,
        "captures: a call with more stops than a region keeps rows is refused by name, two stops on one row leaving it at neither's state: '{why}'")
    delete over
    delete sa
    delete sb
    delete rows_a
    delete rows_b
    delete want_a
    delete want_b
    delete open_a
    delete open_b
    delete tail_a
    delete tail_b
}


//! the routed chain's bar (`_moe_resident.das`' reading)
let MOE_SEG_BAR_REL = 0.20
//! ... where the one-row routed step fuses gate and up (`home_routed_fuses`): the steps a tail's segment feeds then read a
//! scale a 32-block where the window reads its own feed, and on the RTX 5060 Ti's Vulkan home one step of eight after a tail
//! past one window reads 0.206 of the peak on the 35B's IQ4_XS cut, the row one step off well past this bar
let MOE_SEG_FUSED_BAR_REL = 0.25

//! a recurrent model's segmented cells on a load at two regions the
//! caller made, under the segment window (`SEG_WINDOW`): a short
//! tail, a tail under the conv taps, tails past one window, and the
//! stops one call captures, inside the caller's engine job queue; the bar the
//! routed one on a routed model
def recurrent_segments_cell(t : T?; tr : Model) {
    t |> success(tr.config.recr_mask != 0ul, "the file is a recurrent hybrid")
    t |> success(gpu_device_prefill_segments_(tr), "the driver's segmented window takes the recurrent model")
    let allowed = resident_prefill_allowed()
    set_resident_prefill_allowed(true)
    g_seg_bar_rel = tr.config.n_expert > 0l ? (home_routed_fuses() ? MOE_SEG_FUSED_BAR_REL : MOE_SEG_BAR_REL) : SPLIT_BAR_REL
    segments_cell(t, tr)
    tails_as_segments(t, tr, 2l, SEG_TAIL_B, "a tail under the conv taps")   //! the ring's leading rows off the history segment A continues
    tails_as_segments(t, tr, SEG_LONG_TAIL, SEG_LONG_TAIL, "tails past one window")
    captures_cell(t, tr)
    g_seg_bar_rel = SPLIT_BAR_REL
    set_resident_prefill_allowed(allowed)
}

//! the segmented admission decides before any bind: a continuation owning its region beside a session with none binds the
//! owner first - the other region, touched later, is the newcomer's and the owner's is never taken
def owner_first_cell(t : T?; tr : Model) {
    var open_a <- resident_prompt(SEG_OPEN_ROWS, 0l)
    var open_b <- resident_prompt(SEG_OPEN_ROWS, 7l)
    var open_c <- resident_prompt(SEG_OPEN_ROWS, 13l)
    var tail_a <- ramp_ids(SEG_TAIL_A, 3l, 2000l, 53l, 4000l)
    let toks <- resident_feed(SEG_STEPS)
    let want_a <- seg_solo_rows(tr, open_a, tail_a, toks)
    var sa <- create_session(tr, mirror_kv_dtype())
    seg_open_session(tr, sa, open_a)   //! A owns a region
    var sc <- create_session(tr, mirror_kv_dtype())
    seg_open_session(tr, sc, open_c)   //! C takes the other region and touches it last
    delete sc
    var sb <- create_session(tr, mirror_kv_dtype())
    var sess <- [unsafe(addr(sa)), unsafe(addr(sb))]
    var chunks : array<array<int64>>
    chunks |> reserve(2l)
    chunks |> push_clone(tail_a)
    chunks |> push_clone(open_b)
    let sw0 = segment_windows()
    let pf0 = gpu_resident_prefills_()
    eval_segments_(tr, sess, chunks)
    sess |> clear()
    t |> equal(segment_windows() - sw0, 1l, "an owner's continuation beside a session with no region: one segmented window (the owner bound first, the free region the newcomer's){seg_counter()}")
    t |> equal(gpu_resident_prefills_() - pf0, 2l, "... a prefill a segment")
    let got_a <- steps_after(tr, sa, toks)
    seg_hold_rows(t, "the owner's tail beside a newcomer's opening", got_a, want_a)
    unsafe {
        delete sess
    }
    delete sa
    delete sb
    delete open_a
    delete open_b
    delete open_c
    delete tail_a
}

//! three segments over two regions, one of them owned, decline whole before any bind: each is then served alone, no pass counted
def outnumber_cell(t : T?; tr : Model) {
    var open_a <- resident_prompt(SEG_OPEN_ROWS, 0l)
    var open_b <- resident_prompt(SEG_OPEN_ROWS, 7l)
    var open_c <- resident_prompt(SEG_OPEN_ROWS, 13l)
    var tail_a <- ramp_ids(SEG_TAIL_A, 3l, 2000l, 53l, 4000l)
    var sa <- create_session(tr, mirror_kv_dtype())
    seg_open_session(tr, sa, open_a)
    var sb <- create_session(tr, mirror_kv_dtype())
    var sc <- create_session(tr, mirror_kv_dtype())
    var sess <- [unsafe(addr(sa)), unsafe(addr(sb)), unsafe(addr(sc))]
    var chunks : array<array<int64>>
    chunks |> reserve(3l)
    chunks |> push_clone(tail_a)
    chunks |> push_clone(open_b)
    chunks |> push_clone(open_c)
    let sw0 = segment_windows()
    let pf0 = gpu_resident_prefills_()
    let passes0 <- gpu_cpu_passes_()
    eval_segments_(tr, sess, chunks)
    sess |> clear()
    let passes1 <- gpu_cpu_passes_()
    t |> equal(segment_windows() - sw0, 0l, "three segments over two regions, one of them owned: no segmented window{seg_counter()}")
    t |> equal(gpu_resident_prefills_() - pf0, 3l, "... the fallback served each segment alone on the driver")
    t |> equal(length(passes1), length(passes0), "... and the declined call counted no pass ({passes1})")
    unsafe {
        delete sess
    }
    delete sa
    delete sb
    delete sc
    delete open_a
    delete open_b
    delete open_c
    delete tail_a
}

//! an owner whose region holds fewer rows than its start declines the segmented call before any bind; the fallback counts
//! that session's gap once and fails by name - the model holds no weight plane on the host
def gap_cell(t : T?; tr : Model) {
    var open_a <- resident_prompt(SEG_OPEN_ROWS, 0l)
    var open_b <- resident_prompt(SEG_OPEN_ROWS, 7l)
    var tail_a <- ramp_ids(SEG_TAIL_A, 3l, 2000l, 53l, 4000l)
    var sa <- create_session(tr, mirror_kv_dtype())
    seg_open_session(tr, sa, open_a)
    sa.n_past += 10l   //! the region holds SEG_OPEN_ROWS rows; the continuation starts ten past them
    var sb <- create_session(tr, mirror_kv_dtype())
    var sess <- [unsafe(addr(sa)), unsafe(addr(sb))]
    var chunks : array<array<int64>>
    chunks |> reserve(2l)
    chunks |> push_clone(tail_a)
    chunks |> push_clone(open_b)
    let sw0 = segment_windows()
    let gap0 = pass_count("gap")
    let why = panic_text() $ {
        eval_segments_(tr, sess, chunks)
    }
    sess |> clear()
    t |> equal(segment_windows() - sw0, 0l, "an owner short of its start: no segmented window{seg_counter()}")
    t |> equal(pass_count("gap") - gap0, 1l, "... the fallback passed that session's call as the gap, once")
    t |> success(fails_by_name(why, "is past the mirror's"), "... and it fails by name: '{why}'")
    unsafe {
        delete sess
    }
    delete sa
    delete sb
    delete open_a
    delete open_b
    delete tail_a
}

//! two sessions' openings under the server's prefill pin: no segmented window, no prefill counted, the first session passed
//! as `pinned_off` and failing by name - the model holds no weight plane on the host
def decline_cell(t : T?; tr : Model) {
    var opens : array<array<int64>>
    opens |> reserve(2l)
    var sess : array<Session?>
    sess |> reserve(2l)
    var sessions : array<Session>
    sessions |> reserve(2l)
    for (i in range64(2l)) {
        opens |> emplace <| resident_prompt(SEG_OPEN_ROWS + i * 5l, i * 13l)
        sessions |> emplace <| create_session(tr, mirror_kv_dtype())
    }
    for (i in range64(2l)) {
        sess |> push(unsafe(addr(sessions[i])))
    }
    let sw0 = segment_windows()
    let pf0 = gpu_resident_prefills_()
    let pinned = pass_count("pinned_off")
    let allowed = resident_prefill_allowed()
    set_resident_prefill_allowed(false)
    let why = panic_text() $ {
        eval_segments_(tr, sess, opens)
    }
    set_resident_prefill_allowed(allowed)
    sess |> clear()
    t |> equal(segment_windows() - sw0, 0l, "under the prefill pin the sessions rode no segmented window{seg_counter()}")
    t |> equal(gpu_resident_prefills_() - pf0, 0l, "... and the driver counted no prefill (the served cells' counter's control)")
    t |> equal(pass_count("pinned_off") - pinned, 1l, "the engine ran the first session alone, passed as pinned off - its failure stops the call")
    t |> success(fails_by_name(why, "pinned off for host-cached sessions"), "... and it fails by name: '{why}'")
    delete sessions
    delete opens
}

[cold_path]
//! the segmented form's other declines, each leaving the segmented-window counter where it was and failing by name - the
//! model holds no weight plane on the host: a segment's session on another K/V codec than the mirror (the one-session
//! fallback passing it as `codec`), both regions held by device-home sessions (the fallback passing a host-cached session as
//! `busy`), and a session adding deepstack slices the override has no arm for (the CPU prefill loop refusing it, no pass)
def decline_arms_cell(t : T?; tr : Model) {
    var open_a <- resident_prompt(SEG_OPEN_ROWS, 0l)
    var open_b <- resident_prompt(SEG_OPEN_ROWS, 7l)
    var opens : array<array<int64>>
    opens |> reserve(2l)
    opens |> push_clone(open_a)
    opens |> push_clone(open_b)
    if (mirror_kv_dtype() != KVDtype.f32) {
        var sa <- create_session(tr, mirror_kv_dtype())
        var sb <- create_session(tr, KVDtype.f32)
        var sess <- [unsafe(addr(sa)), unsafe(addr(sb))]
        let sw0 = segment_windows()
        let codec0 = pass_count("codec")
        let why = panic_text() $ {
            eval_segments_(tr, sess, opens)
        }
        sess |> clear()
        t |> equal(segment_windows() - sw0, 0l, "a segment on another K/V codec: no segmented window{seg_counter()}")
        t |> equal(pass_count("codec") - codec0, 1l, "... the fallback passed that session as codec")
        t |> success(fails_by_name(why, "is not the armed mirror codec"), "... and it fails by name: '{why}'")
        unsafe {
            delete sess
        }
        delete sa
        delete sb
    }
    {
        var da <- create_device_session(tr, mirror_kv_dtype())
        var db <- create_device_session(tr, mirror_kv_dtype())
        forward_prefill(tr, da, open_a, SEG_OPEN_ROWS, 0l)   //! a device-home session pins its region on its first prefill
        forward_prefill(tr, db, open_b, SEG_OPEN_ROWS, 0l)
        var ha <- create_session(tr, mirror_kv_dtype())
        var hb <- create_session(tr, mirror_kv_dtype())
        var sess <- [unsafe(addr(ha)), unsafe(addr(hb))]
        let sw0 = segment_windows()
        let busy0 = pass_count("busy")
        let why = panic_text() $ {
            eval_segments_(tr, sess, opens)
        }
        sess |> clear()
        t |> equal(segment_windows() - sw0, 0l, "both regions held by device-home sessions: no segmented window{seg_counter()}")
        t |> equal(pass_count("busy") - busy0, 1l, "... the fallback passed the first host-cached session as busy - its failure stops the call")
        t |> success(fails_by_name(why, "mirror regions hold a live device-home session"), "... naming the held regions: '{why}'")
        unsafe {
            delete sess
        }
        delete ha
        delete hb
        gpu_device_kv_park(da)   //! a deleted session keeps its region pinned: parked, so the next arm's sessions find both free
        gpu_device_kv_park(db)
        delete da
        delete db
    }
    {
        var sa <- create_session(tr, mirror_kv_dtype())
        var sb <- create_session(tr, mirror_kv_dtype())
        sb.ds_active = true
        var sess <- [unsafe(addr(sa)), unsafe(addr(sb))]
        let sw0 = segment_windows()
        let pf0 = gpu_resident_prefills_()
        let passes0 = pass_total()
        let why = panic_text() $ {
            eval_segments_(tr, sess, opens)
        }
        sess |> clear()
        t |> equal(segment_windows() - sw0, 0l, "a session adding deepstack slices: no segmented window on an override with no slice-add arm{seg_counter()}")
        t |> equal(gpu_resident_prefills_() - pf0, 1l, "... the other session's segment ran alone on the driver")
        t |> equal(pass_total() - passes0, 0l, "... no pass counted")
        t |> success(fails_by_name(why, "CPU prefill stack"), "... and the CPU prefill stack refuses the deepstack session by name: '{why}'")
        sb.ds_active = false
        unsafe {
            delete sess
        }
        delete sa
        delete sb
    }
    delete opens
    delete open_a
    delete open_b
}

//! the E-series window whose rows the host embedded: with the tier's token-table gate unseated the prefill embeds every row on
//! the host; a planes-trimmed lane holds the per-layer table on the device alone, so a home with the side-ids form gathers the
//! side rows there by id and the host gathers none, a home without it fails naming them (`segments_cell`'s window, the control)
def host_embedded_cell(t : T?; tr : Model) {
    var open_a <- resident_prompt(SEG_OPEN_ROWS, 0l)
    var open_b <- resident_prompt(SEG_OPEN_ROWS, 7l)
    var opens : array<array<int64>>
    opens |> reserve(2l)
    opens |> push_clone(open_a)
    opens |> push_clone(open_b)
    var sa <- create_session(tr, mirror_kv_dtype())
    var sb <- create_session(tr, mirror_kv_dtype())
    var sess <- [unsafe(addr(sa)), unsafe(addr(sb))]
    let had_gate = embed_gpu_gate_installed()
    let gate = embed_gpu_gate()
    unregister_embed_gpu_gate()
    var why = ""
    let host0 = ple_host_gather_rows()
    try {
        eval_segments_(tr, sess, opens)
    } recover {
        why = clone_string(this_context().last_exception)
    }
    if (had_gate) {
        register_embed_gpu_gate(gate)
    }
    sess |> clear()
    t |> success(had_gate, "the tier seats the token-table gate the cell unseats")
    if (rdec_prefill_side_ids_installed()) {
        t |> equal(why, "", "host-embedded rows serve, their side rows off the device's table by id")
        t |> equal(ple_host_gather_rows() - host0, 0l, "the host gathered no per-layer row")
    } else {
        t |> success(find(why, "per-layer-embedding rows") >= 0 && find(why, "not placed") >= 0,
            "a home without the side-ids form fails naming the per-layer rows: '{why}'")
    }
    unsafe {
        delete sess
    }
    delete sa
    delete sb
    delete opens
    delete open_a
    delete open_b
}

//! a dense carrier's segmented cells on a load at two regions with the planes on the host the caller made, under the segment
//! window, inside the caller's engine job queue: the segments cell, tails past one window, the ownership cells and the
//! declines. Their by-design passes (`pinned_off`, `codec`, `busy`, `gap`) are left for the caller to reset
def dense_segments_cells(t : T?; tr : Model) {
    let allowed = resident_prefill_allowed()
    set_resident_prefill_allowed(true)   //! the served cells read the pin's default: pinned here, put back as found
    segments_cell(t, tr)
    tails_as_segments(t, tr, SEG_LONG_TAIL, SEG_LONG_TAIL, "tails past one window")   //! two windows: segment A ends in the first, B crosses into the second
    owner_first_cell(t, tr)
    outnumber_cell(t, tr)
    gap_cell(t, tr)
    decline_cell(t, tr)
    decline_arms_cell(t, tr)
    set_resident_prefill_allowed(allowed)
}

let GEMMA_SEG_BAR_REL = 0.16   //! the gemma rig's bar (`_gemma_resident.das`): the CPU chain's own two paths sit 6-10% of the max logit apart on this family, and two window splits round apart the same way

//! the segmented window on the E-series, on a load at two regions with the planes on the host and the token table gathered on
//! the device the caller made, under the segment window, inside the caller's engine job queue: every segment's side rows
//! gathered off its ids and finished on the device in the one window at `GEMMA_SEG_BAR_REL`, then the host-embedded decline
def ple_segments_cells(t : T?; tr : Model) {
    t |> success(has_ple(tr.config), "the file carries per-layer embeddings")
    t |> success(gpu_device_prefill_segments_(tr), "the driver's segmented window takes the per-layer-embedding model")
    let allowed = resident_prefill_allowed()
    set_resident_prefill_allowed(true)
    g_seg_bar_rel = GEMMA_SEG_BAR_REL
    segments_cell(t, tr)
    tails_as_segments(t, tr, SEG_LONG_TAIL, SEG_LONG_TAIL, "tails past one window")
    host_embedded_cell(t, tr)
    g_seg_bar_rel = SPLIT_BAR_REL
    set_resident_prefill_allowed(allowed)
}
