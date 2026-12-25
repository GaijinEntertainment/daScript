options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_arch_qwen35 shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_common
require dasllama/dasllama_blocks   // the gated-attention path shares the std attention + FFN block helpers
require dasllama/dasllama_cpu_deltanet   // dn_step, dn_scan_window: the deltanet's kernels
require dasllama/dasllama_batch   // attention_batch_decode + BatchWorkspace: the hybrid's batched decode layer rides the std batched attention on its attention layers
require dasllama/dasllama_math
require dasllama/dasllama_par    // maybe_parallel_for: the gated attention threads over heads
require math
require dasllama/dasllama_convert   // quantize_q8_0_into: the Q8_0 activation image the deltanet GEMVs consume
require dasllama/dasllama_kv_codec  // fwht_signs_row/fwht_unsign_row: the gated-attention Hadamard rotation
require dasllama/dasllama_qsa       // qsa_decode: an indexer layer's picks

// Qwen 3.5/3.6 — hybrid: 3 of every 4 layers are Gated-DeltaNet (recurrent linear attention, no
// KV), the rest gated full attention (2x-wide Q with per-head sigmoid out-gate, partial NEOX rope
// 64/256, QK-norm). ChatML template like qwen2/qwen3; the pre-FFN norm ships as
// post_attention_norm (gpt-oss naming).
def private configure_qwen35(var c : Config) {
    c.rope_neox = true
    c.qk_norm = true
    c.q_gated = true
    c.partial_rope = true
    c.hybrid_deltanet = true
    c.post_attn_is_ffn_norm = true
    c.mrope_interleaved = true
}

// qwen35moe (Qwen3.6-35B-A3B, Qwen3.5-397B): hybrid attention + routed-experts FFN, softmax top-k
// with renorm + qwen2moe-style sigmoid-gated shared expert (loader-detected via ffn_up_shexp).
// qwen3next (Qwen3-Next-80B/Coder-Next) is the parent hybrid — same config, geometry via {arch}. prefix.
def configure_qwen35moe(var c : Config) {
    configure_qwen35(c)
    c.moe = true
    c.norm_topk_prob = true
}

[init]
def register_arch_qwen35() {
    var d = ArchDesc(name = "qwen35", configure = @@configure_qwen35)
    d.blocks = qwen35_blocks()
    chatml_chat(d.chat)
    hermes_tools(d.chat)   // the registration's fallback for a file with no template; the 3.5/3.6 GGUF templates sniff to xml_function
    // (clone the template BEFORE register_arch moves `d`)
    var dm = ArchDesc(name = "qwen35moe", configure = @@configure_qwen35moe)
    dm.blocks = qwen35moe_blocks()
    dm.chat := d.chat
    var dn = ArchDesc(name = "qwen3next", configure = @@configure_qwen35moe)
    dn.blocks = qwen35moe_blocks()
    dn.chat := d.chat
    register_arch("qwen35", d)
    register_arch("qwen35moe", dm)
    register_arch("qwen3next", dn)
}

// ===== qwen35 hybrid blocks: Gated DeltaNet (recurrent) + gated attention =====
// Alternates Gated-DeltaNet linear-attention layers (no KV, O(1) f32 state) with full-attention
// layers whose 2x-wide Q carries a sigmoid output gate.

def private dn_shape(c : Config) : DnShape =>
    DnShape(key_heads = c.ssm_n_group, heads = c.ssm_dt_rank, ds = c.ssm_d_state, back = c.ssm_d_conv - 1l, eps = c.norm_eps, sigmoid_z = c.dn_z_sigmoid)

def private dn_weights(t : Model; l : int64) : DnWeights {
    let c = t.config
    unsafe {
        return DnWeights(conv = addr<float const?>(t.fblob[t.dn_conv_off + l * c.ssm_d_conv * dn_conv_dim(c)]),
            a = addr<float const?>(t.fblob[t.dn_a_off + l * c.ssm_dt_rank]), dt = addr<float const?>(t.fblob[t.dn_dt_off + l * c.ssm_dt_rank]),
            norm = addr<float const?>(t.fblob[t.dn_norm_off + l * c.ssm_d_state]))
    }
}

def private dn_row(var s : Session; l : int64) : DnRow {
    unsafe {
        return DnRow(hist = addr(s.dn_conv_state[s.dn_conv_prefix[l]]), state = addr(s.dn_state[s.dn_state_prefix[l]]), conv = addr(s.dn_conv_out[0]), sk = addr(s.dn_sk[0]))
    }
}

//! the recurrent block's beta/alpha projections of `npos` rows: f32 rows on disk run fp32, a quantized
//! plane rides its tag's GEMM
def private dn_beta_alpha_proj(t : Model; var s : Session; l, npos : int64) {
    let dim = t.config.dim
    let nvh = t.config.ssm_dt_rank
    if (t.dn_ba_f32) {
        mm_fblob_b(s.dn_beta_b, t, t.dn_betaf_off + l * dim * nvh, s.xb_b, dim, nvh, npos)
        mm_fblob_b(s.dn_g_b, t, t.dn_alphaf_off + l * dim * nvh, s.xb_b, dim, nvh, npos)
    } else {
        mm_b_f(s, s.dn_beta_b, t, fmt_at(t.dnbeta_fmt, l), t.dnbeta_offs[l], s.xb_b, dim, nvh, npos)
        mm_b_f(s, s.dn_g_b, t, fmt_at(t.dnalpha_fmt, l), t.dnalpha_offs[l], s.xb_b, dim, nvh, npos)
    }
}

//! the recurrent block's rows prologue: the input norm, then the qkv, z, beta and alpha projections of
//! `npos` rows, timed into the two prof buckets the caller names
def private dn_in_proj(t : Model; var s : Session; l, npos : int64; norm_bucket, mm_bucket : string) {
    let c = t.config
    let dim = c.dim
    let ts_norm0 = prof_ticks()
    block_in_b(t, s, t.rms_att_off + l * dim, npos)
    prof_add(norm_bucket, ts_norm0)
    let ts_qkv = prof_ticks()
    mm_b_f(s, s.dn_qkv_b, t, fmt_at(t.dnqkv_fmt, l), t.dnqkv_offs[l], s.xb_b, dim, dn_conv_dim(c), npos)
    mm_b_f(s, s.dn_z_b, t, fmt_at(t.dngate_fmt, l), t.dngate_offs[l], s.xb_b, dim, c.ssm_d_inner, npos)
    dn_beta_alpha_proj(t, s, l, npos)
    prof_add(mm_bucket, ts_qkv)
}

//! the recurrent block's rows epilogue: the out projection of `npos` rows and the residual add, timed
//! into the two prof buckets the caller names
def private dn_out_proj(t : Model; var s : Session; l, npos : int64; wo_bucket, resid_bucket : string) {
    let dim = t.config.dim
    let ts_wo = prof_ticks()
    mm_b_f(s, s.xb2_b, t, fmt_at(t.dnout_fmt, l), t.dnout_offs[l], s.dn_o_b, t.config.ssm_d_inner, dim, npos)
    prof_add(wo_bucket, ts_wo)
    let ts_resid = prof_ticks()
    block_resid_b(t, s, s.xb2_b, npos)
    prof_add(resid_bucket, ts_resid)
}

def private deltanet_batch(t : Model; var ws : BatchWorkspace; var sessions : array<Session?>; l, nrows : int64) {
    for (i in range64(nrows)) {
        dn_flush_layer(*sessions[i], l)   // device state may be dirty from earlier GPU steps (route flip)
    }
    dn_in_proj(t, ws.scr, l, nrows, "norm", "mm_qkv")
    let ts_attn = prof_ticks()
    ws.dn_rows |> resize(nrows)
    for (i in range64(nrows)) {
        ws.dn_rows[i] = dn_row(*sessions[i], l)
    }
    unsafe {
        dn_step(dn_shape(t.config), dn_weights(t, l), addr(ws.dn_rows[0]), nrows, addr<float const?>(ws.scr.dn_qkv_b[0]),
            addr(ws.scr.dn_z_b[0]), addr(ws.scr.dn_beta_b[0]), addr(ws.scr.dn_g_b[0]), addr(ws.scr.dn_o_b[0]))
    }
    prof_add("attn", ts_attn)
    dn_out_proj(t, ws.scr, l, nrows, "mm_wo", "act_resid")
}

//! the deltanet state is forward-only: a full reset at 0, a panic on any rewind, and the session
//! advances to `next` (the position after the token, or after the prefill span)
def private dn_forward_only_guard(var s : Session; pos, next : int64) {
    if (pos == 0l) {
        dn_reset(s)
    } elif (pos != s.dn_pos) {
        panic("dasLLAMA: deltanet state is forward-only - cannot eval position {pos} (session is at {s.dn_pos}); rewinding needs a fresh session")
    }
    s.dn_pos = next
}

[no_alloc, no_env, no_io]
def private attention_qwen35_batch(t : Model; var ws : BatchWorkspace; var sessions : array<Session?>; l, nrows : int64) {
    if (l == 0l) {
        for (i in range64(nrows)) {
            let pos = ws.positions[i]
            dn_forward_only_guard(*sessions[i], pos, pos + 1l)
        }
    }
    if (layer_is_recurrent(t.config, l)) {
        deltanet_batch(t, ws, sessions, l, nrows)
    } else {
        attention_batch_decode(t, ws, sessions, l, nrows)
    }
}

// attn-norm → fused qkv/z/β/α projections → per-token deltanet core → ssm_out projection → residual.
def private deltanet_decode(t : Model; var s : Session; l : int64) {
    dn_flush_layer(s, l)   // device state may be dirty from earlier GPU steps (route flip)
    let c = t.config
    let dim = c.dim
    let cd = dn_conv_dim(c)
    let di = c.ssm_d_inner
    let nvh = c.ssm_dt_rank
    let ts_norm0 = prof_ticks()
    block_in(t, s, t.rms_att_off + l * dim)
    prof_add("norm", ts_norm0)
    let ts_qkv = prof_ticks()
    mm_f(s.dn_qkv, t, fmt_at(t.dnqkv_fmt, l), t.dnqkv_offs[l], s.xb, s.xq, s.xs, s.xbs, dim, cd)
    mm_f(s.dn_z, t, fmt_at(t.dngate_fmt, l), t.dngate_offs[l], s.xb, s.xq, s.xs, s.xbs, dim, di)
    if (t.dn_ba_f32) {   // F32-on-disk beta/alpha matmul fp32
        mm_fblob(s.dn_beta, t, t.dn_betaf_off + l * dim * nvh, s.xb, dim, nvh)
        mm_fblob(s.dn_g, t, t.dn_alphaf_off + l * dim * nvh, s.xb, dim, nvh)
    } else {
        mm_f(s.dn_beta, t, fmt_at(t.dnbeta_fmt, l), t.dnbeta_offs[l], s.xb, s.xq, s.xs, s.xbs, dim, nvh)
        mm_f(s.dn_g, t, fmt_at(t.dnalpha_fmt, l), t.dnalpha_offs[l], s.xb, s.xq, s.xs, s.xbs, dim, nvh)
    }
    prof_add("mm_qkv", ts_qkv)
    let ts_attn = prof_ticks()
    unsafe {
        var row = dn_row(s, l)
        dn_step(dn_shape(c), dn_weights(t, l), addr(row), 1l, addr < float const? >(s.dn_qkv[0]), addr(s.dn_z[0]),
            addr(s.dn_beta[0]), addr(s.dn_g[0]), addr(s.dn_o[0]))
    }
    prof_add("attn", ts_attn)
    let ts_wo = prof_ticks()
    mm_f(s.xb2, t, fmt_at(t.dnout_fmt, l), t.dnout_offs[l], s.dn_o, s.xq, s.xs, s.xbs, di, dim)
    prof_add("mm_wo", ts_wo)
    let ts_resid = prof_ticks()
    block_resid(t, s, s.xb2)
    prof_add("act_resid", ts_resid)
}

// attn-norm → 2x-wide [q|gate] + k/v → QK-norm → partial rope → KV-store → GQA attention →
// out ⊙ σ(gate) → out-proj → residual. The gated-attention twin of attention_std_decode.
def private attention_qwen35_gated_decode(t : Model; var s : Session; l : int64; pos : int64) { // nolint:STYLE038 — one decode block: qkv GEMV, QK-norm, Hadamard, rope, attention, out-gate; the phases share live registers/scratch
    trace_tag(TRACE_TAG_ATTN_STD)
    let c = t.config
    let dim = c.dim
    let kv_dim = layer_kv_dim(c, l)
    let head_size = layer_head_size(c, l)
    let n_heads = c.n_heads
    let n_kv_heads = layer_n_kv_heads(c, l)
    let qd = n_heads * head_size
    let kv_mul = n_heads / n_kv_heads
    let scale = c.attn_scale > 0.0 ? c.attn_scale : 1.0 / sqrt(float(head_size))
    let rot = c.rope_dim > 0l ? c.rope_dim : head_size
    var kcl = kv_layer_kbase(s, l, c.seq_len)
    var vcl = kv_layer_vbase(s, l, c.seq_len)
    let kstart = 0l
    let cnt = pos + 1l
    let ts_norm0 = prof_ticks()
    block_in(t, s, t.rms_att_off + l * dim)
    prof_add("norm", ts_norm0)
    let ts_qkv = prof_ticks()
    mm_f(s.dn_qg, t, fmt_at(t.wq_fmt, l), t.wq_offs[l], s.xb, s.xq, s.xs, s.xbs, dim, 2l * qd)
    mm_f(s.k, t, fmt_at(t.wk_fmt, l), t.wk_offs[l], s.xb, s.xq, s.xs, s.xbs, dim, kv_dim)
    mm_f(s.v, t, fmt_at(t.wv_fmt, l), t.wv_offs[l], s.xb, s.xq, s.xs, s.xbs, dim, kv_dim)
    // deinterleave: head h's q lives at 2h·hs, its gate at (2h+1)·hs
    unsafe {
        let qgp = addr < float const? >(s.dn_qg[0])
        var qp = addr(s.q[0])
        var gp = addr(s.dn_qgate[0])
        for (h in range64(n_heads)) {
            let sb = h * 2l * head_size
            let db = h * head_size
            for (i in range64(head_size)) {
                qp[db + i] = qgp[sb + i]
                gp[db + i] = qgp[sb + head_size + i]
            }
        }
    }
    prof_add("mm_qkv", ts_qkv)
    let ts_qknorm = prof_ticks()
    rms_batch(s.q, s.q, t, t.rms_q_offs[l], head_size, n_heads)
    rms_batch(s.k, s.k, t, t.rms_k_offs[l], head_size, n_kv_heads)
    prof_add("norm", ts_qknorm)
    let ts_rope = prof_ticks()
    if (g_use_rope_table) {
        unsafe {
            let crow = addr < float const? >(s.rope_cos[0])
            let srow = addr < float const? >(s.rope_sin[0])
            rope_scaled_neox_tab_part(addr(s.q[0]), head_size, rot, qd, crow, srow)
            rope_scaled_neox_tab_part(addr(s.k[0]), head_size, rot, kv_dim, crow, srow)
        }
    } else {
        unsafe {
            let has_ff = !empty(t.rope_freqs)   // YaRN's per-pair divisors over the rotated span, like the table twin's
            let ffp = has_ff ? addr < float const? >(t.rope_freqs[0]) : null
            rope_scaled_neox_part(addr(s.q[0]), pos, head_size, rot, qd, c.rope_freq_base, c.rope_freq_scale, has_ff, ffp, c.rope_mscale)
            rope_scaled_neox_part(addr(s.k[0]), pos, head_size, rot, kv_dim, c.rope_freq_base, c.rope_freq_scale, has_ff, ffp, c.rope_mscale)
        }
    }
    prof_add("rope", ts_rope)
    let ktq4 = s.kv_dtype_k == KVDtype.tq4
    let vtq4 = s.kv_dtype_v == KVDtype.tq4
    if (ktq4 || vtq4) {
        // tq4 basis change at the RoPE seam: attention runs rotated; xb un-rotates per head after
        let ts_rot = prof_ticks()
        unsafe {
            let sgp = addr < float const? >(s.kv_signs[0])
            if (ktq4) {
                var qrp = addr(s.q[0])
                for (hh in range64(qd / head_size)) {
                    fwht_signs_row(qrp + hh * head_size, sgp, head_size)
                }
                var krp = addr(s.k[0])
                for (hh in range64(kv_dim / head_size)) {
                    fwht_signs_row(krp + hh * head_size, sgp, head_size)
                }
            }
            if (vtq4) {
                var vrp = addr(s.v[0])
                for (hh in range64(kv_dim / head_size)) {
                    fwht_signs_row(vrp + hh * head_size, sgp, head_size)
                }
            }
        }
        prof_add("tq4_rot", ts_rot)
    }
    if (s.kv_dtype_k == KVDtype.q8_0 || ktq4) {
        quantize_q8_0_into(s.q, qd, s.attq, s.atts, 0l, 0l)
    }
    let ts_kv = prof_ticks()
    unsafe {
        kv_store_row(kcl, s.kv_dtype_k, kv_dim, kv_phys_row(s, pos), 0l, kv_dim,
            addr < float const? >(s.k[0]))
        kv_store_row(vcl, s.kv_dtype_v, kv_dim, kv_phys_row(s, pos), 0l, kv_dim,
            addr < float const? >(s.v[0]))
    }
    prof_add("kv_store", ts_kv)
    let ts_attn = prof_ticks()
    let seq_len = c.seq_len
    let attn_softcap = c.attn_logit_softcap
    let attn_lanes = min(int(n_heads), lanes_for_work(2l * cnt * head_size * n_heads, g_gemv_lane_cap))
    let kdt = s.kv_dtype_k
    let vdt = s.kv_dtype_v
    let nrun = kv_runs(s, kstart, pos + 1l, s.kv_runs)
    let picked = layer_is_qsa(c, l) && qsa_decode(t, s, l, pos, kcl, vcl, head_size, kv_dim, n_heads, kv_mul, scale)
    if (!picked) {
        unsafe {
            let kplanes = kdt == KVDtype.q8_0 || kdt == KVDtype.tq4
            let qp = addr < float const? >(s.q[0])
            let qqp = kplanes ? addr < int8 const? >(s.attq[0]) : null
            let qsp = kplanes ? addr < float const? >(s.atts[0]) : null
            let runsp = addr < KVRun const? >(s.kv_runs[0])
            var xbp = addr(s.xb[0])
            var attp = addr(s.att[0])
            maybe_parallel_for(0, int(n_heads), attn_lanes) $(rb, re) {
                unsafe {
                    for (h in range(rb, re)) {
                        let hh = int64(h)
                        let qoff = hh * head_size
                        let kvhoff = (hh / kv_mul) * head_size
                        attn_head_decode_d(attp + hh * seq_len, xbp, qp, qqp, qsp, kcl, vcl, kdt, vdt, runsp,
                            nrun, qoff, kvhoff, kstart, cnt, kv_dim, head_size, hh, scale, attn_softcap, null)
                    }
                }
            }
        }
    }
    prof_add("attn", ts_attn)
    if (vtq4) {   // tq4 V: xb accumulated in the rotated basis — un-rotate before the out-gate
        unsafe {
            let sgp = addr < float const? >(s.kv_signs[0])
            var xrp = addr(s.xb[0])
            for (hh in range64(n_heads)) {
                fwht_unsign_row(xrp + hh * head_size, sgp, head_size)
            }
        }
    }
    // per-head sigmoid output gate on the attention output, before the out projection (exp4)
    let ts_wo = prof_ticks()
    unsafe {
        var xbp2 = addr(s.xb[0])
        let gp2 = addr < float const? >(s.dn_qgate[0])
        if (g_act_vec) {
            sigmoid_gate4(xbp2, gp2, qd)
        } else {
            sigmoid_gate(xbp2, gp2, qd)
        }
    }
    mm_f(s.xb2, t, fmt_at(t.wo_fmt, l), t.wo_offs[l], s.xb, s.xq, s.xs, s.xbs, qd, dim)
    prof_add("mm_wo", ts_wo)
    let ts_resid = prof_ticks()
    block_resid(t, s, s.xb2)
    prof_add("act_resid", ts_resid)
}

// Zero the recurrent state for a fresh conversation (position 0).

// The qwen35 decode attention block: forward-only state guard, then deltanet or gated attention
// per the layer mask.
//! Public: qwen4exp wraps this hybrid dispatch inside its hyper-connection mixers
[no_alloc, no_env, no_io]
def attention_qwen35_decode(t : Model; var s : Session; l : int64; pos : int64) {
    if (l == 0l) {
        dn_forward_only_guard(s, pos, pos + 1l)
    }
    if (layer_is_recurrent(t.config, l)) {
        trace_tag(TRACE_TAG_ATTN_STD)
        deltanet_decode(t, s, l)
    } else {
        attention_qwen35_gated_decode(t, s, l, pos)
    }
}

// ffn-norm -> gated FFN (act(W1·x) * (W3·x)) -> down-proj(+post-norm) -> residual.
// Dense gated FFN kernel, in place: reads pre-normed activation in s.xb, writes act(W1·xb)·(W3·xb)
// projected through W2 back into s.xb. Shared by ffn_dense_decode and gemma4's dense shared expert.

// ===== qwen35 hybrid blocks: Gated DeltaNet (chunked) + gated attention — PREFILL =====
def private dn_conv_batch(t : Model; var s : Session; l : int64; npos : int64) {
    let d = dn_shape(t.config)
    let cd = dn_width(d)
    let start_pos = s.dn_pos - npos
    unsafe {
        let inp0 = addr < float const? >(s.dn_qkv_b[0])
        var hist = addr(s.dn_conv_state[s.dn_conv_prefix[l]])
        let hist0 = reinterpret<float const?>(hist)
        dn_conv_window(d, dn_weights(t, l), inp0, hist0, npos, addr(s.dn_wtap[0]), addr(s.dn_conv_b[0]), npos * cd >= g_act_par_threshold)
        for (cap in s.dn_captures) {   // before the advance overwrites `hist0`
            dn_conv_hist_at(addr(cap.conv[s.dn_conv_prefix[l]]), inp0, hist0, cap.pos - start_pos, cd, d.back)
        }
        dn_conv_hist_at(hist, inp0, hist0, npos, cd, d.back)
    }
}

def private deltanet_prefill_chunked(t : Model; var s : Session; l : int64; npos : int64) {
    let ts_conv = prof_ticks()
    dn_conv_batch(t, s, l, npos)
    prof_add("dn_conv", ts_conv)
    dn_capture_rows(s, l, npos)
    let ncap = long_length(s.dn_cap_rows)
    let ts_scan = prof_ticks()
    unsafe {
        let caps = DnCaptures(n = ncap, rows = ncap > 0l ? addr<int64 const?>(s.dn_cap_rows[0]) : null,
            states = ncap > 0l ? addr<uint64 const?>(s.dn_cap_state_addr[0]) : null)
        dn_scan_window(dn_shape(t.config), dn_weights(t, l), addr(s.dn_state[s.dn_state_prefix[l]]), addr<float const?>(s.dn_conv_b[0]),
            addr<float const?>(s.dn_z_b[0]), addr<float const?>(s.dn_beta_b[0]), addr<float const?>(s.dn_g_b[0]), npos,
            addr(s.dn_cws[0]), addr(s.dn_o_b[0]), g_act_vec, caps)
    }
    prof_add("dn_scan", ts_scan)
}

def private dn_capture_rows(var s : Session; l, npos : int64) {
    let n = length(s.dn_captures)
    s.dn_cap_rows |> resize(n)
    s.dn_cap_state_addr |> resize(n)
    let start_pos = s.dn_pos - npos
    for (cap, i in s.dn_captures, count()) {
        s.dn_cap_rows[i] = cap.pos - start_pos
        s.dn_cap_state_addr[i] = intptr(unsafe(addr(cap.state[s.dn_state_prefix[l]])))
    }
}

def private dn_capture_token(var s : Session; c : Config; l, cd, ci : int64) {
    let so = s.dn_state_prefix[l]
    let co = s.dn_conv_prefix[l]
    unsafe {
        copy_floats(addr(s.dn_captures[ci].state[so]), addr < float const? >(s.dn_state[so]), dn_layer_state_floats(c))
        copy_floats(addr(s.dn_captures[ci].conv[co]), addr < float const? >(s.dn_conv_state[co]), dn_layer_conv_floats(c, cd))
    }
}

// qwen35 deltanet prefill: batched projections, then the inherently sequential per-token core
// (state carried across positions), then one batched ssm_out projection + residual.
def private deltanet_prefill(t : Model; var s : Session; l : int64; npos : int64) {
    trace_tag(TRACE_TAG_DN)   // override the loop's attn_std stamp: dn layers color separately
    dn_flush_layer(s, l)   // every prefill branch reads/round-trips CPU state buffers
    let c = t.config
    let cd = dn_conv_dim(c)
    let di = c.ssm_d_inner
    let nvh = c.ssm_dt_rank
    dn_in_proj(t, s, l, npos, "dn_norm", "dn_mm_in")
    if (g_dn_prefill_mode == DnPrefillMode.chunked && npos > 1l) {   // single rows: recurrent is cheaper
        deltanet_prefill_chunked(t, s, l, npos)   // buckets dn_conv + dn_scan inside
    } else {
        let ts_core = prof_ticks()
        unsafe {
            let qkvp = addr < float const? >(s.dn_qkv_b[0])
            var zp = addr(s.dn_z_b[0])
            var bp = addr(s.dn_beta_b[0])
            var gp = addr(s.dn_g_b[0])
            var op = addr(s.dn_o_b[0])
            let start_pos = s.dn_pos - npos
            let shape = dn_shape(c)
            let weights = dn_weights(t, l)
            var row = dn_row(s, l)
            for (p in range64(npos)) {
                dn_step(shape, weights, addr(row), 1l, qkvp + p * cd, zp + p * di, bp + p * nvh, gp + p * nvh, op + p * di)
                let ci = dn_capture_at(s, start_pos + p + 1l)
                if (ci >= 0l) {
                    dn_capture_token(s, c, l, cd, ci)
                }
            }
        }
        prof_add("dn_core", ts_core)
    }
    if (l == dn_last_recurrent_layer(t.config)) {
        s.dn_captured = !empty(s.dn_captures)
    }
    dn_out_proj(t, s, l, npos, "dn_mm_out", "dn_resid")
}

[no_alloc, no_env, no_io]
def attention_qwen35_prefill(t : Model; var s : Session; l : int64; npos : int64; start_pos : int64) {
    if (l == 0l) {
        dn_forward_only_guard(s, start_pos, start_pos + npos)
    }
    if (layer_is_recurrent(t.config, l)) {
        deltanet_prefill(t, s, l, npos)
    } else {
        attention_std_prefill(t, s, l, npos, start_pos)
    }
}

// ffn-norm → batched gated FFN → down-proj(+post-norm) → residual.
[no_alloc, no_env, no_io]

//! qwen35's block set: the hybrid Gated-DeltaNet / gated-attention dispatch + the dense FFN.
//! attn_is_std = false (the GPU graph gates read it); attn_batch is the hybrid's CPU batched layer.
def qwen35_blocks() : ArchBlocks {
    return ArchBlocks(attn_decode = @@attention_qwen35_decode, ffn_decode = @@ffn_dense_decode,
                      attn_prefill = @@attention_qwen35_prefill, ffn_prefill = @@ffn_dense_prefill,
                      attn_is_std = false, attn_batch = @@attention_qwen35_batch)
}

//! qwen35moe's block set: the same hybrid attention dispatch + the routed-experts FFN
//! (softmax top-k with renorm + the qwen2moe-style sigmoid-gated shared expert).
def qwen35moe_blocks() : ArchBlocks {
    return ArchBlocks(attn_decode = @@attention_qwen35_decode, ffn_decode = @@ffn_moe_decode,
                      attn_prefill = @@attention_qwen35_prefill, ffn_prefill = @@ffn_moe_prefill,
                      attn_is_std = false, ffn_is_dense = false, attn_batch = @@attention_qwen35_batch)
}
