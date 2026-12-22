options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_sampling shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_common
require dasllama/dasllama_blocks   // eval_embd_: the embedding-input forward the generator drives
require dasllama/dasllama_math   // softmax/softcap on the logits row
require daslib/random
require daslib/sort_boost   // the top-k selection heap
require daslib/math_bits
require math
require daslib/cmp

// Token sampling and the generation drivers on top of forward()/eval_batch. The engine reaches
// this file through one registry only - the accept walk's row sampler installed at [init]; the
// umbrella re-exports it so every consumer of dasllama/dasllama keeps generate_/sample_/set_seed_/stats_.

// ===== Sampling =====

//! Seed the session's sampling RNG for reproducible generation.
def set_seed_(var s : Session; seed : int) {
    s.rng = random_seed(seed)
}

//! Sample the next token from `s.logits` per `params`: penalties, temp + top-k, softmax, top-p/min-p, a CDF draw
//! (the argmax at temp <= 0); under `s.constrain` the best admitted token, -1 + `constrain_dead` at a dead end.
//! Consumes `s.logits` in place; a token the accept walk already drew (s.mtp_pre_tok) is returned instead.
[hot_path]   // once per generated token
def sample_(var s : Session; params : SamplingParams) : int64 {
    s.sampled = !sampler_is_argmax(params) || s.constrain != null   // any non-argmax draw (a temperature, or a penalty at temp 0) stands the greedy chain down: it predicts the raw argmax, the sampler picks something else
    if (s.mtp_pre_drawn) {
        s.mtp_pre_drawn = false
        return s.mtp_pre_tok
    }
    if (s.pick_ready) {   //! the device landed the argmax alone: `logits` holds no row for this step
        s.pick_ready = false
        return s.pick_tok
    }
    let vocab = long_length(s.logits)
    if (params.temp <= 0.0) {
        return sample_greedy(s, params)
    }
    return sample_logits_row(s, params, s.logits, 0l, vocab)
}

//! sample_'s row form over the `vocab`-wide logits row at `off` in `row` (the sampler's scratch
//! afterwards); the accept walk draws each verify row through it. A top-k within
//! SAMPLE_TOPK_FAST_CAP runs every cut and the draw over its k survivors alone.
def sample_logits_row(var s : Session; params : SamplingParams; var row : array<float>; off, vocab : int64) : int64 {
    if (sel_landed(s, off / vocab)) {
        return draw_candidates(s) if (landed_row_(s, params, sel_row_of(s, off / vocab), vocab))
        sel_fallback_(s, row, vocab)
    }
    return sample_row(s, params, row, off, vocab)
}

//! the landed step's rows as they would have landed, into `rows` (the walk's row buffer, or the session's logits): a sampler the
//! selection cannot serve takes the row path from here, the landing cleared
def private sel_fallback_(s : Session; var rows : array<float>; vocab : int64) {
    let row0 = sel_row_of(s, 0l)
    sel_land_rows(row0, min(long_length(rows) / vocab, g_sel_landing.rows - row0), rows)
}

//! the landing's row `r` into `s.cand`, id ascending, the recent window's penalties applied to the survivors it holds - the row's
//! floor (its smallest landed logit, which every unlanded logit sits under), max and denominator at the temperature out, the
//! denominator corrected for every penalized id; false where the row overflowed its slots or a penalized id has no landed logit
def private landed_cands_(var s : Session; params : SamplingParams; r : int64; var floor, mx, den : float&) : bool {
    unsafe {
        return false if (g_sel_landing.hdr[r * SEL_HDR + SEL_HDR_OVERFLOW] != 0u)
        let n = int64(g_sel_landing.hdr[r * SEL_HDR + SEL_HDR_COUNT])
        mx = uint_bits_to_float(g_sel_landing.hdr[r * SEL_HDR + SEL_HDR_MAX])
        den = uint_bits_to_float(g_sel_landing.hdr[r * SEL_HDR + SEL_HDR_DEN])
        s.cand |> clear()
        s.cand |> reserve(n)
        floor = 3.0e38
        for (j in range64(n)) {
            let v = g_sel_landing.vals[r * g_sel_landing.cap + j]
            floor = min(floor, v)
            s.cand |> push(SampleCand(id = int64(g_sel_landing.ids[r * g_sel_landing.cap + j]), v = v))
        }
    }
    sort(s.cand) <| cmp_by(_.id)
    return true if (penalties_off(params))
    let inv = 1.0 / params.temp
    var every_landed = true
    each_penalized(s, params) $(id : int64; cnt : int) {
        return if (!every_landed)
        let at = find_index(g_sel_ask_ids, id)
        if (at < 0) {
            every_landed = false
            return
        }
        let raw = unsafe(g_sel_landing.rec[r * g_sel_landing.recent_cap + int64(at)])
        let v = penalized(params, raw, cnt)
        let ci = cand_index(s, id)
        if (ci < 0 && v > floor) {   // a penalty lifted an unlanded token past the landing's floor: it could be drawn, and only the row holds it
            every_landed = false
            return
        }
        den += exp(max((v - mx) * inv, -80.0)) - exp(max((raw - mx) * inv, -80.0))
        if (ci >= 0) {
            s.cand[ci].v = v
        }
    }
    return every_landed
}

//! the candidate-list path over the landing: `s.cand` narrowed to the top-k largest penalized logits (ties kept), then the
//! candidate cuts; false where the k-th fell under the landing's floor - an unlanded logit could outrank it
def private landed_topk_(var s : Session; params : SamplingParams; floor : float) : bool {
    let kth = cand_kth(s, int(params.top_k))
    return false if (kth < floor)
    keep_cands_from(s, kth)
    cut_candidates(s, params)
    return true
}

//! the vocab-wide path over the landing: the survivors' probabilities under the row's denominator, then the nucleus and min-p cuts,
//! every unlanded token known cut since its probability sits under the floor's; false where a cut's boundary reaches under the
//! floor's probability, the nucleus is not reached inside the landing, a top-k past the cap is armed, or no cut at all is
def private landed_cut_(var s : Session; params : SamplingParams; floor, mx, den : float) : bool {
    return false if (params.top_k > 0l || (params.top_p >= 1.0 && params.min_p <= 0.0))
    let inv = 1.0 / params.temp
    let inv_den = 1.0 / den
    for (c in s.cand) {
        c.v = exp(max((c.v - mx) * inv, -80.0)) * inv_den
    }
    let pbase = exp(max((floor - mx) * inv, -80.0)) * inv_den
    if (params.top_p < 1.0) {
        sort(s.cand) $(x, y : SampleCand) : bool { return cand_precedes(x, y) }
        let target = max(params.top_p, 0.0)
        var mass = 0.0
        var cut = -1.0
        for (c in s.cand) {
            return false if (c.v < pbase)
            mass += c.v
            if (mass >= target) {
                cut = c.v
                break
            }
        }
        return false if (cut < 0.0)
        cut_cands_under(s, cut)
        sort(s.cand) <| cmp_by(_.id)
    }
    if (params.min_p > 0.0) {
        let thr = cand_min_p_thr(s, params.min_p)
        return false if (params.top_p >= 1.0 && thr < pbase)
        cut_cands_under(s, thr)
    }
    return true
}

//! `s.cand` out with post-cut probabilities in `v`, id ascending; false where the rows must land
[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#logits-selection-landing")]
def private landed_row_(var s : Session; params : SamplingParams; r, vocab : int64) : bool {
    var floor = 0.0
    var mx = 0.0
    var den = 0.0
    return false if (!landed_cands_(s, params, r, floor, mx, den))
    let fast = params.top_k > 0l && params.top_k < vocab && params.top_k <= SAMPLE_TOPK_FAST_CAP
    let served = fast ? landed_topk_(s, params, floor) : landed_cut_(s, params, floor, mx, den)
    if (served) {
        sel_served_note()
    }
    return served
}

//! the accept walk's judge seam ([[MtpJudgeFn]]): the last row (`draft` under 0), a constrained stream, a greedy sampler and the exact
//! acceptance draw the row as the sampler does; typical keeps a draft the cuts admit, rejection keeps it with probability min(1, p / q)
//! off draft row `qi`'s recorded q, and both draw the row where the draft falls (never the cut draft; the residual under rejection)
[hot_path, arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#mtp-accept-modes")]   // reached through the registry once per verify row
def private mtp_judge(var s : Session; var rows : array<float>; off, vocab, draft, qi : int64; accept : MtpAccept) : int64 {
    let params = deref(s.spec_params)
    if (draft < 0l || s.constrain != null || params.temp <= 0.0 || accept == MtpAccept.exact) {
        return sample_logits_row(s, params, rows, off, vocab)
    }
    let rejection = accept == MtpAccept.rejection
    if (sel_landed(s, off / vocab)) {
        return judge_cands_(s, qi, draft, rejection) if (landed_row_(s, params, sel_row_of(s, off / vocab), vocab))
        sel_fallback_(s, rows, vocab)
    }
    apply_penalties(s, params, rows, off)
    if (params.top_k > 0l && params.top_k < vocab && params.top_k <= SAMPLE_TOPK_FAST_CAP) {
        select_top_k(s, rows, off, vocab, params.top_k)
        cut_candidates(s, params)
        return judge_cands_(s, qi, draft, rejection)
    }
    cut_row_reference(s, params, rows, off, vocab)
    let pd = rows[off + draft]
    if (!rejection) {
        return pd > 0.0 ? draft : draw_row_reference(s, rows, off, vocab)
    }
    var total = 0.0
    for (i in range64(vocab)) {
        total += rows[off + i]
    }
    return draft if (rejection_keeps_(s, qi, draft, pd, total))
    let mass = residual_weights_(s, qi, total, vocab, $(i : int64) : int64 { return i; }, $(i : int64) : float { return rows[off + i]; })
    return draw_row_reference(s, rows, off, vocab) if (mass <= 0.0)
    return cdf_draw(s, vocab) $(i : int64) : float { return s.sample_scratch[i] }
}

//! the judge over `s.cand` (post-cut probabilities): typical keeps `draft` where the cuts kept it, rejection with probability
//! min(1, p / q); else one draw over the survivors (the residual under rejection)
def private judge_cands_(var s : Session; qi, draft : int64; rejection : bool) : int64 {
    let ci = cand_index(s, draft)
    let pd = ci >= 0 ? s.cand[ci].v : 0.0
    if (!rejection) {
        return pd > 0.0 ? draft : draw_candidates(s)
    }
    var total = 0.0
    for (c in s.cand) {
        total += c.v
    }
    return draft if (rejection_keeps_(s, qi, draft, pd, total))
    let n = long_length(s.cand)
    let mass = residual_weights_(s, qi, total, n, $(i : int64) : int64 { return s.cand[i].id; }, $(i : int64) : float { return s.cand[i].v; })
    return draw_candidates(s) if (mass <= 0.0)
    let at = cdf_draw(s, n) $(i : int64) : float { return s.sample_scratch[i] }
    return s.cand[at].id
}

//! the rejection test: `draft` with mass `pd` of `total` under the row's p kept with probability min(1, p / q), one draw of the rng
def private rejection_keeps_(var s : Session; qi, draft : int64; pd, total : float) : bool {
    let qd = mtp_q_of(s, qi, draft)
    let u = random_float(s.rng)
    return pd > 0.0 && u * qd * total < pd
}

//! the residual max(0, p - q) of draft row `qi` over `n` survivors ascending by id (`id(i)` with mass `p(i)` of `total`) into
//! `s.sample_scratch[0 .. n)`, one merge pass over both lists; returns the residual's mass (0 = the row holds q whole)
def private residual_weights_(var s : Session; qi : int64; total : float; n : int64; id : block<(i : int64) : int64>; p : block<(i : int64) : float>) : float {
    let inv = total > 0.0 ? 1.0 / total : 0.0
    let base = qi * MTP_Q_CAP
    let qn = s.mtp_qn[qi]
    var sum = 0.0
    var j = 0l
    for (i in range64(n)) {
        let pi = p |> invoke(i)
        if (pi <= 0.0) {
            s.sample_scratch[i] = 0.0
            continue
        }
        let ci = id |> invoke(i)
        while (j < qn && s.mtp_q[base + j].id < ci) {
            j++
        }
        let q = j < qn && s.mtp_q[base + j].id == ci ? s.mtp_q[base + j].v : 0.0
        let w = max(0.0, pi * inv - q)
        s.sample_scratch[i] = w
        sum += w
    }
    return sum
}

//! `s.cand` (probabilities in `v`, cut entries at 0, id ascending) recorded as draft row `qi`'s q: the first MTP_Q_CAP positive
//! entries renormalized to one over themselves (ties past the cap are dropped from q, as `draw_q_` never draws them); returns the entries recorded
def private record_q_(var s : Session; qi : int64) : int64 {
    let base = qi * MTP_Q_CAP
    s.mtp_q |> grow_resize(base + MTP_Q_CAP)
    s.mtp_qn |> grow_resize(qi + 1l)
    var total = 0.0
    var n = 0l
    for (c in s.cand) {
        if (c.v > 0.0 && n < MTP_Q_CAP) {
            total += c.v
            s.mtp_q[base + n] = SampleCand(id = c.id, v = c.v)
            n++
        }
    }
    let inv = total > 0.0 ? 1.0 / total : 0.0
    for (j in range64(n)) {
        s.mtp_q[base + j].v *= inv
    }
    s.mtp_qn[qi] = n
    return n
}

//! one draw from draft row `qi`'s recorded q
def private draw_q_(var s : Session; qi : int64) : int64 {
    let base = qi * MTP_Q_CAP
    let at = cdf_draw(s, s.mtp_qn[qi]) $(i : int64) : float { return s.mtp_q[base + i].v }
    return s.mtp_q[base + at].id
}

var private g_mtp_draft_temp = -1.0   //! a rejection-sampling round's head temperature; below 0 = the stream's own

//! The temperature the head's rejection-sampling drafts draw at: 0 drafts the head's argmax as a point-mass q, above 0
//! draws through the stream's chain at that temperature, below 0 (the default) at the stream's own
[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#nextn-draft-temp")]
def set_mtp_draft_temp(temp : float) {
    g_mtp_draft_temp = temp
    to_log(LOG_INFO, "dasLLAMA: set_mtp_draft_temp({temp}) - a rejection-sampling round's head drafts {temp < 0.0 ? "draw at the stream's temperature" : (temp == 0.0 ? "are the head's argmax, each a point-mass q" : "draw through the stream's chain at the set temperature")}\n")
}

def get_mtp_draft_temp() : float => g_mtp_draft_temp

[hot_path, arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#mtp-accept-modes")]   //! the rejection-sampling round's drafter, reached through the registry once per draft
def private mtp_draft_draw(var s : Session; var logits : array<float>; vocab, qi : int64) : int64 {
    var params = deref(s.spec_params)
    if (g_mtp_draft_temp >= 0.0) {
        params.temp = g_mtp_draft_temp
    }
    if (params.temp <= 0.0 || s.constrain != null) {
        if (sel_landed(s, 0l)) {
            sel_fallback_(s, logits, vocab)
        }
        let d = sample_logits_row(s, params, logits, 0l, vocab)
        s.cand |> clear()
        s.cand |> push(SampleCand(id = d, v = 1.0))
        record_q_(s, qi)
        return d
    }
    let fast = params.top_k > 0l && params.top_k < vocab && params.top_k <= SAMPLE_TOPK_FAST_CAP
    if (sel_landed(s, 0l)) {
        if (landed_row_(s, params, sel_row_of(s, 0l), vocab)) {
            if (!fast) {
                q_cands_cap_(s)
            }
            record_q_(s, qi)
            return draw_q_(s, qi)
        }
        sel_fallback_(s, logits, vocab)
    }
    apply_penalties(s, params, logits, 0l)
    if (fast) {
        select_top_k(s, logits, 0l, vocab, params.top_k)
        cut_candidates(s, params)
    } else {
        cut_row_reference(s, params, logits, 0l, vocab)
        var alive = 0l
        for (i in range64(vocab)) {
            if (logits[i] > 0.0) {
                alive++
            }
        }
        select_top_k(s, logits, 0l, vocab, min(alive, MTP_Q_CAP))
    }
    record_q_(s, qi)
    return draw_q_(s, qi)
}

//! `s.cand` (post-cut probabilities) narrowed to its MTP_Q_CAP largest survivors, ties kept, id ascending - the vocab-wide
//! path's q over the landing, as the row path's `select_top_k_` over the cut row keeps them
def private q_cands_cap_(var s : Session) {
    var alive = 0l
    for (c in s.cand) {
        if (c.v > 0.0) {
            alive++
        }
    }
    return if (alive <= MTP_Q_CAP)
    keep_cands_from(s, cand_kth(s, int(MTP_Q_CAP)))
}

[init]
def private sampling_init {
    register_mtp_judge(@@mtp_judge)
    register_mtp_draft_draw(@@mtp_draft_draw)
}

//! Stream-generate up to `max_tokens` from `prompt`, invoking `blk(id, piece)` per token; return
//! false from the block to stop early. Returns the number of tokens emitted.
def generate_(t : Model; var s : Session; prompt : array<int64>; params : SamplingParams;
              max_tokens : int64; blk : block<(id : int64; piece : string) : bool>) : int64 {
    s.recent |> clear()
    let t_pre = ref_time_ticks()
    eval_(t, s, prompt)
    s.stat_prefill_us = get_time_nsec(t_pre) / 1000l
    s.stat_n_prefill = long_length(prompt)
    var one : array<int64>
    one |> resize(1)
    var nout = 0l
    var got_first = false
    let t_gen = ref_time_ticks()
    for (_step in range64(max_tokens)) {
        let tok = sample_(s, params)
        if (!got_first) {   // time-to-first-token spans the prefill + the first forward
            s.stat_ttft_us = get_time_nsec(t_pre) / 1000l
            got_first = true
        }
        if (tok < 0l || !invoke(blk, tok, piece_(t, tok))) {   // a constraint's dead end, or the caller's stop
            break
        }
        nout++
        s.recent |> push(tok)
        one[0] = tok
        eval_(t, s, one)
    }
    s.stat_gen_us = get_time_nsec(t_gen) / 1000l
    s.stat_n_gen = nout
    return nout
}

//! generate_'s embedding-prefill twin: prefill `npos` pre-built rows, then stream-sample like
//! generate_. Rows [span_lo, span_hi) prefill as a NON-CAUSAL image span (span_hi <= span_lo
//! = plain causal); a non-zero merged `grid` routes the span through `eval_embd_span_mrope_`, its rows causal.
def generate_embd_(t : Model; var s : Session; embd : array<float>; npos : int64; params : SamplingParams;
                   max_tokens : int64; span_lo : int64 = 0l; span_hi : int64 = 0l; grid : int2 = int2(0);
                   blk : block<(id : int64; piece : string) : bool>) : int64 {
    s.recent |> clear()
    let t_pre = ref_time_ticks()
    eval_embd_body_(t, s, embd, npos, span_lo, span_hi, grid)
    s.stat_prefill_us = get_time_nsec(t_pre) / 1000l
    s.stat_n_prefill = npos
    var one : array<int64>
    one |> resize(1)
    var nout = 0l
    var got_first = false
    let t_gen = ref_time_ticks()
    for (_step in range64(max_tokens)) {
        let tok = sample_(s, params)
        if (!got_first) {   // time-to-first-token spans the prefill + the first forward
            s.stat_ttft_us = get_time_nsec(t_pre) / 1000l
            got_first = true
        }
        if (tok < 0l || !invoke(blk, tok, piece_(t, tok))) {   // a constraint's dead end, or the caller's stop
            break
        }
        nout++
        s.recent |> push(tok)
        one[0] = tok
        eval_(t, s, one)
    }
    s.stat_gen_us = get_time_nsec(t_gen) / 1000l
    s.stat_n_gen = nout
    return nout
}

//! The speculative stream both walks below run: `prefill` evals the prompt under the speculation gate and answers its length,
//! then after every drawn id a round evals it and hands `blk` the drafts the verify accepts, within the budget and no further
//! than a draft among `stops` - an accepted stop is evaled already and comes back in `stop_row` (-1 = none). Returns the ids taken
[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#dflash-sampled-drafts")]
def private drafted_stream_(t : Model; var s : Session; params : SamplingParams; max_tokens : int64; var stops : array<int64>;
                            var stop_row, rounds : int64&; prefill : block<() : int64>;
                            blk : block<(id : int64; piece : string) : bool>) : int64 {
    stop_row = -1l
    rounds = 0l
    s.recent |> clear()
    var sp = params
    let spec0 = get_mtp_spec()
    set_mtp_spec(true)
    let t_pre = ref_time_ticks()
    s.stat_n_prefill = invoke(prefill)
    s.stat_prefill_us = get_time_nsec(t_pre) / 1000l
    s.spec_params = unsafe(addr(sp))
    if (!empty(stops)) {
        s.spec_stops = unsafe(addr(stops))
    }
    var one : array<int64>
    one |> resize(1)
    var nout = 0l
    var ended = max_tokens <= 0l
    let t_gen = ref_time_ticks()
    var tok = ended ? -1l : sample_(s, sp)
    s.stat_ttft_us = get_time_nsec(t_pre) / 1000l   //! time-to-first-token spans the prefill and the first draw
    while (!ended && tok >= 0l && invoke(blk, tok, piece_(t, tok))) {
        nout++
        s.recent |> push(tok)
        if (nout >= max_tokens) {   //! the budget's last id is evaled alone, as generate_ leaves it
            one[0] = tok
            eval_(t, s, one)
            break
        }
        s.mtp_depth_cap = max_tokens - nout
        let a = mtp_spec_round(t, s, tok)
        rounds++
        for (i in range64(a)) {
            let d = s.mtp_vbatch[i + 1l]
            if (!invoke(blk, d, piece_(t, d))) {
                stop_row = d
                ended = true
                break
            }
            nout++
            s.recent |> push(d)
        }
        break if (ended || nout >= max_tokens)
        tok = sample_(s, sp)
    }
    s.mtp_depth_cap = 0l
    s.mtp_pre_drawn = false   //! a round's parked draw is the next stream's to make again
    s.spec_params = null
    s.spec_stops = null
    set_mtp_spec(spec0)
    s.stat_gen_us = get_time_nsec(t_gen) / 1000l
    s.stat_n_gen = nout
    return nout
}

//! generate_ over a model whose block drafter is attached: the prompt continues the session where it stands, and the stream
//! is `drafted_stream_`'s - `stops` the ids the caller's block ends it on, `stop_row` the stop a round evaled
def generate_drafted_(t : Model; var s : Session; prompt : array<int64>; params : SamplingParams; max_tokens : int64;
                      var stops : array<int64>; var stop_row : int64&; blk : block<(id : int64; piece : string) : bool>) : int64 {
    var rounds = 0l
    return drafted_stream_(t, s, params, max_tokens, stops, stop_row, rounds, $ {
        eval_(t, s, prompt)
        return long_length(prompt)
    }, blk)
}

//! What a speculative sampled decode returns: the stream, the drafts drafted and accepted, the rounds, and the decode's time
struct MtpSampledWalk {
    ids : array<int64>   //! the generated ids, the prompt not echoed (generate_'s convention)
    drafted : int64
    accepted : int64
    rounds : int64
    gen_us : int64       //! the decode after the prompt's prefill
}

//! generate_'s speculative twin: prefill `prompt`, then `steps` ids drawn through `params` on the session's rng, a speculative
//! round (`mtp_spec_round`) after every drawn id, its accepted drafts committed in order. A sampled stream's rounds walk under
//! the process-wide acceptance (`set_mtp_accept`); under `exact` the stream is a seeded generate_'s token for token
def generate_mtp_sampled(t : Model; var s : Session; prompt : array<int64>; params : SamplingParams; steps : int64) : MtpSampledWalk {
    var none : array<int64>
    return <- generate_mtp_sampled(t, s, prompt, params, steps, none)
}

//! the same, the stream ending on the first id among `stops` (kept as its last id): a round's walk ends on a draft among them
def generate_mtp_sampled(t : Model; var s : Session; prompt : array<int64>; params : SamplingParams; steps : int64; var stops : array<int64>) : MtpSampledWalk {
    var w : MtpSampledWalk
    let np = long_length(prompt)
    return <- w if (steps <= 0l || np <= 0l)
    w.ids |> reserve(steps)
    let d0 = s.mtp_drafted
    let a0 = s.mtp_accepted
    var stop_row = -1l
    drafted_stream_(t, s, params, steps, stops, stop_row, w.rounds, $ {
        forward_prefill(t, s, prompt, np, 0l)
        s.n_past = np
        return np
    }) $(id, _piece) {
        w.ids |> push(id)
        return find_index(stops, id) < 0
    }
    w.gen_us = s.stat_gen_us
    w.drafted = s.mtp_drafted - d0
    w.accepted = s.mtp_accepted - a0
    return <- w
}

// ===== Generation stats =====

//! A summary of the most recent generate()/respond() call's timing. Times are seconds; rates tok/s.
struct Stats {
    n_prompt : int64 = 0l        // prompt tokens prefilled
    n_gen : int64 = 0l           // tokens generated
    ttft_s : double = 0.0lf      // time to first token (prefill + first forward)
    prefill_tps : double = 0.0lf // prompt tokens / prefill seconds
    gen_tps : double = 0.0lf     // generated tokens / generation seconds
}

//! Summarize the last generate()/respond() call from the session's timing counters.
def stats_(s : Session) : Stats {
    var r = Stats(n_prompt = s.stat_n_prefill, n_gen = s.stat_n_gen,
                  ttft_s = double(s.stat_ttft_us) / 1.0e6lf)
    if (s.stat_prefill_us > 0l) {
        r.prefill_tps = double(s.stat_n_prefill) * 1.0e6lf / double(s.stat_prefill_us)
    }
    if (s.stat_gen_us > 0l) {
        r.gen_tps = double(s.stat_n_gen) * 1.0e6lf / double(s.stat_gen_us)
    }
    return r
}

