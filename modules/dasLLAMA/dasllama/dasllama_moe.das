options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_moe shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_common
require dasllama/dasllama_math
require dasllama/dasllama_gpu_math
require dasllama/dasllama_par
require dasllama/dasllama_convert   // the q8_0/q8_k row quantizers the expert dispatch feeds
require dasllama/dasllama_env       // the g_env_* knob globals ([EnvConfig] declarations; ENVIRONMENT.md is generated from them)
require math
require daslib/cmp

// MoE expert routing and dispatch: the top-k router, the per-expert FFN accumulation, the shared
// expert, and the two opt-in decode instruments (cross-token expert reuse, GPU heat pinning).
// forward() never names any of this - the block kernels reach it through moe_ffn_core, and the
// whole-model driver's host-served experts through moe_routed_sum_k and the pick tape's rows helpers -
// which is why the whole subsystem lifts out of the hub without a hook.

// ===== cross-token expert reuse instrument (decode) =====
// DASLLAMA_EXPERT_REUSE=1 arms per-layer recording of decode expert picks — the data gate for
// the hot-expert decode cache (only cross-token reuse pays; per-token streaming loses).

let private REUSE_CAPS = fixed_array(8l, 16l, 32l, 64l)   // simulated per-layer LRU capacities
let private REUSE_WINS = fixed_array(2l, 4l, 8l)   //! consecutive-token windows whose distinct experts are counted: a k+1-row verify's rows
let private REUSE_RING = 8l

struct private ReuseLayer {
    @scratch freq : array<int64>    // per-expert pick count (static-pinning oracle input)
    @scratch prev : array<int64>    // previous token's picks
    prevn : int64
    @scratch lru : array<int64>     // the simulated LRU lists, flattened at cap-sum offsets
    lrun : int64[4]
    hits : int64[4]
    consec : int64         // picks already picked at the previous token
    accesses : int64
    tokens : int64
    @scratch ring : array<int64>    //! the last REUSE_RING tokens' picks, k a token, a circular slot a token
    ringn : int64
    win_distinct : int64[3]   //! distinct experts summed over every full window of REUSE_WINS tokens
    win_n : int64[3]
}

var private g_reuse_on = -1
var private g_reuse : array<ReuseLayer>

[cold_path]   // one-time env resolution; the accessor is a global test after the first call
def private load_expert_reuse() {
    g_reuse_on = g_env_engine.expert_reuse ? 1 : 0
}

def private expert_reuse_armed() : bool {
    if (g_reuse_on < 0) {
        load_expert_reuse()
    }
    return g_reuse_on == 1
}

//! Arm/disarm the reuse counter programmatically (benches; the env is for probes/servers).
def set_expert_reuse(on : bool) {
    g_reuse_on = on ? 1 : 0
}

[cold_path]   // opt-in bookkeeping behind expert_reuse_armed
def private expert_reuse_note(l : int64; idx : array<int64>; k, ne : int64) {
    let li = int(l)
    if (length(g_reuse) <= li) {
        g_reuse |> resize(li + 1)
    }
    var r & = unsafe(g_reuse[li])
    if (length(r.freq) < int(ne)) {
        r.freq |> resize(ne)
        r.lru |> resize(120)   // sum of REUSE_CAPS
        r.prev |> resize(k)
    }
    for (j in range64(k)) {
        let id = idx[j]
        r.freq[id]++
        r.accesses++
        for (p in range64(r.prevn)) {
            if (r.prev[p] == id) {
                r.consec++
                break
            }
        }
        var base = 0l
        for (ci in range(4)) {
            let cap = REUSE_CAPS[ci]
            var found = -1l
            for (p in range64(r.lrun[ci])) {
                if (r.lru[base + p] == id) {
                    found = p
                    break
                }
            }
            if (found >= 0l) {
                r.hits[ci]++
            } else {
                if (r.lrun[ci] < cap) {
                    r.lrun[ci]++
                }
                found = r.lrun[ci] - 1l   // lands most-recent; the true LRU tail falls off when full
            }
            var p = found
            while (p > 0l) {
                r.lru[base + p] = r.lru[base + p - 1l]
                p--
            }
            r.lru[base] = id
            base += cap
        }
    }
    for (j in range64(k)) {
        r.prev[j] = idx[j]
    }
    r.prevn = k
    r.tokens++
    reuse_note_windows(r, idx, k)
}

//! the token's picks into the layer's ring, then every full window's distinct count (a verify of w rows reads the union)
[cold_path]
def private reuse_note_windows(var r : ReuseLayer; idx : array<int64>; k : int64) {
    if (length(r.ring) < int(REUSE_RING * k)) {
        r.ring |> resize(REUSE_RING * k)
    }
    let slot = (r.tokens - 1l) % REUSE_RING
    for (j in range64(k)) {
        r.ring[slot * k + j] = idx[j]
    }
    r.ringn = min(r.ringn + 1l, REUSE_RING)
    for (wi in range(3)) {
        let w = REUSE_WINS[wi]
        continue if (r.ringn < w)
        var distinct = 0l
        for (a in range64(w * k)) {   //! the last w tokens' picks: an id counts where no earlier pick in the window is it
            let ta = (slot + REUSE_RING - a / k) % REUSE_RING
            let id = r.ring[ta * k + a % k]
            var seen = false
            for (b in range64(a)) {
                let tb = (slot + REUSE_RING - b / k) % REUSE_RING
                if (r.ring[tb * k + b % k] == id) {
                    seen = true
                    break
                }
            }
            if (!seen) {
                distinct++
            }
        }
        r.win_distinct[wi] += distinct
        r.win_n[wi]++
    }
}

//! Print the decode expert-reuse report accumulated under ``DASLLAMA_EXPERT_REUSE=1``: per layer
//! (``verbose`` only), simulated LRU hit rates at capacities 8/16/32/64, static top-C frequency
//! coverage (the whole-run pinning oracle), and consecutive-token overlap.
def expert_reuse_report(verbose : bool = true) {
    var nl = 0
    for (r in g_reuse) {
        if (r.accesses > 0l) {
            nl++
        }
    }
    var sum_hits, sum_cov : int64[4]
    var sum_win_distinct, sum_win_n : int64[3]
    var kk = 0l
    var sum_consec = 0l
    var sum_acc = 0l
    var toks = 0l
    for (li in range(length(g_reuse))) {
        var r & = unsafe(g_reuse[li])
        if (r.accesses == 0l) {
            continue
        }
        toks = max(toks, r.tokens)
        // static top-C coverage: sort a frequency copy descending, prefix-sum at each capacity
        var inscope f := r.freq
        f |> sort() <| cmp_by(-_)
        var cov : int64[4]
        var acc = 0l
        var fi = 0
        for (ci in range(4)) {
            while (int64(fi) < min(REUSE_CAPS[ci], long_length(f))) {
                acc += f[fi]
                fi++
            }
            cov[ci] = acc
            sum_cov[ci] += acc
        }
        delete f
        let a = double(r.accesses)
        let ltag = li < 10 ? "L0" : "L"
        if (verbose) {
            to_log(LOG_INFO, "{ltag}{li} lru {double(r.hits[0]) * 100.0lf / a:.1f}/{double(r.hits[1]) * 100.0lf / a:.1f}/{double(r.hits[2]) * 100.0lf / a:.1f}/{double(r.hits[3]) * 100.0lf / a:.1f}%  top {double(cov[0]) * 100.0lf / a:.1f}/{double(cov[1]) * 100.0lf / a:.1f}/{double(cov[2]) * 100.0lf / a:.1f}/{double(cov[3]) * 100.0lf / a:.1f}%  consec {double(r.consec) * 100.0lf / a:.1f}%\n")
        }
        for (ci in range(4)) {
            sum_hits[ci] += r.hits[ci]
        }
        for (wi in range(3)) {
            sum_win_distinct[wi] += r.win_distinct[wi]
            sum_win_n[wi] += r.win_n[wi]
        }
        kk = r.prevn
        sum_consec += r.consec
        sum_acc += r.accesses
    }
    if (sum_acc == 0l) {
        to_log(LOG_INFO, "expert-reuse: no data (DASLLAMA_EXPERT_REUSE=1 not set, or no decode ran)\n")
        return
    }
    let a = double(sum_acc)
    to_log(LOG_INFO, "MEAN lru {double(sum_hits[0]) * 100.0lf / a:.1f}/{double(sum_hits[1]) * 100.0lf / a:.1f}/{double(sum_hits[2]) * 100.0lf / a:.1f}/{double(sum_hits[3]) * 100.0lf / a:.1f}%  top {double(sum_cov[0]) * 100.0lf / a:.1f}/{double(sum_cov[1]) * 100.0lf / a:.1f}/{double(sum_cov[2]) * 100.0lf / a:.1f}/{double(sum_cov[3]) * 100.0lf / a:.1f}%  consec {double(sum_consec) * 100.0lf / a:.1f}%  (caps {REUSE_CAPS[0]}/{REUSE_CAPS[1]}/{REUSE_CAPS[2]}/{REUSE_CAPS[3]}, tokens {toks}, layers-with-data {nl})\n")
    for (wi in range(3)) {   //! a verify of w rows reads the union of their experts: the distinct count against w * k slots
        continue if (sum_win_n[wi] == 0l)
        let d = double(sum_win_distinct[wi]) / double(sum_win_n[wi])
        let slots = double(REUSE_WINS[wi] * kk)
        to_log(LOG_INFO, "window {REUSE_WINS[wi]} rows: {d:.2f} distinct experts of {REUSE_WINS[wi] * kk} slots ({d * 100.0lf / slots:.1f}%, {d / double(kk):.2f} steps' worth)\n")
    }
    // the transfer-budget view: cache misses per token per layer at each capacity
    let tl = double(sum_acc) / (toks > 0l ? double(toks) : 1.0lf)
    to_log(LOG_INFO, "miss/tok/layer lru {(a - double(sum_hits[0])) / a * tl / double(nl > 0 ? nl : 1):.2f}/{(a - double(sum_hits[1])) / a * tl / double(nl > 0 ? nl : 1):.2f}/{(a - double(sum_hits[2])) / a * tl / double(nl > 0 ? nl : 1):.2f}/{(a - double(sum_hits[3])) / a * tl / double(nl > 0 ? nl : 1):.2f}\n")
}

//! Drop all accumulated expert-reuse data (phase separation in probes).
def expert_reuse_reset() {
    delete g_reuse
}

// Can the routed mx4 experts run as the fused 2-stage chain? Q8 pre-quant, mx4 expert planes,
// team mode + a backend mx4 rows core, 32-divisible spans — the fused_ffn_ok contract at MoE shape.
def private fused_moe_ok(t : Model) : bool {
    let c = t.config
    return (g_fused_decode && t.quant == QuantMode.q8 && t.experts_mx4
        && c.n_ff_exp % 32l == 0l && c.dim % 32l == 0l
        && get_jobque_team_mode() && kernel_backend_has_mx4_rows()
        && lanes_for_work(2l * c.n_expert_used * c.dim * c.n_ff_exp, g_gemv_lane_cap) > 1)
}

// Fused MoE expert chain: ONE team rendezvous runs [gate+up rows + bias + act + requant] ->
// [down rows + bias + weighted reduce] over all k routed experts. Bit-identical to the groupn
// sequence — same rows cores, same dot->bias->act element order, stage 1 reduces in slot order.
def private moe_experts_chain(t : Model; var s : Session; l : int64) { // nolint:STYLE038 — one fused per-expert pass: gather, GEMV and accumulate share hoisted row pointers across the whole walk
    let c = t.config
    let dim = c.dim
    let ne = c.n_expert
    let k = c.n_expert_used
    let nfe = c.n_ff_exp
    let ege = dim * nfe
    let biased = c.moe_exps_bias
    let ts_chain = prof_ticks()
    let mxrows = mx4_rows_fn()
    let is_gelu = c.ffn_act == FfnAct.gelu
    let is_oai = c.ffn_act == FfnAct.swiglu_oai
    let vec = g_act_vec
    let w1o = t.we1_offs[l]
    let w3o = t.we3_offs[l]
    let w2o = t.we2_offs[l]
    let web1o = t.web1_off
    let web3o = t.web3_off
    let web2o = t.web2_off
    let ng0 = nfe / 32l
    let ngrp0 = int(k * ng0)
    let ngrp1 = int(dim / 32l)
    let n0 = chain_stage_chunks(ngrp0, int(k * nfe), 2l * k * dim * nfe)
    let n1 = chain_stage_chunks(ngrp1, int(dim), k * nfe * dim)
    s.chain_stages |> resize(2)
    s.chain_stages[0] = int3(0, ngrp0, n0)
    s.chain_stages[1] = int3(0, ngrp1, n1)
    count_parallel_dispatch(min(n0, ngrp0) + min(n1, ngrp1))
    unsafe {
        var accp = addr(s.moe_acc[0])
        var gup = addr(s.moe_gu[0])
        var gu2p = addr(s.moe_gu2[0])
        var dnp = addr(s.moe_dn[0])
        var dqp = addr(s.moe_dq[0])
        var dsp = addr(s.moe_ds[0])
        let xqp = addr<int8 const?>(s.moe_xq[0])
        let xsp = addr<float const?>(s.moe_xs[0])
        let wnb = addr<uint8 const?>(t.mxq[0])
        let web = addr<uint8 const?>(t.mxs[0])
        let fbp = biased ? addr<float const?>(t.fblob[0]) : null
        let idxp = addr<int64 const?>(s.moe_idx[0])
        let wvp = addr<float const?>(s.moe_w[0])
        team_parallel_stages(s.chain_stages) <| @(stage : int; jb : int; je : int) {   // nolint:PERF026,LINT019 — dispatch-API lambda capture, see attention_chain_decode; consumed only by the chains anchored in blocks/ple
            unsafe {
                if (stage == 0) {
                    // gate+up rows of expert j, then bias -> act -> requant on exactly these rows
                    var g = int64(jb)
                    while (g < int64(je)) {
                        let j = g / ng0
                        let gEnd = min(int64(je) - j * ng0, ng0)
                        let r0 = (g % ng0) * 32l
                        let r1 = gEnd * 32l
                        let base = idxp[j] * ege
                        let w1 = w1o + base
                        let w3 = w3o + base
                        invoke(mxrows, gup + j * nfe, wnb + w1 / 2l, web + w1 / 32l, xqp, xsp, dim, r0, r1)
                        invoke(mxrows, gu2p + j * nfe, wnb + w3 / 2l, web + w3 / 32l, xqp, xsp, dim, r0, r1)
                        if (biased) {
                            let e = l * ne + idxp[j]
                            add_inplace(gup + j * nfe + r0, fbp + web1o + e * nfe + r0, r1 - r0)
                            add_inplace(gu2p + j * nfe + r0, fbp + web3o + e * nfe + r0, r1 - r0)
                        }
                        if (vec) {
                            if (is_gelu) {
                                geglu4(gup + j * nfe + r0, gu2p + j * nfe + r0, r1 - r0)
                            } elif (is_oai) {
                                swiglu_oai4(gup + j * nfe + r0, gu2p + j * nfe + r0, r1 - r0)
                            } else {
                                swiglu4(gup + j * nfe + r0, gu2p + j * nfe + r0, r1 - r0)
                            }
                        } else {
                            if (is_gelu) {
                                geglu(gup + j * nfe + r0, gu2p + j * nfe + r0, r1 - r0)
                            } elif (is_oai) {
                                swiglu_oai(gup + j * nfe + r0, gu2p + j * nfe + r0, r1 - r0)
                            } else {
                                swiglu(gup + j * nfe + r0, gu2p + j * nfe + r0, r1 - r0)
                            }
                        }
                        quantize_q8_0_into_ptr(gup + j * nfe + r0, r1 - r0, dqp, dsp, j * nfe + r0, (j * nfe + r0) / 32l)
                        g = j * ng0 + gEnd
                    }
                } else {
                    // every expert's down rows for this dim span, then the weighted sum in slot order
                    let r0 = int64(jb) * 32l
                    let r1 = int64(je) * 32l
                    for (j in range64(k)) {
                        let w2 = w2o + idxp[j] * ege
                        invoke(mxrows, dnp + j * dim, wnb + w2 / 2l, web + w2 / 32l, dqp + j * nfe, dsp + j * nfe / 32l, nfe, r0, r1)
                        if (biased) {
                            add_inplace(dnp + j * dim + r0, fbp + web2o + (l * ne + idxp[j]) * dim + r0, r1 - r0)
                        }
                    }
                    for (j in range64(k)) {
                        axpy(accp + r0, dnp + j * dim + r0, wvp[j], r1 - r0)
                    }
                }
            }
        }
    }
    prof_add("moe_chain", ts_chain)
}

// Routed experts, given the pre-normed input in s.xb and the top-k selection in s.moe_idx/s.moe_w:
//! a routed expert stack's format on layer l off its per-kind tags: the native-MXFP4 planes carry no per-tensor tag (the loader keeps
//! `experts_mx4`), so the format is mx4 for every routed stack of such a model
def public expert_fmt(t : Model; tags : array<KqFmt>; l : int64) : KqFmt => t.experts_mx4 ? KqFmt.mx4 : fmt_at(tags, l)

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def moe_trace_row(s : Session; l, k, dim : int64) {
    return if (!g_env_gpu.gpu_prof)
    var xb_l1 = 0.0
    var acc_l1 = 0.0
    for (i in range64(dim)) {
        xb_l1 += abs(s.xb[i])
        acc_l1 += abs(s.moe_acc[i])
    }
    to_log(LOG_INFO, "moe_k l={l} s={intptr(unsafe(addr(s)))} k={k} e0={s.moe_idx[0]} w0={s.moe_w[0]} xb={xb_l1} acc={acc_l1}\n")   // nolint:PERF026,PERF028,LINT019 - DASLLAMA_GPU_PROF-gated trace; the hot path reaches it only through the resident driver's compile
}

// s.moe_acc = Σ_j w_j · FFN_e_j(xb). Shared by qwen2moe/gpt-oss (via moe_ffn_core) and gemma4
// (which folds its per-expert down scale into s.moe_w first).
def moe_experts_apply(t : Model; var s : Session; l : int64) {
    trace_tag(TRACE_TAG_MOE)
    let c = t.config
    let dim = c.dim
    let ne = c.n_expert
    let k = c.n_expert_used
    if (expert_reuse_armed()) {
        expert_reuse_note(l, s.moe_idx, k, ne)
    }
    for (i in range64(dim)) {
        s.moe_acc[i] = 0.0
    }
    let pre_q8 = t.quant == QuantMode.q8
    let layer_kq = pre_q8 && moe_layer_kq(t, l)
    if (pre_q8) {
        moe_quant_feed(t, s, l, layer_kq)
    }
    let nfe = c.n_ff_exp
    let ege = dim * nfe
    if (pre_q8) {
        // fused-dispatch form: bit-exact vs the per-expert loop, but 3 fork/joins instead of 3k
        let ts_gu = prof_ticks()
        let biased = c.moe_exps_bias   // gpt-oss: each expert's biases fold into the workers' stores
        let f1 = fmt_at(t.we1_fmt, l)
        let f2 = fmt_at(t.we2_fmt, l)
        let f3 = fmt_at(t.we3_fmt, l)
        var moe_chained = false   // the fused chain reduces inline: the axpy tail must skip
        if (t.experts_mx4 && !kq_sb(f1) && f1 != KqFmt.q51 && !kq_sb(f3) && f3 != KqFmt.q51
                && !kq_sb(f2) && f2 != KqFmt.q51 && fused_moe_ok(t)) {
            // fused mx4 expert chain: 3 groupn fork/joins collapse to ONE team rendezvous
            moe_experts_chain(t, s, l)
            moe_chained = true
        } else {
            moe_routed_plain(t, s, l, k, biased, ts_gu)
        }
        if (!moe_chained) {
            moe_routed_reduce(s, k, dim)
        }
    } else {
        // fp32 reference path: the per-expert loop
        for (j in range64(k)) {
            let e = l * ne + s.moe_idx[j]
            let base = s.moe_idx[j] * ege
            let ts_gu = prof_ticks()
            mm(s.hb, t, t.we1_offs[l] + base, s.xb, s.xq, s.xs, dim, nfe)
            mm(s.hb2, t, t.we3_offs[l] + base, s.xb, s.xq, s.xs, dim, nfe)
            if (c.moe_exps_bias) {  // gpt-oss: this expert's gate/up biases before the activation
                add_bias(s.hb, 0l, t.fblob, t.web1_off + e * nfe, nfe)
                add_bias(s.hb2, 0l, t.fblob, t.web3_off + e * nfe, nfe)
            }
            prof_add("mm_moe", ts_gu)
            let ts_act = prof_ticks()
            gate_batch(s.hb, s.hb2, c.ffn_act, nfe, 1l)
            prof_add("act", ts_act)
            let ts_down = prof_ticks()
            mm(s.xb2, t, t.we2_offs[l] + base, s.hb, s.xq, s.xs, nfe, dim)
            if (c.moe_exps_bias) {  // ... and its down bias, added before the routed weight scales it
                add_bias(s.xb2, 0l, t.fblob, t.web2_off + e * dim, dim)
            }
            prof_add("mm_moe_dn", ts_down)
            let ts_red = prof_ticks()
            axpy(unsafe(addr(s.moe_acc[0])), unsafe(addr(s.xb2[0])), s.moe_w[j], dim)
            prof_add("moe_reduce", ts_red)
        }
    }
    moe_trace_row(s, l, k, dim)
}

//! s.xb quantized once into the dedicated moe_xq / moe_xs, which the down requant does not clobber: a q8 shared expert downstream reads that Q8_0 image
def moe_quant_feed(t : Model; var s : Session; l : int64; layer_kq : bool) {
    let c = t.config
    let ts_rq = prof_ticks()
    let k1 = kq_sb(fmt_at(t.we1_fmt, l))
    if (layer_kq && k1 != kq_sb(fmt_at(t.we3_fmt, l))) {   //! a gate and up of two activation forms: both images (the device chain feeds each its own)
        quantize_q8_k_into(s.xb, c.dim, s.kxq, s.kxs, s.kxbs, 0l, 0l, 0l)
        quantize_q8_0_into(s.xb, c.dim, s.moe_xq, s.moe_xs, 0l, 0l)
    } elif (layer_kq && k1) {
        quantize_q8_k_into(s.xb, c.dim, s.kxq, s.kxs, s.kxbs, 0l, 0l, 0l)
        if (c.n_ff_shexp > 0l && !c.moe_dense_shexp) {
            quantize_q8_0_into(s.xb, c.dim, s.moe_xq, s.moe_xs, 0l, 0l)
        }
    } else {
        quantize_q8_0_into(s.xb, c.dim, s.moe_xq, s.moe_xs, 0l, 0l)
    }
    prof_add("mm_requant", ts_rq)
}

//! the plain q8 routed chain over the first `k` picks of s.moe_idx into s.moe_dn's k rows; `ts_gu` opened the `mm_moe` bucket
def private moe_routed_plain(t : Model; var s : Session; l, k : int64; biased : bool; ts_gu : int64) {
    let c = t.config
    let dim = c.dim
    let ne = c.n_expert
    let nfe = c.n_ff_exp
    let ege = dim * nfe
    let f1 = fmt_at(t.we1_fmt, l)
    let f2 = fmt_at(t.we2_fmt, l)
    let f3 = fmt_at(t.we3_fmt, l)
    for (j in range64(k)) {
        let e = l * ne + s.moe_idx[j]
        s.moe_offs[j * 2l] = t.we1_offs[l] + s.moe_idx[j] * ege
        s.moe_offs[j * 2l + 1l] = 0l   // gates share the single hoisted xb image
        s.moe_boffs[j] = t.web1_off + e * nfe
    }
    mm_at_f_groupn(s.moe_gu, t, f1, s.moe_offs, s.moe_boffs, biased, k, s.moe_xq, s.moe_xs, s.kxq, s.kxs, s.kxbs, dim, nfe)
    for (j in range64(k)) {
        let e = l * ne + s.moe_idx[j]
        s.moe_offs[j * 2l] = t.we3_offs[l] + s.moe_idx[j] * ege
        s.moe_offs[j * 2l + 1l] = 0l   // ups read the same hoisted xb image (explicit, not inherited from the gate pass)
        s.moe_boffs[j] = t.web3_off + e * nfe
    }
    mm_at_f_groupn(s.moe_gu2, t, f3, s.moe_offs, s.moe_boffs, biased, k, s.moe_xq, s.moe_xs, s.kxq, s.kxs, s.kxbs, dim, nfe)
    prof_add("mm_moe", ts_gu)
    let ts_act = prof_ticks()
    gate_batch(s.moe_gu, s.moe_gu2, c.ffn_act, nfe, k)
    prof_add("act", ts_act)
    requant_rows_f(f2, s.moe_gu, nfe, k, s.moe_dq, s.moe_ds, s.moe_dbs)   // books mm_requant
    let ts_down = prof_ticks()
    for (j in range64(k)) {
        let e = l * ne + s.moe_idx[j]
        s.moe_offs[j * 2l] = t.we2_offs[l] + s.moe_idx[j] * ege
        s.moe_offs[j * 2l + 1l] = j * nfe   // each down reads its own requantized row
        s.moe_boffs[j] = t.web2_off + e * dim   // down bias added before the routed weight scales it
    }
    mm_at_f_groupn(s.moe_dn, t, f2, s.moe_offs, s.moe_boffs, biased, k, s.moe_dq, s.moe_ds, s.moe_dq, s.moe_ds, s.moe_dbs, nfe, dim)
    prof_add("mm_moe_dn", ts_down)
}

//! s.moe_acc += the k down rows under their routing weights, in slot order - the sum is bit-identical to the per-expert loop's
def moe_routed_reduce(var s : Session; k, dim : int64) {
    let ts_red = prof_ticks()
    for (j in range64(k)) {
        axpy(unsafe(addr(s.moe_acc[0])), unsafe(addr(s.moe_dn[j * dim])), s.moe_w[j], dim)
    }
    prof_add("moe_reduce", ts_red)
}

//! The routed experts' sum alone, on the CPU, for a driver that holds every other plane of the layer: the row in s.xb and
//! the picks in s.moe_idx / s.moe_w (a q8 model, the plain chain - no heat split, no device stacks) into
//! s.moe_acc = sum_j w_j FFN_e_j(xb). The reuse instrument counts these picks as it counts the CPU forward's.
def moe_routed_sum(t : Model; var s : Session; l : int64) {
    moe_routed_note(t, s, l)
    moe_routed_sum_k(t, s, l, t.config.n_expert_used)
}

//! the reuse instrument's count of the layer's picks in s.moe_idx, for a driver that then splits them
def moe_routed_note(t : Model; s : Session; l : int64) {
    if (expert_reuse_armed()) {
        expert_reuse_note(l, s.moe_idx, t.config.n_expert_used, t.config.n_expert)
    }
}

//! `moe_routed_sum` over the first `k` picks of s.moe_idx / s.moe_w alone - the picks a driver left to the host, packed to the
//! front; none leaves s.moe_acc zero
def moe_routed_sum_k(t : Model; var s : Session; l, k : int64) {
    assert(t.quant == QuantMode.q8, "moe_routed_sum_k: the routed chain wants the q8 serving mode")
    let c = t.config
    for (i in range64(c.dim)) {
        s.moe_acc[i] = 0.0
    }
    return if (k == 0l)
    moe_quant_feed(t, s, l, moe_layer_kq(t, l))
    moe_routed_plain(t, s, l, k, c.moe_exps_bias, prof_ticks())
    moe_routed_reduce(s, k, c.dim)
    moe_trace_row(s, l, k, c.dim)
}

// MoE FFN core (qwen2moe / gpt-oss): router logits on the rmsnormed activation in s.xb -> softmax /
// sigmoid select -> routed experts (moe_experts_apply) -> optional sigmoid-gated shared expert.
// Leaves the combined output in s.moe_acc; callers add the post-norm / residual / layer-out scale.
def moe_ffn_core(t : Model; var s : Session; l : int64) {
    let c = t.config
    let dim = c.dim
    let ne = c.n_expert
    trace_tag(TRACE_TAG_ROUTE)   // decode router GEMV — without this it rides the stale attn tag in traces
    let ts_route = prof_ticks()
    mm_fblob(s.moe_logits, t, t.router_off + l * ne * dim, s.xb, dim, ne)
    if (c.moe_router_bias) {
        add_bias(s.moe_logits, 0l, t.fblob, t.router_b_off + l * ne, ne)
    }
    var ebp : float const?
    if (c.moe_exp_probs) {
        ebp = unsafe(addr<float const?>(t.fblob[t.exp_probs_off + l * ne]))
    }
    moe_select(c, unsafe(addr(s.moe_logits[0])), s.moe_idx, s.moe_w, 0l, ebp)
    prof_add("moe_route", ts_route)
    moe_experts_apply(t, s, l)
    if (c.n_ff_shexp > 0l) {
        moe_shexp_cpu(t, s, l)
    }
}

//! layer `l`'s shared expert on the CPU onto `s.moe_acc`, gated by a sigmoid scalar from its per-layer gate vector (glm4moe: ungated, g = 1)
def private moe_shexp_cpu(t : Model; var s : Session; l : int64) {
    let c = t.config
    let dim = c.dim
    let nsh = c.n_ff_shexp
    let she = dim * nsh
    let ts_sh = prof_ticks()
    trace_tag(TRACE_TAG_SHEXP)
    let g = c.moe_shexp_gated ? moe_shexp_gate(t, l, unsafe(addr(s.xb[0]))) : 1.0
    if (shexp_tagged(t, l)) {
        let p1 = shexp_plane(t, l, 1)
        let p3 = shexp_plane(t, l, 3)
        let p2 = shexp_plane(t, l, 2)
        mm_f(s.hb, t, p1.f, p1.off, s.xb, s.xq, s.xs, s.xbs, dim, nsh)
        mm_f(s.hb2, t, p3.f, p3.off, s.xb, s.xq, s.xs, s.xbs, dim, nsh)
        gate_batch(s.hb, s.hb2, c.ffn_act, nsh, 1l)
        mm_f(s.xb2, t, p2.f, p2.off, s.hb, s.xq, s.xs, s.xbs, nsh, dim)
    } elif (t.quant == QuantMode.q8) {
        // shexp gate+up share the hoisted xb quants: one region-list dispatch, act on the halves
        s.ffn_offs[0] = t.wsh1_off + l * she
        s.ffn_offs[1] = 0l
        s.ffn_offs[2] = t.wsh3_off + l * she
        s.ffn_offs[3] = 0l
        mm_at_q8_groupn(s.ffn_gu, t, s.ffn_offs, 2l, s.moe_xq, s.moe_xs, dim, nsh)
        unsafe {
            gate_batch(addr(s.ffn_gu[0]), addr < float const? >(s.ffn_gu[nsh]), c.ffn_act, nsh, 1l)
        }
        quantize_q8_0_into(s.ffn_gu, nsh, s.xq, s.xs, 0l, 0l)
        mm_at_q8_pre(s.xb2, t, t.wsh2_off + l * she, s.xq, s.xs, nsh, dim)
    } else {
        mm(s.hb, t, t.wsh1_off + l * she, s.xb, s.xq, s.xs, dim, nsh)
        mm(s.hb2, t, t.wsh3_off + l * she, s.xb, s.xq, s.xs, dim, nsh)
        gate_batch(s.hb, s.hb2, c.ffn_act, nsh, 1l)
        mm(s.xb2, t, t.wsh2_off + l * she, s.hb, s.xq, s.xs, nsh, dim)
    }
    axpy(unsafe(addr(s.moe_acc[0])), unsafe(addr(s.xb2[0])), g, dim)
    prof_add("mm_shexp", ts_sh)
}

let private MOE_TAPE_RESERVE = 65_536l   //! picks reserved at arming: past 128 steps of a 48-layer top-10 model before the tape grows

//! the decode pick tape's state (`moe_pick_tape`)
enum MoePickTape {
    off
    record
    replay
}

var private g_moe_tape_mode = MoePickTape.off
var private g_moe_tape : array<int64>   //! the picks of every decode select in call order, k a select
var private g_moe_tape_pos = 0l
var private g_moe_tape_stride = 1l
var private g_moe_tape_seen = 0l   //! the replay's selects
var private g_moe_tape_miss = 0l   //! ... and the picks its own top-k would have made that the tape did not carry
var private @scratch g_moe_tape_own : array<int64>
var private @scratch g_moe_tape_w : array<float>
var private @scratch g_moe_tape_lg : array<float>

//! The decode pick tape, a parity instrument: `record` takes every decode select's picks in call order, `replay` pins a
//! recorded tape and counts the row's own picks it did not carry, `off` stops
[arch(at="../ARCHITECTURE_ENGINE_MECHANISMS.md#moe-pick-tape")]
def moe_pick_tape(mode : MoePickTape) {
    g_moe_tape_mode = mode
    g_moe_tape_pos = 0l
    g_moe_tape_stride = 1l
    g_moe_tape_seen = 0l
    g_moe_tape_miss = 0l
    if (mode == MoePickTape.record) {
        g_moe_tape |> clear()
        g_moe_tape |> reserve(MOE_TAPE_RESERVE)
    }
}

[arch(at="../ARCHITECTURE_ENGINE_MECHANISMS.md#moe-pick-tape")]
def moe_pick_tape_lane(first, stride, k : int64) {
    g_moe_tape_mode = MoePickTape.replay
    g_moe_tape_pos = first * k
    g_moe_tape_stride = stride
    g_moe_tape_seen = 0l
    g_moe_tape_miss = 0l
}

//! the replay's selects so far, and the own picks the tape did not carry
def moe_pick_tape_stats() : tuple<seen : int64; miss : int64> => (seen = g_moe_tape_seen, miss = g_moe_tape_miss)

//! the tape as recorded so far, copied out - a dump carries it to another process's replay ([[moe_pick_tape_replay_from]])
def moe_pick_tape_picks() : array<int64> => <- clone_to_move(g_moe_tape)

[arch(at="../ARCHITECTURE_ENGINE_MECHANISMS.md#moe-pick-tape")]
def moe_pick_tape_replay_from(picks : array<int64>) {
    g_moe_tape |> clear()
    g_moe_tape |> push_from(picks)
    moe_pick_tape(MoePickTape.replay)
}

//! the tape's mode, and a lane replay's stride (1 outside a lane)
def moe_pick_tape_mode() : tuple<mode : MoePickTape; stride : int64> => (mode = g_moe_tape_mode, stride = g_moe_tape_stride)

//! the rows' taped picks under a replay, null otherwise
[arch(at="../ARCHITECTURE_ENGINE_MECHANISMS.md#moe-pick-tape")]
def moe_pick_tape_rows_begin(npos, k : int64) : int64 const? {
    if (g_moe_tape_mode != MoePickTape.replay) {
        return null
    }
    if (g_moe_tape_pos + npos * k > long_length(g_moe_tape)) {
        panic("moe_pick_tape: the pick tape ran out - the replaying arm selects more rows than the recorded one")
    }
    return unsafe(addr<int64 const?>(g_moe_tape[g_moe_tape_pos]))
}

//! whether expert `e` is among the `k` picks
def private picks_have(picks : int64 const?; k, e : int64) : bool {
    for (i in range64(k)) {
        return true if (unsafe(picks[i]) == e)
    }
    return false
}

//! a row's logits masked to its taped picks: every other expert reads -1e30 before the row's own select
def moe_pick_tape_mask_row(var lg : float?; ne, k : int64; picks : int64 const?) {
    for (e in range64(ne)) {
        if (!picks_have(picks, k, e)) {
            unsafe(lg[e]) = -1.0e30
        }
    }
}

def moe_pick_tape_rows_done(idx_b : array<int64>; npos, k : int64) {
    if (g_moe_tape_mode == MoePickTape.record) {
        for (j in range64(npos * k)) {
            g_moe_tape |> push(idx_b[j])   // nolint:PERF026,LINT019 — the tape records only under a parity cell; its arming reserved the run
        }
    } elif (g_moe_tape_mode == MoePickTape.replay) {
        g_moe_tape_pos += npos * k * g_moe_tape_stride
        g_moe_tape_seen += npos
    }
}

//! the decode replay is the rows form over one row, plus the count of the row's own picks the tape did not carry
def private moe_select_replay(c : Config; var lg : float?; var idx : array<int64>; var w : array<float>; bias : float const?) {
    let ne = c.n_expert
    let k = c.n_expert_used
    let picks = moe_pick_tape_rows_begin(1l, k)
    g_moe_tape_lg |> grow_resize(ne)
    g_moe_tape_own |> grow_resize(k)
    g_moe_tape_w |> grow_resize(k)
    unsafe {
        memcpy(addr<void?>(g_moe_tape_lg[0]), reinterpret<void const?>(lg), ne * 4l)
        moe_select_core(c.moe_gate, ne, k, c.norm_topk_prob, c.expert_weights_scale, addr(g_moe_tape_lg[0]), addr(g_moe_tape_own[0]), addr(g_moe_tape_w[0]), 0l, bias)
        for (j in range64(k)) {
            g_moe_tape_miss += picks_have(picks, k, g_moe_tape_own[j]) ? 0l : 1l
        }
        moe_pick_tape_mask_row(lg, ne, k, picks)
        moe_select_core(c.moe_gate, ne, k, c.norm_topk_prob, c.expert_weights_scale, lg, addr(idx[0]), addr(w[0]), 0l, bias)
    }
    moe_pick_tape_rows_done(idx, 1l, k)
}

// Config/Session-facing wrapper over the pointer core; off is 0 for decode, p*k for grouped prefill.
def moe_select(c : Config; var lg : float?; var idx : array<int64>; var w : array<float>; off : int64; bias : float const? = null) {
    if (g_moe_tape_mode == MoePickTape.replay && off == 0l) {
        moe_select_replay(c, lg, idx, w, bias)
        return
    }
    unsafe {
        moe_select_core(c.moe_gate, c.n_expert, c.n_expert_used, c.norm_topk_prob, c.expert_weights_scale,
            lg, addr(idx[0]), addr(w[0]), off, bias)
    }
    if (g_moe_tape_mode == MoePickTape.record && off == 0l) {
        moe_pick_tape_rows_done(idx, 1l, c.n_expert_used)
    }
}

// pointer core — the threaded prefill router runs this in fork workers (scalars + raw pointers
// only; Config/Session stay on the caller). `bias` (exp_probs_b, DeepSeek-V3/glm4moe) skews the
// top-k PICK only — the stored weights stay the unbiased probs.
def moe_select_core(gate : MoeGate; ne, k : int64; norm_topk : bool; wscale : float; // nolint:STYLE037,STYLE038 — gate variant x bias x renorm are flat arms over one logit row, coupled through the running top-k state
                    var lg : float?; var idx : int64?; var w : float?; off : int64;
                    bias : float const? = null) {
    unsafe {   // the whole body indexes the logit-row pointer (in-place gate + top-k knockout)
    // probs — softmax_weight routes on the RAW biased logits, softmaxes only the selected top-k after
    if (gate == MoeGate.sigmoid) {
        var i = 0l
        while (i + 4l <= ne) {
            let e = exp4(clamp(-float4(lg[i], lg[i + 1l], lg[i + 2l], lg[i + 3l]), EXP4_LO, EXP4_HI))
            lg[i] = 1.0 / (1.0 + e.x)
            lg[i + 1l] = 1.0 / (1.0 + e.y)
            lg[i + 2l] = 1.0 / (1.0 + e.z)
            lg[i + 3l] = 1.0 / (1.0 + e.w)
            i += 4l
        }
        while (i < ne) {
            lg[i] = 1.0 / (1.0 + exp(clamp(-lg[i], -80.0, 80.0)))
            i++
        }
    } elif (gate == MoeGate.softmax) {
        var mx = lg[0]
        for (i in range64(ne)) {
            mx = max(mx, lg[i])
        }
        let m4 = float4(mx, mx, mx, mx)
        var sum4 = float4(0.0)
        var i = 0l
        while (i + 4l <= ne) {
            let e = exp4(max(float4(lg[i], lg[i + 1l], lg[i + 2l], lg[i + 3l]) - m4, EXP4_LO))
            lg[i] = e.x
            lg[i + 1l] = e.y
            lg[i + 2l] = e.z
            lg[i + 3l] = e.w
            sum4 += e
            i += 4l
        }
        var sum = sum4.x + sum4.y + sum4.z + sum4.w
        while (i < ne) {
            let e = exp(max(lg[i] - mx, -80.0))
            lg[i] = e
            sum += e
            i++
        }
        for (j in range64(ne)) {
            lg[j] /= sum
        }
    }
    // top-k by score, winner knocked out with -FLT_MAX; with a bias the pick compares lg[i]+bias[i] but stores UNBIASED lg[best]
    if (bias == null) {
        for (j in range64(k)) {
            var best = 0l
            for (i in range64(ne)) {
                if (lg[i] > lg[best]) {
                    best = i
                }
            }
            idx[off + j] = best
            w[off + j] = lg[best]
            lg[best] = -FLT_MAX
        }
    } else {
        for (j in range64(k)) {
            var best = 0l
            var bs = -FLT_MAX
            for (i in range64(ne)) {
                if (lg[i] == -FLT_MAX) {   // knocked out — a huge/inf file bias must not resurrect it
                    continue
                }
                let sc = lg[i] + bias[i]
                if (sc > bs) {
                    best = i
                    bs = sc
                }
            }
            idx[off + j] = best
            w[off + j] = lg[best]
            lg[best] = -FLT_MAX
        }
    }
    if (gate == MoeGate.softmax_weight) {  // gpt-oss: softmax over just the selected k logits
        softmax(w + off, k)
    }
    if (norm_topk) {   // renormalize the selected weights to sum 1 (the sum clamps at f16-min)
        var ws = 0.0
        for (j in range64(k)) {
            ws += w[off + j]
        }
        ws = moe_renorm_sum(ws)
        for (j in range64(k)) {
            w[off + j] /= ws
        }
    }
    if (wscale != 0.0 && wscale != 1.0) {
        for (j in range64(k)) {
            w[off + j] *= wscale
        }
    }
    }
}

// The shared expert's scalar sigmoid gate: σ(gate_vec_l · x). One body for decode and prefill.
// Tuned dot on raw pointers, not an array_view loop — the block invoke + bounds-checked indexing
// was an optimization boundary around a plain dot (reassociates the sum: tolerance-level change).
def moe_shexp_gate(t : Model; l : int64; xp : float const?) : float {
    let dim = t.config.dim
    unsafe {
        return sigmoid_f32(dot(addr(t.fblob[t.shexp_gate_off + l * dim]), xp, dim))
    }
}
