options gen2
options persistent_heap   // + explicit deletes below: each test frees its model/session before the next loads, so multi-GB weights never accumulate in the process
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options _dasllama_internal = true

require daslib/cmp
require dastest/testing_boost public
require dasllama/dasllama   // nolint:STYLE030,LINT019 - the public facade — public-path tests exercise the API through it (engine + arch registrations + chat)
require dasllama/dasllama_common
require dasllama/dasllama_sampling
require daslib/random
require math
require _compares   // ids_equal: the seeded draws reproduce

// Phase-3 sampling API on hand-set logits. The model cells (`_sampling_cells.das`: the gemma-2 greedy oracle and seeded
// pair, the constrained sampler on tinyllama) run on their models' blocks, test_gpu_resident_gemma2_3.das and
// test_gpu_resident_llama.das.


// sample() only touches logits / sample_scratch / recent / rng, so a bare Session with hand-set
// logits exercises every cutoff and penalty without a model (and without JIT gating).
def private mk_sampler(n : int) : Session {
    var s = Session()
    s.logits |> resize(n)
    s.sample_scratch |> resize(n)
    set_seed(s, 12345)
    return <- s
}

class private RefuseOne : TokenConstraint {
    tok : int64
    def override admits(t : int64) : bool => t != tok
    def override commit(_t : int64) : void {}
}

def private set_logits(var s : Session; vals : array<float>) {
    for (i in range(length(vals))) {
        s.logits[i] = vals[i]
    }
}

[test(description = "On hand-set logits `sample` is argmax by default, top_p and min_p cut the expected tokens, presence and frequency penalties move the argmax and forget a token past their window, a nucleus is cut over what a constraint admits, repeat penalty is once per token and off at or below 0, and seeds reproduce")]
def test_sampler_units(t : T?) {   // nolint:STYLE038 — flat unit list, one t |> run cell per sampler knob
    t |> run("defaults are greedy argmax") @(t : T?) {
        var s = mk_sampler(4)
        set_logits(s, [0.5, 3.0, 1.0, 2.0])
        t |> equal(sample(s, SamplingParams()), 1l)
        delete s
    }
    t |> run("top_p cuts the tail to the dominant token") @(t : T?) {
        var s = mk_sampler(4)
        let params = SamplingParams(temp = 1.0, top_p = 0.5)
        for (_i in range(64)) {
            set_logits(s, [10.0, 1.0, 1.0, 1.0])
            t |> equal(sample(s, params), 0l)
        }
        delete s
    }
    t |> run("top_p keeps the top pair, drops the tail") @(t : T?) {
        var s = mk_sampler(4)
        let params = SamplingParams(temp = 1.0, top_p = 0.9)
        var seen0 = 0
        var seen1 = 0
        for (_i in range(256)) {
            set_logits(s, [5.0, 5.0, 0.0, -1.0])
            let id = sample(s, params)
            t |> success(id == 0l || id == 1l, "sampled inside the nucleus")
            if (id == 0l) {
                seen0++
            } elif (id == 1l) {
                seen1++
            }
        }
        t |> success(seen0 > 0 && seen1 > 0, "both nucleus tokens are reachable")
        delete s
    }
    t |> run("min_p drops tokens below the relative floor") @(t : T?) {
        var s = mk_sampler(3)
        let params = SamplingParams(temp = 1.0, min_p = 0.5)
        for (_i in range(128)) {
            set_logits(s, [5.0, 5.0, 0.0])
            t |> success(sample(s, params) != 2l, "below-floor token never sampled")
        }
        delete s
    }
    t |> run("presence penalty moves greedy off a recent token") @(t : T?) {
        var s = mk_sampler(8)
        s.recent |> push(3l)
        set_logits(s, [0.0, 0.0, 0.0, 2.0, 0.0, 0.0, 0.0, 1.5])
        t |> equal(sample(s, SamplingParams(presence_penalty = 1.0)), 7l)
        set_logits(s, [0.0, 0.0, 0.0, 2.0, 0.0, 0.0, 0.0, 1.5])
        t |> equal(sample(s, SamplingParams()), 3l)   // no penalty: greedy stays on the recent token
        delete s
    }
    t |> run("frequency penalty scales with occurrence count") @(t : T?) {
        var s = mk_sampler(8)
        let params = SamplingParams(frequency_penalty = 0.3)
        s.recent <- [3l, 3l, 3l]
        // 3 occurrences: 2.0 - 3 * 0.3 = 1.1 < 1.5 => argmax moves to 7
        set_logits(s, [0.0, 0.0, 0.0, 2.0, 0.0, 0.0, 0.0, 1.5])
        t |> equal(sample(s, params), 7l)
        // 1 occurrence: 2.0 - 0.3 = 1.7 > 1.5 => argmax stays on 3
        s.recent |> clear()
        s.recent |> push(3l)
        set_logits(s, [0.0, 0.0, 0.0, 2.0, 0.0, 0.0, 0.0, 1.5])
        t |> equal(sample(s, params), 3l)
        delete s
    }
    t |> run("a penalty forgets a token that left its window") @(t : T?) {
        var s = mk_sampler(128)
        s.recent <- [for (i in range64(65l)); i == 0l ? 3l : 40l + i]
        for (window, best in [SamplingParams().penalty_last_n, 65l], [3l, 7l]) {
            set_logits(s, [for (i in range(128)); i == 3 ? 2.0 : i == 7 ? 1.5 : 0.0])
            t |> equal(sample(s, SamplingParams(presence_penalty = 1.0, penalty_last_n = window)), best, "the last {window}")
        }
        delete s
    }
    t |> run("a nucleus and a min-p cut are made over what the constraint admits") @(t : T?) {
        var s = mk_sampler(8)
        var inscope refuses = TokenConstraintBox(constraint = new RefuseOne(tok = 5l))
        s.constrain = refuses.constraint
        for (_i in range(64)) {     // half the mass is 2's, 0.4 is 3's: a nucleus of 0.55 takes both, and 2 alone once 5 is out
            set_logits(s, [-20.0, -20.0, log(0.5), log(0.4), -20.0, log(0.1), -20.0, -20.0])
            t |> equal(sample(s, SamplingParams(temp = 1.0, top_p = 0.55)), 2l)
        }
        var threes = 0
        for (_i in range(2000)) {   // 5 is the largest and its cut takes 3 out; with 5 refused, 3 is one draw in five
            set_logits(s, [-20.0, -20.0, log(0.4), log(0.1), -20.0, log(0.5), -20.0, -20.0])
            threes += sample(s, SamplingParams(temp = 1.0, min_p = 0.22)) == 3l ? 1 : 0
        }
        t |> success(threes > 330 && threes < 470, "{threes} of 2000 draws, 400 expected")
        s.constrain = null
        delete s
    }
    t |> run("repeat penalty <= 0 is treated as off, not a divide-by-zero") @(t : T?) {
        var s = mk_sampler(8)
        s.recent |> push(3l)
        // additive-penalty clients send 0 meaning "off" — greedy must stay on the recent argmax
        set_logits(s, [0.0, 0.0, 0.0, 2.0, 0.0, 0.0, 0.0, 1.5])
        t |> equal(sample(s, SamplingParams(penalty = 0.0)), 3l)
        set_logits(s, [0.0, 0.0, 0.0, 2.0, 0.0, 0.0, 0.0, 1.5])
        t |> equal(sample(s, SamplingParams(penalty = -1.0)), 3l)
        delete s
    }
    t |> run("repetition penalty applies once per unique token (llama.cpp semantics)") @(t : T?) {
        var s = mk_sampler(8)
        s.recent <- [3l, 3l, 3l]
        // once: 3.0 / 1.5 = 2.0 > 1.5 => argmax stays on 3; per-occurrence (the old behavior)
        // would give 3.0 / 1.5^3 = 0.89 and move to 7
        set_logits(s, [0.0, 0.0, 0.0, 3.0, 0.0, 0.0, 0.0, 1.5])
        t |> equal(sample(s, SamplingParams(penalty = 1.5)), 3l)
        delete s
    }
    t |> run("seeded sampled draws reproduce") @(t : T?) {
        let params = SamplingParams(temp = 1.0, top_p = 0.95, min_p = 0.05, presence_penalty = 0.5)
        var a, b : array<int64>
        for (pass_idx in range(2)) {
            var s = mk_sampler(16)
            set_seed(s, 777)
            s.recent |> reserve(32)
            for (_i in range(32)) {
                for (i in range(16)) {
                    s.logits[i] = float(i % 5)
                }
                let id = sample(s, params)
                if (pass_idx == 0) {
                    a |> push(id)
                } else {
                    b |> push(id)
                }
                s.recent |> push(id)
            }
            delete s
        }
        t |> success(ids_equal(a, b) && length(a) == 32, "same seed => identical draws")
    }
}


let PARITY_VOCAB = 4096
let PARITY_ROWS = 512
let REF_MASKED_MASS = 1.0e-30   // above exp(-80) * inv_sum, below any survivor at this vocab

//! A seeded logits row; every other row is quantized to a 0.5 grid so ties at the k-th value and
//! at the nucleus cut occur by construction.
def private parity_row(trial : int) : array<float> {
    var rng = random_seed(9000 + trial)
    var row : array<float>
    row |> resize(PARITY_VOCAB)
    for (i in range(PARITY_VOCAB)) {
        let v = random_float(rng) * 20.0 - 10.0
        row[i] = (trial % 2 == 0) ? v : float(int(v * 2.0)) * 0.5
    }
    return <- row
}

//! The draw the reference makes on `row` under `seed`: `r` on the reference's own CDF, and its
//! distance to the nearest CDF boundary as a fraction of the surviving mass.
def private ref_draw_margin(seed : int; probs : array<float>; picked : int64) : float {
    var rng = random_seed(seed)
    var total = 0.0
    for (p in probs) {
        total += p
    }
    let r = random_float(rng) * total
    var cdf_lo = 0.0
    for (i in range64(picked)) {
        cdf_lo += probs[i]
    }
    let cdf_hi = cdf_lo + probs[picked]
    return min(r - cdf_lo, cdf_hi - r) / total
}

struct ParityCount {
    rows : int
    clear_rows : int         // draws further than PARITY_MARGIN from a CDF boundary
    wide_clear_rows : int    // the same count at a margin no draw can clear: the floor's control
    mismatches : int
}

let PARITY_MARGIN = 1.0e-5
let PARITY_WIDE_MARGIN = 0.5   // half the mass: no draw sits that far from both boundaries
let PROB_ABS = 1.0e-6
let PROB_REL = 1.0e-5

def private prob_within(got, want : float) : bool => abs(got - want) <= PROB_ABS + PROB_REL * want

[cold_path]   // a test driver over the sampler's entry
def private parity_sweep(t : T?; params : SamplingParams) : ParityCount {
    var pc : ParityCount
    // the tolerance's control: a probability poisoned by more than the bound must miss it
    t |> success(!prob_within(0.25 + 1.0e-4, 0.25), "a 1e-4 poison on a 0.25 probability misses the bound")
    for (trial in range(PARITY_ROWS)) {
        let seed = 100 + trial
        var inscope row <- parity_row(trial)
        var sf = mk_sampler(PARITY_VOCAB)
        var sr = mk_sampler(PARITY_VOCAB)
        set_logits(sf, row)
        set_logits(sr, row)
        set_seed(sf, seed)
        set_seed(sr, seed)
        let id_fast = sample(sf, params)
        let id_ref = sample_logits_row_reference(sr, params, sr.logits, 0l, int64(PARITY_VOCAB))
        // the survivor sets: the reference leaves a probability on every survivor; a token its
        // top-k masked keeps exp(-80) of the mass (the softmax clamp), a nucleus or min-p cut leaves 0
        var n_ref = 0
        for (i in range(PARITY_VOCAB)) {
            if (sr.logits[i] > REF_MASKED_MASS) {
                n_ref++
            }
        }
        var n_fast = 0
        var probs_ok = true
        var worst_gap = 0.0
        var worst_id = -1l
        for (c in sf.cand) {
            if (c.v > 0.0) {
                n_fast++
                let want = sr.logits[c.id]
                let gap = want <= REF_MASKED_MASS ? 1.0 : abs(c.v - want)
                if (gap > worst_gap) {
                    worst_gap = gap
                    worst_id = c.id
                }
                if (want <= REF_MASKED_MASS || !prob_within(c.v, want)) {
                    probs_ok = false
                    to_log(LOG_ERROR, "trial {trial} id {c.id}: fast {c.v} reference {want}\n")
                }
            }
        }
        t |> equal(n_fast, n_ref, "trial {trial}: survivor count")
        t |> success(probs_ok, "trial {trial}: survivor probabilities match the reference (worst gap {worst_gap} at id {worst_id})")
        t |> success(sf.rng == sr.rng, "trial {trial}: one draw on each path leaves the same RNG state")
        pc.rows++
        let margin = ref_draw_margin(seed, sr.logits, id_ref)
        if (margin > PARITY_WIDE_MARGIN) {
            pc.wide_clear_rows++
        }
        if (margin > PARITY_MARGIN) {
            pc.clear_rows++
            if (id_fast != id_ref) {
                pc.mismatches++
                to_log(LOG_ERROR, "trial {trial}: fast path drew {id_fast}, the reference {id_ref} (margin {margin})\n")
            }
        }
        delete sf
        delete sr
    }
    return pc
}

[test(description = "Over 512 seeded 4096-vocab rows, the candidate-list sampler keeps the vocab-wide reference's survivors with probabilities within 1e-6 abs plus 1e-5 rel and draws the same token on clear rows under four presets")]
def test_fast_path_parity(t : T?) {
    t |> run("the chat preset: temp 0.7, top-k 20, top-p 0.95") @(t : T?) {
        let pc = parity_sweep(t, SamplingParams(temp = 0.7, top_k = 20l, top_p = 0.95))
        t |> equal(pc.rows, PARITY_ROWS)
        t |> success(pc.clear_rows >= 500, "{pc.clear_rows} rows draw clear of a CDF boundary")
        t |> success(pc.wide_clear_rows < 500, "the floor's control: {pc.wide_clear_rows} rows clear a half-mass margin")
        t |> equal(pc.mismatches, 0, "the same token on every clear row")
    }
    t |> run("temp 1.0, top-k 40, top-p 0.9, min-p 0.05") @(t : T?) {
        let pc = parity_sweep(t, SamplingParams(temp = 1.0, top_k = 40l, top_p = 0.9, min_p = 0.05))
        t |> success(pc.clear_rows >= 500, "{pc.clear_rows} rows draw clear of a CDF boundary")
        t |> success(pc.wide_clear_rows < 500, "the floor's control: {pc.wide_clear_rows} rows clear a half-mass margin")
        t |> equal(pc.mismatches, 0, "the same token on every clear row")
    }
    t |> run("top-k alone keeps every survivor") @(t : T?) {
        let pc = parity_sweep(t, SamplingParams(temp = 0.8, top_k = 40l))
        t |> equal(pc.mismatches, 0, "the same token on every clear row")
    }
    t |> run("a sharp temperature with a wide min-p: the floor cuts survivors on both paths alike") @(t : T?) {
        // at temp 0.25 the rows' +-10 logits spread to +-40, so a 0.3 floor drops most of the top 40
        let pc = parity_sweep(t, SamplingParams(temp = 0.25, top_k = 40l, min_p = 0.3))
        t |> equal(pc.mismatches, 0, "the same token on every clear row")
    }
    t |> run("temperature 0 with a top-k set is the greedy argmax, not the candidate list") @(t : T?) {
        var s = mk_sampler(6)
        set_logits(s, [0.5, 3.0, 1.0, 2.0, 2.9, -1.0])
        t |> equal(sample(s, SamplingParams(temp = 0.0, top_k = 20l)), 1l)
        t |> equal(length(s.cand), 0, "the candidate list stays untouched under greedy")
        delete s
    }
}

[test(description = "With k+3 tied top logits every tied token is a candidate and drawn over 400 draws under top-k k, and a top-k past the fast cap takes the reference path with an empty candidate list")]
def test_fast_path_ties(t : T?) {
    t |> run("k+3 equal top logits all survive a top-k of k") @(t : T?) {
        let k = 20
        var s = mk_sampler(256)
        for (i in range(256)) {
            s.logits[i] = i < k + 3 ? 5.0 : -1.0 - float(i % 7)
        }
        let params = SamplingParams(temp = 1.0, top_k = int64(k))
        var seen : table<int64; void>
        for (draw in range(400)) {
            for (i in range(256)) {
                s.logits[i] = i < k + 3 ? 5.0 : -1.0 - float(i % 7)
            }
            let id = sample(s, params)
            t |> success(id < int64(k + 3), "draw {draw} lands inside the tie set")
            seen |> insert(id)
            if (draw == 0) {
                t |> equal(length(s.cand), k + 3, "every tied token is a candidate")
                for (c in s.cand) {
                    t |> success(c.v > 0.0, "candidate {c.id} keeps a probability")
                }
            }
        }
        t |> equal(length(seen), k + 3, "every tied token is drawn over 400 draws")
        delete s
    }
    t |> run("a top-k past the fast cap takes the reference path") @(t : T?) {
        var s = mk_sampler(2048)
        for (i in range(2048)) {
            s.logits[i] = float(i % 13)
        }
        let id = sample(s, SamplingParams(temp = 1.0, top_k = 1500l))
        t |> success(id >= 0l && id < 2048l, "a token was drawn")
        t |> equal(length(s.cand), 0, "the candidate list stays empty on the reference path")
        delete s
    }
}

def private kept_in(row : array<float>) : int {
    var n = 0
    for (p in row) {
        n++ if (p > 0.0)
    }
    return n
}

[test(description = "On flat rows of 248320 logits a nucleus over the whole row keeps the tokens a double-precision softmax puts inside it, give or take one")]
def test_nucleus_on_flat_rows(t : T?) {
    let vocab = 248320l
    for (trial in range(4)) {
        var rng = random_seed(700 + trial)
        var inscope row <- [for (_ in range64(vocab)); 14.0 - 14.0 * sqrt(random_float(rng)) - 0.001 * random_float(rng)]
        var inscope order := row
        sort(order) <| cmp_by(-_)
        var total = 0.0lf
        for (v in order) {
            total += exp(double(v) - double(order[0]))
        }
        var want = 0
        var mass = 0.0lf
        for (v in order) {
            break if (mass >= 0.8lf * total)
            mass += exp(double(v) - double(order[0]))
            want++
        }
        var s = mk_sampler(int(vocab))
        set_logits(s, row)
        set_seed(s, 1)
        sample(s, SamplingParams(temp = 1.0, top_p = 0.8))
        let got = kept_in(s.logits)
        t |> success(abs(got - want) <= 1, "trial {trial}: {got} tokens kept, {want} inside the nucleus")
        delete s
    }
}
