options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_sampler shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_math   // softmax, parallel_argmax
require dasllama/dasllama_gpu_tier   // SelLanding: the largest logits a device picked out of a row
require daslib/random
require daslib/sort_boost   // the top-k selection heap
require daslib/algorithm   // lower_bound: a candidate by id
require daslib/math_bits   // uint_bits_to_float: a landed header's max and denominator words
require math
require daslib/cmp

//! Sampling parameters. Defaults are greedy (temp = 0, all cutoffs/penalties off) — bit-identical
//! to argmax. Cutoff order: top-k on logits, then top-p and min-p on the softmaxed probabilities.
struct SamplingParams {
    temp : float = 0.0             // <= 0 => greedy argmax; otherwise softmax temperature
    top_k : int64 = 0l             // <= 0 or >= vocab => no top-k cutoff
    top_p : float = 1.0            // nucleus: keep the smallest prob mass >= top_p (>= 1 = off)
    min_p : float = 0.0            // drop tokens with prob < min_p * max prob (<= 0 = off)
    penalty : float = 1.0          // multiplicative repetition penalty over recent tokens (1 = none; <= 0 treated as none)
    presence_penalty : float = 0.0   // subtracted from the logit of every distinct token in the window
    frequency_penalty : float = 0.0  // subtracted per occurrence in the window (OpenAI semantics)
    penalty_last_n : int64 = 64l   // penalty window (most recent N generated tokens)
}

//! The token admission a constrained stream carries: `admits` asks whether a token may come next, `commit`
//! advances past the token the sampler emitted; null = unconstrained. A dead end (nothing admitted) returns -1
//! from the sampler with `SamplerState.constrain_dead` set; the mechanism is `ARCHITECTURE_ENGINE.md`'s sampler charter.
class TokenConstraint {
    def abstract admits(tok : int64) : bool
    def abstract commit(tok : int64) : void
    def admit_all(var ok : array<bool>) : void {
        //! `ok[tok]` = `admits(tok)` for the whole row, in one call: a constraint that can answer for every
        //! token at once overrides it
        for (flag, tok in ok, count()) {
            flag = admits(int64(tok))
        }
    }
}

//! The owner of a constraint: a request, then the stream that admits it. Freed with its holder, so no
//! holder's finalizer needs `unsafe` for the pointer; a `SamplerState` only borrows the pointer.
struct TokenConstraintBox {
    @do_not_delete constraint : TokenConstraint?
}

def finalize(var b : TokenConstraintBox) {
    unsafe {
        delete b.constraint
    }
}

//! One survivor of the sampler's top-k selection: the token and its logit, then its probability.
struct SampleCand {
    id : int64
    v : float
}

//! No penalty of any kind is armed: a repetition penalty at or below zero counts as off (zero would
//! inf/NaN the logits, and additive-penalty clients send it).
def penalties_off(p : SamplingParams) : bool {
    let rep = p.penalty > 0.0 && p.penalty != 1.0
    return !rep && p.presence_penalty == 0.0 && p.frequency_penalty == 0.0
}

//! A sampler that is a bare argmax: temperature at or below zero and no penalty - the only sampler
//! whose pick equals the raw argmax the greedy accept walk compares.
def sampler_is_argmax(p : SamplingParams) : bool => p.temp <= 0.0 && penalties_off(p)

//! What the next token is drawn from: a stream's logits, its recent tokens and its random state, with no model beside it.
struct SamplerState {
    logits : array<float>     // output logits (vocab_size)
    rng : int4                // sampling RNG state (random_seed)
    recent : array<int64>     // recently generated tokens, for the repetition penalty
    @do_not_delete constrain : TokenConstraint?   //! the stream's token admission (null = none); the stream owns it
    constrain_dead : bool     //! the last sample_ found no token the constraint admits and returned -1
    @scratch @exact_size cand : array<SampleCand>   //! the top-k sampler's candidate list, a reused buffer: the k largest logits (ties at the k-th kept), ascending by id after selection
    @scratch @exact_size cand_full : array<SampleCand>   //! a constrained draw's copy of the candidates' logits: the draw runs unconstrained first, and a refused pick refilters from this copy
    @scratch @exact_size admitted : array<bool>   //! a constrained pick's whole-row answer: the tokens the constraint admits
    sample_scratch : array<float>  // vocab-sized scratch for the reference sampler (top-k off)
    @scratch sel_ask_ids : array<int64>  //! the recent ids the last selection ask listed, in the order their logits land ([[sel_ask_row]])
}

//! The candidates a constrained draw probes before it walks the whole vocabulary.
let CONSTRAINED_PROBE_K = 256l

//! The widest top-k the candidate-list sampler serves; a wider (or absent) top-k takes the
//! vocab-wide reference path - under a constraint it takes the candidate list at this cap instead,
//! since a refused pick probes every candidate.
let SAMPLE_TOPK_FAST_CAP = SEL_K

//! whether the top-k of `params` takes the candidate list
def topk_listed(params : SamplingParams; vocab : int64) : bool =>
    params.top_k > 0l && params.top_k < vocab && params.top_k <= SAMPLE_TOPK_FAST_CAP

//! the nucleus selection's first width and the widest before the whole row is taken: a flat row past the cap pays one more pass
let NUCLEUS_SELECT_K = 64l

let NUCLEUS_SELECT_CAP = 4096l

//! whether `id` occurs in `s.recent[pstart .. k)`
def private recent_has_before(s : SamplerState; pstart, k : int; id : int64) : bool {
    for (j in range(pstart, k)) {
        return true if (s.recent[j] == id)
    }
    return false
}

//! the penalized ids of the last `penalty_last_n` of `s.recent`, each once with its count in that window: `blk(id, count)`
def each_penalized(s : SamplerState; params : SamplingParams; blk : block<(id : int64; cnt : int) : void>) {
    let n = length(s.recent)
    let win = int(params.penalty_last_n)
    let pstart = n > win ? n - win : 0
    for (k in range(pstart, n)) {
        let id = s.recent[k]
        continue if (recent_has_before(s, pstart, k, id))
        var cnt = 1
        for (j in range(k + 1, n)) {
            if (s.recent[j] == id) {
                cnt++
            }
        }
        blk |> invoke(id, cnt)
    }
}

//! logit `v` of a token seen `cnt` times in the window under `params`: multiplicative, then presence + frequency * count
def penalized(params : SamplingParams; v : float; cnt : int) : float {
    var r = v
    if (params.penalty > 0.0 && params.penalty != 1.0) {
        r = r > 0.0 ? r / params.penalty : r * params.penalty
    }
    return r - (params.presence_penalty + params.frequency_penalty * float(cnt))
}

//! penalties over the last `penalty_last_n` of `s.recent` onto the row at `off` in `row`
def apply_penalties(s : SamplerState; params : SamplingParams; var row : array<float>; off : int64) {
    return if (penalties_off(params))
    each_penalized(s, params) $(id : int64; cnt : int) {
        row[off + id] = penalized(params, row[off + id], cnt)
    }
}

// the first candidate the constraint admits, in logit order, committed; -1 when it admits none
def private first_admitted(var s : SamplerState) : int64 {
    sort(s.cand) $(x, y : SampleCand) : bool { return cand_precedes(x, y) }
    for (c in s.cand) {
        if (s.constrain->admits(c.id)) {
            s.constrain->commit(c.id)
            return c.id
        }
    }
    return -1l
}

// the best admitted token of the row: the argmax when it passes, else the row's k largest in logit order,
// else the largest logit among every token the constraint admits, asked in one call (the lowest id of a
// tie; the row is read, not written); the winner is committed. -1 and `constrain_dead` when nothing is admitted.
def constrained_pick(var s : SamplerState; vocab : int64) : int64 {
    let best = parallel_argmax(s.logits, vocab)
    if (s.constrain->admits(best)) {
        s.constrain->commit(best)
        return best
    }
    select_top_k(s, s.logits, 0l, vocab, min(CONSTRAINED_PROBE_K, vocab))
    let near = first_admitted(s)
    if (near >= 0l) {
        return near
    }
    s.admitted |> reserve(vocab)
    s.admitted |> resize_no_init(vocab)   // admit_all writes every entry
    s.constrain->admit_all(s.admitted)
    var far = -1l
    for (flag, i in s.admitted, count()) {
        if (flag && (far < 0l || s.logits[i] > s.logits[far])) {
            far = int64(i)
        }
    }
    if (far < 0l) {
        s.constrain_dead = true
    } else {
        s.constrain->commit(far)
    }
    return far
}

def cand_precedes(x, y : SampleCand) : bool => x.v > y.v   // the heap's root is the smallest survivor

//! the index of `id` in `s.cand` (id ascending), -1 where it holds none
def cand_index(s : SamplerState; id : int64) : int {
    let at = lower_bound(s.cand, id) $(c : SampleCand const -&; v : int64) : bool { return c.id < v }
    return at < length(s.cand) && s.cand[at].id == id ? at : -1
}

//! the `k`-th largest `v` over `s.cand` (`s.cand_full` the sorted copy afterwards)
def cand_kth(var s : SamplerState; k : int) : float {
    s.cand_full |> reserve(length(s.cand))
    s.cand_full |> resize(length(s.cand))
    for (c, i in s.cand, count()) {
        s.cand_full[i] = c
    }
    sort(s.cand_full) $(x, y : SampleCand) : bool { return cand_precedes(x, y) }
    return s.cand_full[min(k, length(s.cand_full)) - 1].v
}

//! `s.cand` narrowed in place to the entries at or above `kth` (ties kept), its order kept
def keep_cands_from(var s : SamplerState; kth : float) {
    var kept = 0
    for (c in s.cand) {
        if (c.v >= kth) {
            s.cand[kept] = c
            kept++
        }
    }
    s.cand |> reserve(kept)
    s.cand |> resize(kept)
}

//! every `s.cand` entry under `thr` cut to 0
def cut_cands_under(var s : SamplerState; thr : float) {
    for (c in s.cand) {
        if (c.v < thr) {
            c.v = 0.0
        }
    }
}

//! the min-p floor over `s.cand` (probabilities in `v`): `min_p` of the largest
def cand_min_p_thr(s : SamplerState; min_p : float) : float {
    var maxp = 0.0
    for (c in s.cand) {
        maxp = max(maxp, c.v)
    }
    return min(min_p, 1.0) * maxp
}

//! Fill `s.cand` with every id whose logit is >= the k-th largest in the row, ascending by id
//! (ties at the k-th value all survive, as the reference's `< kth` mask keeps them).
def select_top_k(var s : SamplerState; row : array<float>; off, vocab, k : int64) {
    s.cand |> clear()
    for (i in range64(vocab)) {
        let v = row[off + i]
        if (long_length(s.cand) < k) {
            s.cand |> push(SampleCand(id = i, v = v))
            push_heap(s.cand) $(x, y : SampleCand) : bool { return cand_precedes(x, y) }
        } elif (v > s.cand[0].v) {
            pop_heap(s.cand) $(x, y : SampleCand) : bool { return cand_precedes(x, y) }
            s.cand[length(s.cand) - 1] = SampleCand(id = i, v = v)
            push_heap(s.cand) $(x, y : SampleCand) : bool { return cand_precedes(x, y) }
        }
    }
    let kth = s.cand[0].v
    s.cand |> clear()
    for (i in range64(vocab)) {
        if (row[off + i] >= kth) {
            s.cand |> push(SampleCand(id = i, v = row[off + i]))
        }
    }
}

//! Temperature, softmax, the nucleus and min-p cuts and one draw over `s.cand` (logits in `v` on
//! entry, probabilities on exit); the same arithmetic as the reference over the survivors alone.
def sample_candidates(var s : SamplerState; params : SamplingParams) : int64 {
    cut_candidates(s, params)
    return draw_candidates(s)
}

//! one draw over `n` weights `w(i)` (a cut entry at 0), the cdf walked in index order: the index the draw crosses at, else the last positive
def cdf_draw(var s : SamplerState; n : int64; w : block<(i : int64) : float>) : int64 {
    var total = 0.0
    for (i in range64(n)) {
        total += w |> invoke(i)
    }
    let r = random_float(s.rng) * total
    var cdf = 0.0
    var last = 0l
    for (i in range64(n)) {
        let wi = w |> invoke(i)
        continue if (wi <= 0.0)
        last = i
        cdf += wi
        return i if (r < cdf)
    }
    return last
}

//! one draw over `s.cand`'s surviving mass (probabilities in `v`, a cut token at 0)
def draw_candidates(var s : SamplerState) : int64 {
    let at = cdf_draw(s, long_length(s.cand)) $(i : int64) : float { return s.cand[i].v }
    return s.cand[at].id
}

//! the probability the nucleus of `s.cand` (sorted largest first) is cut at: its mass reaches `target` there; below zero = it never
//! does. For probabilities of a whole vocabulary, which add up in double
def cand_nucleus_cut(s : SamplerState; target : double) : float {
    var mass = 0.0lf
    for (c in s.cand) {
        mass += double(c.v)
        return c.v if (mass >= target)
    }
    return -1.0
}

//! ... and for a top-k's own, in single precision: a device that draws from one (`sel_draw_serves`) adds them up the same way
def private cand_nucleus_cut(s : SamplerState; target : float) : float {
    var mass = 0.0
    for (c in s.cand) {
        mass += c.v
        return c.v if (mass >= target)
    }
    return -1.0
}

//! the cuts over `s.cand` with no draw: temperature, softmax, the nucleus and min-p (logits in `v` on entry, probabilities on
//! exit, a cut token at 0)
def cut_candidates(var s : SamplerState; params : SamplingParams) {
    let inv = 1.0 / params.temp
    var mx = -1.0e30
    for (c in s.cand) {
        c.v *= inv
        mx = max(mx, c.v)
    }
    var sum = 0.0
    for (c in s.cand) {
        c.v = exp(max(c.v - mx, -80.0))
        sum += c.v
    }
    let inv_sum = 1.0 / sum
    for (c in s.cand) {
        c.v *= inv_sum
    }
    if (params.top_p < 1.0) {
        sort(s.cand) $(x, y : SampleCand) : bool { return cand_precedes(x, y) }
        cut_cands_under(s, cand_nucleus_cut(s, max(params.top_p, 0.0)))
        sort(s.cand) <| cmp_by(_.id)
    }
    if (params.min_p > 0.0) {
        cut_cands_under(s, cand_min_p_thr(s, params.min_p))
    }
}

//! The vocab-wide sampler: temperature over the row, top-k as k max passes, softmax over the row,
//! the nucleus cut over a sorted copy, min-p, and a CDF walk over the row. Serves a top-k the
//! candidate list does not (off, or past SAMPLE_TOPK_FAST_CAP) and is the fast path's oracle.
def sample_logits_row_reference(var s : SamplerState; params : SamplingParams; var row : array<float>; off, vocab : int64) : int64 {
    if (params.temp <= 0.0) {
        var mi = 0l
        for (i in range64(1l, vocab)) {
            if (row[off + i] > row[off + mi]) {
                mi = i
            }
        }
        return mi
    }
    cut_row_reference(s, params, row, off, vocab)
    return draw_row_reference(s, row, off, vocab)
}

//! one draw over the row's surviving mass (probabilities in the row, a cut token at 0): the cuts zero probabilities without
//! renormalizing, and the cdf accumulates in `total`'s order, so the walk always lands on a surviving token
def draw_row_reference(var s : SamplerState; row : array<float>; off, vocab : int64) : int64
    => cdf_draw(s, vocab) $(i : int64) : float { return row[off + i] }

//! [[cand_nucleus_cut]] of a whole row, read off its largest `k` probabilities (ties kept, sorted; `k` doubling from
//! NUCLEUS_SELECT_K while their mass falls short, the whole row past NUCLEUS_SELECT_CAP): every probability outside the set
//! sits under the k-th, so the cut found is the sorted row's own
def private nucleus_cut(var s : SamplerState; row : array<float>; off, vocab : int64; target : double) : float {
    var k = min(NUCLEUS_SELECT_K, vocab)
    while (true) {
        select_top_k(s, row, off, vocab, k)
        sort(s.cand) $(x, y : SampleCand) : bool { return cand_precedes(x, y) }
        let cut = cand_nucleus_cut(s, target)
        return cut if (cut >= 0.0 || k >= vocab)
        k = min(k * 2l, k >= NUCLEUS_SELECT_CAP ? vocab : NUCLEUS_SELECT_CAP)
    }
    return 0.0
}

//! what the row's probabilities add up to: one, but for what the softmax's single-precision sum loses over a whole vocabulary
def private row_mass(row : array<float>; off, vocab : int64) : double {
    var mass = 0.0lf
    unsafe {
        let p = addr<float const?>(row[off])
        var i = 0l
        while (i + 4l <= vocab) {
            mass += double(p[i] + p[i + 1l] + p[i + 2l] + p[i + 3l])
            i += 4l
        }
        while (i < vocab) {
            mass += double(p[i])
            i++
        }
    }
    return mass
}

//! the vocab-wide cuts with no draw (a temperature above zero): the row's logits become its probabilities, a cut token at 0
def cut_row_reference(var s : SamplerState; params : SamplingParams; var row : array<float>; off, vocab : int64) {
    let inv = 1.0 / params.temp
    for (i in range64(vocab)) {
        row[off + i] *= inv
    }
    if (params.top_k > 0l && params.top_k < vocab) {
        for (i in range64(vocab)) {
            s.sample_scratch[i] = row[off + i]
        }
        var kth = -1.0e30
        for (_j in range64(params.top_k)) {
            var mx = -1.0e30
            var mi = 0l
            for (i in range64(vocab)) {
                if (s.sample_scratch[i] > mx) {
                    mx = s.sample_scratch[i]
                    mi = i
                }
            }
            kth = mx
            s.sample_scratch[mi] = -1.0e30
        }
        for (i in range64(vocab)) {
            if (row[off + i] < kth) {
                row[off + i] = -1.0e30
            }
        }
    }
    softmax(unsafe(addr(row[off])), vocab)
    if (params.top_p < 1.0) {
        let cut = nucleus_cut(s, row, off, vocab, double(max(params.top_p, 0.0)) * row_mass(row, off, vocab))
        for (i in range64(vocab)) {
            if (row[off + i] < cut) {
                row[off + i] = 0.0
            }
        }
    }
    if (params.min_p > 0.0) {
        var maxp = 0.0
        for (i in range64(vocab)) {
            maxp = max(maxp, row[off + i])
        }
        let thr = min(params.min_p, 1.0) * maxp
        for (i in range64(vocab)) {
            if (row[off + i] < thr) {
                row[off + i] = 0.0
            }
        }
    }
}

//! One token off the `vocab`-wide logits row at `off` in `row`, which is the sampler's scratch afterwards. A top-k within
//! SAMPLE_TOPK_FAST_CAP runs every cut and the draw over its k survivors alone.
def sample_row(var s : SamplerState; params : SamplingParams; var row : array<float>; off, vocab : int64) : int64 {
    apply_penalties(s, params, row, off)
    if (s.constrain != null && params.temp > 0.0 && off == 0l) {
        //! a constrained draw over the k largest logits (a wider or absent top-k reads as the cap). With no nucleus or min-p cut the
        //! draw goes first and a refused pick redraws over the admitted candidates - rejection sampling, the filtered draw's own
        //! distribution at one probe a token; a cut must see the admitted set alone, so under one every candidate is probed first
        let k = params.top_k > 0l ? min(params.top_k, SAMPLE_TOPK_FAST_CAP) : SAMPLE_TOPK_FAST_CAP
        select_top_k(s, row, off, vocab, min(k, vocab))
        let no_cut = params.top_p >= 1.0 && params.min_p <= 0.0
        var first = -1l
        if (no_cut) {
            s.cand_full |> reserve(length(s.cand))
            s.cand_full |> resize(length(s.cand))
            for (c, i in s.cand, count()) {
                s.cand_full[i] = c
            }
            first = sample_candidates(s, params)
            if (s.constrain->admits(first)) {
                s.constrain->commit(first)
                return first
            }
        }
        var kept = 0
        for (c in no_cut ? s.cand_full : s.cand) {
            if (c.id != first && s.constrain->admits(c.id)) {
                s.cand[kept] = c
                kept++
            }
        }
        if (kept == 0) {
            return constrained_pick(s, vocab)
        }
        s.cand |> reserve(kept)   // the list only shrinks here; the reserve is the exact-size contract's
        s.cand |> resize(kept)
        let tok = sample_candidates(s, params)
        s.constrain->commit(tok)
        return tok
    }
    if (params.temp > 0.0 && topk_listed(params, vocab)) {
        select_top_k(s, row, off, vocab, params.top_k)
        return sample_candidates(s, params)
    }
    return sample_logits_row_reference(s, params, row, off, vocab)
}

//! the penalized argmax of `s.logits`, or the best token the constraint admits
def sample_greedy(var s : SamplerState; params : SamplingParams) : int64 {
    let vocab = long_length(s.logits)
    apply_penalties(s, params, s.logits, 0l)
    return s.constrain != null ? constrained_pick(s, vocab) : parallel_argmax(s.logits, vocab)
}

//! The next token from `s.logits`, which it consumes; -1 with `constrain_dead` where the constraint admits none.
[hot_path]   // once per generated token
def sample_next(var s : SamplerState; params : SamplingParams) : int64 =>
    params.temp <= 0.0 ? sample_greedy(s, params) : sample_row(s, params, s.logits, 0l, long_length(s.logits))

var private g_sel_on = true
var private g_sel_served = 0l

//! Whether a sampled stream's device step asks for the selection in place of its rows ([[sel_serves]]); on by default
def set_select_landing(on : bool) {
    g_sel_on = on
    to_log(LOG_INFO, "dasLLAMA: set_select_landing({on}) - a sampled stream's device step {on ? "asks for the selection in place of its rows where the sampler can read it (a greedy stream, a constrained one and a wide penalty window land the rows regardless)" : "lands its rows"}\n")
}

def get_select_landing() : bool => g_sel_on

//! How many rows were drawn or judged off a landed selection in this process (a cell's served witness)
def sel_served() : int64 => g_sel_served

//! whether a device may land the selection of a row `s` is drawn from in the row's place, `extra` ids beside the recent window in its ask
[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#logits-selection-landing")]
def sel_serves(s : SamplerState; params : SamplingParams; extra : int64) : bool {
    return false if (!g_sel_on || s.constrain != null || params.temp <= 0.0)   // at temperature zero a penalized argmax reads the row whole
    if (!penalties_off(params)) {
        return false if ((params.penalty > 0.0 && params.penalty < 1.0) || params.presence_penalty < 0.0 || params.frequency_penalty < 0.0
                || params.penalty_last_n + extra > SEL_RECENT)
    }
    return true
}

//! whether the cuts of `params` can leave survivors alone to draw from: a top-k the landing holds, or without one a nucleus or a min-p
[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#logits-selection-landing")]
def sel_confined(params : SamplingParams; vocab : int64) : bool =>
    params.top_k > 0l ? topk_listed(params, vocab) : params.top_p < 1.0 || params.min_p > 0.0

//! whether a device can make the host's own draw from the largest logits it picked out: a temperature and a top-k they hold, no penalty
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE_PICK.md#sampled-chain")]
def sel_draw_serves(params : SamplingParams; vocab : int64) : bool =>
    params.temp > 0.0 && penalties_off(params) && topk_listed(params, vocab)

//! The ask of row `r` of those at `asks`, `SEL_WORDS` a row: the temperature and, under a penalty, the recent window's ids with `extra[0 .. nextra)`,
//! each once
def sel_ask_row(var s : SamplerState; params : SamplingParams; extra : array<int64>; nextra : int64; var asks : void?; r : int64) {
    s.sel_ask_ids |> clear()
    if (!penalties_off(params)) {
        each_penalized(s, params) $(id, _) {
            s.sel_ask_ids |> push(id)
        }
        for (k in range64(nextra)) {
            s.sel_ask_ids |> push(extra[k]) if (find_index(s.sel_ask_ids, extra[k]) < 0)
        }
    }
    verify(long_length(s.sel_ask_ids) <= SEL_RECENT, "dasLLAMA: the selection ask lists more recent ids than a row holds - sel_serves gates the window; engine bug")
    unsafe {
        var words = reinterpret<uint?>(asks) + r * SEL_WORDS
        words[SEL_ASK_TEMP] = float_bits_to_uint(params.temp)
        words[SEL_ASK_COUNT] = uint(length(s.sel_ask_ids))
        for (id, j in s.sel_ask_ids, count()) {
            words[SEL_ASK_IDS + int64(j)] = uint(id)
        }
    }
}

//! The least part of a row's denominator the penalties may leave. The device's sum is good to about a millionth, and what is left of it
//! is off by as much of the whole
let private DEN_LEFT = 1.0 / 64.0

//! the landing's row `r` into `s.cand`, id ascending, the recent window's penalties applied; out: the row's floor (its smallest landed
//! logit, over every unlanded one), max and denominator at the temperature, corrected for every penalized id, 0 = next to nothing is left
//! of it; false where the row overflowed its slots, the denominator is no positive number or a penalized id has no landed logit
def private landed_cands(var s : SamplerState; params : SamplingParams; l : SelLanding; r : int64; var floor, mx, den : float&) : bool {
    unsafe {
        return false if (l.hdr[r * SEL_HDR + SEL_HDR_OVERFLOW] != 0u)
        let n = int64(l.hdr[r * SEL_HDR + SEL_HDR_COUNT])
        mx = uint_bits_to_float(l.hdr[r * SEL_HDR + SEL_HDR_MAX])
        den = uint_bits_to_float(l.hdr[r * SEL_HDR + SEL_HDR_DEN])
        return false if (!(den > 0.0) || !is_finite(den))
        s.cand |> clear()
        s.cand |> reserve(n)
        floor = 3.0e38
        for (j in range64(n)) {
            let v = l.vals[r * l.cap + j]
            floor = min(floor, v)
            s.cand |> push(SampleCand(id = int64(l.ids[r * l.cap + j]), v = v))
        }
    }
    sort(s.cand) <| cmp_by(_.id)
    return true if (penalties_off(params))
    let inv = 1.0 / params.temp
    var every_landed = true
    var left = double(den)
    each_penalized(s, params) $(id : int64; cnt : int) {
        return if (!every_landed)
        let at = find_index(s.sel_ask_ids, id)
        if (at < 0) {
            every_landed = false
            return
        }
        let raw = unsafe(l.rec[r * l.recent_cap + int64(at)])
        let v = penalized(params, raw, cnt)
        let ci = cand_index(s, id)
        if (ci < 0 && v > floor) {   // a penalty lifted an unlanded token past the landing's floor: it could be drawn, and only the row holds it
            every_landed = false
            return
        }
        left += double(exp(max((v - mx) * inv, -80.0))) - double(exp(max((raw - mx) * inv, -80.0)))
        if (ci >= 0) {
            s.cand[ci].v = v
        }
    }
    den = left >= double(den * DEN_LEFT) ? float(left) : 0.0
    return every_landed
}

//! the candidate-list path over the landing: `s.cand` narrowed to the top-k largest penalized logits (ties kept), then the
//! candidate cuts; false where the k-th fell under the landing's floor - an unlanded logit could outrank it
def private landed_topk(var s : SamplerState; params : SamplingParams; floor : float) : bool {
    let kth = cand_kth(s, int(params.top_k))
    return false if (kth < floor)
    keep_cands_from(s, kth)
    cut_candidates(s, params)
    return true
}

//! the vocab-wide path over the landing: the survivors' probabilities under the row's denominator, then the nucleus and min-p cuts,
//! every unlanded token known cut since its probability sits under the floor's; false where a cut's boundary reaches under the
//! floor's probability, the nucleus is not reached inside the landing or the penalties left no denominator
def private landed_cut(var s : SamplerState; params : SamplingParams; floor, mx, den : float) : bool {
    return false if (den <= 0.0)
    let inv = 1.0 / params.temp
    let inv_den = 1.0 / den
    for (c in s.cand) {
        c.v = exp(max((c.v - mx) * inv, -80.0)) * inv_den
    }
    let pbase = exp(max((floor - mx) * inv, -80.0)) * inv_den
    if (params.top_p < 1.0) {
        sort(s.cand) $(x, y : SampleCand) : bool { return cand_precedes(x, y) }
        let cut = cand_nucleus_cut(s, double(max(params.top_p, 0.0)))
        return false if (cut < 0.0 || cut < pbase)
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

//! row `r` of the landing `l` into `s.cand` as the cuts of `params` leave it, probabilities in `v`, id ascending: `draw_candidates`
//! draws from it as the whole row would; false where the survivors do not settle the cuts, and the whole row has to land
[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#logits-selection-landing")]
def landed_row(var s : SamplerState; params : SamplingParams; l : SelLanding; r, vocab : int64) : bool {
    return false if (!sel_confined(params, vocab))
    var floor = 0.0
    var mx = 0.0
    var den = 0.0
    return false if (!landed_cands(s, params, l, r, floor, mx, den))
    let served = params.top_k > 0l ? landed_topk(s, params, floor) : landed_cut(s, params, floor, mx, den)
    if (served) {
        g_sel_served++
    }
    return served
}
