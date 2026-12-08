options gen2
options persistent_heap
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama_transformer   // umbrella fires each arch [init] registration
require _model_tier
require _model_once   // with_model_once_at: the checkpoint's one block in the area
require _f32_tile_pin
require _cpu_gpu_model   // with_cpu_and_gpu_model: the micro-qwen4exp trunk's one block in the area
require _model_form   // cpu_cells_form, tower_cell

[init]
def private allow_cpu_prefill_intent() {
    allow_cpu_prefill()   // CPU-correctness test — prefills on the CPU by design
}
require daslib/jobque_boost
require daslib/fio
require math
require dasllama/dasllama_math   // with_dasllama_jobque_ + set_prefill_attn_mode
require dasllama/dasllama_load   // load_checkpoint: the f32 form

// The non-causal image span (eval_embd_/forward_prefill_embd non_causal=true): every query of
// the span attends [the sliding-window floor, span_end) — the non-causal decode semantics gemma
// vision decodes under. The reference here is the MASK DIRECTION itself: under causal
// attention position 0's residual cannot depend on later rows; under the span it must.
// Needs llama2.c's stories15M.bin (test_prefill's fixture); skips cleanly when absent. The checkpoint loads once a form, in
// its one `with_model_once_at` block (`stories15m_form`): the float weights; a cell that stamps the toy's config puts it
// back. The embedding-prefill cell needs micro-qwen4exp-realqsa.gguf and skips without it, without the qwen4exp family
// armed, or interpreted.

//! One form of llama2.c's stories15M checkpoint, its block's form loader: `f32` the float weights as `load_checkpoint`
//! reads them.
def private stories15m_form(path, form : string) : Model {
    if (form != "f32") {
        panic("the span tests: '{form}' names no form of the checkpoint")
    }
    return <- load_checkpoint(path, QuantMode.fp32)
}

let NPOS = 48l

// deterministic pseudo-random embd rows in a tame range; `perturb_last` perturbs ONLY the final row
def private make_embd(dim : int64; perturb_last : int) : array<float> =>
    <- make_embd_at(dim, perturb_last != 0 ? NPOS - 1l : -1l)

// same rows; `perturb_row` >= 0 perturbs ONLY that row
def private make_embd_at(dim, perturb_row : int64) : array<float> {
    var e : array<float>
    e |> resize(NPOS * dim)
    var state = 0x12345u
    for (i in range64(NPOS * dim)) {
        state = state * 1664525u + 1013904223u
        e[i] = (float(state >> 8u) / float(1 << 24) - 0.5) * 0.1
    }
    if (perturb_row >= 0l) {
        for (i in range64(dim)) {
            e[perturb_row * dim + i] += 0.05
        }
    }
    return <- e
}

def private row_maxdiff(a, b : array<float>; row, dim : int64) : float {
    var m = 0.0
    for (i in range64(dim)) {
        m = max(m, nan_wide_diff(a[row * dim + i], b[row * dim + i]))
    }
    return m
}

// a fresh session's residual plane x_b (NPOS × dim) after `prefill` ran on it, caller owns
def private plane_after(t : Model; keep : bool; prefill : block<(var s : Session) : void>) : array<float> {
    var s <- make_run_state(t.config)
    s.keep_hidden = keep   //! the instrument reads the whole plane - no last-layer tail narrowing
    invoke(prefill, s)
    var plane <- [for (i in range64(NPOS * t.config.dim)); s.x_b[i]]
    delete s
    return <- plane
}

// a fresh session's logits after `prefill` ran on it and, under `decode_step`, one decode step at its end — that step's
// logits fold in every cached row, so any KV divergence between two prefill shapes surfaces whichever quantum wrote it
def private turn_logits(t : Model; decode_step : bool; prefill : block<(var s : Session) : void>) : array<float> {
    var s <- make_run_state(t.config)
    invoke(prefill, s)
    if (decode_step) {
        forward(t, s, 1l, s.n_past)
    }
    var lg <- logits_of(s, long_length(s.logits))
    delete s
    return <- lg
}

def private span_prefill(t : Model; embd : array<float>; non_causal : bool; keep : bool = true) : array<float> {
    return <- plane_after(t, keep) $(var s) {
        forward_prefill_embd(t, s, embd, NPOS, 0l, non_causal)
    }
}

let SPAN_LO = 7l
let SPAN_HI = 29l

// the spliced turn through eval_embd_span_ (fused or the three-eval splice), then one decode step at NPOS
def private span_turn_logits(t : Model; embd : array<float>; fuse : bool) : array<float> {
    set_span_fuse(fuse)
    var lg <- turn_logits(t, true) $(var s) {
        eval_embd_span_(t, s, embd, NPOS, SPAN_LO, SPAN_HI)
    }
    set_span_fuse(true)
    return <- lg
}

// one FUSED prefill with the mid-turn span; returns the full x_b plane, caller owns
def private fused_plane(t : Model; embd : array<float>) : array<float> {
    return <- plane_after(t, true) $(var s) {
        forward_prefill_embd(t, s, embd, NPOS, 0l, span_lo = SPAN_LO, span_hi = SPAN_HI)
    }
}

def private arr_maxdiff(a, b : array<float>) : float {
    var m = 0.0
    for (i in range64(min(long_length(a), long_length(b)))) {
        m = max(m, nan_wide_diff(a[i], b[i]))
    }
    return m
}

// the eyeball rail for a logits-tolerance compare: each side's argmax index and value
def private log_argmax_sides(tag : string; a, b : array<float>) {
    var ia = 0l
    var ib = 0l
    for (i in range64(long_length(a))) {
        if (a[i] > a[ia]) {
            ia = i
        }
    }
    for (i in range64(long_length(b))) {
        if (b[i] > b[ib]) {
            ib = i
        }
    }
    to_log(LOG_INFO, "{tag}: argmax A = {ia} ({a[ia]}) | argmax B = {ib} ({b[ib]})\n")
}

var private g_probe_calls = 0

[unused_argument(t, s, npos, start_pos)]
def private probe_override(t : Model; var s : Session; npos, start_pos : int64) : bool {
    g_probe_calls++
    return false
}

// The non-causal span on the float weights, on the `f32` form: direction, propagation, mode agreement, flag reset.
[cold_path]
def private test_attn_span(tt : T?; var tr : Model) {
    let dim = tr.config.dim
    let embd_a <- make_embd(dim, 0)
    let embd_b <- make_embd(dim, 1)   // differs ONLY in the last row
    let attn_mode = get_prefill_attn_mode()
    with_dasllama_jobque_() {
        set_prefill_attn_mode(AttnPrefillMode.classic)
        // the mask direction: causal position 0 is blind to the last row; the span sees it
        let causal_a <- span_prefill(tr, embd_a, false)
        let causal_b <- span_prefill(tr, embd_b, false)
        let span_a <- span_prefill(tr, embd_a, true)
        let span_b <- span_prefill(tr, embd_b, true)
        tt |> equal(row_maxdiff(causal_a, causal_b, 0l, dim), 0.0, "causal: row 0 blind to a last-row perturbation")
        let d0 = row_maxdiff(span_a, span_b, 0l, dim)
        to_log(LOG_INFO, "attn_span: span row-0 sensitivity to last-row perturbation = {d0}\n")
        tt |> success(d0 > 1e-4, "span: row 0 sees the last row (d0 = {d0})")
        // the span rewrites the whole plane, not just row 0
        let dlast = row_maxdiff(causal_a, span_a, NPOS - 1l, dim)
        tt |> success(dlast > 1e-4, "span vs causal differ at the last row too ({dlast})")
        // the two independent kernel implementations agree on the span semantics
        set_prefill_attn_mode(AttnPrefillMode.flash)
        let span_flash <- span_prefill(tr, embd_a, true)
        set_prefill_attn_mode(AttnPrefillMode.classic)
        var flash_diff = 0.0
        for (r in range64(NPOS)) {
            flash_diff = max(flash_diff, row_maxdiff(span_a, span_flash, r, dim))
        }
        tt |> success(flash_diff < 1e-2, "flash agrees with classic on the span ({flash_diff})")
        // the flag clears: a causal prefill AFTER a span prefill is bit-identical to fresh causal
        var s2 <- make_run_state(tr.config)
        forward_prefill_embd(tr, s2, embd_a, NPOS, 0l, true)
        tt |> equal(s2.attn_uniform_end, 0l, "attn_uniform_end cleared after the span call")
        delete s2
        let causal_after <- span_prefill(tr, embd_a, false)
        var reset_diff = 0.0
        for (r in range64(NPOS)) {
            reset_diff = max(reset_diff, row_maxdiff(causal_a, causal_after, r, dim))
        }
        tt |> equal(reset_diff, 0.0, "causal after span == fresh causal, bit-exact")
    }
    set_prefill_attn_mode(attn_mode)
}

// the mrope turn (grid positions through the span): prefill + one decode step; the decode
// logits fold in every cached row AND the delta'd decode position
def private mrope_turn_logits(t : Model; embd : array<float>; fuse : bool; nx, ny : int64) : array<float> {
    set_span_fuse(fuse)
    var lg <- turn_logits(t, true) $(var s) {
        eval_embd_span_mrope_(t, s, embd, NPOS, SPAN_LO, SPAN_HI, nx, ny)
    }
    set_span_fuse(true)
    return <- lg
}

def private mrope_plane(t : Model; embd : array<float>; nx, ny : int64) : array<float> {
    return <- plane_after(t, true) $(var s) {
        eval_embd_span_mrope_(t, s, embd, NPOS, SPAN_LO, SPAN_HI, nx, ny)
    }
}

def private causal_turn_logits(t : Model; embd : array<float>) : array<float> {
    return <- turn_logits(t, true) $(var s) {
        eval_embd_(t, s, embd, NPOS)
    }
}

//! a control's bar: an element moved by more than 1e-4
let private MOVED = Bar(kind = BarKind.rel_of_max, abs_floor = 1e-4)

// The mrope quantum, on the `f32` form: fused == splice, the delta advances, the map reaches the math, the grid rows are
// causal. The toy's config is stamped as an mrope arch for the cell and put back after it.
[cold_path]
def private test_mrope_span(tt : T?; var tr : Model) {
    let sections = tr.config.rope_sections
    let interleaved = tr.config.mrope_interleaved
    let attn_mode = get_prefill_attn_mode()
    // the toy is not an mrope arch — stamp sections summing to head_size/2 (stories15M: 48/2)
    tr.config.rope_sections = int4(8, 8, 8, 0)
    tr.config.mrope_interleaved = true   // the qwen3vl proxy walk
    let dim = tr.config.dim
    let embd_a <- make_embd(dim, 0)
    with_f32_row_nest() {
        with_dasllama_jobque_() {
            set_prefill_attn_mode(AttnPrefillMode.classic)
            // span [7,29) = 22 rows = an 11x2 grid; position advance = max(11,2) = 11
            let lg_fused <- mrope_turn_logits(tr, embd_a, true, 11l, 2l)
            let lg_split <- mrope_turn_logits(tr, embd_a, false, 11l, 2l)
            let fs = arr_maxdiff(lg_fused, lg_split)
            log_argmax_sides("mrope_span fused-vs-splice", lg_fused, lg_split)
            to_log(LOG_INFO, "mrope_span: fused-vs-splice decode-logits maxdiff = {fs}\n")
            tt |> equal(fs, 0.0, "mrope fused == mrope splice, bit-exact (classic)")
            // the delta: 22 rows advanced the position by 11
            var s <- make_run_state(tr.config)
            eval_embd_span_mrope_(tr, s, embd_a, NPOS, SPAN_LO, SPAN_HI, 11l, 2l)
            tt |> equal(s.rope_pos_delta, 11l - 22l, "rope_pos_delta = max(grid) - span rows")
            tt |> equal(int(long_length(s.mrope_pos)), 0, "the quantum map cleared after the call")
            tt |> equal(s.n_past, NPOS, "KV rows advanced by the ROW count, not the position advance")
            delete s
            // the map must reach the rope math: grid positions differ from sequential ones, the mask the same
            let lg_plain <- causal_turn_logits(tr, embd_a)
            let dm = arr_maxdiff(lg_fused, lg_plain)
            log_argmax_sides("mrope_span mrope-vs-sequential", lg_fused, lg_plain)
            to_log(LOG_INFO, "mrope_span: mrope-vs-sequential decode-logits maxdiff = {dm}\n")
            check_exceeds(tt, "grid rope positions change the outcome", lg_fused, lg_plain, MOVED)
            // a different grid SHAPE of the same span changes the outcome too (h/w axes live)
            let lg_tall <- mrope_turn_logits(tr, embd_a, true, 2l, 11l)
            let dg = arr_maxdiff(lg_fused, lg_tall)
            tt |> success(dg > 1e-4, "an 11x2 vs 2x11 grid differ ({dg})")
            let embd_last <- make_embd_at(dim, SPAN_HI - 1l)
            let plane_a <- mrope_plane(tr, embd_a, 11l, 2l)
            let plane_last <- mrope_plane(tr, embd_last, 11l, 2l)
            var ahead_diff = 0.0
            for (row in range64(SPAN_HI - 1l)) {
                ahead_diff = max(ahead_diff, row_maxdiff(plane_a, plane_last, row, dim))
            }
            to_log(LOG_INFO, "mrope_span: a perturbed last span row moves the rows ahead of it by {ahead_diff}\n")
            tt |> equal(ahead_diff, 0.0, "no row ahead of the span's last row sees it: the grid rows are causal")
            let last_off = (SPAN_HI - 1l) * dim
            check_exceeds(tt, "control: the perturbed row itself moves", copy_span(plane_last, last_off, dim),
                          copy_span(plane_a, last_off, dim), MOVED)
        }
    }
    set_prefill_attn_mode(attn_mode)
    tr.config.rope_sections = sections
    tr.config.mrope_interleaved = interleaved
}

// The fused mid-turn span, on the `f32` form: splice equivalence + per-query mask direction.
[cold_path]
def private test_attn_span_fused(tt : T?; var tr : Model) {
    let dim = tr.config.dim
    let embd_a <- make_embd(dim, 0)
    let attn_mode = get_prefill_attn_mode()
    with_f32_row_nest() {
        with_dasllama_jobque_() {
            // the fused single eval must leave the SAME cache as the three-eval splice: a decode
            // step at NPOS attends every cached row, so its logits are the whole-cache witness
            set_prefill_attn_mode(AttnPrefillMode.classic)
            let lg_split <- span_turn_logits(tr, embd_a, false)
            let lg_fused <- span_turn_logits(tr, embd_a, true)
            tt |> equal(arr_maxdiff(lg_split, lg_fused), 0.0, "classic: fused == splice, bit-exact decode logits")
            set_prefill_attn_mode(AttnPrefillMode.flash)
            let lg_split_f <- span_turn_logits(tr, embd_a, false)
            let lg_fused_f <- span_turn_logits(tr, embd_a, true)
            let fdiff = arr_maxdiff(lg_split_f, lg_fused_f)
            to_log(LOG_INFO, "attn_span fused: flash splice-vs-fused decode-logits maxdiff = {fdiff}\n")
            tt |> success(fdiff < 1e-2, "flash: fused == splice within the online-softmax bar ({fdiff})")
            set_prefill_attn_mode(AttnPrefillMode.classic)
            // per-query mask direction inside ONE fused eval: a tail-row perturbation reaches no
            // earlier row (span rows are bounded by uend, head/tail rows are causal)...
            let base <- fused_plane(tr, embd_a)
            let tail_p <- fused_plane(tr, make_embd(dim, 1))
            var pre_tail = 0.0
            for (r in range64(NPOS - 1l)) {
                pre_tail = max(pre_tail, row_maxdiff(base, tail_p, r, dim))
            }
            tt |> equal(pre_tail, 0.0, "fused: rows before a perturbed last row are blind to it")
            tt |> success(row_maxdiff(base, tail_p, NPOS - 1l, dim) > 1e-4, "fused: the perturbed last row itself moved")
            // ...while a perturbation on the LAST span row reaches the FIRST span row (non-causal
            // within the span) and no head row (causal before the span)
            let span_p <- fused_plane(tr, make_embd_at(dim, SPAN_HI - 1l))
            var pre_span = 0.0
            for (r in range64(SPAN_LO)) {
                pre_span = max(pre_span, row_maxdiff(base, span_p, r, dim))
            }
            tt |> equal(pre_span, 0.0, "fused: head rows are blind to a span perturbation")
            let dspan = row_maxdiff(base, span_p, SPAN_LO, dim)
            tt |> success(dspan > 1e-4, "fused: the first span row sees the last span row ({dspan})")
        }
    }
    set_prefill_attn_mode(attn_mode)
}

// The guards and the split-span capability seat, on the `f32` form; the config stamps it makes are put back after it.
[cold_path]
def private test_attn_span_guards(tt : T?; var tr : Model) {   // nolint:STYLE038 — one sequential guard story over one loaded toy: panics → seats → declines → refusals
    let dim = tr.config.dim
    let embd_a <- make_embd(dim, 0)
    let sections = tr.config.rope_sections
    let n_deepstack = tr.config.n_deepstack
    with_dasllama_jobque_() {
        // the span-bounds panic: a direct forward_prefill_embd caller with an inverted span
        var tripped = false
        var s1 <- make_run_state(tr.config)
        try {
            forward_prefill_embd(tr, s1, embd_a, NPOS, 0l, span_lo = 5l, span_hi = 3l)
        } recover {
            tripped = true
        }
        tt |> success(tripped, "an inverted span [5,3) panics forward_prefill_embd")
        delete s1
        // the hub guard: a foreign write to the session's span fields must panic the next
        // prefill rather than drive a mask nobody set up
        tripped = false
        var s2 <- make_run_state(tr.config)
        s2.attn_uniform_lo = 9l
        s2.attn_uniform_end = 7l
        var toks : array<int64>
        toks |> resize(8l)
        try {
            forward_prefill(tr, s2, toks, 8l, 0l)
        } recover {
            tripped = true
        }
        tt |> success(tripped, "a foreign attn_uniform span [9,7) panics prefill_attention")
        delete toks
        delete s2
        // the recurrent rejection: a fused span on a recurrent graph must refuse up front
        tripped = false
        var shell = Model()
        shell.config.dim = 8l
        shell.config.recr_mask = 1ul
        var s3 = Session()
        var e3 : array<float>
        e3 |> resize(16l)
        try {
            forward_prefill_embd(shell, s3, e3, 2l, 0l, span_lo = 0l, span_hi = 1l)
        } recover {
            tripped = true
        }
        tt |> success(tripped, "a fused span on recr_mask != 0 panics forward_prefill_embd")
        delete e3
        delete s3
        delete shell
        // the split-span capability seat: an override that registers it forces the
        // three-eval splice (3 override calls, each declining to the CPU arm); one that
        // does not gets the fused single eval
        let prior_override = active_prefill_override()
        register_prefill_override("test-split", @@probe_override)
        register_prefill_override_split_span("test-split")
        register_prefill_override("test-fused", @@probe_override)
        select_prefill_override("test-split")
        g_probe_calls = 0
        var s4 <- make_run_state(tr.config)
        eval_embd_span_(tr, s4, embd_a, NPOS, SPAN_LO, SPAN_HI)
        delete s4
        tt |> equal(g_probe_calls, 3, "a split-span override sees THREE prefill calls (the splice)")
        select_prefill_override("test-fused")
        g_probe_calls = 0
        var s5 <- make_run_state(tr.config)
        eval_embd_span_(tr, s5, embd_a, NPOS, SPAN_LO, SPAN_HI)
        delete s5
        tt |> equal(g_probe_calls, 1, "a fused-capable override sees ONE prefill call")
        // the mrope seat: an override without it declines the WHOLE quantum by name -
        // the CPU loop serves it, the override is never asked, and the logits match the
        // no-override run bit-exact
        tr.config.rope_sections = int4(8, 8, 8, 0)
        select_prefill_override("")
        var s6 <- make_run_state(tr.config)
        eval_embd_span_mrope_(tr, s6, embd_a, NPOS, SPAN_LO, SPAN_HI, 11l, 2l)
        select_prefill_override("test-fused")
        g_probe_calls = 0
        var s7 <- make_run_state(tr.config)
        eval_embd_span_mrope_(tr, s7, embd_a, NPOS, SPAN_LO, SPAN_HI, 11l, 2l)
        tt |> equal(g_probe_calls, 0, "a seat-less override never sees an mrope quantum (declined by name)")
        tt |> equal(arr_maxdiff(s6.logits, s7.logits), 0.0, "the declined mrope quantum serves on the CPU loop, bit-exact")
        // the deepstack seat: same decline shape for a wide-row quantum
        tr.config.n_deepstack = 2l
        var inscope wide6 <- make_wide_embd(tr.config.dim, 2l, 1)
        g_probe_calls = 0
        var s8 <- make_run_state(tr.config)
        eval_embd_(tr, s8, wide6, NPOS)
        tt |> equal(g_probe_calls, 0, "a seat-less override never sees a deepstack quantum (declined by name)")
        tr.config.n_deepstack = 0l
        delete s6
        delete s7
        delete s8
        select_prefill_override(prior_override)
        unregister_prefill_override("test-split")
        unregister_prefill_override("test-fused")
        // the mrope refusals: inverted span bounds, and a config with no rope sections
        var tripped6 = false
        var s9 <- make_run_state(tr.config)
        try {
            eval_embd_span_mrope_(tr, s9, embd_a, NPOS, 9l, 5l, 2l, 2l)
        } recover {
            tripped6 = true
        }
        tt |> success(tripped6, "an inverted mrope span [9,5) panics")
        delete s9
        tr.config.rope_sections = int4(0, 0, 0, 0)
        tripped6 = false
        var s10 <- make_run_state(tr.config)
        try {
            eval_embd_span_mrope_(tr, s10, embd_a, NPOS, SPAN_LO, SPAN_HI, 11l, 2l)
        } recover {
            tripped6 = true
        }
        tt |> success(tripped6, "an mrope span without rope.dimension_sections panics")
        delete s10
    }
    tr.config.rope_sections = sections
    tr.config.n_deepstack = n_deepstack
}

// wide rows for the deepstack rail: slice 0 = make_embd's rows, tails filled by `mode` —
// 0 = all-zero, 1 = every slice pseudo-random, 2 = only slice `only` nonzero
def private make_wide_embd(dim, n_ds : int64; mode : int; only : int64 = -1l) : array<float> {
    var inscope narrow <- make_embd(dim, 0)
    let w = (1l + n_ds) * dim
    var e : array<float>
    e |> resize(NPOS * w)
    for (r in range64(NPOS)) {
        for (i in range64(dim)) {
            e[r * w + i] = narrow[r * dim + i]
        }
    }
    if (mode > 0) {
        var state = 0x777u
        for (r in range64(NPOS)) {
            for (sl in range64(n_ds)) {
                for (i in range64(dim)) {
                    state = state * 1664525u + 1013904223u
                    if (mode == 1 || sl == only) {
                        e[r * w + (1l + sl) * dim + i] = (float(state >> 8u) / float(1 << 24) - 0.5) * 0.1
                    }
                }
            }
        }
    }
    return <- e
}

def private ds_eval_logits(t : Model; embd : array<float>) : array<float> {
    return <- turn_logits(t, false) $(var s) {
        eval_embd_(t, s, embd, NPOS)
    }
}

// The deepstack wide-row seam, on the `f32` form: split, per-layer adds, clean reset. The toy's config is stamped as a
// deepstack arch for the cell and put back after it.
[cold_path]
def private test_deepstack_rail(tt : T?; var tr : Model) {
    let n_deepstack = tr.config.n_deepstack
    tr.config.n_deepstack = 3l   // stamp: the toy is not a deepstack arch
    let dim = tr.config.dim
    with_dasllama_jobque_() {
        let narrow <- make_embd(dim, 0)
        let wide0 <- make_wide_embd(dim, 3l, 0)
        let wide <- make_wide_embd(dim, 3l, 1)
        let wide_s0 <- make_wide_embd(dim, 3l, 2, 0l)
        let wide_s2 <- make_wide_embd(dim, 3l, 2, 2l)
        let lg_n <- ds_eval_logits(tr, narrow)
        let lg_w0 <- ds_eval_logits(tr, wide0)
        tt |> equal(arr_maxdiff(lg_n, lg_w0), 0.0, "zero-tail wide rows == the narrow eval, bit-exact")
        let lg_w <- ds_eval_logits(tr, wide)
        let dm = arr_maxdiff(lg_n, lg_w)
        log_argmax_sides("deepstack_rail tails-vs-narrow", lg_n, lg_w)
        to_log(LOG_INFO, "deepstack_rail: tails-vs-narrow logits maxdiff = {dm}\n")
        tt |> success(dm > 1e-4, "nonzero tail slices reach the hidden state ({dm})")
        let lg_s0 <- ds_eval_logits(tr, wide_s0)
        let lg_s2 <- ds_eval_logits(tr, wide_s2)
        let ds02 = arr_maxdiff(lg_s0, lg_s2)
        tt |> success(ds02 > 1e-4, "slice 0 and slice 2 add at different depths ({ds02})")
        // the transient plane must not leak into a following plain eval
        var s <- make_run_state(tr.config)
        eval_embd_(tr, s, wide, NPOS)
        tt |> success(!s.ds_active, "ds_active cleared after the wide quantum")
        var one <- [42l]
        eval_(tr, s, one)
        delete one
        var s2 <- make_run_state(tr.config)
        eval_embd_(tr, s2, wide, NPOS)
        var one2 <- [42l]
        eval_(tr, s2, one2)
        delete one2
        var dd = 0.0
        for (i in range64(long_length(s.logits))) {
            dd = max(dd, nan_wide_diff(s.logits[i], s2.logits[i]))
        }
        tt |> equal(dd, 0.0, "a text eval after the wide quantum is deterministic (no stale plane)")
        delete s
        delete s2
    }
    tr.config.n_deepstack = n_deepstack
}

let private HC_HEAD = 5l
let private HC_MEDIA = 6l
let private HC_TAIL = 4l
let private HC_CTX = 64l
let private HC_SPLICE_REL = 0.45   //! of the peak |logit|: the carrier's random experts flip near-ties when a prefill's batching changes (`test_gpu_resident_hc_micro.das`'s `FORMS_BAR_REL`) - 0.07 here, where slices reading their row ids at the wrong offset land at 0.92

def private hc_token_logits(t : Model; toks : array<int64>) : array<float> {
    return <- turn_logits(t, false) $(var s) {
        forward_prefill(t, s, toks, long_length(toks), 0l)
    }
}

def private hc_rows_logits(t : Model; toks : array<int64>) : array<float> {
    let n = long_length(toks)
    var rows : array<float>
    rows |> resize(n * t.config.dim)
    embed_text_rows_strided(t, toks, rows, 0l, t.config.dim)
    var lg <- turn_logits(t, false) $(var s) {
        eval_embd_(t, s, rows, n)
    }
    delete rows
    return <- lg
}

//! the body's logits; with a `grid` its media rows are the span roped on it, fused or as the three-call splice, and one
//! decode step follows
def private hc_body_logits(t : Model; toks : array<int64>; keep_row_ids : bool; grid : int2 = int2(0, 0); fuse : bool = true) : array<float> {
    let dim = t.config.dim
    let roped = grid.x != 0
    var head <- [for (i in range64(HC_HEAD)); toks[i]]
    var media <- [for (i in range64(HC_MEDIA)); toks[HC_HEAD + i]]
    var tail <- [for (i in range64(HC_TAIL)); toks[HC_HEAD + HC_MEDIA + i]]
    var rows : array<float>
    rows |> resize(HC_MEDIA * dim)
    embed_text_rows_strided(t, media, rows, 0l, dim)
    set_span_fuse(fuse)
    var lg <- turn_logits(t, roped) $(var s) {
        var body : array<float>
        media_body_rows_(t, s, head, rows, HC_MEDIA, dim, tail, body)
        if (!keep_row_ids) {
            s.embd_ids |> clear()
        }
        eval_embd_body_(t, s, body, long_length(toks), roped ? HC_HEAD : 0l, roped ? HC_HEAD + HC_MEDIA : 0l, grid)
        delete body
    }
    set_span_fuse(true)
    delete rows
    delete head
    delete media
    delete tail
    return <- lg
}

[cold_path]
def private test_embd_prefill_hc(tt : T?; var tr : Model) {
    let c = tr.config
    tt |> success(tr.blocks.pre_stack_prefill != null && has_ple_ngram(c), "the carrier has a pre-stack step and an n-gram side input")
    let media_tok = ple_embd_token(c)
    tt |> success(c.ple_image_token > 0l && c.ple_image_token != c.ple_eos_token, "the carrier's file names an image token apart from its EOS ({c.ple_image_token}, {c.ple_eos_token})")
    tt |> equal(media_tok, c.ple_image_token, "an embedding row stands as the file's image token")
    tr.config.ple_image_token = 0l
    tt |> equal(ple_embd_token(tr.config), c.ple_eos_token, "with no image token named it stands as the n-gram's EOS")
    tr.config.ple_image_token = c.ple_image_token
    tr.config.ple_layer = -1l
    tt |> equal(ple_embd_token(tr.config), 0l, "with no n-gram side input it is the padding token 0")
    tr.config.ple_layer = c.ple_layer
    var toks <- [for (i in range64(HC_HEAD + HC_MEDIA + HC_TAIL));
        i < HC_HEAD ? 11l + 3l * i : (i < HC_HEAD + HC_MEDIA ? media_tok : 40l + 7l * i)]
    with_dasllama_jobque_() {
        let lg_tokens <- hc_token_logits(tr, toks)
        let lg_body <- hc_body_logits(tr, toks, keep_row_ids = true)
        let d = arr_maxdiff(lg_tokens, lg_body)
        log_logits_pair(tr, "embd_prefill_hc body-vs-tokens", lg_body, lg_tokens, d)
        tt |> equal(d, 0.0, "the embedding body reads the token prefill's logits: the wide residual and the n-gram rows are its own")
        let lg_blind <- hc_body_logits(tr, toks, keep_row_ids = false)
        log_logits_pair(tr, "embd_prefill_hc ids-dropped-vs-tokens", lg_blind, lg_tokens, arr_maxdiff(lg_tokens, lg_blind))
        check_exceeds(tt, "control: with the body's row ids dropped the n-gram reads other rows", lg_blind, lg_tokens, MOVED)
        var all_media : array<int64>
        all_media |> resize_and_init(HC_MEDIA, media_tok)
        let lg_media <- hc_token_logits(tr, all_media)
        let lg_rows <- hc_rows_logits(tr, all_media)
        let dr = arr_maxdiff(lg_media, lg_rows)
        log_logits_pair(tr, "embd_prefill_hc rows-with-no-ids-vs-tokens", lg_rows, lg_media, dr)
        tt |> equal(dr, 0.0, "rows with no ids prefill as the embedding-row token's own prefill")
        delete all_media
        // the media rows as a 3x2 grid: the roped span on a model with recurrent layers, the splice's slices at their own row ids
        let lg_grid <- hc_body_logits(tr, toks, keep_row_ids = true, grid = int2(3, 2))
        let lg_grid_split <- hc_body_logits(tr, toks, keep_row_ids = true, grid = int2(3, 2), fuse = false)
        let dgs = arr_maxdiff(lg_grid, lg_grid_split)
        var peak = 0.0
        for (v in lg_grid) {
            peak = max(peak, abs(v))
        }
        log_logits_pair(tr, "embd_prefill_hc grid fused-vs-splice, peak {peak}", lg_grid, lg_grid_split, dgs)
        tt |> success(dgs <= HC_SPLICE_REL * peak, "a grid-roped body's three-call splice lands by the fused form ({dgs} of a {peak} peak)")
        let lg_tall <- hc_body_logits(tr, toks, keep_row_ids = true, grid = int2(2, 3))
        log_logits_pair(tr, "embd_prefill_hc 3x2-vs-2x3", lg_grid, lg_tall, arr_maxdiff(lg_grid, lg_tall))
        check_exceeds(tt, "control: a 3x2 grid against a 2x3 one", lg_grid, lg_tall, MOVED)
        tt |> success(c.mrope_interleaved, "the carrier's arch ropes a grid's rows on the interleaved walk")
        tr.config.mrope_interleaved = false
        let lg_contiguous <- hc_body_logits(tr, toks, keep_row_ids = true, grid = int2(3, 2))
        tr.config.mrope_interleaved = c.mrope_interleaved
        log_logits_pair(tr, "embd_prefill_hc interleaved-vs-contiguous", lg_grid, lg_contiguous, arr_maxdiff(lg_grid, lg_contiguous))
        check_exceeds(tt, "control: the grid's rows on the contiguous walk", lg_grid, lg_contiguous, MOVED)
    }
    delete toks
}

// Lynxpda's micro-qwen4exp trunk, one block.
[test(description = "On micro-qwen4exp's trunk on the CPU an embedding body - head tokens, media rows that are the embeddings of the model's embedding-row token, tail tokens - prefills to the token prefill's logits bit for bit, the hyper-connection residual and the n-gram side input built by the pre-stack step over the body's row ids; with the ids dropped the logits differ. Rows with no ids prefill as the embedding-row token's own prefill bit for bit, that token is the file's image token, the n-gram's EOS where none is named and 0 with no n-gram. With its media rows a 3x2 grid the body prefills on the model's recurrent layers, its three-call splice within 0.45 of the peak logit of the fused form, and a 2x3 grid reads differently. The file's arch ropes the grid's rows on the interleaved walk, and the contiguous walk reads differently.")]
def test_embd_prefill_hc_micro(t : T?) {
    return if (!family_on(t, "qwen4exp"))
    with_cpu_home_() {
        with_cpu_and_gpu_model(t, "vision", "micro-qwen4exp/micro-qwen4exp-realqsa.gguf", HC_CTX, [cpu_cells_form(QuantMode.q8)]) $(var m; _form) {
            tower_cell(t, "the embedding prefill on a hyper-connection model: the pre-stack step over the body's row ids", m, @@test_embd_prefill_hc)
        }
    }
}

// llama2.c's stories15M checkpoint, one block.
[test(description = "stories15M.bin loads once a form. A causal prefill keeps row 0 bit-blind to a last-row perturbation while the non-causal span lets it see it on f32, flash agrees with classic within 1e-2, and a later causal prefill is bit-exact. The mrope span quantum gives bit-exact fused and spliced decode logits, sets rope_pos_delta to max grid minus span rows, its grid positions change the logits against a causal prefill at sequential positions and an 11x2 grid against a 2x11 one, and no row ahead of the span's last row moves when that row is perturbed. The fused mid-turn span eval leaves the same cache as the three-eval splice (bit-exact decode logits on classic, within 1e-2 on flash) and in one eval keeps head rows causal while span rows see each other. Inverted or foreign span bounds and a recurrent graph panic the prefill, a split-span override sees three calls and a fused one one, and an override without the mrope or deepstack seat is never asked. Deepstack wide rows with zero tails match the narrow eval bit-exact, nonzero tail slices move the logits at slice-dependent depths, and a following text eval sees no stale plane")]
def test_attn_span_stories15m(t : T?) {
    with_cpu_home_() {   //! the llama2.c oracle's cells read the CPU rails: the checkpoint loads on the CPU home, asked by name
        with_model_once_at(t, "vision", "stories15M.bin", ["f32"], llama2c_dir(), @@stories15m_form) $(var tr; form) {
            t |> equal(tr.quant, QuantMode.fp32, "stories15M.bin: the {form} form holds the weights it names")
            tower_cell(t, "the non-causal span: direction, propagation, mode agreement, flag reset", tr, @@test_attn_span)
            tower_cell(t, "the mrope quantum: fused == splice, the delta advances, the map reaches the math, the grid rows are causal", tr, @@test_mrope_span)
            tower_cell(t, "the fused mid-turn span: splice equivalence + per-query mask direction", tr, @@test_attn_span_fused)
            tower_cell(t, "the guards and the split-span capability seat", tr, @@test_attn_span_guards)
            tower_cell(t, "the deepstack wide-row seam: split, per-layer adds, clean reset", tr, @@test_deepstack_rail)
        }
    }
}
