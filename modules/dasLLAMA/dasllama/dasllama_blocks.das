options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_blocks shared public

require daslib/cmp
require daslib/rtti   // this_context().last_exception: the meet re-raises a panic it ended its host batch across
require dasllama/dasllama_boot_restore
require dasllama/dasllama_lint public
require dasllama/dasllama_common
require dasllama/dasllama_moe   // moe_select_core/moe_ffn_core/moe_shexp_gate — the router the MoE blocks drive
require dasllama/dasllama_attn_prefill   // prefill_attention — the head-threaded prefill the std/dense blocks call
require dasllama/dasllama_qsa            // qsa_window_keys / qsa_window_attend - an indexer layer's picks
require dasllama/dasllama_math
require dasllama/dasllama_gpu_math
require dasllama/dasllama_par
require dasllama/dasllama_convert
require dasllama/dasllama_rope     // mrope_span_positions — the image-span position map
require dasllama/dasllama_kv_codec   // fwht_signs_row/fwht_unsign_row — the Hadamard rotation in gated attention
require dasllama/dasllama_env       // the g_env_* knob globals ([EnvConfig] declarations; ENVIRONMENT.md is generated from them)
require dasllama/dasllama_math_gen
require dasllama/dasllama_gemm_schema
require daslib/array_boost   // nolint:STYLE030 — temp_array: a body's row ids as the pre-stack step's tokens
require math

// The std/dense/MoE transformer block kernels — attention and FFN, decode and prefill — plus the
// two default block sets arch files bind. forward() never names these: it dispatches through the
// ArchBlocks function pointers, which is why the whole family lifts out of the hub without a hook.

// ===== std/dense block kernels (decode, single-token) =====
// The default llama-family blocks; a new arch registers a different block without touching forward().

// Flash-decode slicing (fused attention chain): a context deeper than FLASH_DECODE_SLICE splits
// each head's KV pass into ceil(cnt/SLICE_LEN) slices with a per-head combine stage. Slice count
// derives from CONTEXT ONLY (deterministic); ctx <= 256 stays bit-identical, deeper is tolerance-equal.
let FLASH_DECODE_SLICE = 256l       // single-pass threshold: cnt <= this never slices
let FLASH_DECODE_SLICE_LEN = 32l    // slice granularity once slicing engages
let FLASH_DECODE_MAX_SLICES = 32l   // 4 chunks/lane at 16L: Qwen2.5-1.5B d4k attn wall 393->333us/layer vs cap 16

// attn-norm -> QKV(+bias) -> RoPE -> KV-store -> GQA attention -> out-proj(+post-norm) -> residual.
// Can layer l's attention run as the fused chain? Std shape only: Q8 weights, group3 layout, table
// rope, team mode + a backend row core. pre_post_norm defers the residual add to a serial tail.
def fused_attn_ok(t : Model; l : int64) : bool {
    let c = t.config
    let fq = fmt_at(t.wq_fmt, l)
    let fk = fmt_at(t.wk_fmt, l)
    let fv = fmt_at(t.wv_fmt, l)
    let fo = fmt_at(t.wo_fmt, l)
    let any_sb = kq_sb(fq) || kq_sb(fk) || kq_sb(fv) || kq_sb(fo)
    let head_size = layer_head_size(c, l)
    let qd = layer_qd(c, l)
    // head_size % 32: the wo-input requant needs whole 32-quant groups per head (stories15M's 48 falls back)
    return (g_fused_decode && t.quant == QuantMode.q8 && g_use_rope_table
        && t.wv_offs[l] >= 0l && head_size % 32l == 0l
        // partial rotary (glm4moe): fall back to attention_std_decode, which has the rot-aware leaves
        && (c.rope_dim == 0l || c.rope_dim == head_size)
        && chain_servable(t, fq) && chain_servable(t, fk) && chain_servable(t, fv) && chain_servable(t, fo)
        // kq v2 regrain: Q8_K quantizes whole 256-superblocks, so qd and the head grouping must divide out
        && (!any_sb || c.dim % KQ_SB_ELEMS == 0l)
        && (!kq_sb(fo) || (qd % KQ_SB_ELEMS == 0l && (head_size >= KQ_SB_ELEMS ? head_size % KQ_SB_ELEMS == 0l : KQ_SB_ELEMS % head_size == 0l)))
        && get_jobque_team_mode() && kernel_backend_has_rows()
        && (!t.wscale_f16 || kernel_backend_has_rows16())
        && lanes_for_work(c.dim * (qd + 2l * layer_kv_dim(c, l)), g_gemv_lane_cap) > 1)
}

// Fused attention block: ONE team rendezvous runs [qkv rows] -> [head-slot norm/rope/kv-store] ->
// [attn heads + wo-input requant] -> [wo rows + residual add] as four stages. Bit-identical to
// attention_std_decode at ctx <= FLASH_DECODE_SLICE; deeper contexts are tolerance-equal, not bit-equal.
def private attention_chain_decode(t : Model; var s : Session; l : int64; pos : int64) { // nolint:STYLE037,STYLE038 — the fused attention chain is one register-coupled sequence; splitting it spills the live state it exists to keep
    let c = t.config
    let dim = c.dim
    let kv_dim = layer_kv_dim(c, l)
    let head_size = layer_head_size(c, l)
    let n_heads = c.n_heads
    let n_kv_heads = layer_n_kv_heads(c, l)
    let qd = n_heads * head_size
    let kv_mul = n_heads / n_kv_heads
    let scale = c.attn_scale > 0.0 ? c.attn_scale : 1.0 / sqrt(float(head_size))
    let is_sliding = layer_is_sliding(c, l)
    let kstart = (is_sliding && pos + 1l > c.sliding_window) ? (pos + 1l - c.sliding_window) : 0l
    let cnt = pos + 1l - kstart
    let nrun = kv_runs(s, kstart, pos + 1l, s.kv_runs)   // physical runs of this layer's window (flat: 1)
    let prow = kv_phys_row(s, pos)                       // where THIS position's row lives
    // per-weight formats (kq layers reach here only off a repacked load — fused_attn_ok)
    let fq = fmt_at(t.wq_fmt, l)
    let fk = fmt_at(t.wk_fmt, l)
    let fv = fmt_at(t.wv_fmt, l)
    let fo = fmt_at(t.wo_fmt, l)
    let any_sb = kq_sb(fq) || kq_sb(fk) || kq_sb(fv) || kq_sb(fo)
    // attention rmsnorm + input quantize: one image per consumed form — q8 and the per-32 formats read Q8_0, superblock kq reads Q8_K (kq v2)
    let ts_norm0 = prof_ticks()
    rms_at(s.xb, t, t.rms_att_off + l * dim, s.x, dim)
    if (!kq_sb(fq) || !kq_sb(fk) || !kq_sb(fv)) {
        quantize_q8_0_into(s.xb, dim, s.xq, s.xs, 0l, 0l)
    }
    if (kq_sb(fq) || kq_sb(fk) || kq_sb(fv)) {
        quantize_q8_k_into(s.xb, dim, s.kxq, s.kxs, s.kxbs, 0l, 0l, 0l)
    }
    prof_add("norm", ts_norm0)
    let ts_chain = prof_ticks()
    trace_tag(TRACE_TAG_ATTN_CHAIN)
    // stage geometry (same grain math as the per-op dispatches; the C++ side clamps chunks <= range)
    let nslots = int(n_heads + 2l * n_kv_heads)
    let ngq = int((qd + 2l * kv_dim) / 32l)   // stage-0 domain: 32-row groups (head_size % 32 == 0 by the fuse gate)
    let n0 = chain_stage_chunks(ngq, int(qd + 2l * kv_dim), dim * (qd + 2l * kv_dim))
    let n1 = get_dispatch_lanes()
    let ngrp = int(dim / 32l)
    let n2 = chain_stage_chunks(ngrp, int(dim), qd * dim)
    // attn-stage unit: a kq wo requants the output per HEAD GROUP spanning whole 256-superblocks
    let hpu = (kq_sb(fo) && head_size < KQ_SB_ELEMS) ? KQ_SB_ELEMS / head_size : 1l
    let nhu = int(n_heads / hpu)
    // flash-decode slicing engages once cnt crosses FLASH_DECODE_SLICE (ctx-derived, deterministic); nsl == 1 keeps the exact single-pass body
    let nsl = cnt <= FLASH_DECODE_SLICE ? 1 : int(min(FLASH_DECODE_MAX_SLICES, (cnt + FLASH_DECODE_SLICE_LEN - 1l) / FLASH_DECODE_SLICE_LEN))
    let slice_len = (cnt + int64(nsl) - 1l) / int64(nsl)
    if (nsl > 1) {
        let need = int(n_heads) * nsl
        if (length(s.fl_m) < need) {
            s.fl_m |> resize(need)
            s.fl_l |> resize(need)
        }
        let needo = int(n_heads * int64(nsl) * head_size)
        if (length(s.fl_o) < needo) {
            s.fl_o |> resize(needo)
        }
        s.chain_stages |> resize(5)
        s.chain_stages[0] = int3(0, ngq, n0)
        s.chain_stages[1] = int3(0, nslots, nslots)
        s.chain_stages[2] = int3(0, nsl, nsl)
        s.chain_stages[3] = int3(0, nhu, nhu)
        s.chain_stages[4] = int3(0, ngrp, n2)
        count_parallel_dispatch(min(n0, ngq) + nslots + nsl + nhu + min(n2, ngrp))
    } else {
        s.chain_stages |> resize(4)
        s.chain_stages[0] = int3(0, ngq, n0)
        s.chain_stages[1] = int3(0, nslots, nslots)
        s.chain_stages[2] = int3(0, nhu, n1)
        s.chain_stages[3] = int3(0, ngrp, n2)
        count_parallel_dispatch(min(n0, ngq) + nslots + min(n1, nhu) + min(n2, ngrp))
    }
    let mmrows = mm_q8q8_rows_fn()
    let neox = c.rope_neox
    let eps = c.norm_eps
    let seq_len = c.seq_len
    let attn_softcap = c.attn_logit_softcap
    let kdt = s.kv_dtype_k
    let vdt = s.kv_dtype_v
    // Gemma2/3 post-attention norm is a whole-vector reduction, so the residual add lands serially after
    let post_norm = c.pre_post_norm
    unsafe {
        // activations / scratch — raw pointers only (the stage lambda runs in fork contexts)
        var qp = addr(s.q[0])
        var kp = addr(s.k[0])
        var vp = addr(s.v[0])
        var xbp = addr(s.xb[0])
        var xb2p = addr(s.xb2[0])
        var xp = addr(s.x[0])
        var attp = addr(s.att[0])
        var xqp = addr(s.xq[0])
        var xsp = addr(s.xs[0])
        // block-codec K: each stage-0 q slot fills its quantized-query plane after rope; tq4 rotates first
        let kq8 = kdt == KVDtype.q8_0 || kdt == KVDtype.tq4
        let ktq4 = kdt == KVDtype.tq4
        let vtq4 = vdt == KVDtype.tq4
        let sgp = (ktq4 || vtq4) ? addr < float const? >(s.kv_signs[0]) : null
        var attqp = kq8 ? addr(s.attq[0]) : null
        var attsp = kq8 ? addr(s.atts[0]) : null
        var kcl = kv_layer_kbase(s, l, c.seq_len)  // layer-base byte pointers (stores + the _d read dispatch)
        var vcl = kv_layer_vbase(s, l, c.seq_len)
        let runsp = addr < KVRun const? >(s.kv_runs[0])  // this layer's physical runs (fork-safe hoist)
        // weight region bases (element offsets into the Q8 blob); all-kq layers skip q8 bases (may be EMPTY)
        let f16w = t.wscale_f16
        let mmrows16 = mm_q8q8_rows16_fn()
        let has_q8w = fq == KqFmt.q8 || fk == KqFmt.q8 || fv == KqFmt.q8 || fo == KqFmt.q8
        let wqb = has_q8w ? addr < int8 const? >(t.qblob[0]) : null
        var wsq : float const? = null
        var wsk : float const? = null
        var wsv : float const? = null
        var wso : float const? = null
        var wsq16 : uint16 const? = null
        var wsk16 : uint16 const? = null
        var wsv16 : uint16 const? = null
        var wso16 : uint16 const? = null
        if (f16w && has_q8w) {
            let wsb16 = addr < uint16 const? >(t.qscales16[0])
            wsq16 = wsb16 + t.wq_offs[l] / 32l
            wsk16 = wsb16 + t.wk_offs[l] / 32l
            wsv16 = wsb16 + t.wv_offs[l] / 32l
            wso16 = wsb16 + t.wo_offs[l] / 32l
        } elif (has_q8w) {
            let wsb = addr < float const? >(t.qscales[0])
            wsq = wsb + t.wq_offs[l] / 32l
            wsk = wsb + t.wk_offs[l] / 32l
            wsv = wsb + t.wv_offs[l] / 32l
            wso = wsb + t.wo_offs[l] / 32l
        }
        let wpq = wqb + t.wq_offs[l]
        let wpk = wqb + t.wk_offs[l]
        let wpv = wqb + t.wv_offs[l]
        let wpo = wqb + t.wo_offs[l]
        // kq-tagged weights: plane bases + stamped rows core per format + the Q8_K activation image (kq v2)
        var kxqp : int8? = any_sb ? addr(s.kxq[0]) : null
        var kxsp : float? = any_sb ? addr(s.kxs[0]) : null
        var kxbsp : int? = any_sb ? addr(s.kxbs[0]) : null
        let aq = chain_acts(fq, kxqp, kxsp, kxbsp, xqp, xsp)
        let ak = chain_acts(fk, kxqp, kxsp, kxbsp, xqp, xsp)
        let av = chain_acts(fv, kxqp, kxsp, kxbsp, xqp, xsp)
        let ao = chain_acts(fo, kxqp, kxsp, kxbsp, xqp, xsp)
        let sbo = kq_sb(fo)
        let kqpq = kq_plane_q(t, fq, t.wq_offs[l])
        let kspq = kq_plane_s(t, fq, t.wq_offs[l])
        let rowsq = kq_rows_for(fq)
        let kqpk = kq_plane_q(t, fk, t.wk_offs[l])
        let kspk = kq_plane_s(t, fk, t.wk_offs[l])
        let rowsk = kq_rows_for(fk)
        let kqpv = kq_plane_q(t, fv, t.wv_offs[l])
        let kspv = kq_plane_s(t, fv, t.wv_offs[l])
        let rowsv = kq_rows_for(fv)
        let kqpo = kq_plane_q(t, fo, t.wo_offs[l])
        let kspo = kq_plane_s(t, fo, t.wo_offs[l])
        let rowso = kq_rows_for(fo)
        let scq = site_scale(t, fq, t.wq_offs[l])
        let sck = site_scale(t, fk, t.wk_offs[l])
        let scv = site_scale(t, fv, t.wv_offs[l])
        let sco = site_scale(t, fo, t.wo_offs[l])
        // this position's rope table row (dual-rope arches: the sliding class's row)
        let swa_row = is_sliding && has_dual_rope(c)
        let crow = swa_row ? addr < float const? >(s.rope_cos_swa[0]) : addr < float const? >(s.rope_cos[0])
        let srow = swa_row ? addr < float const? >(s.rope_sin_swa[0]) : addr < float const? >(s.rope_sin[0])
        // optional per-arch epilogues (null = off): qkv bias, per-head q/k norm, weightless v norm, sinks, wo bias
        let bqp = c.attn_qkv_bias ? addr < float const? >(t.bq[0]) : null
        let bkp = c.attn_qkv_bias ? addr < float const? >(t.bk[0]) : null
        let bvp = c.attn_qkv_bias ? addr < float const? >(t.bv[0]) : null
        let rqp = c.qk_norm ? addr < float const? >(t.fblob[t.rms_q_offs[l]]) : null
        let rkp = c.qk_norm ? addr < float const? >(t.fblob[t.rms_k_offs[l]]) : null
        let rvp = c.v_norm ? addr < float const? >(t.fblob[t.rms_ones_off]) : null
        let sinksp = c.attn_sinks ? addr < float const? >(t.fblob[t.sinks_off + l * n_heads]) : null
        let bop = c.attn_out_bias ? addr < float const? >(t.bo[0]) : null
        let bqoff = l * qd
        let bkvoff = l * kv_dim
        let booff = l * dim
        // flash-decode partial planes (deep ctx only; the arrays are empty when nsl == 1)
        var flmp = nsl > 1 ? addr(s.fl_m[0]) : null
        var fllp = nsl > 1 ? addr(s.fl_l[0]) : null
        var flop = nsl > 1 ? addr(s.fl_o[0]) : null
        team_parallel_stages(s.chain_stages) <| @(stage : int; jb : int; je : int) {
            if (stage == 0) {
                // qkv rows in 32-row groups (row-local); a group never straddles a q/k/v region boundary
                unsafe {
                    var r = int64(jb) * 32l
                    let rend = int64(je) * 32l
                    while (r < rend) {
                        if (r < qd) {
                            let r1 = min(rend, qd)
                            if (fq != KqFmt.q8) {
                                invoke(rowsq, qp, kqpq, kspq, aq.xq, aq.xs, aq.xbs, dim, r, r1)
                                if (scq != 1.0) {
                                    scale_inplace(qp + r, scq, r1 - r)
                                }
                            } elif (f16w) {
                                invoke(mmrows16, qp, wpq, wsq16, xqp, xsp, dim, r, r1)
                            } else {
                                invoke(mmrows, qp, wpq, wsq, xqp, xsp, dim, r, r1)
                            }
                            if (bqp != null) {
                                add_inplace(qp + r, bqp + bqoff + r, r1 - r)
                            }
                            r = r1
                        } elif (r < qd + kv_dim) {
                            let r0 = r - qd
                            let r1 = min(rend, qd + kv_dim) - qd
                            if (fk != KqFmt.q8) {
                                invoke(rowsk, kp, kqpk, kspk, ak.xq, ak.xs, ak.xbs, dim, r0, r1)
                                if (sck != 1.0) {
                                    scale_inplace(kp + r0, sck, r1 - r0)
                                }
                            } elif (f16w) {
                                invoke(mmrows16, kp, wpk, wsk16, xqp, xsp, dim, r0, r1)
                            } else {
                                invoke(mmrows, kp, wpk, wsk, xqp, xsp, dim, r0, r1)
                            }
                            if (bkp != null) {
                                add_inplace(kp + r0, bkp + bkvoff + r0, r1 - r0)
                            }
                            r = r1 + qd
                        } else {
                            let r0 = r - qd - kv_dim
                            let r1 = min(rend, qd + 2l * kv_dim) - qd - kv_dim
                            if (fv != KqFmt.q8) {
                                invoke(rowsv, vp, kqpv, kspv, av.xq, av.xs, av.xbs, dim, r0, r1)
                                if (scv != 1.0) {
                                    scale_inplace(vp + r0, scv, r1 - r0)
                                }
                            } elif (f16w) {
                                invoke(mmrows16, vp, wpv, wsv16, xqp, xsp, dim, r0, r1)
                            } else {
                                invoke(mmrows, vp, wpv, wsv, xqp, xsp, dim, r0, r1)
                            }
                            if (bvp != null) {
                                add_inplace(vp + r0, bvp + bkvoff + r0, r1 - r0)
                            }
                            r = r1 + qd + kv_dim
                        }
                    }
                }
            } elif (stage == 1) {
                // head-local epilogue by head slot: norm -> rope -> cache store -> roped-query quantize
                unsafe {
                    for (slot in range(jb, je)) {
                        let sl = int64(slot)
                        if (sl < n_heads) {
                            let r0 = sl * head_size
                            if (rqp != null) {
                                rmsnorm(qp + r0, qp + r0, rqp, head_size, eps)
                            }
                            if (neox) {
                                rope_scaled_neox_tab(qp + r0, head_size, head_size, crow, srow)
                            } else {
                                rope_scaled_tab(qp + r0, head_size, head_size, crow, srow)
                            }
                            if (ktq4) {   // tq4: rotate the roped query head before the plane fill
                                fwht_signs_row(qp + r0, sgp, head_size)
                            }
                            if (kq8) {   // quantize this head's roped query for the int8 score dot
                                quantize_q8_0_into_ptr(qp + r0, head_size, attqp, attsp, r0, r0 / 32l)
                            }
                        } elif (sl < n_heads + n_kv_heads) {
                            let r0 = (sl - n_heads) * head_size
                            if (rkp != null) {
                                rmsnorm(kp + r0, kp + r0, rkp, head_size, eps)
                            }
                            if (neox) {
                                rope_scaled_neox_tab(kp + r0, head_size, head_size, crow, srow)
                            } else {
                                rope_scaled_tab(kp + r0, head_size, head_size, crow, srow)
                            }
                            if (ktq4) {   // tq4: rotate the roped key head before the codec store
                                fwht_signs_row(kp + r0, sgp, head_size)
                            }
                            kv_store_row(kcl, kdt, kv_dim, prow, r0, head_size, kp + r0)
                        } else {
                            let r0 = (sl - n_heads - n_kv_heads) * head_size
                            if (rvp != null) {
                                rmsnorm(vp + r0, vp + r0, rvp, head_size, eps)
                            }
                            if (vtq4) {   // tq4: rotate the value head before the codec store
                                fwht_signs_row(vp + r0, sgp, head_size)
                            }
                            kv_store_row(vcl, vdt, kv_dim, prow, r0, head_size, vp + r0)
                        }
                    }
                }
            } elif (stage == 2 && nsl == 1) {
                // multi-head attention + requant of the wo input; overwrites input quants (stage 0's only reader is done)
                unsafe {
                    for (u in range(jb, je)) {
                        for (g in range64(hpu)) {
                            let hh = int64(u) * hpu + g
                            let qoff = hh * head_size
                            let kvhoff = (hh / kv_mul) * head_size  // GQA: which kv head this query head reads
                            attn_head_decode_d(attp + hh * seq_len, xbp, qp, attqp, attsp, kcl, vcl, kdt, vdt, runsp,
                                nrun, qoff, kvhoff, kstart, cnt, kv_dim, head_size, hh, scale, attn_softcap, sinksp)
                            if (vtq4) {   // tq4 V: this head's xb slice is rotated-basis — un-rotate before requant
                                fwht_unsign_row(xbp + qoff, sgp, head_size)
                            }
                        }
                        let u0 = int64(u) * hpu * head_size
                        if (sbo) {   // superblock kq wo: Q8_K over the unit's whole-superblock span
                            quantize_q8_k_into_ptr(xbp + u0, hpu * head_size, kxqp, kxsp, kxbsp, u0, u0 / 256l, u0 / 16l)
                        } else {
                            quantize_q8_0_into_ptr(xbp + u0, hpu * head_size, xqp, xsp, u0, u0 / 32l)
                        }
                    }
                }
            } elif (stage == 2) {
                // flash-decode partials: unit = one slice over EVERY kv head - each K/V row streams once, whole
                unsafe {
                    for (u in range(jb, je)) {
                        let sl = int64(u)
                        let j0 = sl * slice_len
                        let j1 = min(j0 + slice_len, cnt)
                        for (kvh in range64(n_kv_heads)) {
                        let kvhoff = kvh * head_size
                        let qh0 = kvh * kv_mul
                        // K pass: each K row read once, dotted against every group q-head
                        kv_slice_scores_d(attp, qp, attqp, attsp, kcl, kdt, runsp, nrun, kstart, j0, j1, kv_dim, kvhoff, head_size,
                            qh0, kv_mul, seq_len, scale)
                        for (g in range64(kv_mul)) {
                            let hh = qh0 + g
                            var arow = attp + hh * seq_len
                            if (attn_softcap > 0.0) {
                                softcap4(arow + j0, j1 - j0, attn_softcap)
                            }
                            // hand-vectorized max reduction — order-independent, bit-identical to the scalar scan
                            let m = hmax(unsafe(arow + j0), j1 - j0)
                            // exp4 fast path, clamped to -80 like the prefill flash fold (underflow -> ~0)
                            var lsum = 0.0
                            {
                                let m4 = float4(m, m, m, m)
                                var sum4 = float4(0.0)
                                var j = j0
                                while (j + 4l <= j1) {
                                    let e = exp4(max(float4(arow[j], arow[j + 1l], arow[j + 2l], arow[j + 3l]) - m4, EXP4_LO))
                                    arow[j] = e.x
                                    arow[j + 1l] = e.y
                                    arow[j + 2l] = e.z
                                    arow[j + 3l] = e.w
                                    sum4 += e
                                    j += 4l
                                }
                                lsum = sum4.x + sum4.y + sum4.z + sum4.w
                                while (j < j1) {
                                    let e = exp(max(arow[j] - m, -80.0))
                                    arow[j] = e
                                    lsum += e
                                    j++
                                }
                            }
                            var op = flop + (hh * int64(nsl) + sl) * head_size
                            for (i in range64(head_size)) {
                                op[i] = 0.0
                            }
                            flmp[hh * int64(nsl) + sl] = m
                            fllp[hh * int64(nsl) + sl] = lsum
                        }
                        // V pass: each V row read once, weighted into every group head's partial
                        kv_slice_av_d(flop, attp, vcl, vdt, runsp, nrun, kstart, j0, j1, kv_dim, kvhoff, head_size,
                            qh0, kv_mul, seq_len, int64(nsl), sl)
                        }
                    }
                }
            } elif (stage == 3 && nsl > 1) {
                // per-head combine (flash rescale; sink joins max + denominator) + wo-input requant per unit span
                unsafe {
                    for (u in range(jb, je)) {
                        for (g in range64(hpu)) {
                            let hh = int64(u) * hpu + g
                            let qoff = hh * head_size
                            let fbase = hh * int64(nsl)
                            var mg = hmax(unsafe(flmp + fbase), int64(nsl))
                            if (sinksp != null) {
                                mg = max(mg, sinksp[hh])
                            }
                            for (i in range64(head_size)) {
                                xbp[qoff + i] = 0.0
                            }
                            var lg = 0.0
                            {
                                // exp4 over the slice scale factors (nsl <= 16), flash-fold clamp convention
                                let mg4 = float4(mg, mg, mg, mg)
                                var sl = 0l
                                while (sl + 4l <= int64(nsl)) {
                                    let f = exp4(max(float4(flmp[fbase + sl], flmp[fbase + sl + 1l], flmp[fbase + sl + 2l], flmp[fbase + sl + 3l]) - mg4, EXP4_LO))
                                    lg += (fllp[fbase + sl] * f.x + fllp[fbase + sl + 1l] * f.y
                                        + fllp[fbase + sl + 2l] * f.z + fllp[fbase + sl + 3l] * f.w)
                                    axpy(xbp + qoff, flop + (fbase + sl) * head_size, f.x, head_size)
                                    axpy(xbp + qoff, flop + (fbase + sl + 1l) * head_size, f.y, head_size)
                                    axpy(xbp + qoff, flop + (fbase + sl + 2l) * head_size, f.z, head_size)
                                    axpy(xbp + qoff, flop + (fbase + sl + 3l) * head_size, f.w, head_size)
                                    sl += 4l
                                }
                                while (sl < int64(nsl)) {
                                    let f = exp(max(flmp[fbase + sl] - mg, -80.0))
                                    lg += fllp[fbase + sl] * f
                                    axpy(xbp + qoff, flop + (fbase + sl) * head_size, f, head_size)
                                    sl++
                                }
                            }
                            if (sinksp != null) {
                                lg += exp(max(sinksp[hh] - mg, -80.0))
                            }
                            let inv = 1.0 / lg
                            for (i in range64(head_size)) {
                                xbp[qoff + i] *= inv
                            }
                            if (vtq4) {   // tq4 V: combined partials are rotated-basis — un-rotate before requant
                                fwht_unsign_row(xbp + qoff, sgp, head_size)
                            }
                        }
                        let u0 = int64(u) * hpu * head_size
                        if (sbo) {   // superblock kq wo: Q8_K over the unit's whole-superblock span
                            quantize_q8_k_into_ptr(xbp + u0, hpu * head_size, kxqp, kxsp, kxbsp, u0, u0 / 256l, u0 / 16l)
                        } else {
                            quantize_q8_0_into_ptr(xbp + u0, hpu * head_size, xqp, xsp, u0, u0 / 32l)
                        }
                    }
                }
            } else {
                // output projection rows + optional bias + residual add, all chunk-local (post-norm arches defer the add)
                unsafe {
                    let r0 = int64(jb) * 32l
                    let r1 = int64(je) * 32l
                    if (fo != KqFmt.q8) {
                        invoke(rowso, xb2p, kqpo, kspo, ao.xq, ao.xs, ao.xbs, qd, r0, r1)
                        if (sco != 1.0) {
                            scale_inplace(xb2p + r0, sco, r1 - r0)
                        }
                    } elif (f16w) {
                        invoke(mmrows16, xb2p, wpo, wso16, xqp, xsp, qd, r0, r1)
                    } else {
                        invoke(mmrows, xb2p, wpo, wso, xqp, xsp, qd, r0, r1)
                    }
                    if (bop != null) {
                        add_inplace(xb2p + r0, bop + booff + r0, r1 - r0)
                    }
                    if (!post_norm) {
                        add_inplace(xp + r0, xb2p + r0, r1 - r0)
                    }
                }
            }
        }
        if (nsl > 1 && g_flash_decode_check) {
            // test-only witness: sliced partials + combine must equal an exact single-pass recompute (fp32 tolerance)
            flash_decode_check_d(qp, attqp, attsp, kcl, vcl, kdt, vdt, xbp, runsp,
                nrun, n_heads, kv_mul, head_size, kv_dim, kstart, cnt, l, int64(nsl), scale, attn_softcap, sinksp,
                vtq4 ? sgp : null)
            g_flash_decode_checked++
        }
    }
    prof_add("attn_chain", ts_chain)
    if (post_norm) {  // Gemma2/3: post-attention RMSNorm before the residual add — same serial
        // tail as the un-fused path (dim-sized, microseconds), bit-identical order
        let ts_resid = prof_ticks()
        rms_at(s.xb2, t, t.rms_post_att_off + l * dim, s.xb2, dim)
        add_inplace(unsafe(addr(s.x[0])), unsafe(addr(s.xb2[0])), dim)
        prof_add("act_resid", ts_resid)
    }
}

def attention_std_decode(t : Model; var s : Session; l : int64; pos : int64) { // nolint:STYLE037,STYLE038 — dispatches every attention flavour (fused/flash/blocked/classic, GPU or CPU) from one place; the ladder IS the contract
    if (fused_attn_ok(t, l)) {
        attention_chain_decode(t, s, l, pos)
        return
    }
    trace_tag(TRACE_TAG_ATTN_STD)
    let c = t.config
    let dim = c.dim
    let kv_dim = layer_kv_dim(c, l)
    let head_size = layer_head_size(c, l)
    let n_heads = c.n_heads
    let n_kv_heads = layer_n_kv_heads(c, l)
    let qd = n_heads * head_size       // query / attention-output width (== dim except Gemma2/gemma4)
    let kv_mul = n_heads / n_kv_heads
    let scale = c.attn_scale > 0.0 ? c.attn_scale : 1.0 / sqrt(float(head_size))
    var kcl = kv_layer_kbase(s, l, c.seq_len)   // layer-base byte pointers (aliases the source layer when shared)
    var vcl = kv_layer_vbase(s, l, c.seq_len)
    // sliding-window vs global attention per the arch's layer pattern; no-op for short contexts (pos < window)
    let is_sliding = layer_is_sliding(c, l)
    // gemma-4 E-series shared-KV layer: no attn_k/attn_v of its own — project Q only, attend against the SOURCE layer's cache
    let kv_shared = t.kv_src[l] != l
    let kstart = (is_sliding && pos + 1l > c.sliding_window) ? (pos + 1l - c.sliding_window) : 0l
    let cnt = pos + 1l - kstart
    // attention rmsnorm
    let ts_norm0 = prof_ticks()
    rms_at(s.xb, t, t.rms_att_off + l * dim, s.x, dim)
    prof_add("norm", ts_norm0)
    // q, k, v projections (independent — share s.xb; fused into one parallel dispatch when Q8)
    let ts_qkv = prof_ticks()
    if (kv_shared) {
        mm_f(s.q, t, fmt_at(t.wq_fmt, l), t.wq_offs[l], s.xb, s.xq, s.xs, s.xbs, dim, qd)   // Q only
    } else {
        mm_qkv(s, t, l)
    }
    if (c.attn_qkv_bias) {  // Qwen2: + bias before RoPE
        add_bias(s.q, 0l, t.bq, l * qd, qd)
        add_bias(s.k, 0l, t.bk, l * kv_dim, kv_dim)
        add_bias(s.v, 0l, t.bv, l * kv_dim, kv_dim)
    }
    prof_add("mm_qkv", ts_qkv)
    if (c.qk_norm) {  // Qwen3/gemma4: per-head RMSNorm on q/k before RoPE — q/k are n_heads/n_kv_heads rows of head_size
        let ts_qknorm = prof_ticks()
        rms_batch(s.q, s.q, t, t.rms_q_offs[l], head_size, n_heads)
        if (!kv_shared) {
            rms_batch(s.k, s.k, t, t.rms_k_offs[l], head_size, n_kv_heads)
        }
        prof_add("norm", ts_qknorm)
    }
    // gemma4: weightless per-head RMSNorm on V; V-from-K layers already normed V inside mm_qkv
    if (c.v_norm && t.wv_offs[l] >= 0l) {
        let ts_vnorm = prof_ticks()
        rms_batch(s.v, s.v, t, t.rms_ones_off, head_size, n_kv_heads)
        prof_add("norm", ts_vnorm)
    }
    // table path: leaves called DIRECTLY, same as rope_batch_tab, to dodge pass-through-const-write-elision
    let ts_rope = prof_ticks()
    // partial rotary (glm4moe: 64 of 128) — table rows span rot/2 pairs; loader guarantees NEOX
    let rot = c.rope_dim > 0l ? c.rope_dim : head_size
    if (g_use_rope_table) {
        let swa_row = is_sliding && has_dual_rope(c)
        unsafe {
            let crow = swa_row ? addr<float const?>(s.rope_cos_swa[0]) : addr<float const?>(s.rope_cos[0])
            let srow = swa_row ? addr<float const?>(s.rope_sin_swa[0]) : addr<float const?>(s.rope_sin[0])
            if (rot != head_size) {
                rope_scaled_neox_tab_part(addr(s.q[0]), head_size, rot, qd, crow, srow)
                if (!kv_shared) { rope_scaled_neox_tab_part(addr(s.k[0]), head_size, rot, kv_dim, crow, srow) }
            } elif (c.rope_neox) {
                rope_scaled_neox_tab(addr(s.q[0]), head_size, qd, crow, srow)
                if (!kv_shared) { rope_scaled_neox_tab(addr(s.k[0]), head_size, kv_dim, crow, srow) }
            } else {
                rope_scaled_tab(addr(s.q[0]), head_size, qd, crow, srow)
                if (!kv_shared) { rope_scaled_tab(addr(s.k[0]), head_size, kv_dim, crow, srow) }
            }
        }
    } else {
        let theta = is_sliding ? c.rope_freq_base_swa : c.rope_freq_base
        let fscale = is_sliding ? c.rope_freq_scale_swa : c.rope_freq_scale
        let use_ff = !(c.rope_ff_global_only && is_sliding)
        if (rot != head_size) {
            unsafe {
                let has_ff = use_ff && !empty(t.rope_freqs)   // the YaRN divisors over the rotated span, as the table path folds them
                let ffp = has_ff ? addr < float const? >(t.rope_freqs[0]) : null
                rope_scaled_neox_part(addr(s.q[0]), pos, head_size, rot, qd, theta, fscale, has_ff, ffp, c.rope_mscale)
                if (!kv_shared) {
                    rope_scaled_neox_part(addr(s.k[0]), pos, head_size, rot, kv_dim, theta, fscale, has_ff, ffp, c.rope_mscale)
                }
            }
        } else {
            rope_apply(s.q, pos, head_size, qd, theta, fscale, t.rope_freqs, c.rope_neox, c.rope_mscale, use_ff)
            if (!kv_shared) {
                rope_apply(s.k, pos, head_size, kv_dim, theta, fscale, t.rope_freqs, c.rope_neox, c.rope_mscale, use_ff)
            }
        }
    }
    prof_add("rope", ts_rope)
    let ktq4 = s.kv_dtype_k == KVDtype.tq4
    let vtq4 = s.kv_dtype_v == KVDtype.tq4
    if (ktq4 || vtq4) {
        // tq4 basis change: q/k/v rotate per head, attention runs in that basis, xb un-rotates after (⟨Hq,Hk⟩ = ⟨q,k⟩)
        let ts_rot = prof_ticks()
        unsafe {
            let sgp = addr < float const? >(s.kv_signs[0])
            if (ktq4) {
                var qrp = addr(s.q[0])
                for (hh in range64(qd / head_size)) {
                    fwht_signs_row(qrp + hh * head_size, sgp, head_size)
                }
                if (!kv_shared) {
                    var krp = addr(s.k[0])
                    for (hh in range64(kv_dim / head_size)) {
                        fwht_signs_row(krp + hh * head_size, sgp, head_size)
                    }
                }
            }
            if (vtq4 && !kv_shared) {
                var vrp = addr(s.v[0])
                for (hh in range64(kv_dim / head_size)) {
                    fwht_signs_row(vrp + hh * head_size, sgp, head_size)
                }
            }
        }
        prof_add("tq4_rot", ts_rot)
    }
    if (s.kv_dtype_k == KVDtype.q8_0 || ktq4) {
        // quantize the roped query ONCE for the int8x int8/int4 score dot — O(qd), dwarfed by the reads it feeds
        quantize_q8_0_into(s.q, qd, s.attq, s.atts, 0l, 0l)
    }
    // store k, v for this position (shared-KV layers: nothing to store — source layer already cached it)
    if (!kv_shared) {
        let ts_kv = prof_ticks()
        unsafe {
            kv_store_row(kcl, s.kv_dtype_k, kv_dim, kv_phys_row(s, pos), 0l, kv_dim,
                addr < float const? >(s.k[0]))
            kv_store_row(vcl, s.kv_dtype_v, kv_dim, kv_phys_row(s, pos), 0l, kv_dim,
                addr < float const? >(s.v[0]))
        }
        prof_add("kv_store", ts_kv)
    }
    // attention threaded over heads: disjoint att rows per head, result-identical to the inline loop
    let ts_attn = prof_ticks()
    let seq_len = c.seq_len
    let attn_softcap = c.attn_logit_softcap
    // work-proportional lanes; tiny-cnt early-decode attention (~2K MACs at cnt=1) inlines instead
    let attn_lanes = min(int(n_heads), lanes_for_work(2l * cnt * head_size * n_heads, g_gemv_lane_cap))
    let sinksp = (c.attn_sinks
        ? unsafe(addr < float const? >(t.fblob[t.sinks_off + l * n_heads]))
        : null)
    let kdt = s.kv_dtype_k
    let vdt = s.kv_dtype_v
    let nrun = kv_runs(s, kstart, pos + 1l, s.kv_runs)   // physical runs of this layer's window (flat: 1)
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
                    let kvhoff = (hh / kv_mul) * head_size  // GQA: which kv head this query head reads
                    attn_head_decode_d(attp + hh * seq_len, xbp, qp, qqp, qsp, kcl, vcl, kdt, vdt, runsp,
                        nrun, qoff, kvhoff, kstart, cnt, kv_dim, head_size, hh, scale, attn_softcap, sinksp)
                }
            }
        }
    }
    prof_add("attn", ts_attn)
    if (vtq4) {   // tq4 V: xb accumulated in the rotated basis — un-rotate each head's slice
        unsafe {
            let sgp = addr < float const? >(s.kv_signs[0])
            var xrp = addr(s.xb[0])
            for (hh in range64(n_heads)) {
                fwht_unsign_row(xrp + hh * head_size, sgp, head_size)
            }
        }
    }
    // output projection (qd -> dim), optional bias + post-attention norm, residual
    let ts_wo = prof_ticks()
    mm_f(s.xb2, t, fmt_at(t.wo_fmt, l), t.wo_offs[l], s.xb, s.xq, s.xs, s.xbs, qd, dim)
    if (c.attn_out_bias) {  // gpt-oss: + bias on the projected attention output
        add_bias(s.xb2, 0l, t.bo, l * dim, dim)
    }
    prof_add("mm_wo", ts_wo)
    let ts_resid0 = prof_ticks()
    if (c.pre_post_norm) {  // Gemma2: post-attention RMSNorm before the residual add
        rms_at(s.xb2, t, t.rms_post_att_off + l * dim, s.xb2, dim)
    }
    add_inplace(unsafe(addr(s.x[0])), unsafe(addr(s.xb2[0])), dim)
    prof_add("act_resid", ts_resid0)
}

// attn-norm → batched QKV(+bias) → RoPE → KV-store → prefill attention → out-proj(+post-norm) → residual.
[no_alloc, no_env, no_io]
def attention_std_prefill(t : Model; var s : Session; l : int64; npos : int64; start_pos : int64) {
    let c = t.config
    let kv_dim = layer_kv_dim(c, l)
    let head_size = layer_head_size(c, l)
    let n_heads = c.n_heads
    let n_kv_heads = layer_n_kv_heads(c, l)
    let qd = n_heads * head_size
    let kv_mul = n_heads / n_kv_heads
    let scale = c.attn_scale > 0.0 ? c.attn_scale : 1.0 / sqrt(float(head_size))
    var kcl = kv_layer_kbase(s, l, c.seq_len)   // layer-base byte pointers (aliases the source layer when shared)
    var vcl = kv_layer_vbase(s, l, c.seq_len)
    let is_sliding = layer_is_sliding(c, l)
    let kv_shared = t.kv_src[l] != l
    attn_qkv_rope_prefix(t, s, l, npos, start_pos)
    let ktq4 = s.kv_dtype_k == KVDtype.tq4
    let vtq4 = s.kv_dtype_v == KVDtype.tq4
    if (ktq4 || vtq4) {
        // tq4 basis change at the RoPE seam (see attention_std_decode); xb_b un-rotates below
        let ts_rot = prof_ticks()
        tq4_rotate_qkv(s.q_b, s.k_b, s.v_b, npos, qd, kv_dim, head_size, unsafe(addr < float const? >(s.kv_signs[0])), ktq4, vtq4, kv_shared)
        prof_add("tq4_rot", ts_rot)
    }
    // separate pass (provably identical to interleaving); shared-KV layers store nothing — already cached
    if (!kv_shared) {
        let ts_kv = prof_ticks()
        let store_nrun = kv_runs(s, start_pos, start_pos + npos, s.kv_runs)   // where the new rows land
        kv_store_batch(kcl, vcl, s.kv_dtype_k, s.kv_dtype_v, s.k_b, s.v_b,
            unsafe(addr < KVRun const? >(s.kv_runs[0])), store_nrun, start_pos, npos, kv_dim)
        prof_add("kv_store", ts_kv)
    }
    // causal attention into xb_b; output for position p lands at xb_b[p*qd..], feeding wo below
    let ts_attn = prof_ticks()
    let sinksp = (c.attn_sinks
        ? unsafe(addr < float const? >(t.fblob[t.sinks_off + l * n_heads]))
        : null)
    let qsa = layer_is_qsa(c, l)
    let dense = qsa ? qsa_window_keys(t, s, l, npos, start_pos) : npos
    if (dense > 0l) {
        prefill_attention(s, kcl, vcl, dense, start_pos, head_size, qd, kv_dim, n_heads, kv_mul, scale,
                          is_sliding, c.sliding_window, c.attn_logit_softcap, sinksp)
    }
    if (dense < npos) {
        qsa_window_attend(t, s, l, dense, npos, start_pos, kcl, vcl, head_size, kv_dim, n_heads, kv_mul, scale)
    }
    prof_add("attn", ts_attn)
    if (vtq4) {   // tq4 V: xb_b rows accumulated in the rotated basis — un-rotate per (pos, head)
        tq4_unrotate_batch(s.xb_b, npos, qd, head_size, unsafe(addr < float const? >(s.kv_signs[0])))
    }
    attn_out_suffix(t, s, l, npos)
}

// Batched causal conv over the whole prefill window + per-row epilogue (SiLU, q/k L2-norm, q
// pre-scale): row p depends only on input rows p-taps..p, so rows parallelize freely. Weights
// transpose tap-major once per layer for vector fmas instead of a per-channel scalar tap walk.
def ffn_dense_prefill(t : Model; var s : Session; l : int64; npos : int64) {
    let c = t.config
    let dim = c.dim
    let hidden = layer_hidden(t, l)   // gemma-4 E2B varies FFN width per layer
    // ffn rmsnorm, per position
    let ts_norm1 = prof_ticks()
    rms_batch(s.xb_b, s.x_b, t, t.rms_ffn_off + l * dim, dim, npos)
    prof_add("norm", ts_norm1)
    // gated FFN (batched): hb = act(W1·xb) * (W3·xb) — act/mul elementwise, so batch-flat
    let ts_ffn = prof_ticks()
    mm_b_f(s, s.hb_b, t, fmt_at(t.w1_fmt, l), t.w1_offs[l], s.xb_b, dim, hidden, npos)
    mm_b_f(s, s.hb2_b, t, fmt_at(t.w3_fmt, l), t.w3_offs[l], s.xb_b, dim, hidden, npos)
    prof_add("mm_ffn", ts_ffn)
    let ts_act = prof_ticks()
    gate_batch(s.hb_b, s.hb2_b, c.ffn_act, hidden, npos)   // fused act*gate (exp4 unless act_vec off)
    prof_add("act", ts_act)
    // down projection (batched) + optional post-FFN norm + residual
    let ts_ffn2 = prof_ticks()
    mm_b_f(s, s.xb_b, t, fmt_at(t.w2_fmt, l), t.w2_offs[l], s.hb_b, hidden, dim, npos)
    prof_add("mm_ffn_down", ts_ffn2)   // own bucket: down is long-K + often a different format (Q4_K_M keeps it q6_K)
    let ts_resid1 = prof_ticks()
    if (c.pre_post_norm) {  // Gemma2: post-FFN RMSNorm per position before residual
        rms_batch(s.xb_b, s.xb_b, t, t.rms_post_ffn_off + l * dim, dim, npos)
    }
    add_batch(unsafe(addr(s.x_b[0])), unsafe(addr(s.xb_b[0])), npos * dim)
    // E-series applies out_scale AFTER its PLE block (in ffn_gemma4_prefill) — skip it here when PLE is on
    if (c.layer_out_scale && !has_ple(c)) {  // gemma4: scale the whole layer output (after the residual)
        let os = t.fblob[t.out_scale_off + l]
        scale_inplace(unsafe(addr(s.x_b[0])), os, npos * dim)
    }
    prof_add("act_resid", ts_resid1)
}

// Raw byte move as int64 lanes — the Q8 gather's copy. Integer loads/stores are bit-exact by
// construction with no FP semantics (a float-lane copy of quant bytes could in principle quiet
// sNaN bit patterns on some targets). n8 = byte count / 8.
[unsafe_deref, hint(unsafe_range_check, noalias = d, noalias = s)]
def private copy_int64s(var d : int64?; s : int64 const?; n8 : int64) {
    unsafe {
        for (j in range64(n8)) {
            d[j] = s[j]
        }
    }
}

// Gather one expert bucket's Q8-quantized activation rows (quants + scales) out of the whole-batch
// image: gather row r comes from position moe_bkt[b0+r]/k. The int8 quant rows move as int64 lanes
// (dim % 32 == 0 so dim % 8 == 0); the scales are genuine floats and ride the tuned copy_floats.
def moe_gather_rows(var s : Session; b0, cnt, dim, k : int64; with_bs : bool = false; kform : bool = false) {
    let nb = kform ? dim / 256l : dim / 32l   // kq v2: Q8_K rows carry per-256 scales
    let d8 = dim / 8l
    unsafe {
        var xqp : int64 const?
        var xsp : float const?
        if (kform) {
            xqp = addr < int64 const? >(s.kxqb[0])
            xsp = addr < float const? >(s.kxsb[0])
        } else {
            xqp = addr < int64 const? >(s.xqb[0])
            xsp = addr < float const? >(s.xsb[0])
        }
        var gqp = addr < int64? >(s.moe_gxq[0])
        var gsp = addr(s.moe_gxs[0])
        for (r in range64(cnt)) {
            let p = s.moe_bkt[b0 + r] / k
            copy_int64s(gqp + r * d8, xqp + p * d8, d8)
            copy_floats(gsp + r * nb, xsp + p * nb, nb)
        }
        if (with_bs) {   // kq-expert layers: the per-16 sum rows ride along (dim/16 ints = dim/32 int64s)
            let nb8 = dim / 32l
            var bp : int64 const?
            if (kform) {
                bp = addr < int64 const? >(s.kxbsb[0])
            } else {
                bp = addr < int64 const? >(s.xbsb[0])
            }
            var gbp = addr < int64? >(s.moe_gxbs[0])
            for (r in range64(cnt)) {
                let p = s.moe_bkt[b0 + r] / k
                copy_int64s(gbp + r * nb8, bp + p * nb8, nb8)
            }
        }
    }
}

// Expand one native-MXFP4 expert region [d x n] into EXACT Q8 blocks: q[j] = doubled-e2m1 LUT
// value, scale = e8m0_half(e) — no requantization error. Interleaved-mr backends write the
// repacked form directly (byte-for-byte map); non-interleaved backends expand row-major then repack.
def private expand_mx4_region_q8(t : Model; woff, n, d : int64; @scratch var wq : array<int8>; @scratch var ws : array<float>) { // nolint:STYLE038 — one mx4 region expansion: bounds, unpack, requant; the phases share the scratch buffer
    let total = n * d
    wq |> resize(total)
    ws |> resize(total / 32l)
    var lut : int8[16]
    mxfp4_fill_lut(lut)
    let nblk = total / 32l
    unsafe {
        let lutp = addr(lut[0])   // frame outlives the join, so workers read a live pointer
        let np = addr(t.mxq[woff / 2l])
        let ep = addr(t.mxs[woff / 32l])
        var qp = addr(wq[0])
        var sp = addr(ws[0])
        // scale bytes: 1:1 positional map in both the row-major and the interleaved layout
        maybe_parallel_for(total >= g_requant_par_threshold, 0, int(nblk), get_dispatch_lanes()) $(sb, se) {
            unsafe {
                for (bi in range(sb, se)) {
                    sp[bi] = e8m0_half(uint(ep[bi]))
                }
            }
        }
        if (g_active_mx4_expand_interleaved) {
            // interleaved: mr-row block-groups first, then row-major tail; bias128 stamps need a BIASED LUT copy
            let mr = active_q8_layout_mr()
            let wbias = int(active_q8_wbias())
            let kgv = active_q8_kgroup()
            var blut : int8[16]
            for (i in range(16)) {
                blut[i] = int8(int(lut[i]) + wbias)
            }
            let nbyt = 16l * mr    // nibble bytes per block-group
            let qbyt = 32l * mr    // q8 bytes per block-group
            let ngrp = (d / mr) * (n / 32l)
            let blutp = addr(blut[0])   // frame outlives the join, same as lutp
            if (kgv == 8l) {
                maybe_parallel_for(total >= g_requant_par_threshold, 0, int(ngrp), get_dispatch_lanes()) $(gb, ge) {
                    unsafe {
                        for (bg0 in range(gb, ge)) {
                            let bg = int64(bg0)
                            let nb = bg * nbyt
                            let qb = bg * qbyt
                            for (off in range64(nbyt)) {
                                let j = off / (4l * mr)
                                let rem = off % (4l * mr)
                                let q8o = (j / 2l) * 8l * mr + (rem / 4l) * 8l + (j % 2l) * 4l + rem % 4l
                                let b = int(np[nb + off])
                                qp[qb + q8o] = blutp[b & 15]
                                qp[qb + nbyt + q8o] = blutp[b >> 4]
                            }
                        }
                    }
                }
            } else {
                maybe_parallel_for(total >= g_requant_par_threshold, 0, int(ngrp), get_dispatch_lanes()) $(gb, ge) {
                    unsafe {
                        for (bg0 in range(gb, ge)) {
                            let bg = int64(bg0)
                            let nb = bg * nbyt
                            let qb = bg * qbyt
                            for (off in range64(nbyt)) {
                                let b = int(np[nb + off])
                                qp[qb + off] = blutp[b & 15]
                                qp[qb + nbyt + off] = blutp[b >> 4]
                            }
                        }
                    }
                }
            }
            for (bi in range64(ngrp * mr, nblk)) {   // row tail (d % mr): row-major from here on
                let nb16 = bi * 16l
                let qb = bi * 32l
                for (j in range64(16l)) {
                    let b = int(np[nb16 + j])
                    qp[qb + j] = lutp[b & 15]
                    qp[qb + j + 16l] = lutp[b >> 4]
                }
            }
        } else {
            maybe_parallel_for(total >= g_requant_par_threshold, 0, int(nblk), get_dispatch_lanes()) $(bb, be) {
                unsafe {
                    for (bi0 in range(bb, be)) {
                        let bi = int64(bi0)
                        let nb16 = bi * 16l
                        let qb = bi * 32l
                        for (j in range64(16l)) {
                            let b = int(np[nb16 + j])
                            qp[qb + j] = lutp[b & 15]
                            qp[qb + j + 16l] = lutp[b >> 4]
                        }
                    }
                }
            }
        }
    }
    if (g_active_needs_repack && !g_active_mx4_expand_interleaved) {
        // row-major-expanded scratch on a repack backend: interleave through the backend's own Q8 repack
        repack_q8q8_weight(wq, ws, 0l, n, d)
    }
}

// MoE FFN prefill, grouped: route every position, bucket by expert, run ONE batched GEMM chain per
// touched expert instead of npos*k single-token matmuls. Bit-exact vs the per-position reference
// path (native-MXFP4 experts are the one exception — differ by kernel summation order only).

//! bytes per weight of a repacked plane: the superblock quant payload + its scale row, off the
//! stride table; q8 is 32 quants + an f16 scale per block
def kq_bytes_per_weight(f : KqFmt) : float => kq_sb(f) ? float(kq_qsb(f) + kq_ssb(f)) / float(kq_elems(f)) : 34.0 / 32.0

//! the (position, slot) pairs bucketed by expert - a CSR built in place: moe_cnt[e] ends as expert e's run END, moe_bkt the pairs in expert order
def private moe_prefill_bucket(var s : Session; nk, ne : int64) {
    for (e in range64(ne)) {
        s.moe_cnt[e] = 0l
    }
    for (r in range64(nk)) {
        s.moe_cnt[s.moe_idx_b[r]]++
    }
    var run = 0l
    for (e in range64(ne)) {
        let cn = s.moe_cnt[e]
        s.moe_cnt[e] = run
        run += cn
    }
    for (r in range64(nk)) {
        let e = s.moe_idx_b[r]
        s.moe_bkt[s.moe_cnt[e]] = r
        s.moe_cnt[e]++
    }
}

[arch(at="../ARCHITECTURE_RUNTIME_JOBQUE.md#moe-region-split")]
def private moe_prefill_regions_lpt(t : Model; var s : Session; l, nk, split_cap : int64; skip_gpu_experts : bool = false) : int64 {
    let c = t.config
    let dim = c.dim
    let ne = c.n_expert
    let nfe = c.n_ff_exp
    let cap_reg = split_cap > 0l ? ne + nk / split_cap + 1l : ne
    s.moe_offs1 |> clear(); s.moe_offs1 |> reserve(cap_reg * 3l)
    s.moe_offs3 |> clear(); s.moe_offs3 |> reserve(cap_reg * 3l)
    s.moe_offs2 |> clear(); s.moe_offs2 |> reserve(cap_reg * 3l)
    if (c.moe_exps_bias) {
        s.moe_boffs1 |> clear(); s.moe_boffs1 |> reserve(cap_reg)
        s.moe_boffs3 |> clear(); s.moe_boffs3 |> reserve(cap_reg)
        s.moe_boffs2 |> clear(); s.moe_boffs2 |> reserve(cap_reg)
    }
    s.moe_ord |> clear()
    s.moe_ord |> reserve(ne)   // capacity persists across layers — no per-layer alloc
    for (e in range64(ne)) {
        let b0 = e == 0l ? 0l : s.moe_cnt[e - 1l]
        let cnt = s.moe_cnt[e] - b0
        if (cnt > 0l && !(skip_gpu_experts && s.moe_exp_gpu[e] != int8(0))) {   // a split's device experts take no host region
            s.moe_ord |> push(int2(int(e), int(cnt)))
        }
    }
    lpt_order(s.moe_ord)
    var nreg = 0l
    for (oe in s.moe_ord) {
        let e = int64(oe.x)
        let cnt = int64(oe.y)
        let b0 = e == 0l ? 0l : s.moe_cnt[e - 1l]
        let eg = l * ne + e
        let base = e * dim * nfe
        var sub0 = 0l
        while (sub0 < cnt) {   //! sub-regions share the expert's weights; the bias lists repeat per sub-region
            let scnt = split_cap > 0l ? min(cnt - sub0, split_cap) : cnt
            s.moe_offs1 |> push(t.we1_offs[l] + base)   // nolint:STYLE012 — loop-append into reused scratch
            s.moe_offs1 |> push(b0 + sub0)
            s.moe_offs1 |> push(scnt)
            s.moe_offs3 |> push(t.we3_offs[l] + base)   // nolint:STYLE012 — loop-append into reused scratch
            s.moe_offs3 |> push(b0 + sub0)
            s.moe_offs3 |> push(scnt)
            s.moe_offs2 |> push(t.we2_offs[l] + base)   // nolint:STYLE012 — loop-append into reused scratch
            s.moe_offs2 |> push(b0 + sub0)
            s.moe_offs2 |> push(scnt)
            if (c.moe_exps_bias) {
                s.moe_boffs1 |> push(t.web1_off + eg * nfe)
                s.moe_boffs3 |> push(t.web3_off + eg * nfe)
                s.moe_boffs2 |> push(t.web2_off + eg * dim)
            }
            nreg++
            sub0 += scnt
        }
    }
    return nreg
}

//! the raw down rows land in s.moe_gout in bucket order; the down biases add before the routed weight scales a row
def private moe_prefill_fused_cpu(t : Model; var s : Session; l, nreg, nk, ts_g1 : int64) {
    let c = t.config
    let dim = c.dim
    let nfe = c.n_ff_exp
    let f1 = fmt_at(t.we1_fmt, l)
    let f2 = fmt_at(t.we2_fmt, l)
    let f3 = fmt_at(t.we3_fmt, l)
    mm_b_f_groupn(s.moe_ghb, t, f1, s.moe_offs1, s.moe_boffs1, c.moe_exps_bias, nreg, s.moe_gxq, s.moe_gxs, s.moe_gxbs, dim, nfe)
    mm_b_f_groupn(s.moe_ghb2, t, f3, s.moe_offs3, s.moe_boffs3, c.moe_exps_bias, nreg, s.moe_gxq, s.moe_gxs, s.moe_gxbs, dim, nfe)
    prof_add("mm_gemm", ts_g1)
    let ts_act = prof_ticks()
    gate_batch(s.moe_ghb, s.moe_ghb2, c.ffn_act, nfe, nk)
    prof_add("act", ts_act)
    requant_rows_f(f2, s.moe_ghb, nfe, nk, s.moe_hq, s.moe_hs, s.moe_hbs)
    let ts_g3 = prof_ticks()
    mm_b_f_groupn(s.moe_gout, t, f2, s.moe_offs2, s.moe_boffs2, c.moe_exps_bias, nreg, s.moe_hq, s.moe_hs, s.moe_hbs, nfe, dim)
    prof_add("mm_gemm", ts_g3)
}

def private moe_prefill_park(var s : Session; nk, dim : int64) {
    trace_tag(TRACE_TAG_PARK)
    let ts_park = prof_ticks()
    unsafe {
        let gp = addr < float const? >(s.moe_gout[0])
        var ep = addr(s.moe_eout[0])
        let bp = addr < int64 const? >(s.moe_bkt[0])
        maybe_parallel_for(nk * dim >= g_act_par_threshold, 0, int(nk), get_dispatch_lanes()) $(rb, re) {
            unsafe {
                for (j in range(rb, re)) {
                    let jj = int64(j)
                    copy_floats(ep + bp[jj] * dim, gp + jj * dim, dim)
                }
            }
        }
    }
    prof_add("moe_park", ts_park)
}

//! one mx4 region at `off` (`n` in, `d` out) expanded to Q8 into the scratch `wq` / `ws`, then its GEMM over `cnt` Q8_0 rows into `y`
def private moe_expert_mx4_mm(t : Model; var y : array<float>; @scratch var wq : array<int8>; @scratch var ws : array<float>;
                              xq : array<int8>; xs : array<float>; off, n, d, cnt : int64) {
    let ts_ex = prof_ticks()
    expand_mx4_region_q8(t, off, n, d, wq, ws)
    prof_add("moe_expand", ts_ex)
    let ts_g = prof_ticks()
    matmul_q8q8_batch(y, wq, ws, xq, xs, n, d, cnt)
    prof_add("mm_gemm", ts_g)
}

//! one expert's gate and up GEMMs over its `cnt` gathered rows (`moe_gather_rows`'s image) into the hidden panels: the stacks'
//! batch tiles in their own forms, or on an mx4 stack with no native mx4 batch kernel each region expanded to Q8 first
def moe_expert_gate_up(t : Model; var s : Session; f1, f3 : KqFmt; off1, off3, dim, nfe, cnt : int64) {
    if (!t.experts_mx4 || g_active_mx4_native_batch) {
        mm_b_f_pre(s.moe_ghb, t, f1, off1, s.moe_gxq, s.moe_gxs, s.moe_gxbs, dim, nfe, cnt)
        mm_b_f_pre(s.moe_ghb2, t, f3, off3, s.moe_gxq, s.moe_gxs, s.moe_gxbs, dim, nfe, cnt)
        return
    }
    moe_expert_mx4_mm(t, s.moe_ghb, s.mx4_wq, s.mx4_ws, s.moe_gxq, s.moe_gxs, off1, dim, nfe, cnt)
    moe_expert_mx4_mm(t, s.moe_ghb2, s.mx4_wq, s.mx4_ws, s.moe_gxq, s.moe_gxs, off3, dim, nfe, cnt)
}

//! ... and its down GEMM over the requantized hidden rows into the parked down rows, the same two forms
def moe_expert_down(t : Model; var s : Session; f2 : KqFmt; off2, dim, nfe, cnt : int64) {
    if (!t.experts_mx4 || g_active_mx4_native_batch) {
        mm_b_f_pre(s.moe_gout, t, f2, off2, s.moe_hq, s.moe_hs, s.moe_hbs, nfe, dim, cnt)
        return
    }
    moe_expert_mx4_mm(t, s.moe_gout, s.mx4_wq, s.mx4_ws, s.moe_hq, s.moe_hs, off2, nfe, dim, cnt)
}

//! one batched GEMM chain per touched expert (the unfused arm); the raw down rows park for the ordered reduce; under `split`
//! the experts marked in s.moe_exp_gpu are the device's and take no chain here
def private moe_prefill_per_expert(t : Model; var s : Session; l : int64; moe_kform : bool; skip_gpu_experts : bool = false) {
    for (e in range64(t.config.n_expert)) {
        let cnt = s.moe_cnt[e] - (e == 0l ? 0l : s.moe_cnt[e - 1l])
        if (cnt == 0l || (skip_gpu_experts && s.moe_exp_gpu[e] != int8(0))) {
            continue
        }
        moe_prefill_expert_chain(t, s, l, e, moe_kform)
    }
}

var private g_rare_batched_pin = -1   //! `set_rare_batched`'s pin: -1 reads the environment

//! the batched expert cores on the one-pass lane (`DASLLAMA_RARE_BATCHED`): an expert's rows through the tiles, the plane read once; off = the rows core a row
def rare_batched_on() : bool => g_rare_batched_pin >= 0 ? g_rare_batched_pin == 1 : g_env_engine.rare_batched

def set_rare_batched(pin : int) {
    g_rare_batched_pin = pin
}

def rare_batched_pin : int => g_rare_batched_pin

//! the formats whose device layout a row-major kernel reads: every member the discrete homes stamp (`kq_discrete_unstamped`)
def rm_dev_serves(f : KqFmt) : bool {
    return (f == KqFmt.q8 || f == KqFmt.iq4nl32 || f == KqFmt.q4032 || f == KqFmt.q51 || f == KqFmt.q5032 || f == KqFmt.mx4 || f == KqFmt.q20 || f == KqFmt.q10
        || f == KqFmt.k4 || f == KqFmt.k5 || f == KqFmt.k6 || f == KqFmt.k3 || f == KqFmt.k2 || f == KqFmt.tq2 || f == KqFmt.tq1 || f == KqFmt.q40
        || f == KqFmt.iq4nl || f == KqFmt.iq4xs || f == KqFmt.iq3s4 || f == KqFmt.nv4
        || f == KqFmt.iq3s || f == KqFmt.iq3xxs || f == KqFmt.iq2s || f == KqFmt.iq2xs || f == KqFmt.iq2xxs || f == KqFmt.iq1s || f == KqFmt.iq1m)
}

//! one plane of the routed triple as the lanes read it: the tier's pinned device-layout stack, read through the format's
//! row-major kernel - its format and the strides a region's offset resolves through, taken in the main context
struct private RarePlane {
    f : KqFmt
    bb : DevBlockBytes     //! bytes a block in each plane (the scale plane's a unit of `sgroup` blocks), elements a block: 256 or 32
    base : int64           //! the stack's first element (the region offsets are relative to it)
    ege : int64            //! an expert's elements, the stack's slots an expert each
    view : MoeGpuStreamView   //! the cache's layout of the stack, captured in the main context: a lane resolves experts off it alone
}

//! the device-plane pointers of the block at `woff` of a device-served plane: its expert's cache slot off the captured view plus
//! the block's offset inside the expert; an expert the cache does not hold is a panic by name (the window's fetch missed it)
def private rare_dev_ptrs(p : RarePlane; woff : int64) : tuple<q : uint8 const?; s : uint8 const?> {
    let e = (woff - p.base) / p.ege
    unsafe {
        let s = p.view.slot_of[e]
        if (s < 0) {
            panic("dasLLAMA: the rare rail asked for expert {e} of the streamed stack at {p.base} (fmt {int(p.f)}), which the expert cache does not hold")
        }
        let blk = (woff - p.base - e * p.ege) / p.bb.belems
        if (s >= STREAM_RING_BASE) {   //! a ring slot holds the expert's page-widened lane span: its bytes start the lane skew in
            let r = int64(s - STREAM_RING_BASE)
            return (q = p.view.ring_q + r * p.view.ring_qlen + stream_page_span(p.view.qoff, p.view.qlen, e).skew + blk * p.bb.qsb,
                    s = p.view.ring_s + r * p.view.ring_slen + stream_page_span(p.view.soff, p.view.slen, e).skew + dev_scale_off(p.bb, blk))
        }
        return (q = p.view.q + int64(s) * p.view.qlen + blk * p.bb.qsb, s = p.view.s + int64(s) * p.view.slen + dev_scale_off(p.bb, blk))
    }
}

//! layer `l`'s routed triple in plane order gate, up, down: each plane's format and its stack's offset
def private expert_planes(t : Model; l : int64) : tuple<fmts : KqFmt[3]; offs : int64[3]> =>
    (fmts = fixed_array(expert_fmt(t, t.we1_fmt, l), expert_fmt(t, t.we3_fmt, l), expert_fmt(t, t.we2_fmt, l)), offs = fixed_array(t.we1_offs[l], t.we3_offs[l], t.we2_offs[l]))

//! expert `e`'s three planes of layer `l` in the cache, read off the lane into the ring where absent; false where the layer's stacks are not device-served
def rare_fetch_expert(t : Model; l, e : int64) : bool {
    let ep = expert_planes(t, l)
    for (f, off in ep.fmts, ep.offs) {
        return false if (!moe_gpu_stream_fetch(off, int(f), e))
    }
    return true
}

//! the experts of regions [lo, hi] of s.moe_ord in the cache: every one queued in the list's order, then each waited for
def private rare_fetch_regions(t : Model; s : Session; l, lo, hi : int64) {
    for (r in range64(lo, hi + 1l)) {
        rare_request_expert(t, l, int64(s.moe_ord[r].x))
    }
    for (r in range64(lo, hi + 1l)) {
        rare_fetch_expert(t, l, int64(s.moe_ord[r].x))
    }
}

var @exact_size g_expert_heat : array<int64>   //! the picks a (layer, expert) took since the load - a window's rows, a token's one: the expert cache's profile
var g_expert_heat_layers = 0l      //! the profile's shape
var g_expert_heat_experts = 0l

//! the layers the profile covers: the trunk's and the NextN head's, whose experts route and stream like a trunk layer's
def expert_heat_layer_count(t : Model) : int64 => t.config.n_layers + t.config.n_layer_nextn

//! the profile sized to the model, zero, at the first pick after a load
[cold_path]
def private expert_heat_make(t : Model) {
    g_expert_heat_layers = expert_heat_layer_count(t)
    g_expert_heat_experts = t.config.n_expert
    g_expert_heat |> reserve_resize(g_expert_heat_layers * g_expert_heat_experts)
}

def expert_heat_add(t : Model; l, e, rows : int64) {
    if (empty(g_expert_heat)) {
        expert_heat_make(t)
    }
    g_expert_heat[l * g_expert_heat_experts + e] += rows
}

def private expert_heat_add_regions(t : Model; s : Session; l, lo, hi : int64) {
    for (r in range64(lo, hi + 1l)) {
        expert_heat_add(t, l, int64(s.moe_ord[r].x), int64(s.moe_ord[r].y))
    }
}

//! expert `e`'s three planes of layer `l` queued for the readers where the cache lacks them (the call returns at once)
def private rare_request_expert(t : Model; l, e : int64) {
    let ep = expert_planes(t, l)
    for (f, off in ep.fmts, ep.offs) {
        moe_gpu_stream_request(off, int(f), e)
    }
}

def private rare_expert_ready(t : Model; l, e : int64) : bool {
    let ep = expert_planes(t, l)
    for (f, off in ep.fmts, ep.offs) {
        return false if (!moe_gpu_stream_ready(off, int(f), e))
    }
    return true
}

var private @scratch g_rot_ord : array<int2>
var private @scratch g_rot_offs : array<int64>

//! regions [a, h] of the window's list moved under regions [lo, a): the list and its three offset tables stay one order
def private moe_regions_rotate(var s : Session; lo, a, h : int64) {
    let nb = a - lo
    let n = h - lo + 1l
    ensure_length(g_rot_ord, n)
    for (i in range64(n)) {
        g_rot_ord[i] = s.moe_ord[lo + (i < n - nb ? nb + i : i - (n - nb))]
    }
    for (i in range64(n)) {
        s.moe_ord[lo + i] = g_rot_ord[i]
    }
    moe_offs_rotate(s.moe_offs1, lo, nb, n)
    moe_offs_rotate(s.moe_offs3, lo, nb, n)
    moe_offs_rotate(s.moe_offs2, lo, nb, n)
}

//! one offset table's triples of regions [lo, lo + n) rotated by `nb`: the last n - nb triples first
def private moe_offs_rotate(var offs : array<int64>; lo, nb, n : int64) {
    ensure_length(g_rot_offs, n * 3l)
    for (i in range64(n)) {
        let src = lo + (i < n - nb ? nb + i : i - (n - nb))
        for (j in range64(3l)) {
            g_rot_offs[i * 3l + j] = offs[src * 3l + j]
        }
    }
    for (i in range64(n * 3l)) {
        offs[lo * 3l + i] = g_rot_offs[i]
    }
}

//! every expert of the window's `nreg` regions readable now: the meet will rotate no region under the host's claim
def rare_window_ready(t : Model; s : Session; l, nreg : int64) : bool => rare_ready_prefix(t, s, l, 0l, nreg) == nreg

//! the regions [g, g_hi) cut at the first expert the cache does not hold yet: the device's bundle is the ready prefix
def private rare_ready_prefix(t : Model; s : Session; l, g, g_hi : int64) : int64 {
    for (r in range64(g, g_hi)) {
        return r if (!rare_expert_ready(t, l, int64(s.moe_ord[r].x)))
    }
    return g_hi
}

//! a lane's scratch for the batched rail: an expert's activation rows gathered contiguous
struct private RareLane {
    xq : array<int8>
    xs : array<float>
    xbs : array<int>
    tq : array<int8>    //! a padded tile's four activation rows, their scales and sums, and its four result rows
    ts : array<float>
    tbs : array<int>
    ty : array<float>
}

struct private RareLaneP {
    xq : int8?
    xs : float?
    xbs : int?
    tq : int8?
    ts : float?
    tbs : int?
    ty : float?
    hist : int64?   //! RARE_HIST_N pairs of (runs, us) by run row count, this lane's (the gpu_prof report)
}

let private RARE_HIST_N = 6l   //! 1, 2, 3, 4-7, 8-15, 16+ rows a run
let private RARE_LANE_STATS = RARE_HIST_N * 2l + 3l   //! a lane's stats: the histogram's (runs, us) pairs, the rows its device-plane cores served, their us, and the us from the dispatch's start to the lane's last chunk's end

var g_rare_dev_rows = 0l   //! the rows the rare rail read off the device planes, every layer and window (the matrix's witness)

def private rare_hist_bin(ntok : int64) : int64 => ntok <= 3l ? ntok - 1l : (ntok < 8l ? 3l : (ntok < 16l ? 4l : 5l))

var private @scratch g_rare_lanes : array<RareLane>
var private @scratch g_rare_lanep : array<RareLaneP>
var private @scratch g_rare_hist : array<int64>

//! the lanes' scratch sized for `rows` rows of `n`, its pointers taken here in the main context
def private rare_lanes_size(rows, n, xs_per_row, xbs_per_row, tile_n : int64) : RareLaneP? {
    let slots = get_dispatch_slot_bound()
    ensure_length(g_rare_lanes, int64(slots))
    ensure_length(g_rare_lanep, int64(slots))
    ensure_length(g_rare_hist, int64(slots) * RARE_LANE_STATS)
    for (h in g_rare_hist) {
        h = 0l
    }
    unsafe {
        for (i in range(slots)) {
            var ln & = g_rare_lanes[i]
            ensure_length(ln.xq, rows * n)
            ensure_length(ln.xs, rows * xs_per_row)
            ensure_length(ln.xbs, max(rows * xbs_per_row, 1l))
            ensure_length(ln.tq, tile_n * 4l)
            ensure_length(ln.ts, tile_n * 4l)
            ensure_length(ln.tbs, tile_n * 4l)
            ensure_length(ln.ty, tile_n * 4l)
            g_rare_lanep[i] = RareLaneP(xq = addr(ln.xq[0]), xs = addr(ln.xs[0]), xbs = addr(ln.xbs[0]), tq = addr(ln.tq[0]), ts = addr(ln.ts[0]),
                tbs = addr(ln.tbs[0]), ty = addr(ln.ty[0]), hist = addr(g_rare_hist[int64(i) * RARE_LANE_STATS]))
        }
        return addr(g_rare_lanep[0])
    }
}

//! the region at element offset `woff` of plane `p` as a batched GEMM over `ntok` contiguous activation rows, on the calling
//! lane: four rows a tile through the format's row-major tile, the tail a row - or, where it holds `pad` rows or more
//! (`pad` 2 or 3), one more tile over the lane's scratch, whose spare rows read what the scratch last held and are dropped
def private rare_batch_core(p : RarePlane; var yp : float?; woff : int64; xq : int8 const?; xs : float const?; xbs : int const?; n, d, ntok, pad : int64; var ln : RareLaneP) {
    unsafe {
        let t_dev = ref_time_ticks()
        var t = 0l
        let xs_row = n / p.bb.belems   // a superblock plane's activation carries a scale a superblock, the rest a 32-block; the Q8_K sums sixteen a superblock
        let ptrs = rare_dev_ptrs(p, woff)
        while (t + 4l <= ntok) {
            rm_dev_tile4(p, yp + t * d, ptrs.q, ptrs.s, xq + t * n, xs + t * xs_row, xbs != null ? xbs + t * (n / 16l) : null, n, d)
            t += 4l
        }
        let left = ntok - t
        if (pad > 0l && left >= pad) {
            memcpy(ln.tq, xq + t * n, left * n)
            memcpy(ln.ts, xs + t * xs_row, left * xs_row * 4l)
            if (xbs != null) {
                memcpy(ln.tbs, xbs + t * (n / 16l), left * (n / 16l) * 4l)
            }
            rm_dev_tile4(p, ln.ty, ptrs.q, ptrs.s, ln.tq, ln.ts, xbs != null ? ln.tbs : null, n, d)
            memcpy(yp + t * d, ln.ty, left * d * 4l)
            t = ntok
        }
        while (t < ntok) {
            rare_rows_core(p, yp + t * d, woff, xq + t * n, xs + t * xs_row, xbs != null ? xbs + t * (n / 16l) : null, n, 0l, d)
            t++
        }
        ln.hist[RARE_HIST_N * 2l + 1l] += get_time_nsec(t_dev) / 1000l
    }
}

//! the plane record of format `f`'s stack at `woff`: the tier's pinned device-layout planes; `on` false where no pinned
//! stack holds it (no stream mirror) or the format has no row-major kernel
[arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#streamed-layer-arena")]
def private rare_plane(t : Model; f : KqFmt; woff : int64) : tuple<on : bool; p : RarePlane> {
    var p = RarePlane(f = f, base = woff, ege = expert_elems(t.config))
    return (on = false, p = p) if (!rm_dev_serves(f))
    p.view = moe_gpu_stream_view(woff, int(f))
    return (on = false, p = p) if (p.view.q == null)
    p.bb = dev_block_bytes(f)
    return (on = true, p = p)
}

//! four activation rows against every row of a device plane's region at `dq` / `ds` through the format's row-major
//! tile, token t's row at yp + t * d
def private rm_dev_tile4(p : RarePlane; var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64) {   // nolint:STYLE037 - kq_fmt_stamp's generated arms, one a format
    let f = p.f
    kq_fmt_stamp(f) $(F) {
        rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d, F)
    }
}

//! the region at element offset `woff` of plane `p` dotted with one activation row over rows [rb, re), on the calling lane
def private rare_rows_core(p : RarePlane; var yp : float?; woff : int64; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64) {   // nolint:STYLE037 - kq_fmt_stamp's generated arms, one a format
    let ptrs = rare_dev_ptrs(p, woff)
    let f = p.f
    kq_fmt_stamp(f) $(F) {
        rm_gemv_gen(yp, ptrs.q, ptrs.s, xq, xs, xbs, n, rb, re, F)
    }
}

//! `k` rows of `width` in `y`, row j plus expert `idx[j]`'s bias row of layer `l` (`bias_off`: the gate, up or down bias
//! plane in fblob, `width` floats an expert): the rail's GEMVs carry no bias, so a biased stack's rows take theirs here
def private rail_add_bias(t : Model; l : int64; var y : array<float>; idx : array<int64>; k, width, bias_off : int64) {
    let base = bias_off + l * t.config.n_expert * width
    for (j in range64(k)) {
        add_bias(y, j * width, t.fblob, base + idx[j] * width, width)
    }
}

//! whether layer l's routed triple is the tier's pinned device-layout stack, so the host's share of its picks reads it through
//! the rail (one copy of a streamed layer's experts): every plane held pinned in a format a row-major kernel reads
def private rare_dev_layer(t : Model; l : int64) : bool {
    let ep = expert_planes(t, l)
    for (f, off in ep.fmts, ep.offs) {
        return false if (!rare_plane(t, f, off).on)
    }
    return true
}

var g_rare_dec_rows = 0l   //! the (row, expert) pairs a token's or a window's host sum read off the device planes (the decode cells' witness)
var g_rare_slot_copies = 0l   //! the hot pool slots filled off a streamed layer's pinned mirror (the pool's witness that no planar plane was read)

//! a planar read of layer `l`'s experts on a trimmed GPU lane is a panic by name: the lane carries no planar family
[cold_path]
def trim_planar_guard(t : Model; l : int64; what : string) {
    if (t.planes_trimmed) {
        panic("dasLLAMA: planes_trimmed GPU lane - {what} would read routed layer {l}'s experts off the planar planes the lane does not carry (the stream mirror or the rare rail declined this run; the decline line above)")
    }
}

//! the expert plane at `eoff` of the stack at `base` copied in the device layout off the tier's pinned mirror into `wq` / `ws`;
//! false where no pinned mirror holds the stack
def rare_expert_slot_copy(t : Model; f : KqFmt; n, rows, base, eoff : int64; @scratch var wq : array<uint8>; @scratch var ws : array<uint8>) : bool {
    return false if (!rm_dev_serves(f) || !moe_gpu_stream_fetch(base, int(f), (eoff - base) / (t.config.dim * t.config.n_ff_exp)))
    let rp = rare_plane(t, f, base)   //! after the fetch: the ring the view carries may be born by it
    return false if (!rp.on)
    let p = rp.p
    let ptrs = rare_dev_ptrs(p, eoff)
    let nblk = n * rows / p.bb.belems
    let sbytes = dev_scale_bytes(p.bb, nblk)
    wq |> grow_resize(nblk * p.bb.qsb)
    ws |> grow_resize(sbytes)
    unsafe {
        memcpy(addr<void?>(wq[0]), reinterpret<void const?>(ptrs.q), nblk * p.bb.qsb)
        memcpy(addr<void?>(ws[0]), reinterpret<void const?>(ptrs.s), sbytes)
    }
    g_rare_slot_copies++
    return true
}

//! the jobs a rail pass hands the lanes (DASLLAMA_MOE_RAIL_JOBS a lane)
def private rail_jobs : int => get_dispatch_lanes() * clamp(int(g_env_engine.moe_rail_jobs), 1, 16)

//! a rail pass's split of `nreg` regions of `d` rows over `jobs` jobs: the rows a chunk (whole eights, two work items a job at
//! least) and the chunks a region
def private rail_split(nreg, d : int64; jobs : int) : tuple<rows8 : int64; nchunks : int64> {
    let nch = clamp((2l * int64(jobs) + nreg - 1l) / nreg, 1l, d / 8l)
    let rows = (d + nch - 1l) / nch
    let rows8 = (rows + 7l) / 8l * 8l
    return (rows8 = rows8, nchunks = (d + rows8 - 1l) / rows8)
}

var private @scratch g_rail_stages : array<int3>

//! the one-row rail's passes over the first `k` picks as ONE team dispatch of four stages - the gate, the up, the activation
//! with the hidden rows' requant (one job), the down - so the lanes' copies of the work are made once a layer. A stage reads
//! the session's rows through its pointer where it runs: the requant's rows are the down's feed
def private rail_staged(t : Model; var s : Session; l, k : int64; p1, p3, p2 : RarePlane; f1, f3, f2 : KqFmt) {   // nolint:STYLE038 - one team dispatch: the four stages' body shares the pointers hoisted ahead of it
    let c = t.config
    let dim = c.dim
    let nfe = c.n_ff_exp
    let ege = expert_elems(c)
    let jobs = rail_jobs()
    let gu = rail_split(k, nfe, jobs)
    let dn = rail_split(k, dim, jobs)
    g_rail_stages |> resize(4)
    g_rail_stages[0] = int3(0, int(k * gu.nchunks), jobs)
    g_rail_stages[1] = int3(0, int(k * gu.nchunks), jobs)
    g_rail_stages[2] = int3(0, 1, 1)
    g_rail_stages[3] = int3(0, int(k * dn.nchunks), jobs)
    var w1, w3, w2 : int64[RDEC_RAIL_PICKS]
    for (j in range64(k)) {
        w1[j] = t.we1_offs[l] + s.moe_idx[j] * ege
        w3[j] = t.we3_offs[l] + s.moe_idx[j] * ege
        w2[j] = t.we2_offs[l] + s.moe_idx[j] * ege
    }
    unsafe {
        let tp = addr(t)
        var sp = addr(s)
        let pp1 = addr(p1)
        let pp3 = addr(p3)
        let pp2 = addr(p2)
        let wp1 = addr<int64 const?>(w1[0])
        let wp3 = addr<int64 const?>(w3[0])
        let wp2 = addr<int64 const?>(w2[0])
        let sb1 = kq_sb(f1)
        let sb3 = kq_sb(f3)
        let sb2 = kq_sb(f2)
        let gu_rows8 = gu.rows8
        let gu_n = gu.nchunks
        let dn_rows8 = dn.rows8
        let dn_n = dn.nchunks
        let act = c.ffn_act
        let bias = c.moe_exps_bias
        let vec = get_act_vec()
        team_parallel_stages(g_rail_stages) <| @(stage : int; jb : int; je : int) {   // nolint:PERF026,LINT019 - dispatch-API lambda capture, see attention_chain_decode; the hot region enters from the resident driver
            unsafe {
                var S & = *sp
                if (stage < 2) {
                    let sb = stage == 0 ? sb1 : sb3
                    let pp = stage == 0 ? pp1 : pp3
                    let wp = stage == 0 ? wp1 : wp3
                    var y = stage == 0 ? addr(S.moe_gu[0]) : addr(S.moe_gu2[0])
                    let xq = sb ? addr<int8 const?>(S.kxq[0]) : addr<int8 const?>(S.moe_xq[0])
                    let xs = sb ? addr<float const?>(S.kxs[0]) : addr<float const?>(S.moe_xs[0])
                    var xb : int const?
                    if (sb) {
                        xb = addr<int const?>(S.kxbs[0])
                    }
                    for (w in range(jb, je)) {
                        let j = int64(w) / gu_n
                        let rb = (int64(w) % gu_n) * gu_rows8
                        rare_rows_core(*pp, y + j * nfe, wp[j], xq, xs, xb, dim, rb, min(nfe, rb + gu_rows8))
                    }
                } elif (stage == 2) {
                    if (bias) {
                        rail_add_bias(*tp, l, S.moe_gu, S.moe_idx, k, nfe, tp.web1_off)
                        rail_add_bias(*tp, l, S.moe_gu2, S.moe_idx, k, nfe, tp.web3_off)
                    }
                    gate_rows(addr(S.moe_gu[0]), addr<float const?>(S.moe_gu2[0]), act, vec, nfe, 0, int(k))   // a lane's fork context: the serial cores alone
                    var bp : int?
                    if (sb2) {
                        bp = addr(S.moe_dbs[0])
                    }
                    requant_rows_ptr(sb2, addr<float const?>(S.moe_gu[0]), nfe, addr(S.moe_dq[0]), addr(S.moe_ds[0]), bp, 0, int(k))
                } else {
                    let xq = addr<int8 const?>(S.moe_dq[0])
                    let xs = addr<float const?>(S.moe_ds[0])
                    var xb : int const?
                    if (sb2) {
                        xb = addr<int const?>(S.moe_dbs[0])
                    }
                    let per = kq_unit(sb2)
                    var y = addr(S.moe_dn[0])
                    for (w in range(jb, je)) {
                        let j = int64(w) / dn_n
                        let rb = (int64(w) % dn_n) * dn_rows8
                        let xo = j * nfe
                        rare_rows_core(*pp2, y + j * dim, wp2[j], xq + xo, xs + xo / per, xb != null ? xb + xo / 16l : null, nfe, rb, min(dim, rb + dn_rows8))
                    }
                }
            }
        }
    }
    if (c.moe_exps_bias) {
        rail_add_bias(t, l, s.moe_dn, s.moe_idx, k, dim, t.web2_off)
    }
}

//! one GEMV pass of the one-row rail: `nreg` regions of plane `p` - region j's weights at `woffs[j]`, its activation row the
//! `xoffs[j]`th of the image (`xq`, `xs` a scale every `xs_per` elements, `xbs` a sum every 16) - each region's `d` rows split
//! into `nch` chunks, one fork over the (region, chunk) pairs, region j's row into `y + j * d`
def private rm_rail_pass(p : RarePlane; var y : float?; woffs, xoffs : int64 const?; nreg : int64; xq : int8 const?; xs : float const?; xbs : int const?; xs_per, n, d : int64) {
    let jobs = rail_jobs()
    let split = rail_split(nreg, d, jobs)
    let rows8 = split.rows8
    let nchunks = split.nchunks
    unsafe {
        maybe_parallel_for_indexed(0, int(nreg * nchunks), jobs) $(_slot, jb, je) {
            unsafe {
                for (w in range(jb, je)) {
                    let j = int64(w) / nchunks
                    let rb = (int64(w) % nchunks) * rows8
                    let re = min(d, rb + rows8)
                    let xo = xoffs[j]
                    rare_rows_core(p, y + j * d, woffs[j], xq + xo, xs + xo / xs_per, xbs != null ? xbs + xo / 16l : null, n, rb, re)
                }
            }
        }
    }
}

//! the one-row rail's down leg: pick j's requantized row (s.moe_dq, `dsb` its Q8_K form) through its expert's down plane into
//! s.moe_dn's row j, plus that expert's down bias where the stack carries one
def private rail_down_pass(t : Model; var s : Session; l, k : int64; p2 : RarePlane; dsb : bool) {
    let c = t.config
    let dim = c.dim
    let nfe = c.n_ff_exp
    let ege = expert_elems(c)
    var woffs, xoffs : int64[RDEC_RAIL_PICKS]
    let ts_down = prof_ticks()
    unsafe {
        for (j in range64(k)) {
            woffs[j] = t.we2_offs[l] + s.moe_idx[j] * ege
            xoffs[j] = j * nfe   //! each down reads its own requantized row
        }
        rm_rail_pass(p2, addr(s.moe_dn[0]), addr<int64 const?>(woffs[0]), addr<int64 const?>(xoffs[0]), k, addr<int8 const?>(s.moe_dq[0]),
            addr<float const?>(s.moe_ds[0]), dsb ? addr<int const?>(s.moe_dbs[0]) : null, kq_unit(dsb), nfe, dim)
    }
    if (c.moe_exps_bias) {
        rail_add_bias(t, l, s.moe_dn, s.moe_idx, k, dim, t.web2_off)
    }
    prof_add("mm_moe_dn", ts_down)
}

//! the driver's clock over the one-row rail's parts, in their order from 0 (the feed): a profile's split of the host's miss sum
typedef MoeRailLapFn = function<(part : int) : void>

[unused_argument(part)]
def private moe_rail_lap_none(part : int) {}

var private g_moe_rail_lap = @@moe_rail_lap_none

def public set_moe_rail_lap_fn(lap : MoeRailLapFn) {
    g_moe_rail_lap = lap
}

[init, boot_restore]
def private restore_blocks_fn_defaults {}

//! the one-row rail as a job a pick: the pick's whole chain - gate, up, activation, requantize, down - on one lane
//! (DASLLAMA_MOE_RAIL_EXPERT_JOBS: the A/B arm of the staged dispatch, which cuts each pass by rows over every lane)
def private rail_expert_jobs(t : Model; var s : Session; l, k : int64; p1, p3, p2 : RarePlane; f1, f3, f2 : KqFmt) {
    let c = t.config
    let dim = c.dim
    let nfe = c.n_ff_exp
    let ege = expert_elems(c)
    let sb1 = kq_sb(f1)
    let sb3 = kq_sb(f3)
    let sb2 = kq_sb(f2)
    let per = kq_unit(sb2)
    let act = c.ffn_act
    let vec = get_act_vec()
    let biased = c.moe_exps_bias
    let bias_l = l * c.n_expert
    let we1 = t.we1_offs[l]
    let we3 = t.we3_offs[l]
    let we2 = t.we2_offs[l]
    unsafe {
        let b1 = biased ? addr<float const?>(t.fblob[t.web1_off + bias_l * nfe]) : null
        let b3 = biased ? addr<float const?>(t.fblob[t.web3_off + bias_l * nfe]) : null
        let idx = addr<int64 const?>(s.moe_idx[0])
        let xq1 = sb1 ? addr<int8 const?>(s.kxq[0]) : addr<int8 const?>(s.moe_xq[0])
        let xs1 = sb1 ? addr<float const?>(s.kxs[0]) : addr<float const?>(s.moe_xs[0])
        let xq3 = sb3 ? addr<int8 const?>(s.kxq[0]) : addr<int8 const?>(s.moe_xq[0])
        let xs3 = sb3 ? addr<float const?>(s.kxs[0]) : addr<float const?>(s.moe_xs[0])
        var xb1, xb3 : int const?
        if (sb1) {
            xb1 = addr<int const?>(s.kxbs[0])
        }
        if (sb3) {
            xb3 = addr<int const?>(s.kxbs[0])
        }
        var gu = addr(s.moe_gu[0])
        var gu2 = addr(s.moe_gu2[0])
        var dq = addr(s.moe_dq[0])
        var ds = addr(s.moe_ds[0])
        var dbs : int?
        if (sb2) {
            dbs = addr(s.moe_dbs[0])
        }
        var dn = addr(s.moe_dn[0])
        maybe_parallel_for_indexed(0, int(k), int(k)) $(_slot, jb, je) {
            unsafe {
                for (w in range(jb, je)) {
                    let j = int64(w)
                    let e = idx[j]
                    rare_rows_core(p1, gu + j * nfe, we1 + e * ege, xq1, xs1, xb1, dim, 0l, nfe)
                    rare_rows_core(p3, gu2 + j * nfe, we3 + e * ege, xq3, xs3, xb3, dim, 0l, nfe)
                    if (biased) {
                        axpy(gu + j * nfe, b1 + e * nfe, 1.0, nfe)
                        axpy(gu2 + j * nfe, b3 + e * nfe, 1.0, nfe)
                    }
                    gate_rows(gu, gu2, act, vec, nfe, w, w + 1)
                    requant_rows_ptr(sb2, gu, nfe, dq, ds, dbs, w, w + 1)
                    let xo = j * nfe
                    rare_rows_core(p2, dn + j * dim, we2 + e * ege, dq + xo, ds + xo / per, dbs != null ? dbs + xo / 16l : null, nfe, 0l, dim)
                }
            }
        }
    }
    if (c.moe_exps_bias) {
        rail_add_bias(t, l, s.moe_dn, s.moe_idx, k, dim, t.web2_off)
    }
}

var private g_rail_calls = 0l     //! the one-row rail's calls with a pick since the last `moe_rail_stats_take`, their picks, their time, us
var private g_rail_experts = 0l
var private g_rail_us = 0l

//! the one-row rail's work since the last ask - the layer steps with a pick on the host, the picks, the time they took - and
//! the count starts over
def moe_rail_stats_take() : tuple<calls : int64; experts : int64; us : int64> {
    let r = (calls = g_rail_calls, experts = g_rail_experts, us = g_rail_us)
    g_rail_calls = 0l
    g_rail_experts = 0l
    g_rail_us = 0l
    return r
}

//! the first `k` picks of s.moe_idx / s.moe_w summed into s.moe_acc through the rail's row-major kernels; false where a plane of the triple is not device-served, and `moe_routed_sum_k` serves
[arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#streamed-layer-arena")]
def moe_routed_rail_k(t : Model; var s : Session; l, k : int64) : bool {
    let t0 = ref_time_ticks()
    let done = moe_routed_rail_k_go(t, s, l, k)
    if (done && k > 0l) {
        g_rail_calls++
        g_rail_experts += k
        g_rail_us += get_time_nsec(t0) / 1000l
    }
    return done
}

def private moe_routed_rail_k_go(t : Model; var s : Session; l, k : int64) : bool {   // nolint:STYLE038 - one row's rail: the fetch, then one of three pass shapes, each closed by the same lap-timed reduce
    return false if (!rare_dev_layer(t, l))
    let c = t.config
    let dim = c.dim
    let nfe = c.n_ff_exp
    let ege = expert_elems(c)
    for (i in range64(dim)) {
        s.moe_acc[i] = 0.0
    }
    return true if (k == 0l)
    let f1 = expert_fmt(t, t.we1_fmt, l)
    let f3 = expert_fmt(t, t.we3_fmt, l)
    let f2 = expert_fmt(t, t.we2_fmt, l)
    trace_tag(TRACE_TAG_MISS_FEED)
    moe_quant_feed(t, s, l, moe_layer_kq(t, l))
    invoke(g_moe_rail_lap, 0)
    for (j in range64(k)) {   //! queued at once and read off the lane before the planes are captured: the ring may be born here
        rare_request_expert(t, l, s.moe_idx[j])
        expert_heat_add(t, l, s.moe_idx[j], 1l)
    }
    for (j in range64(k)) {
        rare_fetch_expert(t, l, s.moe_idx[j])
    }
    let p1 = rare_plane(t, f1, t.we1_offs[l]).p
    let p3 = rare_plane(t, f3, t.we3_offs[l]).p
    let p2 = rare_plane(t, f2, t.we2_offs[l]).p
    var woffs, xoffs : int64[RDEC_RAIL_PICKS]
    assert(k <= int64(RDEC_RAIL_PICKS), "moe_routed_rail_k: more picks than the rail's region list holds")
    if (g_env_engine.moe_rail_expert_jobs) {
        invoke(g_moe_rail_lap, 1)
        trace_tag(TRACE_TAG_MISS_GATE)
        rail_expert_jobs(t, s, l, k, p1, p3, p2, f1, f3, f2)
        invoke(g_moe_rail_lap, 2)
        trace_tag(TRACE_TAG_MISS_REDUCE)
        moe_gpu_stream_ring_release()
        moe_routed_reduce(s, k, dim)
        invoke(g_moe_rail_lap, 7)
        trace_tag(TRACE_TAG_NONE)
        moe_trace_row(s, l, k, dim)
        g_rare_dec_rows += k
        return true
    }
    if (g_env_engine.moe_rail_staged != 0l) {
        let ts_all = prof_ticks()
        invoke(g_moe_rail_lap, 1)
        trace_tag(TRACE_TAG_MISS_GATE)
        rail_staged(t, s, l, k, p1, p3, p2, f1, f3, f2)
        prof_add("mm_moe", ts_all)
        invoke(g_moe_rail_lap, 2)   // the clock's gate part holds the whole dispatch: its stages are not the decode thread's to time
        trace_tag(TRACE_TAG_MISS_REDUCE)
        moe_gpu_stream_ring_release()
        moe_routed_reduce(s, k, dim)
        invoke(g_moe_rail_lap, 7)
        trace_tag(TRACE_TAG_NONE)
        moe_trace_row(s, l, k, dim)
        g_rare_dec_rows += k
        return true
    }
    let ts_gu = prof_ticks()
    unsafe {
        for (j in range64(k)) {
            xoffs[j] = 0l   //! every pick reads the one row's image
        }
        let xq8 = addr<int8 const?>(s.moe_xq[0])
        let xs8 = addr<float const?>(s.moe_xs[0])
        let xqk = addr<int8 const?>(s.kxq[0])
        let xsk = addr<float const?>(s.kxs[0])
        let xbk = addr<int const?>(s.kxbs[0])
        for (j in range64(k)) {
            woffs[j] = t.we1_offs[l] + s.moe_idx[j] * ege
        }
        invoke(g_moe_rail_lap, 1)
        trace_tag(TRACE_TAG_MISS_GATE)
        if (kq_sb(f1)) {
            rm_rail_pass(p1, addr(s.moe_gu[0]), addr<int64 const?>(woffs[0]), addr<int64 const?>(xoffs[0]), k, xqk, xsk, xbk, 256l, dim, nfe)
        } else {
            rm_rail_pass(p1, addr(s.moe_gu[0]), addr<int64 const?>(woffs[0]), addr<int64 const?>(xoffs[0]), k, xq8, xs8, null, 32l, dim, nfe)
        }
        invoke(g_moe_rail_lap, 2)
        trace_tag(TRACE_TAG_MISS_UP)
        for (j in range64(k)) {
            woffs[j] = t.we3_offs[l] + s.moe_idx[j] * ege
        }
        if (kq_sb(f3)) {
            rm_rail_pass(p3, addr(s.moe_gu2[0]), addr<int64 const?>(woffs[0]), addr<int64 const?>(xoffs[0]), k, xqk, xsk, xbk, 256l, dim, nfe)
        } else {
            rm_rail_pass(p3, addr(s.moe_gu2[0]), addr<int64 const?>(woffs[0]), addr<int64 const?>(xoffs[0]), k, xq8, xs8, null, 32l, dim, nfe)
        }
        invoke(g_moe_rail_lap, 3)
    }
    if (c.moe_exps_bias) {
        rail_add_bias(t, l, s.moe_gu, s.moe_idx, k, nfe, t.web1_off)
        rail_add_bias(t, l, s.moe_gu2, s.moe_idx, k, nfe, t.web3_off)
    }
    prof_add("mm_moe", ts_gu)
    let ts_act = prof_ticks()
    trace_tag(TRACE_TAG_MISS_ACT)
    gate_batch(s.moe_gu, s.moe_gu2, c.ffn_act, nfe, k)
    prof_add("act", ts_act)
    invoke(g_moe_rail_lap, 4)
    requant_rows_f(f2, s.moe_gu, nfe, k, s.moe_dq, s.moe_ds, s.moe_dbs)
    invoke(g_moe_rail_lap, 5)
    trace_tag(TRACE_TAG_MISS_DOWN)
    rail_down_pass(t, s, l, k, p2, kq_sb(f2))
    invoke(g_moe_rail_lap, 6)
    trace_tag(TRACE_TAG_MISS_REDUCE)
    moe_gpu_stream_ring_release()
    moe_routed_reduce(s, k, dim)
    invoke(g_moe_rail_lap, 7)
    trace_tag(TRACE_TAG_NONE)
    moe_trace_row(s, l, k, dim)
    g_rare_dec_rows += k
    return true
}

let private RDEC_RAIL_PICKS = 128   //! the one-row rail's region list: a row's picks at most

let private RARE_EXPERTS = 32l   //! the meet's host claim: this many of the rarest experts at a time, or
let private RARE_ROWS = 256l     //! ... this many rows - one batch of the rare rail, the ring checked between claims

var g_moe_meet_gpu_experts = 0l   //! the meet's experts the device took, every layer and window (the probe's and the tests' witness)
var g_moe_meet_cpu_experts = 0l   //! ... and the host
var g_moe_meet_gpu_rows = 0l
var g_moe_meet_cpu_rows = 0l
var g_moe_meet_last_gpu_rows = 0l   //! the last meet's rows a side, for its caller's report line
var g_moe_meet_last_cpu_rows = 0l
var private g_moe_host_first_pin = -1l   //! `set_moe_host_first`'s pin: -1 reads the environment (DASLLAMA_MOE_HOST_FIRST)
var private @pool g_moe_steals : array<int2>  //! the last meet's bundles the host took back off the device's queue, in the order taken: their regions [x, y)

//! the bundles the last meet's host took back off the device's queue
def moe_prefill_meet_steals : int => length(g_moe_steals)

var private g_moe_steals_landed = 0   //! of `g_moe_steals`, the bundles the device had landed experts for: the tail's cost nothing
var g_moe_meet_take_windows = 0l      //! the meets whose host took a bundle back, the bundles and the experts, since the load
var g_moe_meet_take_bundles = 0l
var g_moe_meet_take_experts = 0l
let private MEET_TAKE_BATCH_BUNDLES = 4

def moe_prefill_meet_landed_steals : int => g_moe_steals_landed

var private @scratch g_moe_steal_at : array<int64>        //! under DASLLAMA_GPU_PF_FRONT: each taken bundle's pair index, beside g_moe_steals
var private g_moe_walk_idle = false

//! under DASLLAMA_GPU_PF_FRONT: the last meet's device had taken every bundle it was given before the host came for them
def moe_prefill_meet_device_idle : bool => g_moe_walk_idle
var private @scratch g_meet_reg_at : array<int64>   //! the walk's region -> pair index map

//! DASLLAMA_GPU_PF_FRONT: the host's own end is summed, and it walks the device's bundles from the last one back as one
//! batch of expert jobs - a job skips where the device took its bundle, else asks for the bundle and runs. Returns the
//! experts and rows of the bundles a lane asked for; the settle after the join finds the ones the device began first
def private moe_meet_walk(t : Model; var s : Session; l : int64) : tuple<experts : int64; rows : int64> {
    var wk = matmul_moe_gpu_ffn_combined_xf_walk()
    g_moe_walk_idle = false
    return (experts = 0l, rows = 0l) if (wk.n == 0l)
    var experts = 0l
    var rows = 0l
    unsafe {
        var p0 = 0l
        while (p0 < wk.n && wk.pairs[wk.at[p0] * 2l + 1l] == wk.device) {
            p0++
        }
        if (p0 == wk.n) {
            g_moe_walk_idle = true
            return (experts = 0l, rows = 0l)
        }
        let r_lo = wk.lo[p0]
        let r_hi = wk.hi[wk.n - 1l]
        ensure_length(g_meet_reg_at, r_hi)
        for (p in range64(p0, wk.n)) {
            for (r in range64(wk.lo[p], wk.hi[p])) {
                g_meet_reg_at[r] = wk.at[p]
            }
        }
        trace_marker("walk", int(r_hi - r_lo))
        var ra = rare_rows_prep(t, s, l, r_lo, r_hi - 1l)
        if (ra.np > 0l && ra.rs != null) {
            ra.rev = true
            ra.front = wk.front
            ra.claim = wk.pairs
            ra.reg_at = addr<int64 const?>(g_meet_reg_at[0])
            ra.claim_device = wk.device
            maybe_parallel_for_indexed(0, ra.nwork, ra.jobs) $(slot, jb, je) {
                rare_lane(ra, slot, jb, je)
            }
            rare_rows_report(l)
        }
        trace_marker("walked", int(r_hi - r_lo))
        for (p in range64(p0, wk.n)) {
            continue if (wk.pairs[wk.at[p] * 2l] == 0u)
            g_moe_steals |> push(int2(int(wk.lo[p]), int(wk.hi[p])))
            g_moe_steal_at |> push(wk.at[p])
            g_moe_steals_landed += wk.lands[p] ? 1 : 0
            for (r in range64(wk.lo[p], wk.hi[p])) {
                s.moe_exp_gpu[int64(s.moe_ord[r].x)] = int8(0)
                rows += int64(s.moe_ord[r].y)
            }
            experts += wk.hi[p] - wk.lo[p]
        }
    }
    return (experts = experts, rows = rows)
}

//! After the join: a bundle the host took back that the device began before the ask crossed is the device's after all - its
//! experts' weights leave the host's reduce. True where any was, and `s.moe_w_cpu` changed: the caller reduces again
def moe_prefill_meet_settle(var s : Session; nk : int64) : bool {
    var lost = false
    let wk = matmul_moe_gpu_ffn_combined_xf_walk()
    for (i in range(length(g_moe_steals))) {
        let kept = empty(g_moe_steal_at) ? matmul_moe_gpu_ffn_combined_xf_stolen_kept(int64(i)) : unsafe(wk.pairs[g_moe_steal_at[i] * 2l + 1l]) == wk.host
        continue if (kept)
        lost = true
        for (r in range(g_moe_steals[i].x, g_moe_steals[i].y)) {
            s.moe_exp_gpu[int64(s.moe_ord[r].x)] = int8(1)
        }
    }
    return false if (!lost)
    for (j in range64(nk)) {
        s.moe_w_cpu[j] = s.moe_exp_gpu[s.moe_idx_b[j]] != int8(0) ? 0.0 : s.moe_w_b[j]
    }
    return true
}

//! a fixture's lever over DASLLAMA_MOE_HOST_FIRST: the meet's host share starts with `experts` of the rarest experts whatever the
//! device's pace, so a cell reaches the host rail on a carrier the device would take whole; 0 lifts it, -1 reads the environment
def set_moe_host_first(experts : int64) {
    g_moe_host_first_pin = experts
}

//! the pin as it was written (-1 = none): a fixture puts back what it found
def moe_host_first_pin : int64 => g_moe_host_first_pin

def private moe_meet_host_first() : int64 => g_moe_host_first_pin >= 0l ? g_moe_host_first_pin : g_env_engine.moe_host_first

//! returns the device's expert count, -1 where the knob is off, no pinned mirror holds the layer's stack or the chain declined to open;
//! the host experts' rows sit in s.moe_eout under s.moe_w_cpu, and the caller joins s.moe_gpu_out and sums the two
[arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#streamed-layer-split")]
def moe_prefill_meet(t : Model; var s : Session; l, nrows, nreg : int64; f1, f3, f2 : int; dev_limit : int64 = -1l) : int64 {   // nolint:STYLE037,STYLE038 - one window's meet: the device and host ends claim one region list, and its cursors and row counts thread through every phase
    let c = t.config
    let dim = c.dim
    let nk = nrows * c.n_expert_used
    return -1l if (!gpu_want_moe_split() || !rare_dev_layer(t, l) || !matmul_moe_gpu_ffn_combined_xf_open(s.moe_offs1, s.moe_offs3, s.moe_offs2, nreg, s.xb_b, s.moe_w_b, s.moe_inv,
        dim, c.n_ff_exp, nk, nrows, f1, f3, f2, c.ffn_act == FfnAct.gelu))
    for (r in range64(nreg)) {
        rare_request_expert(t, l, int64(s.moe_ord[r].x))
    }
    expert_heat_add_regions(t, s, l, 0l, nreg - 1l)
    moe_routed_rows_requant(t, s, l, nrows)
    s.moe_exp_gpu |> grow_resize(c.n_expert)
    for (e in range64(c.n_expert)) {
        s.moe_exp_gpu[e] = int8(0)
    }
    var g = 0l
    var h = nreg - 1l
    var gpu_rows = 0l
    var cpu_rows = 0l
    var host_first = min(moe_meet_host_first(), nreg)
    let dl = dev_limit < 0l ? nreg : dev_limit   //! the device claims no region past it: the pool window's host-only tail
    let host_cap = nrows == 1l ? 1l : RARE_EXPERTS   //! one row an expert: the host takes one at a time, so the device keeps claiming between them
    g_moe_meet_host_us = 0l
    g_moe_meet_host_rows = 0l
    moe_meet_ahead_told(s, l)
    let tail = g_env_gpu.gpu_pf_tail != 0l && g_env_gpu.gpu_pf_steal != 0l && dl < nreg   // the regions past the limit are both sides': the device's bundles there read the host's cache
    if (g_env_gpu.gpu_pf_onego != 0l && nrows > 1l && dl < nreg && host_first <= 0l && !tail) {
        // the host's end is one lane batch begun before this thread chains the device's group, joined after; every expert is cached before the lanes start
        rare_fetch_regions(t, s, l, 0l, nreg - 1l)
        var rows = 0l
        for (r in range64(dl, nreg)) {
            rows += int64(s.moe_ord[r].y)
        }
        let tb = ref_time_ticks()
        trace_marker("host rows", int(rows))
        let fronted = g_env_gpu.gpu_pf_front > 0l && g_env_gpu.gpu_pf_steal != 0l && g_env_engine.rare_expert_jobs
        var front : uint?
        if (fronted) {
            front = matmul_moe_gpu_ffn_combined_xf_walk().front
        }
        var batch = moe_prefill_rare_rows_begin(t, s, l, dl, nreg - 1l, front)
        var chain_us = 0
        try {
            while (g < dl) {
                let g_hi = matmul_moe_gpu_ffn_combined_xf_bundle(g, dl)
                verify(matmul_moe_gpu_ffn_combined_xf_push(g, g_hi, true), "dasLLAMA: the meet's waited push did not queue")
                for (r in range64(g, g_hi)) {
                    s.moe_exp_gpu[int64(s.moe_ord[r].x)] = int8(1)
                    gpu_rows += int64(s.moe_ord[r].y)
                }
                g = g_hi
            }
            trace_marker("chained", int(g))
            if (g_env_gpu.gpu_pf_out_early != 0l) {
                matmul_moe_gpu_ffn_combined_xf_out()
            }
            moe_meet_land_ahead(t, l + 1l, nrows)
            chain_us = get_time_usec(tb)
        } recover {
            moe_prefill_rare_rows_end(l, batch)   // the batch holds the queue's team dispatch until it is ended
            panic(this_context().last_exception)
        }
        moe_prefill_rare_rows_end(l, batch)
        g_moe_meet_host_us = g_moe_rare_wall_us
        g_moe_meet_host_rows = rows
        trace_marker("host done", int(rows))
        if (g_env_gpu.gpu_prof) {
            to_log(LOG_INFO, "rdec_onego l{l}: the host's end {nreg - dl} experts {rows} rows in {get_time_usec(tb)} us, the device's {dl} experts chained in {chain_us} us\n")   // nolint:PERF026,PERF028,LINT019 - gpu_prof-gated report leg
        }
        cpu_rows += rows
        h = dl - 1l
    }
    while (g <= h) {
        var a = tail ? rare_ready_prefix(t, s, l, g, h + 1l) : min(rare_ready_prefix(t, s, l, g, h + 1l), dl)
        while (g < a && host_first <= 0l) {
            let host = tail && g >= dl
            let g_hi = matmul_moe_gpu_ffn_combined_xf_bundle(g, tail && !host ? min(a, dl) : a)
            break if (!(host ? matmul_moe_gpu_ffn_combined_xf_push_host(g, g_hi) : matmul_moe_gpu_ffn_combined_xf_push(g, g_hi, false)))
            for (r in range64(g, g_hi)) {
                s.moe_exp_gpu[int64(s.moe_ord[r].x)] = int8(1)
                gpu_rows += int64(s.moe_ord[r].y)
            }
            g = g_hi
        }
        break if (g > h)
        if (a == g) {
            if (g >= dl && !tail) {
                a = h + 1l
            } else {
                rare_fetch_expert(t, l, int64(s.moe_ord[g].x))
                continue
            }
        }
        //! under a device limit the host claims off the list's tail: the pool window's copy and victim lists are frozen by
        //! region, and a claim rotated up from under the limit would move the regions under them
        let top = dl < nreg ? h : a - 1l
        var lo = top
        var rows = int64(s.moe_ord[top].y)
        while (lo > g && top - lo + 1l < host_cap && rows + int64(s.moe_ord[lo - 1l].y) <= RARE_ROWS) {
            lo--
            rows += int64(s.moe_ord[lo].y)
        }
        if (top < h) {
            moe_regions_rotate(s, lo, top + 1l, h)
            lo = h - (top - lo)
        }
        host_first -= h - lo + 1l
        let tb = ref_time_ticks()
        trace_marker("host fetch", int(h - lo + 1l))
        rare_fetch_regions(t, s, l, lo, h)   //! the batch's experts landed before the lanes fork
        trace_marker("host rows", int(rows))
        moe_prefill_rare_rows(t, s, l, lo, h)
        trace_marker("host done", int(rows))
        if (g_env_gpu.gpu_prof) {
            to_log(LOG_INFO, "rdec_rare l{l}: {h - lo + 1l} experts {rows} rows {get_time_usec(tb)} us\n")   // nolint:PERF026,PERF028,LINT019 — gpu_prof-gated report leg
        }
        cpu_rows += rows
        h = lo - 1l
    }
    g_moe_steals |> clear()
    g_moe_steal_at |> clear()
    g_moe_steals_landed = 0
    g_moe_walk_idle = false
    var stolen = 0l
    if (g_env_gpu.gpu_pf_front > 0l && g_env_gpu.gpu_pf_steal != 0l && g_env_engine.rare_expert_jobs && g_env_gpu.gpu_pf_onego != 0l && nrows > 1l) {
        let took = moe_meet_walk(t, s, l)
        stolen = took.experts
        gpu_rows -= took.rows
        cpu_rows += took.rows
        g_moe_meet_take_windows += empty(g_moe_steals) ? 0l : 1l
        g_moe_meet_take_bundles += long_length(g_moe_steals)
        g_moe_meet_take_experts += stolen
    } elif (g_env_gpu.gpu_pf_steal != 0l) {   // the host's own end is summed: it takes the device's queued bundles from the last one back
        while (true) {   // the bundles come off the queue's end one behind another, so a batch's are one run of regions
            var b_lo = -1l
            var b_hi = -1l
            var took = 0
            while (took < MEET_TAKE_BATCH_BUNDLES) {
                let b = matmul_moe_gpu_ffn_combined_xf_steal()
                break if (b.lo < 0l || (b_lo >= 0l && b.hi != b_lo))
                b_hi = b_hi < 0l ? b.hi : b_hi
                b_lo = b.lo
                g_moe_steals |> push(int2(int(b.lo), int(b.hi)))
                g_moe_steals_landed += tail && b.lo >= dl ? 0 : 1
                took++
            }
            break if (took == 0)
            trace_marker("steal", int(b_hi - b_lo))
            rare_fetch_regions(t, s, l, b_lo, b_hi - 1l)
            moe_prefill_rare_rows(t, s, l, b_lo, b_hi - 1l)
            for (r in range64(b_lo, b_hi)) {
                s.moe_exp_gpu[int64(s.moe_ord[r].x)] = int8(0)
                gpu_rows -= int64(s.moe_ord[r].y)
                cpu_rows += int64(s.moe_ord[r].y)
            }
            stolen += b_hi - b_lo
        }
        g_moe_meet_take_windows += empty(g_moe_steals) ? 0l : 1l
        g_moe_meet_take_bundles += long_length(g_moe_steals)
        g_moe_meet_take_experts += stolen
    }
    g -= stolen
    matmul_moe_gpu_ffn_combined_xf_close()
    s.moe_w_cpu |> grow_resize(nk)
    for (j in range64(nk)) {
        s.moe_w_cpu[j] = s.moe_exp_gpu[s.moe_idx_b[j]] != int8(0) ? 0.0 : s.moe_w_b[j]
    }
    g_moe_meet_gpu_experts += g
    g_moe_meet_cpu_experts += nreg - g
    if (g_env_gpu.gpu_prof && stolen > 0l) {
        to_log(LOG_INFO, "rdec_steal l{l}: the host took back {stolen} experts in {length(g_moe_steals)} bundles\n")   // nolint:PERF026,PERF028,LINT019 - gpu_prof-gated report leg
    }
    g_moe_meet_gpu_rows += gpu_rows
    g_moe_meet_cpu_rows += cpu_rows
    g_moe_meet_last_gpu_rows = gpu_rows
    g_moe_meet_last_cpu_rows = cpu_rows
    return g
}

let private RARE_JOB_ROWS = 4l   //! a job's rows at the most where a job is one expert's: the four-row tile, so a much-picked expert spreads over the lanes at no cost - its planes are read a tile either way

//! the pairs of regions [lo, hi] of s.moe_ord: each row's expert, its bucket row and its position
def private rare_pairs(s : Session; k, lo, hi : int64; @scratch var pe : array<int64>; @scratch var pb : array<int64>; @scratch var pp : array<int64>; @scratch var rs : array<int64>; @scratch var rr : array<int64>) : tuple<np : int64; nruns : int64> {
    var np = 0l
    for (r in range64(lo, hi + 1l)) {
        np += int64(s.moe_ord[r].y)
    }
    ensure_length(pe, np)
    ensure_length(pb, np)
    ensure_length(pp, np)
    ensure_length(rs, np + 1l)
    ensure_length(rr, np + 1l)
    var j = 0l
    var nruns = 0l
    for (r in range64(lo, hi + 1l)) {
        let e = int64(s.moe_ord[r].x)
        let b0 = e == 0l ? 0l : s.moe_cnt[e - 1l]
        for (b in range64(int64(s.moe_ord[r].y))) {
            if (b % RARE_JOB_ROWS == 0l) {
                rs[nruns] = j
                rr[nruns] = r
                nruns++
            }
            pe[j] = e
            pb[j] = b0 + b
            pp[j] = s.moe_bkt[b0 + b] / k
            j++
        }
    }
    rs[nruns] = np
    return (np = np, nruns = nruns)
}

var private @scratch g_rare_pe : array<int64>
var private @scratch g_rare_pb : array<int64>
var private @scratch g_rare_pp : array<int64>
var private @scratch g_rare_rs : array<int64>   //! the pair list's run starts and the list's end: run r's pairs are [rs[r], rs[r + 1]), one expert's, RARE_JOB_ROWS at the most
var private @scratch g_rare_rr : array<int64>   //! ... and each run's region of s.moe_ord

//! a rare-rail dispatch's operands: the planes, the row lists and the scratch a lane works a run of pairs over - plain
//! addresses and numbers, so a lane's lambda copies the record
struct private RareRun {
    np : int64
    jobs : int
    nwork : int   //! what the jobs cut: the list's pairs, or its runs where a job is an expert's tile (`rs` set)
    rev : bool    //! the runs taken from the list's last back: the host walking the device's bundles toward it
    front_base : int64   //! with `front` and no `claim`: the frontier a lane writes is this region plus the runs still ahead of it
    claim_device : uint  //! the answer word of a bundle the device took
    @do_not_delete run_reg : int64 const?
    @do_not_delete front : uint?            //! the word the lanes write the host's frontier in (DASLLAMA_GPU_PF_FRONT), null = none
    @do_not_delete claim : uint?            //! the device's bundles' mapped pairs: a run asks for its bundle before it runs, and skips where the device took it
    @do_not_delete reg_at : int64 const?    //! ... and each region's pair index
    pad : int64   //! the leftover rows that ride a padded tile, 0 = none
    @do_not_delete rs : int64 const?
    t0 : int64   //! the dispatch's start, in ticks: a lane stamps its last chunk's end against it
    dim, nfe, ege : int64
    xs_stride, xbs_stride, hs_stride, hbs_stride : int64
    we1, we3, we2 : int64
    batched, biased, vec, is_gelu, is_oai, dn_sb : bool
    p1, p3, p2 : RarePlane
    @do_not_delete lanes : RareLaneP?
    @do_not_delete pe : int64 const?
    @do_not_delete pb : int64 const?
    @do_not_delete pp : int64 const?
    @do_not_delete bkt : int64 const?
    @do_not_delete xq0 : int8 const?
    @do_not_delete xs0 : float const?
    @do_not_delete xbs0 : int const?
    @do_not_delete b1 : float const?
    @do_not_delete b3 : float const?
    @do_not_delete b2 : float const?
    @do_not_delete gu : float?
    @do_not_delete gu2 : float?
    @do_not_delete dq : int8?
    @do_not_delete ds : float?
    @do_not_delete dbs : int?
    @do_not_delete dn : float?
    @do_not_delete eout : float?
}

//! regions [lo, hi] of s.moe_ord as (expert, row) pairs readied for the lanes: the pair lists, the scratch sized, the planes
//! and the rows' addresses taken; `np` 0 where the regions hold no row
[arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#streamed-layer-split")]
def private rare_rows_prep(t : Model; var s : Session; l, lo, hi : int64) : RareRun {
    let c = t.config
    let dim = c.dim
    let nfe = c.n_ff_exp
    let k = c.n_expert_used
    let ege = expert_elems(c)
    let f1 = expert_fmt(t, t.we1_fmt, l)
    let f2 = expert_fmt(t, t.we2_fmt, l)
    let f3 = expert_fmt(t, t.we3_fmt, l)
    let kform = moe_layer_kq(t, l) && moe_pair_kform(f1, f3)
    let dn_sb = kq_sb(f2)
    let pairs = rare_pairs(s, k, lo, hi, g_rare_pe, g_rare_pb, g_rare_pp, g_rare_rs, g_rare_rr)
    let np = pairs.np
    return RareRun() if (np == 0l)
    ensure_length(s.moe_gu, np * nfe)
    ensure_length(s.moe_gu2, np * nfe)
    ensure_length(s.moe_dq, np * nfe)
    ensure_length(s.moe_ds, np * nfe / 32l)
    ensure_length(s.moe_dbs, np * nfe / 16l)
    ensure_length(s.moe_dn, np * dim)
    let is_gelu = c.ffn_act == FfnAct.gelu
    let is_oai = c.ffn_act == FfnAct.swiglu_oai
    let vec = g_act_vec
    let we1 = t.we1_offs[l]
    let we3 = t.we3_offs[l]
    let we2 = t.we2_offs[l]
    let p1 = rare_plane(t, f1, we1).p
    let p3 = rare_plane(t, f3, we3).p
    let p2 = rare_plane(t, f2, we2).p
    let xs_stride = kform ? dim / 256l : dim / 32l
    let xbs_stride = kform ? dim / 16l : 0l
    let batched = rare_batched_on()
    var lanes = rare_lanes_size(g_env_engine.rare_expert_jobs ? min(np, RARE_JOB_ROWS) : np, dim, xs_stride, xbs_stride, max(dim, nfe))   // a lane gathers one run's rows at a time
    let biased = c.moe_exps_bias   //! each row takes its expert's gate and up bias before the activation, its down bias after the down GEMV
    let bias_l = l * c.n_expert
    unsafe {
        let b1 = biased ? addr<float const?>(t.fblob[t.web1_off + bias_l * nfe]) : null
        let b3 = biased ? addr<float const?>(t.fblob[t.web3_off + bias_l * nfe]) : null
        let b2 = biased ? addr<float const?>(t.fblob[t.web2_off + bias_l * dim]) : null
        let xq0 = kform ? addr<int8 const?>(s.kxqb[0]) : addr<int8 const?>(s.xqb[0])
        let xs0 = kform ? addr<float const?>(s.kxsb[0]) : addr<float const?>(s.xsb[0])
        let xbs0 = kform ? addr<int const?>(s.kxbsb[0]) : null
        let hs_stride = dn_sb ? nfe / 256l : nfe / 32l
        let hbs_stride = nfe / 16l
        var gu = addr(s.moe_gu[0])
        var gu2 = addr(s.moe_gu2[0])
        var dq = addr(s.moe_dq[0])
        var ds = addr(s.moe_ds[0])
        var dbs = addr(s.moe_dbs[0])
        var dn = addr(s.moe_dn[0])
        var eout = addr(s.moe_eout[0])
        let pe = addr<int64 const?>(g_rare_pe[0])
        let pb = addr<int64 const?>(g_rare_pb[0])
        let pp = addr<int64 const?>(g_rare_pp[0])
        let bkt = addr<int64 const?>(s.moe_bkt[0])
        let nl = get_dispatch_lanes()
        let by_expert = g_env_engine.rare_expert_jobs
        let nruns = int(pairs.nruns)
        let jobs = by_expert ? nruns : nl * clamp(int(np) / nl, 1, rail_jobs() / nl)   // an expert a job; or whole waves of the lanes, a pair a job at the least
        let pad = batched ? clamp(g_env_engine.rare_pad, 0l, 3l) : 0l
        return RareRun(np = np, jobs = jobs, nwork = by_expert ? nruns : int(np), pad = pad == 1l ? 2l : pad,
            rs = by_expert ? addr<int64 const?>(g_rare_rs[0]) : null, run_reg = by_expert ? addr<int64 const?>(g_rare_rr[0]) : null, t0 = ref_time_ticks(), dim = dim, nfe = nfe, ege = ege, xs_stride = xs_stride, xbs_stride = xbs_stride,
            hs_stride = hs_stride, hbs_stride = hbs_stride, we1 = we1, we3 = we3, we2 = we2, batched = batched, biased = biased, vec = vec,
            is_gelu = is_gelu, is_oai = is_oai, dn_sb = dn_sb, p1 = p1, p3 = p3, p2 = p2, lanes = lanes, pe = pe, pb = pb, pp = pp, bkt = bkt,
            xq0 = xq0, xs0 = xs0, xbs0 = xbs0, b1 = b1, b3 = b3, b2 = b2, gu = gu, gu2 = gu2, dq = dq, ds = ds, dbs = dbs, dn = dn, eout = eout)
    }
}

//! work items [jb, je) of a readied dispatch on lane `slot` - pairs, or regions where a job is an expert: each pair's whole
//! chain, parked into the rows' slots of s.moe_eout
def private rare_lane(var ra : RareRun; slot, jb, je : int) {   // nolint:STYLE037,STYLE038 - one lane body: a run's claim, gather, chain and park share the lane's scratch
    let dim = ra.dim
    let nfe = ra.nfe
    let ege = ra.ege
    let xs_stride = ra.xs_stride
    let xbs_stride = ra.xbs_stride
    let hs_stride = ra.hs_stride
    let hbs_stride = ra.hbs_stride
    let we1 = ra.we1
    let we3 = ra.we3
    let we2 = ra.we2
    let batched = ra.batched
    let biased = ra.biased
    let vec = ra.vec
    let is_gelu = ra.is_gelu
    let is_oai = ra.is_oai
    let dn_sb = ra.dn_sb
    let pe = ra.pe
    let pb = ra.pb
    let pp = ra.pp
    let rs = ra.rs
    let pad = ra.pad
    let bkt = ra.bkt
    let xq0 = ra.xq0
    let xs0 = ra.xs0
    let xbs0 = ra.xbs0
    let b1 = ra.b1
    let b3 = ra.b3
    let b2 = ra.b2
    var lanes = ra.lanes
    var gu = ra.gu
    var gu2 = ra.gu2
    var dq = ra.dq
    var ds = ra.ds
    var dbs = ra.dbs
    var dn = ra.dn
    var eout = ra.eout
    unsafe {
        var ln & = lanes[slot]
        var at = int64(jb)
        while (at < int64(je)) {
            var j = at
            var run_end = at + 1l
            if (rs != null) {
                let ri = ra.rev ? int64(ra.nwork) - 1l - at : at
                j = rs[ri]
                run_end = rs[ri + 1l]
                at++
                continue if (run_end == j)
                if (ra.front != null) {   // the host's frontier, as the device's claim kernels read it: a later lane's write may land first, and the guard covers that
                    ra.front[0] = uint(ra.claim != null ? ra.run_reg[ri] : ra.front_base + int64(ra.nwork) - 1l - ri)
                }
                if (ra.claim != null) {
                    var pair = ra.claim + ra.reg_at[ra.run_reg[ri]] * 2l
                    continue if (pair[1] == ra.claim_device)
                    pair[0] = 1u
                    continue if (pair[1] == ra.claim_device)   // the device began it while the ask crossed: the settle would drop this run's sums
                }
            } else {
                while (run_end < int64(je) && pe[run_end] == pe[j]) {
                    run_end++
                }
                at = run_end
            }
            let e = pe[j]
            let ntok = run_end - j
            let t_run = ref_time_ticks()
            for (ti in range64(ntok)) {
                let p = pp[j + ti]
                memcpy(ln.xq + ti * dim, xq0 + p * dim, dim)
                memcpy(ln.xs + ti * xs_stride, xs0 + p * xs_stride, xs_stride * 4l)
                if (xbs0 != null) {
                    memcpy(ln.xbs + ti * xbs_stride, xbs0 + p * xbs_stride, xbs_stride * 4l)
                }
            }
            let lxbs = xbs0 != null ? ln.xbs : null
            if (batched) {
                rare_batch_core(ra.p1, gu + j * nfe, we1 + e * ege, ln.xq, ln.xs, lxbs, dim, nfe, ntok, pad, ln)
                rare_batch_core(ra.p3, gu2 + j * nfe, we3 + e * ege, ln.xq, ln.xs, lxbs, dim, nfe, ntok, pad, ln)
            } else {
                for (ti in range64(ntok)) {
                    let xq = ln.xq + ti * dim
                    let xs = ln.xs + ti * xs_stride
                    let xbs = lxbs != null ? lxbs + ti * xbs_stride : null
                    rare_rows_core(ra.p1, gu + (j + ti) * nfe, we1 + e * ege, xq, xs, xbs, dim, 0l, nfe)
                    rare_rows_core(ra.p3, gu2 + (j + ti) * nfe, we3 + e * ege, xq, xs, xbs, dim, 0l, nfe)
                }
            }
            for (ti in range64(ntok)) {
                var g = gu + (j + ti) * nfe
                var u = gu2 + (j + ti) * nfe
                if (biased) {
                    axpy(g, b1 + e * nfe, 1.0, nfe)
                    axpy(u, b3 + e * nfe, 1.0, nfe)
                }
                if (vec) {
                    if (is_gelu) {
                        geglu4(g, u, nfe)
                    } elif (is_oai) {
                        swiglu_oai4(g, u, nfe)
                    } else {
                        swiglu4(g, u, nfe)
                    }
                } elif (is_gelu) {
                    geglu(g, u, nfe)
                } elif (is_oai) {
                    swiglu_oai(g, u, nfe)
                } else {
                    swiglu(g, u, nfe)
                }
                if (dn_sb) {
                    quantize_q8_k_into_ptr(g, nfe, dq, ds, dbs, (j + ti) * nfe, (j + ti) * hs_stride, (j + ti) * hbs_stride)
                } else {
                    quantize_q8_0_bs_into_ptr(g, nfe, dq, ds, dbs, (j + ti) * nfe, (j + ti) * hs_stride, (j + ti) * hbs_stride)
                }
            }
            if (batched) {
                rare_batch_core(ra.p2, dn + j * dim, we2 + e * ege, dq + j * nfe, ds + j * hs_stride, dbs + j * hbs_stride, nfe, dim, ntok, pad, ln)
            } else {
                for (ti in range64(ntok)) {
                    rare_rows_core(ra.p2, dn + (j + ti) * dim, we2 + e * ege, dq + (j + ti) * nfe, ds + (j + ti) * hs_stride, dbs + (j + ti) * hbs_stride, nfe, 0l, dim)
                }
            }
            for (ti in range64(ntok)) {
                if (biased) {
                    axpy(dn + (j + ti) * dim, b2 + e * dim, 1.0, dim)
                }
                copy_floats(eout + bkt[pb[j + ti]] * dim, dn + (j + ti) * dim, dim)
            }
            let hb = rare_hist_bin(ntok) * 2l
            ln.hist[hb]++
            ln.hist[hb + 1l] += get_time_nsec(t_run) / 1000l
            ln.hist[RARE_HIST_N * 2l] += ntok
        }
    }
    unsafe {
        lanes[slot].hist[RARE_HIST_N * 2l + 2l] = get_time_nsec(ra.t0) / 1000l
    }
}

var g_moe_rare_wall_us = 0l   //! the last rare-rail dispatch's wall time, its start to its last lane's last chunk, and its pairs
var g_moe_rare_wall_rows = 0l

//! a rare-rail dispatch is over: its lanes' device-plane rows counted, and under the profile flag its run histogram said
def private rare_rows_report(l : int64) {
    g_moe_rare_wall_us = 0l
    for (i in range64(long_length(g_rare_hist) / RARE_LANE_STATS)) {
        g_moe_rare_wall_us = max(g_moe_rare_wall_us, g_rare_hist[i * RARE_LANE_STATS + RARE_HIST_N * 2l + 2l])
    }
    for (i in range64(long_length(g_rare_hist) / RARE_LANE_STATS)) {
        g_rare_dev_rows += g_rare_hist[i * RARE_LANE_STATS + RARE_HIST_N * 2l]
    }
    if (g_env_gpu.gpu_prof) {
        var line = "rare_hist l{l}:"   // nolint:PERF026,PERF028,LINT019 — gpu_prof-gated report line
        for (b in range64(RARE_HIST_N)) {
            var runs = 0l
            var us = 0l
            for (i in range64(long_length(g_rare_hist) / RARE_LANE_STATS)) {
                runs += g_rare_hist[i * RARE_LANE_STATS + b * 2l]
                us += g_rare_hist[i * RARE_LANE_STATS + b * 2l + 1l]
            }
            line += " b{b} {runs} {us}"   // nolint:PERF001,PERF026,PERF028,LINT019 — gpu_prof-gated report line, a dozen bins
        }
        var dev_us = 0l
        for (i in range64(long_length(g_rare_hist) / RARE_LANE_STATS)) {
            dev_us += g_rare_hist[i * RARE_LANE_STATS + RARE_HIST_N * 2l + 1l]
        }
        line += " dev_core_us {dev_us}"   // nolint:PERF026,PERF028,LINT019 — gpu_prof-gated report line
        to_log(LOG_INFO, "{line}\n")   // nolint:PERF026,PERF028,LINT019 — gpu_prof-gated report line
    }
}

//! regions [lo, hi] of s.moe_ord as (expert, row) pairs, each pair's whole chain on one lane, parked into s.moe_eout at its slot
def private moe_prefill_rare_rows(t : Model; var s : Session; l, lo, hi : int64) {
    var ra = rare_rows_prep(t, s, l, lo, hi)
    return if (ra.np == 0l)
    let ts = prof_ticks()
    maybe_parallel_for_indexed(0, ra.nwork, ra.jobs) $(slot, jb, je) {
        rare_lane(ra, slot, jb, je)
    }
    prof_add("rare_onepass", ts)
    rare_rows_report(l)
    g_moe_rare_wall_rows = ra.np
}

//! regions [lo, hi] started on the job queue's lanes alone: the call returns with them at work, and the calling thread is
//! no part of the batch until it joins it with `moe_prefill_rare_rows_end` - which it does in the same function, after
//! whatever it has to do meanwhile. Nothing the lanes read may change in between: the host's expert cache, the window's rows
def private moe_prefill_rare_rows_begin(t : Model; var s : Session; l, lo, hi : int64; var front : uint? = null) : void? {
    var ra = rare_rows_prep(t, s, l, lo, hi)
    return null if (ra.np == 0l)
    if (ra.rs != null) {
        ra.front = front
        ra.front_base = lo
    }
    let jobs = is_job_que_available() && !get_single_thread_() ? ra.jobs : 1
    return team_parallel_for_indexed_begin(0, ra.nwork, jobs) <| @(slot : int; jb : int; je : int) {   // nolint:PERF026,LINT019 - dispatch-API lambda capture, see attention_chain_decode; the hot region enters from the resident driver
        rare_lane(ra, slot, jb, je)
    }
}

def private moe_prefill_rare_rows_end(l : int64; batch : void?) {
    return if (batch == null)
    team_parallel_for_indexed_end(batch)
    rare_rows_report(l)
}

var g_moe_ahead_landed = 0l     //! the experts landed ahead of their layer's window since the load, and the ones of them that window then picked
var g_moe_ahead_hits = 0l
var private g_ahead_layer = -1l           //! the layer the last landing ahead was for, and its experts
var private @pool g_ahead_list : array<int>
var private @scratch g_ahead_order : array<int>

//! the last landing ahead told against layer `l`'s picks: the experts of it the window asked for
def private moe_meet_ahead_told(s : Session; l : int64) {
    return if (g_ahead_layer != l)
    var hits = 0l
    for (e in g_ahead_list) {
        hits += s.moe_cnt[e] > (e == 0 ? 0l : s.moe_cnt[e - 1]) ? 1l : 0l
    }
    g_moe_ahead_hits += hits
    if (g_env_gpu.gpu_prof) {
        to_log(LOG_INFO, "rdec_ahead l{l}: {hits} of the {length(g_ahead_list)} experts landed ahead were picked\n")   // nolint:PERF026,PERF028,LINT019 - gpu_prof-gated report leg
    }
    g_ahead_layer = -1l
}

//! layer `l`'s likeliest experts land ahead of its window of `nrows` rows (DASLLAMA_GPU_PF_AHEAD), most picked first, those
//! the ring lacks, behind the running window's copies: only experts whose share of the layer's picks so far gives the window
//! DASLLAMA_GPU_PF_AHEAD_ROWS rows or more, at most the home's cap for the window's width
def private moe_meet_land_ahead(t : Model; l, nrows : int64) {
    let budget = g_env_gpu.gpu_pf_ahead
    var at = 0
    var w = nrows
    while (w > 1l && at < 15) {
        w >>= 1l
        at++
    }
    return if (budget <= 0l || l >= t.config.n_layers || l >= g_expert_heat_layers || !rare_dev_layer(t, l))
    let ne = t.config.n_expert
    let base = l * g_expert_heat_experts
    g_ahead_order |> resize(ne)
    for (e in range64(ne)) {
        g_ahead_order[e] = int(e)
    }
    sort(g_ahead_order) <| cmp_by(-(g_expert_heat[(base + int64(_))]))
    var all = 0l
    for (e in range64(ne)) {
        all += g_expert_heat[base + e]
    }
    let picks = nrows * t.config.n_expert_used
    var paying = 0l
    while (paying < ne && g_expert_heat[base + int64(g_ahead_order[paying])] * picks >= max(g_env_gpu.gpu_pf_ahead_rows, 1l) * all && g_expert_heat[base + int64(g_ahead_order[paying])] > 0l) {
        paying++
    }
    return if (paying == 0l)
    g_ahead_list |> resize(budget)
    var took : int64
    unsafe {
        took = moe_gpu_stream_ahead(t.we1_offs[l], int(expert_fmt(t, t.we1_fmt, l)), addr<int const?>(g_ahead_order[0]), paying, budget, at, addr(g_ahead_list[0]))
    }
    g_ahead_list |> resize(took)
    g_ahead_layer = took > 0l ? l : -1l
    g_moe_ahead_landed += took
}

var g_moe_meet_host_us = 0l     //! the last meet's one-go host batch: its lanes' wall time and its rows (0 where the meet ran none)
var g_moe_meet_host_rows = 0l

//! one expert's chain over its bucket rows - the gather, gate and up, the act, the requant, down - parked into s.moe_eout at the rows' slots
def moe_prefill_expert_chain(t : Model; var s : Session; l, e : int64; moe_kform : bool) {
    let c = t.config
    let dim = c.dim
    let ne = c.n_expert
    let k = c.n_expert_used
    let nfe = c.n_ff_exp
    let f1 = fmt_at(t.we1_fmt, l)
    let f2 = fmt_at(t.we2_fmt, l)
    let f3 = fmt_at(t.we3_fmt, l)
    let b0 = e == 0l ? 0l : s.moe_cnt[e - 1l]
    let cnt = s.moe_cnt[e] - b0
    {
        let ts_gather = prof_ticks()
        moe_gather_rows(s, b0, cnt, dim, k, moe_kform, moe_kform)
        prof_add("moe_gather", ts_gather)
        let eg = l * ne + e
        let base = e * dim * nfe
        moe_expert_gate_up(t, s, f1, f3, t.we1_offs[l] + base, t.we3_offs[l] + base, dim, nfe, cnt)
        if (c.moe_exps_bias) {  // gpt-oss: this expert's gate/up biases before the activation
            for (r in range64(cnt)) {
                add_bias(s.moe_ghb, r * nfe, t.fblob, t.web1_off + eg * nfe, nfe)
                add_bias(s.moe_ghb2, r * nfe, t.fblob, t.web3_off + eg * nfe, nfe)
            }
        }
        let ts_act = prof_ticks()
        gate_batch(s.moe_ghb, s.moe_ghb2, c.ffn_act, nfe, cnt)
        prof_add("act", ts_act)
        requant_rows_f(f2, s.moe_ghb, nfe, cnt, s.moe_hq, s.moe_hs, s.moe_hbs)
        moe_expert_down(t, s, f2, t.we2_offs[l] + base, dim, nfe, cnt)
        if (c.moe_exps_bias) {  // ... and its down bias, added before the routed weight scales it
            for (r in range64(cnt)) {
                add_bias(s.moe_gout, r * dim, t.fblob, t.web2_off + eg * dim, dim)
            }
        }
        let ts_park = prof_ticks()
        for (r in range64(cnt)) {
            copy_floats(s.moe_gout, r * dim, s.moe_eout, s.moe_bkt[b0 + r] * dim, dim)
        }
        prof_add("moe_park", ts_park)
    }
}

//! slot order, decode's accumulation order; a zero-weight slot (a split's device share) is skipped: its parked row is stale
[unsafe_deref]
def private moe_reduce_row(var arow : float?; ep : float const?; wp : float const?; k, dim : int64) {
    unsafe {
        for (i in range64(dim)) {
            arow[i] = 0.0
        }
        for (j in range64(k)) {
            let w = wp[j]
            continue if (w == 0.0)
            let er = ep + j * dim
            for (i in range64(dim)) {
                arow[i] += w * er[i]
            }
        }
    }
}

def private moe_prefill_scratch(t : Model; var s : Session; npos, grows : int64; kq_layer : bool) {
    let c = t.config
    let dim = c.dim
    let nb = dim / 32l
    let ne = c.n_expert
    let nk = npos * c.n_expert_used
    let nfx = max(c.n_ff_exp, c.n_ff_shexp)
    s.moe_rlog |> grow_resize(npos * ne)
    s.moe_idx_b |> grow_resize(nk)
    s.moe_w_b |> grow_resize(nk)
    s.moe_cnt |> grow_resize(ne)
    s.moe_bkt |> grow_resize(nk)
    s.moe_gxq |> ensure_length(grows * dim)
    s.moe_gxs |> ensure_length(grows * nb)
    s.moe_ghb |> ensure_length(grows * nfx)
    s.moe_ghb2 |> ensure_length(grows * nfx)
    s.moe_hq |> ensure_length(grows * nfx)
    s.moe_hs |> ensure_length(grows * nfx / 32l)
    s.moe_gout |> ensure_length(grows * dim)
    s.moe_eout |> ensure_length(nk * dim)
    if (c.n_ff_shexp > 0l && c.moe_shexp_gated) {
        s.moe_gl_b |> grow_resize(npos)
    }
    if (kq_layer) {
        s.moe_gxbs |> ensure_length(grows * dim / 16l)
        s.moe_hbs |> ensure_length(grows * nfx / 16l)
    }
}

//! the router bias adds into s.moe_rlog in place; the shared gate's logit is left to the driver's scatter
def private moe_prefill_select_rows(t : Model; var s : Session; l, npos : int64) {
    let c = t.config
    let ne = c.n_expert
    let k = c.n_expert_used
    let ts_select = prof_ticks()
    unsafe {
        var rlp = addr(s.moe_rlog[0])
        var idxp = addr(s.moe_idx_b[0])
        var wp = addr(s.moe_w_b[0])
        let rbp = c.moe_router_bias ? addr<float const?>(t.fblob[t.router_b_off + l * ne]) : null
        let ebp = c.moe_exp_probs ? addr<float const?>(t.fblob[t.exp_probs_off + l * ne]) : null
        let gate = c.moe_gate
        let norm_topk = c.norm_topk_prob
        let wscale = c.expert_weights_scale
        let tp = moe_pick_tape_rows_begin(npos, k)
        maybe_parallel_for(npos > 1l, 0, int(npos), get_dispatch_lanes()) $(pb, pe) {
            unsafe {
                for (pp in range(pb, pe)) {
                    let p = int64(pp)
                    var lgp = rlp + p * ne
                    if (rbp != null) {
                        for (i in range64(ne)) {
                            lgp[i] += rbp[i]
                        }
                    }
                    if (tp != null) {
                        moe_pick_tape_mask_row(lgp, ne, k, tp + p * k)
                    }
                    moe_select_core(gate, ne, k, norm_topk, wscale, lgp, idxp, wp, p * k, ebp)
                }
            }
        }
    }
    moe_pick_tape_rows_done(s.moe_idx_b, npos, k)
    moe_prefill_bucket(s, npos * k, ne)
    prof_add("moe_route", ts_select)
}

//! The routed experts' sums of `npos` rows alone, on the CPU, for a driver that holds every other plane of the layer: the rows
//! in s.xb_b and the router logits in s.moe_rlog (position-major, `ne` a row) -> s.xb2_b = the k experts' outputs under their
//! weights, a row a position - the grouped path's CPU stages; the shared expert and the residual are the driver's
def moe_routed_sum_rows(t : Model; var s : Session; l, npos : int64) {
    moe_routed_rows_select(t, s, l, npos)
    moe_routed_rows_sum(t, s, l, npos, false)
}

//! the rows' routed chain takes the fused region dispatches, else a chain an expert
def private moe_routed_rows_take_fused_regions(t : Model; l : int64) : bool {
    let f1 = fmt_at(t.we1_fmt, l)
    let f2 = fmt_at(t.we2_fmt, l)
    let f3 = fmt_at(t.we3_fmt, l)
    let sb_fusable = t.kq_repacked && kernel_backend_has_kq_batch_groupn()
    return ((t.experts_mx4 && g_active_mx4_native_batch && g_moe_fused_expert_gemms)
        || (moe_layer_kq(t, l) && g_moe_fused_expert_gemms
            && (kq_sb(f1) ? sb_fusable : f1 == KqFmt.q51)
            && (kq_sb(f2) ? sb_fusable : f2 == KqFmt.q51)
            && (kq_sb(f3) ? sb_fusable : f3 == KqFmt.q51)))
}

//! `moe_routed_sum_rows`' first half: the rows' selects off s.moe_rlog into s.moe_idx_b / s.moe_w_b and the bucket by expert
//! (s.moe_cnt an expert's run end, s.moe_bkt the slot rows in expert order) - what a driver reads to split the picks
def moe_routed_rows_select(t : Model; var s : Session; l, npos : int64) {
    let nk = npos * t.config.n_expert_used
    moe_prefill_scratch(t, s, npos, moe_routed_rows_take_fused_regions(t, l) ? nk : npos, moe_layer_kq(t, l))
    s.xb2_b |> ensure_length(npos * t.config.dim)
    moe_prefill_select_rows(t, s, l, npos)
}

//! ... and its second: the experts' chains and the rows' sums into s.xb2_b. Under `split` the experts marked in
//! s.moe_exp_gpu are a driver's and s.moe_w_cpu carries the weights with their slots at zero: the sums are the rest's alone
[arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#streamed-layer-arena")]
def moe_routed_rows_sum(t : Model; var s : Session; l, npos : int64; skip_gpu_experts : bool) {
    let c = t.config
    let dim = c.dim
    let k = c.n_expert_used
    let nk = npos * k
    let fused = moe_routed_rows_take_fused_regions(t, l)
    let moe_kform = moe_routed_rows_requant(t, s, l, npos)
    if (rare_dev_layer(t, l)) {
        trace_tag(TRACE_TAG_MOE)
        let nreg = moe_prefill_regions_lpt(t, s, l, nk, 0l, skip_gpu_experts)
        if (nreg > 0l) {
            rare_fetch_regions(t, s, l, 0l, nreg - 1l)
            expert_heat_add_regions(t, s, l, 0l, nreg - 1l)
            moe_prefill_rare_rows(t, s, l, 0l, nreg - 1l)
            moe_gpu_stream_ring_release()
            for (oe in s.moe_ord) {
                g_rare_dec_rows += int64(oe.y)
            }
        }
    } elif (fused) {
        trim_planar_guard(t, l, "the window's host sum")
        trace_tag(TRACE_TAG_MOE)
        let ts_gather = prof_ticks()
        moe_gather_rows(s, 0l, nk, dim, k, moe_kform, moe_kform)
        prof_add("moe_gather", ts_gather)
        let nreg = moe_prefill_regions_lpt(t, s, l, nk, 32l, skip_gpu_experts)
        if (nreg > 0l) {
            moe_prefill_fused_cpu(t, s, l, nreg, nk, prof_ticks())
            moe_prefill_park(s, nk, dim)
        }
    } else {
        trim_planar_guard(t, l, "the window's host sum") if (t.planes_trimmed)
        trace_tag(TRACE_TAG_MOE)
        moe_prefill_per_expert(t, s, l, moe_kform, skip_gpu_experts)
    }
    moe_routed_rows_reduce(s, npos, k, dim, skip_gpu_experts)
}

//! the window's routed rows requantized for the experts' GEMMs - Q8_K where the gate/up pair reads it, else Q8_0; answers which (`moe_kform`)
def moe_routed_rows_requant(t : Model; var s : Session; l, npos : int64) : bool {
    let dim = t.config.dim
    let moe_kform = moe_layer_kq(t, l) && moe_pair_kform(fmt_at(t.we1_fmt, l), fmt_at(t.we3_fmt, l))
    if (moe_kform) {
        s.kxqb |> resize(npos * dim)
        s.kxsb |> resize(npos * dim / 256l)
        s.kxbsb |> resize(npos * dim / 16l)
        requant_rows_q8k_bs(s.xb_b, dim, npos, s.kxqb, s.kxsb, s.kxbsb)
    } else {
        requant_rows_q8(s.xb_b, dim, npos, s.xqb, s.xsb)
    }
    return moe_kform
}

//! the rows' weighted sums of their parked slot rows into s.xb2_b, under s.moe_w_cpu with `skip_gpu_experts` (a driver's slots at zero, their stale rows skipped), else under s.moe_w_b
def moe_routed_rows_reduce(var s : Session; npos, k, dim : int64; skip_gpu_experts : bool) {
    let nk = npos * k
    trace_tag(TRACE_TAG_PARK)
    let ts_red = prof_ticks()
    unsafe {
        var ap = addr(s.xb2_b[0])
        let ep = addr<float const?>(s.moe_eout[0])
        let wp = skip_gpu_experts ? addr<float const?>(s.moe_w_cpu[0]) : addr<float const?>(s.moe_w_b[0])
        maybe_parallel_for(nk * dim >= g_act_par_threshold, 0, int(npos), get_dispatch_lanes()) $(rb, re) {
            unsafe {
                for (p in range(rb, re)) {
                    let pp = int64(p)
                    moe_reduce_row(ap + pp * dim, ep + pp * k * dim, wp + pp * k, k, dim)
                }
            }
        }
    }
    prof_add("moe_reduce", ts_red)
}

//! `y` = one shared-expert plane over `npos` rows: the Q8_0-form image (`xq` / `xs`) or the Q8_K-form one (`s.kxqb` / `s.kxsb` /
//! `s.kxbsb`), whichever the plane's format reads
def private shexp_plane_rows(t : Model; var s : Session; var y : array<float>; p : tuple<f : KqFmt; off : int64>; xq : array<int8>; xs : array<float>; n, d, npos : int64) {
    if (fmt_reads_q8k(p.f)) {
        mm_b_f_pre(y, t, p.f, p.off, s.kxqb, s.kxsb, s.kxbsb, n, d, npos)
    } else {
        mm_b_f_pre(y, t, p.f, p.off, xq, xs, s.kxbsb, n, d, npos)
    }
}

//! the Q8_K-form image of `npos` rows of `x` (n wide) into `s.kxqb` / `s.kxsb` / `s.kxbsb`, where one of the planes reads it
def private shexp_q8k_rows(var s : Session; x : array<float>; n, npos : int64; want : bool) {
    if (want) {
        ensure_length(s.kxqb, npos * n)
        ensure_length(s.kxsb, npos * n / 256l)
        ensure_length(s.kxbsb, npos * n / 16l)
        requant_rows_q8k_bs(x, n, npos, s.kxqb, s.kxsb, s.kxbsb)
    }
}

//! layer `l`'s shared expert over every prefill row off its own planes - each in the file's format (`shexp_plane`) - into
//! `s.moe_gout`
[arch(at="../ARCHITECTURE_ENGINE_FORMATS.md#kq-token-table")]
def private shexp_prefill_planes(t : Model; var s : Session; l, npos : int64) {
    let c = t.config
    let dim = c.dim
    let nsh = c.n_ff_shexp
    let p1 = shexp_plane(t, l, 1)
    let p3 = shexp_plane(t, l, 3)
    let p2 = shexp_plane(t, l, 2)
    shexp_q8k_rows(s, s.xb_b, dim, npos, fmt_reads_q8k(p1.f) || fmt_reads_q8k(p3.f))
    shexp_plane_rows(t, s, s.moe_ghb, p1, s.xqb, s.xsb, dim, nsh, npos)
    shexp_plane_rows(t, s, s.moe_ghb2, p3, s.xqb, s.xsb, dim, nsh, npos)
    let ts_act2 = prof_ticks()
    gate_batch(s.moe_ghb, s.moe_ghb2, c.ffn_act, nsh, npos)
    prof_add("act", ts_act2)
    requant_rows_q8(s.moe_ghb, nsh, npos, s.moe_hq, s.moe_hs)
    shexp_q8k_rows(s, s.moe_ghb, nsh, npos, fmt_reads_q8k(p2.f))
    shexp_plane_rows(t, s, s.moe_gout, p2, s.moe_hq, s.moe_hs, nsh, dim, npos)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#streamed-layer-split"), arch(at="../ARCHITECTURE_RUNTIME_JOBQUE.md#moe-region-split")]
def private ffn_moe_prefill_grouped(t : Model; var s : Session; l : int64; npos : int64) { // nolint:STYLE038 — the grouped MoE prefill is one bucketed pipeline over experts; each stage feeds the next through shared scratch
    let c = t.config
    let dim = c.dim
    let ne = c.n_expert
    let k = c.n_expert_used
    let nsh = c.n_ff_shexp
    let nk = npos * k
    // fused (native mx4-batch): gather/hidden/output images span every routed row at once, bucket-ordered
    let kq_layer = moe_layer_kq(t, l)
    let f1 = fmt_at(t.we1_fmt, l)
    let f2 = fmt_at(t.we2_fmt, l)
    let f3 = fmt_at(t.we3_fmt, l)
    // fused single-dispatch GEMMs: all stacks native-plane (sb-kq needs repack+tile; q51 always)
    let sb_fusable = t.kq_repacked && kernel_backend_has_kq_batch_groupn()
    let fused_kq = (kq_layer && g_moe_fused_expert_gemms
        && (kq_sb(f1) ? sb_fusable : f1 == KqFmt.q51)
        && (kq_sb(f2) ? sb_fusable : f2 == KqFmt.q51)
        && (kq_sb(f3) ? sb_fusable : f3 == KqFmt.q51))
    let fused = (t.experts_mx4 && g_active_mx4_native_batch && g_moe_fused_expert_gemms) || fused_kq
    moe_prefill_scratch(t, s, npos, fused ? nk : npos, kq_layer)

    // 1. route every position: one batched router GEMM, then the shared select per row; shexp gate dots ride along
    trace_tag(TRACE_TAG_ROUTE)
    let ts_route = prof_ticks()
    mm_fblob_rows(s.moe_rlog, t, t.router_off + l * ne * dim, s.xb_b, dim, ne, npos)
    prof_add("moe_router", ts_route)
    let ts_select = prof_ticks()
    // per-row bias+select+gate dot, threaded: serial loop was ~2-3ms every-lane-idle/layer here
    unsafe {
        var rlp = addr(s.moe_rlog[0])
        var idxp = addr(s.moe_idx_b[0])
        var wp = addr(s.moe_w_b[0])
        var glp = nsh > 0l && c.moe_shexp_gated ? addr(s.moe_gl_b[0]) : null
        let xbp = addr<float const?>(s.xb_b[0])
        let rbp = c.moe_router_bias ? addr<float const?>(t.fblob[t.router_b_off + l * ne]) : null
        let ebp = c.moe_exp_probs ? addr<float const?>(t.fblob[t.exp_probs_off + l * ne]) : null
        let gvp = nsh > 0l && c.moe_shexp_gated ? addr<float const?>(t.fblob[t.shexp_gate_off + l * dim]) : null
        let gate = c.moe_gate
        let norm_topk = c.norm_topk_prob
        let wscale = c.expert_weights_scale
        let tp = moe_pick_tape_rows_begin(npos, k)
        maybe_parallel_for(npos > 1l, 0, int(npos), get_dispatch_lanes()) $(pb, pe) {
            unsafe {
                for (pp in range(pb, pe)) {
                    let p = int64(pp)
                    var lgp = rlp + p * ne
                    if (rbp != null) {
                        for (i in range64(ne)) {
                            lgp[i] += rbp[i]
                        }
                    }
                    if (tp != null) {
                        moe_pick_tape_mask_row(lgp, ne, k, tp + p * k)
                    }
                    moe_select_core(gate, ne, k, norm_topk, wscale, lgp, idxp, wp, p * k, ebp)
                    if (glp != null) {
                        glp[p] = sigmoid_f32(dot(gvp, xbp + p * dim, dim))
                    }
                }
            }
        }
    }
    moe_pick_tape_rows_done(s.moe_idx_b, npos, k)
    moe_prefill_bucket(s, nk, ne)
    prof_add("moe_route", ts_select)

    // 2. quantize every normed activation row ONCE; kq v2 gate/up gathers off Q8_K, q8 stacks off Q8_0
    let moe_kform = kq_layer && moe_pair_kform(f1, f3)
    if (moe_kform) {
        s.kxqb |> resize(npos * dim)
        s.kxsb |> resize(npos * dim / 256l)
        s.kxbsb |> resize(npos * dim / 16l)
        requant_rows_q8k_bs(s.xb_b, dim, npos, s.kxqb, s.kxsb, s.kxbsb)
        if (nsh > 0l && !c.moe_dense_shexp) {
            // the q8 shexp batch (step 4) reads the Q8_0 image — without this it silently corrupts
            requant_rows_q8(s.xb_b, dim, npos, s.xqb, s.xsb)
        }
    } else {
        requant_rows_q8(s.xb_b, dim, npos, s.xqb, s.xsb)
    }

    // 3F. fused: gate/up/down each run as ONE region-list dispatch (3 fork/joins/layer, not 3/expert)
    if (fused) {
        trace_tag(TRACE_TAG_MOE)
        let ts_gather = prof_ticks()
        moe_gather_rows(s, 0l, nk, dim, k, moe_kform, moe_kform)
        prof_add("moe_gather", ts_gather)
        let nreg = moe_prefill_regions_lpt(t, s, l, nk, 32l)
        moe_prefill_fused_cpu(t, s, l, nreg, nk, prof_ticks())
        // threaded bucket scatter: serial was an ~8ms ALL-LANE hole here (~67MB traffic at pp512/30B)
        moe_prefill_park(s, nk, dim)
    }

    // 3. one batched GEMM chain per touched expert; raw down rows park for the ordered reduce (skipped when fused ran)
    if (!fused) {
        trace_tag(TRACE_TAG_MOE)
        moe_prefill_per_expert(t, s, l, moe_kform)
    }

    // 4. shared expert for ALL positions — a plain dense batched FFN off the whole-batch image
    if (nsh > 0l && shexp_tagged(t, l)) {
        trace_tag(TRACE_TAG_SHEXP)
        shexp_prefill_planes(t, s, l, npos)
    } elif (nsh > 0l) {
        trace_tag(TRACE_TAG_SHEXP)
        let she = dim * nsh
        mm_b_q8_pre(s.moe_ghb, t, t.wsh1_off + l * she, s.xqb, s.xsb, dim, nsh, npos)
        mm_b_q8_pre(s.moe_ghb2, t, t.wsh3_off + l * she, s.xqb, s.xsb, dim, nsh, npos)
        let ts_act2 = prof_ticks()
        gate_batch(s.moe_ghb, s.moe_ghb2, c.ffn_act, nsh, npos)
        prof_add("act", ts_act2)
        requant_rows_q8(s.moe_ghb, nsh, npos, s.moe_hq, s.moe_hs)
        mm_b_q8_pre(s.moe_gout, t, t.wsh2_off + l * she, s.moe_hq, s.moe_hs, nsh, dim, npos)
    }

    // 5. ordered reduce into xb2_b, decode's accumulation order (bit-identical); plain mul+add, not axpy
    trace_tag(TRACE_TAG_PARK)
    let ts_red = prof_ticks()
    unsafe {
        var ap = addr(s.xb2_b[0])
        let ep = addr<float const?>(s.moe_eout[0])
        let wp = addr<float const?>(s.moe_w_b[0])
        let sp = nsh > 0l ? addr<float const?>(s.moe_gout[0]) : null
        let gp = nsh > 0l && c.moe_shexp_gated ? addr<float const?>(s.moe_gl_b[0]) : null
        maybe_parallel_for(nk * dim >= g_act_par_threshold, 0, int(npos), get_dispatch_lanes()) $(rb, re) {
            unsafe {
                for (p in range(rb, re)) {
                    let pp = int64(p)
                    var arow = ap + pp * dim
                    moe_reduce_row(arow, ep + pp * k * dim, wp + pp * k, k, dim)
                    if (sp != null) {
                        let g = gp != null ? gp[pp] : 1.0   // ungated shexp (glm4moe) adds at weight 1
                        let sr = sp + pp * dim
                        for (i in range64(dim)) {
                            arow[i] += g * sr[i]
                        }
                    }
                }
            }
        }
    }
    prof_add("moe_reduce", ts_red)
    // post-norm + residual (the layer-output scale tail is shared with the reference path)
    let ts_resid = prof_ticks()
    if (c.pre_post_norm) {
        rms_batch(s.xb2_b, s.xb2_b, t, t.rms_post_ffn_off + l * dim, dim, npos)
    }
    if (c.hyper_conn) {
        block_resid_b(t, s, s.xb2_b, npos)
    } else {
        add_batch(unsafe(addr(s.x_b[0])), unsafe(addr(s.xb2_b[0])), npos * dim)
    }
    prof_add("act_resid", ts_resid)
}

// MoE FFN, prefill: norm, then either the grouped expert-bucketed path (Q8, default) or the
// per-position reference path through the decode scratch (fp32 models and the bit-identical A/B switch).
[no_alloc, no_env, no_io]
def ffn_moe_prefill(t : Model; var s : Session; l : int64; npos : int64) {
    let c = t.config
    if (l < c.n_layer_dense_lead) {   // glm4moe: the leading layer(s) are plain dense FFN
        ffn_dense_prefill(t, s, l, npos)
        return
    }
    let dim = c.dim
    let ts_norm = prof_ticks()
    block_in_b(t, s, t.rms_ffn_off + l * dim, npos)
    prof_add("norm", ts_norm)
    // native-MXFP4 grouped path pays a per-touched-expert Q8 expansion (~120MB/expert); under ~8 rows/expert the per-position mx4 GEMVs are cheaper
    let mx4_grouped_pays = !t.experts_mx4 || npos * c.n_expert_used >= 8l * c.n_expert
    // kq-expert layers ride grouped buckets via the kq batch tile; portable/no-kq backends take the per-position path
    let kq_grouped_ok = !moe_layer_sb_kq(t, l) || (t.kq_repacked && kernel_backend_has_kq_batch())
    // a speculative verify's rows are decode-shaped: the bucketed GEMM chain over a handful of rows costs several
    // GEMV rounds of the same experts, so narrow batches take the per-position GEMV route (bit-identical)
    let narrow = npos <= ATTN_NARROW_NPOS
    if (t.quant == QuantMode.q8 && g_moe_grouped_prefill && mx4_grouped_pays && kq_grouped_ok && !narrow) {
        ffn_moe_prefill_grouped(t, s, l, npos)
    } else {
        // per-position reference path — moe_ffn_core carries its own section buckets
        for (p in range64(npos)) {
            copy_floats(s.xb_b, p * dim, s.xb, 0l, dim)
            moe_ffn_core(t, s, l)
            if (c.pre_post_norm) {
                rms_at(s.moe_acc, t, t.rms_post_ffn_off + l * dim, s.moe_acc, dim)
            }
            block_resid_row(t, s, s.moe_acc, p)   // residual add into this position's row
        }
    }
    if (c.layer_out_scale) {
        let os = t.fblob[t.out_scale_off + l]
        scale_inplace(unsafe(addr(s.x_b[0])), os, npos * dim)
    }
}

[hot_path, arch(at="../ARCHITECTURE_ENGINE_SERVING.md#scheduler-step")]
def private embd_pre_stack(t : Model; var s : Session; src_off, npos, start_pos : int64; body_ids : bool) {
    if (!body_ids) {
        let row_tok = ple_embd_token(t.config)
        s.embd_ids |> resize_no_init(npos)
        for (p in range64(npos)) {
            s.embd_ids[p] = row_tok
        }
    }
    unsafe {
        invoke(t.blocks.pre_stack_prefill, t, s, temp_array(addr(s.embd_ids[body_ids ? src_off : 0l]), npos, type<int64>), npos, start_pos)
    }
    if (!body_ids) {
        s.embd_ids |> clear()
    }
}

//! An embedding-row prefill past the active override's window cap as consecutive calls of the cap's rows, the last alone
//! with logits; false where it fits whole or keeps its hidden rows (an output-only window stores none). A cut never splits
//! the non-causal span `[span_lo, span_hi)` - it moves to the span's edge -, and a span past the cap is refused by name
[arch(at="../ARCHITECTURE_GPU_PREFILL_WINDOW.md#prefill-kv-region")]
def private forward_prefill_embd_cut(t : Model; var s : Session; embd : array<float>; npos, start_pos : int64;
                                     non_causal : bool; src_off : int64; skip_logits : bool; span_lo, span_hi : int64;
                                     ds_wide : bool) : bool {
    let cap = s.keep_hidden ? 0l : prefill_window_cap(t)
    return false if (cap <= 0l || npos <= cap)
    let lo = non_causal ? 0l : span_lo
    let hi = non_causal ? npos : span_hi
    if (lo >= 0l && hi - lo > cap) {
        panic("forward_prefill_embd: a non-causal span of {hi - lo} rows passes the window cap of {cap} rows - the span attends whole")
    }
    var off = 0l
    while (off < npos) {
        var n = min(cap, npos - off)
        let cut = off + n
        if (lo >= 0l && cut < npos && cut > lo && cut < hi) {   //! the cut would split the span
            n = lo > off ? lo - off : hi - off
        }
        let has_span = lo >= 0l && lo >= off && hi <= off + n
        forward_prefill_embd(t, s, embd, n, start_pos + off, false, src_off + off, skip_logits || off + n < npos,
            has_span ? lo - off : -1l, has_span ? hi - off : -1l, ds_wide)
        off += n
    }
    return true
}

[arch(at="../ARCHITECTURE_GPU.md#gpu-backends"), arch(at="../ARCHITECTURE_RUNTIME_JOBQUE.md#hybrid-pool-policy")]
def forward_prefill_embd(t : Model; var s : Session; embd : array<float>; npos, start_pos : int64;
                         non_causal : bool = false; src_off : int64 = 0l; skip_logits : bool = false;
                         span_lo : int64 = -1l; span_hi : int64 = -1l; ds_wide : bool = false) {
    return if (npos <= 0l || forward_prefill_embd_cut(t, s, embd, npos, start_pos, non_causal, src_off, skip_logits, span_lo, span_hi, ds_wide))
    // span_lo/span_hi (chunk-relative): non-causal rows [span_lo, span_hi) inside an otherwise
    // causal call — the fused image turn. non_causal = the whole-call span (span bounds ignored).
    let spanned = non_causal || span_lo >= 0l
    if (spanned && t.config.recr_mask != 0ul) {
        panic("forward_prefill_embd: a non-causal span cannot apply to recurrent layers (recr_mask != 0) - the recurrence has no uniform-bound form")
    }
    if (span_lo >= 0l && (span_hi <= span_lo || span_hi > npos)) {
        panic("forward_prefill_embd: span [{span_lo},{span_hi}) outside [0,{npos})")
    }
    if (npos >= 32l) {
        dispatch_phase_batch()
    }
    // ds_wide (qwen3vl deepstack): every row is (1+n_deepstack)·dim wide — slice 0 is the
    // residual input, the tail slices stash for the per-layer adds (text rows carry zeros)
    let n_ds = ds_wide ? t.config.n_deepstack : 0l
    if (ds_wide && n_ds <= 0l) {
        panic("forward_prefill_embd: ds_wide rows on a model with no deepstack layers")
    }
    let stride = (1l + n_ds) * t.config.dim
    if (long_length(embd) < (src_off + npos) * stride) {
        panic("forward_prefill_embd: embd has {long_length(embd)} floats - rows [{src_off},{src_off + npos}) of width {stride} need {(src_off + npos) * stride}")
    }
    kv_ensure(s, start_pos + npos)   // paged sessions: grow the block table BEFORE any cache-pointer hoist
    forward_prefill_alloc(t, s, npos, start_pos)
    let dim = t.config.dim
    let ts_embed = prof_ticks()
    if (ds_wide) {
        s.wide_src = unsafe(addr < float const? >(embd[0]))
        s.wide_stride = stride
        s.wide_soff = src_off
        s.ds_active = true
    } else {
        let base = src_off * dim
        for (i in range64(npos * dim)) {
            s.x_b[i] = embd[base + i]
        }
    }
    prof_add("embed", ts_embed)
    let body_ids = long_length(s.embd_ids) >= src_off + npos   // a media body: its text rows take their own tokens' side input
    if (t.blocks.pre_stack_prefill != null) {
        embd_pre_stack(t, s, src_off, npos, start_pos, body_ids)
    }
    if (has_ple(t.config)) {  // gemma-4 E-series: PLE side input (padding-token gather for the media path)
        let ts_ple = prof_ticks()
        if (body_ids) {
            ple_pre_prefill_gated(t, s, s.embd_ids, src_off, npos, start_pos)
        } else {
            ple_pre_prefill_pad_gated(t, s, npos, start_pos)
        }
        prof_add("ple", ts_ple)
    }
    // the non-causal image span (gemma vision): span queries attend
    // [the sliding-window floor, attn_uniform_end), the rest stay causal — set for exactly this body
    if (non_causal) {
        s.attn_uniform_lo = start_pos
        s.attn_uniform_end = start_pos + npos
    } elif (span_lo >= 0l) {
        s.attn_uniform_lo = start_pos + span_lo
        s.attn_uniform_end = start_pos + span_hi
    } else {
        s.attn_uniform_lo = 0l
        s.attn_uniform_end = 0l
    }
    s.embed_gpu_pending = false   // this entry filled x_b itself - no stash for the body to backfill
    forward_prefill_body(t, s, npos, start_pos, skip_logits)
    s.attn_uniform_lo = 0l
    s.attn_uniform_end = 0l
    s.ds_active = false
    s.wide_src = null   // the borrow dies with the call
}

//! ``embed_text_rows`` at a wider row stride (deepstack quanta): each token's dim-wide
//! embedding lands at ``dst[(at+p)·row_w]``; the row tails stay as-is (zero for text rows).
def embed_text_rows_strided(t : Model; tokens : array<int64>; var dst : array<float>; at, row_w : int64) {
    let dim = t.config.dim
    for (p in range64(long_length(tokens))) {
        unsafe {
            embed_row(t, tokens[p], addr(dst[(at + p) * row_w]))
            if (t.config.embed_scale != 1.0) {
                scale_inplace(addr(dst[(at + p) * row_w]), t.config.embed_scale, dim)
            }
        }
    }
}

//! One prefill body's rows at the decoder's row stride: ``head`` text, ``n_media`` media rows of width ``src_w``,
//! ``tail`` text. A deepstack decoder's stride is (1+n)·dim - a text row and a dim-wide media row keep a zero tail.
//! On a decoder with a per-layer or an n-gram side input the session takes each row's token id for ``eval_embd_body_``, which spends them.
def media_body_rows_(t : Model; var s : Session; head : array<int64>; rows : array<float>; n_media, src_w : int64;
                     tail : array<int64>; var embd : array<float>) {
    let rw = t.config.dim * (1l + t.config.n_deepstack)
    let n_head = long_length(head)
    let npos = n_head + n_media + long_length(tail)
    embd |> clear()
    embd |> ensure_capacity(npos * rw)
    embd |> resize(npos * rw)
    embed_text_rows_strided(t, head, embd, 0l, rw)
    for (r in range64(n_media)) {
        unsafe {
            memcpy(addr(embd[(n_head + r) * rw]), addr(rows[r * src_w]), src_w * 4l)
        }
    }
    embed_text_rows_strided(t, tail, embd, n_head + n_media, rw)
    s.embd_ids |> clear()
    if (has_ple(t.config) || has_ple_ngram(t.config)) {
        s.embd_ids |> resize(npos)
        for (p in range64(n_head)) {
            s.embd_ids[p] = head[p]
        }
        let media_tok = ple_embd_token(t.config)
        for (p in range64(n_media)) {
            s.embd_ids[n_head + p] = media_tok
        }
        for (p in range64(long_length(tail))) {
            s.embd_ids[n_head + n_media + p] = tail[p]
        }
    }
}

//! Prefill ``npos`` rows whose [span_lo, span_hi) are the media span (span_hi <= span_lo = none): a NON-CAUSAL span with
//! no ``grid``, causal rows roped on the image-grid walk where a merged ``grid`` is given.
def eval_embd_body_(t : Model; var s : Session; embd : array<float>; npos, span_lo, span_hi : int64; grid : int2) {
    if (span_hi > span_lo && grid.x > 0) {
        eval_embd_span_mrope_(t, s, embd, npos, span_lo, span_hi, int64(grid.x), int64(grid.y))
    } elif (span_hi > span_lo) {
        eval_embd_span_(t, s, embd, npos, span_lo, span_hi)
    } else {
        eval_embd_(t, s, embd, npos)
    }
    s.embd_ids |> clear()
}

//! ``eval_``'s embedding-input twin: prefill ``npos`` embedding rows at the session cursor and
//! advance it. Leaves ``s.logits`` = the last position's logits. ``non_causal`` marks the rows
//! as a non-causal image span (gemma vision) — see forward_prefill_embd.
def eval_embd_(t : Model; var s : Session; embd : array<float>; npos : int64; non_causal : bool = false) {
    if (npos <= 0l) {
        return
    }
    kv_capacity_check(t, npos, s.n_past)
    forward_prefill_embd(t, s, embd, npos, s.n_past, non_causal, ds_wide = embd_is_ds_wide(t, embd, npos))
    s.n_past += npos
}

var private g_span_fuse = true

[init]
def private span_fuse_env() {
    g_span_fuse = g_env_vision.span_fuse
    if (!g_span_fuse) {
        to_log(LOG_WARNING, "dasLLAMA: DASLLAMA_SPAN_FUSE=0 - image turns run the three-eval splice\n")
    }
}

//! A/B seat: pin the pre-fuse three-eval splice (head / rows / tail as separate prefill calls) —
//! the parity rail for the fused span eval (DASLLAMA_SPAN_FUSE's setter twin). Default fused.
def public set_span_fuse(on : bool) {
    g_span_fuse = on
}

//! The span fuse `set_span_fuse` (or DASLLAMA_SPAN_FUSE) last set -
//! what a caller that sets it puts back
def public get_span_fuse : bool => g_span_fuse

// An override that cannot serve the per-query span mask registers the split-span capability
// (register_prefill_override_split_span) and keeps the three-eval splice; Metal serves the
// fused mask (AttnArgs.ulo), and the CPU arms mask per query.
def private span_fusable : bool => g_span_fuse && !active_prefill_splits_span()

//! `eval_embd_` for a prompt carrying ONE non-causal image span: rows [span_lo, span_hi) prefill
//! non-causally, the text around them causally. One fused eval (per-query mask) where the backend
//! serves it; the three-eval splice is the fallback (`vision_plan.md` §pipeline).
def eval_embd_span_(t : Model; var s : Session; embd : array<float>; npos, span_lo, span_hi : int64) {
    if (npos <= 0l) {
        return
    }
    if (span_lo < 0l || span_hi > npos || span_hi <= span_lo) {
        panic("eval_embd_span_: span [{span_lo},{span_hi}) outside [0,{npos})")
    }
    kv_capacity_check(t, npos, s.n_past)
    if (span_fusable()) {
        forward_prefill_embd(t, s, embd, npos, s.n_past, span_lo = span_lo, span_hi = span_hi,
                             ds_wide = embd_is_ds_wide(t, embd, npos))
        s.n_past += npos
        return
    }
    // slices read embd in place via src_off; only the last non-empty slice produces logits
    let wide = embd_is_ds_wide(t, embd, npos)
    eval_embd_slice_(t, s, embd, 0l, span_lo, false, false, wide)
    eval_embd_slice_(t, s, embd, span_lo, span_hi, true, span_hi >= npos, wide)
    eval_embd_slice_(t, s, embd, span_hi, npos, false, true, wide)
}

// exact-length wide detection: a deepstack model's image quantum carries (1+n_ds)·dim-wide rows
// (text rows zero-tailed); every other embd buffer is exactly npos·dim
def private embd_is_ds_wide(t : Model; embd : array<float>; npos : int64) : bool {
    return (t.config.n_deepstack > 0l
        && long_length(embd) == npos * (1l + t.config.n_deepstack) * t.config.dim)
}

def private eval_embd_slice_(t : Model; var s : Session; embd : array<float>; lo, hi : int64;
                             non_causal, last : bool; ds_wide : bool = false) {
    let n = hi - lo
    if (n <= 0l) {
        return
    }
    forward_prefill_embd(t, s, embd, n, s.n_past, non_causal, src_off = lo, skip_logits = !last, ds_wide = ds_wide)
    s.n_past += n
}

//! `eval_embd_span_`'s qwen mrope twin: the span rows are an nx×ny image grid roping on the image-grid walk (t = pos0,
//! per-row h/w, position advance max(nx, ny)); surrounding text ropes sequentially at delta'd positions. The rows are
//! causal in reading order, as every other row is: the grid changes a row's angles, never what it attends.
def eval_embd_span_mrope_(t : Model; var s : Session; embd : array<float>; npos, span_lo, span_hi, nx, ny : int64) {
    if (npos <= 0l) {
        return
    }
    if (span_lo < 0l || span_hi > npos || span_hi <= span_lo) {
        panic("eval_embd_span_mrope_: span [{span_lo},{span_hi}) outside [0,{npos})")
    }
    kv_capacity_check(t, npos, s.n_past)
    let sect = t.config.rope_sections
    if (sect.x + sect.y + sect.z + sect.w == 0) {
        panic("eval_embd_span_mrope_: the model carries no rope.dimension_sections - not an mrope arch")
    }
    let base = s.n_past + s.rope_pos_delta
    let wide = embd_is_ds_wide(t, embd, npos)
    if (span_fusable()) {
        mrope_span_positions(s.mrope_pos, base, npos, span_lo, span_hi, nx, ny)
        forward_prefill_embd(t, s, embd, npos, s.n_past, ds_wide = wide)
        s.n_past += npos
        s.mrope_pos |> clear()
    } else {
        var whole : array<int4>
        mrope_span_positions(whole, base, npos, span_lo, span_hi, nx, ny)
        eval_embd_slice_mrope_(t, s, whole, embd, 0l, span_lo, false, wide)
        eval_embd_slice_mrope_(t, s, whole, embd, span_lo, span_hi, span_hi >= npos, wide)
        eval_embd_slice_mrope_(t, s, whole, embd, span_hi, npos, true, wide)
        delete whole
    }
    s.rope_pos_delta += max(nx, ny) - (span_hi - span_lo)
}

// a splice slice carries its own view of the quantum map (positions are quantum-absolute)
def private eval_embd_slice_mrope_(t : Model; var s : Session; whole : array<int4>; embd : array<float>;
                                   lo, hi : int64; last : bool; ds_wide : bool = false) {
    let n = hi - lo
    if (n <= 0l) {
        return
    }
    s.mrope_pos |> resize(n)
    for (i in range64(n)) {
        s.mrope_pos[i] = whole[lo + i]
    }
    forward_prefill_embd(t, s, embd, n, s.n_past, src_off = lo, skip_logits = !last, ds_wide = ds_wide)
    s.n_past += n
    s.mrope_pos |> clear()
}

//! L2-normalized sentence embedding for `tokens` into `out`: the post-final-norm hidden rows `pooling` picks, averaged, cut to
//! the leading `dims` components where `dims` is 1..dim-1 (the Matryoshka read), unit-normalized once. Runs one forward over
//! `s` from position 0 - pass a FRESH session (no KV history assumed; cache is left filled).
[arch(at="../ARCHITECTURE_GPU_PREFILL.md#prefill-last-row-tail")]
//! `pooling` picks the rows that make the vector: POOLING_MEAN averages every position's post-final-norm row, POOLING_LAST
//! takes the last position's (the EOS the tokenizer appends - what Qwen3-Embedding is trained to be read at), POOLING_CLS the first's
def embed_forward(t : Model; var s : Session; tokens : array<int64>; npos : int64; var out : array<float>; pooling : int64 = POOLING_MEAN; dims : int64 = 0l) {
    let dim = t.config.dim
    out |> resize(dim)
    for (i in range64(dim)) {
        out[i] = 0.0
    }
    if (npos <= 0l) {
        return
    }
    let first = embed_first_row(pooling, npos)
    let last = embed_end_row(pooling, npos)
    // batched prefill - one row included: a decode override's step lands no hidden row - fills s.x_b (npos × dim residual)
    // and leaves it intact; the body norms only the last position, so re-apply the final RMSNorm to the pooled positions.
    s.keep_hidden = true
    forward_prefill(t, s, tokens, npos, 0l, true)
    embed_pool_rows(t, s, first, last, out)
    s.n_past = npos   // KV now holds npos positions (start_pos was 0) — keep the session cursor consistent
    embed_finish(out, last - first, dims, dim)
}

//! the first row `pooling` reads of an `npos`-row forward
def private embed_first_row(pooling, npos : int64) : int64 => pooling == POOLING_LAST ? npos - 1l : 0l

//! one past the last row `pooling` reads
def private embed_end_row(pooling, npos : int64) : int64 => pooling == POOLING_CLS ? 1l : npos

//! the post-final-norm rows `first` .. `last` of a keep_hidden forward's `s.x_b`, summed into `out`
def private embed_pool_rows(t : Model; var s : Session; first, last : int64; var out : array<float>) {
    let dim = t.config.dim
    for (p in range64(first, last)) {
        rms_at(s.xb, t, t.rms_final_off, s.x_b, p * dim, dim)
        add_inplace(unsafe(addr(out[0])), unsafe(addr(s.xb[0])), dim)
    }
}

//! the pooled rows' mean, the cut to the leading `dims`, then the L2 normalize: cutting before the normalize is the
//! renormalized cut
def private embed_finish(var out : array<float>; rows, dims, dim : int64) {
    let width = dims > 0l && dims < dim ? dims : dim
    out |> resize(width)
    let inv = 1.0 / float(rows)
    var ss = 0.0
    for (i in range64(width)) {
        out[i] *= inv
        ss += out[i] * out[i]
    }
    let rn = ss > 0.0 ? 1.0 / sqrt(ss) : 0.0
    for (i in range64(width)) {
        out[i] *= rn
    }
}

//! The calling context's embed sessions, reused: an embedding is one forward from position 0 that rewrites every row it
//! reads, and building a context-sized session costs more than the forward. Keyed by the model's identity and geometry;
//! a model whose session holds state past its rows (`session_keeps_rows_only` false) is never pooled.
var private g_embed_pool : array<Session>
var private g_embed_key = ""
var private g_embed_pool_builds = 0

var private g_embed_lone_forwards = 0

//! how many times this context built its embed session pool - the test's view of the rebuild on a model change
def embed_pool_builds() : int => g_embed_pool_builds

//! how many batch texts ran `embed_forward` alone, outside the shared window (a one-row text) - the test's view
def embed_lone_forwards() : int => g_embed_lone_forwards

//! how many of the pool's sessions are device-home - no host K/V - the test's view of the scratch window's sessions
def embed_pool_device_sessions() : int {
    var n = 0
    for (s in g_embed_pool) {
        n += s.device_kv ? 1 : 0
    }
    return n
}

//! the embed pool's key: the model's planes (`model_planes_key`), its geometry, the codec and the form
def embed_pool_key(m : Model; kvdt : KVDtype; device : bool) : string {
    let c = m.config
    return "{model_planes_key(m)}|{c.dim}|{c.hidden_dim}|{c.n_layers}|{c.n_heads}|{c.n_kv_heads}|{c.seq_len}|{c.vocab_size}|{kvdt}|{device}"
}

//! `n` of the context's pooled sessions for `m` in the K/V codec `kvdt`, each at position 0 - device-home ones (no host K/V,
//! `device`) where the armed driver seats the texts in its scratch region; the pool is rebuilt when the model, the codec, the
//! form or the count changes
def private embed_pool_take(m : Model; n : int64; kvdt : KVDtype; device : bool) {
    let key = embed_pool_key(m, kvdt, device)
    if (key != g_embed_key || long_length(g_embed_pool) < n) {
        delete g_embed_pool
        g_embed_pool |> reserve(n)   // the window's segments point into it: it never grows past this
        for (_ in range64(n)) {
            g_embed_pool |> emplace(device ? create_device_session_(m, kvdt) : create_session_(m, kvdt, kvdt))
        }
        g_embed_key = key
        g_embed_pool_builds++
    }
    for (k in range64(n)) {
        assume s = g_embed_pool[k]
        s.n_past = 0l
        s.keep_hidden = false
        sel_reset(s)
    }
}

//! L2-normalized sentence embedding of `text` (`dim` floats, or the leading `dims`): one forward, the decoder's last-layer
//! hidden rows pooled the way `pooling` asks, cut, unit-normalized; past the context its leading `seq_len` tokens. `kvdt` is the
//! sessions' K/V codec, `device` the armed driver's scratch window (`embed_batch_`'s).
def embed_(m : Model; text : string; pooling : int64 = POOLING_MEAN; dims : int64 = 0l; kvdt : KVDtype = KVDtype.f32; device : bool = false) : array<float> {
    if (device) {
        var inscope one <- embed_batch_(m, [text], pooling, dims, EMBED_WINDOW_ROWS, kvdt, true)
        return <- one[0]
    }
    let tokens = encode_(m, text)
    var npos = long_length(tokens)
    if (npos > m.config.seq_len) {
        to_log(LOG_WARNING, "embed: {npos} tokens past the model context of {m.config.seq_len}; the leading {m.config.seq_len} are embedded\n")
        npos = m.config.seq_len
    }
    var out : array<float>
    if (session_keeps_rows_only(m.config)) {
        embed_pool_take(m, 1l, kvdt, false)
        embed_forward(m, g_embed_pool[0], tokens, npos, out, pooling, dims)
    } else {
        var s <- create_session_(m, kvdt, kvdt)
        embed_forward(m, s, tokens, npos, out, pooling, dims)
        delete s
    }
    return <- out
}

//! the rows one embedding window takes: past it, the batch's next texts start a window of their own
let EMBED_WINDOW_ROWS = 4096l

//! `embed_` over many texts, each its own unit vector, in input order: the texts share one prefill window (a segment and a
//! session a text, every row's hidden state kept) up to `window_rows` rows; a one-token text runs `embed_forward` alone,
//! except under `device`, where every text rides the driver's scratch window on a device-home session. `kvdt` as in `embed_`.
def embed_batch_(m : Model; texts : array<string>; pooling : int64 = POOLING_MEAN; dims : int64 = 0l; window_rows : int64 = EMBED_WINDOW_ROWS;
                 kvdt : KVDtype = KVDtype.f32; device : bool = false) : array<array<float>> {
    let n = long_length(texts)
    var toks : array<array<int64>>
    toks |> reserve(n)
    for (text in texts) {
        var ids <- encode_(m, text)
        if (long_length(ids) > m.config.seq_len) {
            to_log(LOG_WARNING, "embed: {length(ids)} tokens past the model context of {m.config.seq_len}; the leading {m.config.seq_len} are embedded\n")
            ids |> resize(m.config.seq_len)
        }
        toks |> emplace(ids)
    }
    var out : array<array<float>>
    out |> resize(n)
    var i = 0l
    while (i < n) {
        var j = i
        var rows = 0l
        while (j < n && (j == i || rows + long_length(toks[j]) <= window_rows)) {
            rows += long_length(toks[j])
            j++
        }
        embed_window(m, toks, i, j, pooling, dims, kvdt, device, out)
        i = j
    }
    delete toks
    return <- out
}

//! texts `lo` .. `hi` of `toks` as one window into `out`
def private embed_window(m : Model; toks : array<array<int64>>; lo, hi, pooling, dims : int64; kvdt : KVDtype; device : bool;
                         var out : array<array<float>>) {
    let pooled = session_keeps_rows_only(m.config)
    var sess : array<Session>
    if (pooled) {
        embed_pool_take(m, hi - lo, kvdt, device)
    } else {
        sess |> reserve(hi - lo)   // the segments point into it: it never grows after the first emplace
    }
    var segs : array<PrefillSeg>
    for (k in range64(lo, hi)) {
        let np = long_length(toks[k])
        if (!pooled) {
            sess |> emplace(create_session_(m, kvdt, kvdt))
        }
        assume s = pooled ? g_embed_pool[k - lo] : sess[k - lo]
        if (!device && np <= 1l) {
            g_embed_lone_forwards++
            embed_forward(m, s, toks[k], np, out[k], pooling, dims)
        } else {
            s.keep_hidden = true
            segs |> push(PrefillSeg(s = unsafe(addr(s)), start_pos = 0l, npos = np, toki = k))
        }
    }
    if (long_length(segs) == 1l && !device) {
        assume sg = segs[0]
        embed_forward(m, *sg.s, toks[sg.toki], sg.npos, out[sg.toki], pooling, dims)
    } elif (!empty(segs)) {
        forward_prefill_segments(m, segs, toks, true)
        let dim = m.config.dim
        for (sg in segs) {
            assume v = out[sg.toki]
            v |> reserve(dim)
            v |> resize(dim)
            for (d in range64(dim)) {
                v[d] = 0.0
            }
            let first = embed_first_row(pooling, sg.npos)
            let last = embed_end_row(pooling, sg.npos)
            embed_pool_rows(m, *sg.s, first, last, v)
            sg.s.n_past = sg.npos
            embed_finish(v, last - first, dims, dim)
        }
    }
    segs |> clear()   // the segments borrow sess's sessions: a delete would free them twice
    delete sess
}

// MoE FFN, decode: rmsnorm -> routed top-k + shared expert -> residual. Mirrors ffn_dense_decode's
// optional post-norm / layer-output-scale steps so future MoE arches compose with them.
[no_alloc, no_env, no_io]
def ffn_moe_decode(t : Model; var s : Session; l : int64) {
    let c = t.config
    if (l < c.n_layer_dense_lead) {   // glm4moe: the leading layer(s) are plain dense FFN
        ffn_dense_decode(t, s, l)
        return
    }
    let dim = c.dim
    let ts_norm = prof_ticks()
    block_in(t, s, t.rms_ffn_off + l * dim)
    prof_add("norm", ts_norm)
    moe_ffn_core(t, s, l)
    let ts_resid = prof_ticks()
    if (c.pre_post_norm) {
        rms_at(s.moe_acc, t, t.rms_post_ffn_off + l * dim, s.moe_acc, dim)
    }
    if (c.layer_out_scale) {
        add_scale_inplace(unsafe(addr(s.x[0])), unsafe(addr(s.moe_acc[0])), t.fblob[t.out_scale_off + l], dim)
    } else {
        block_resid(t, s, s.moe_acc)
    }
    prof_add("act_resid", ts_resid)
}
// ===== dense FFN block kernels (decode) =====
def dense_ffn_inplace(t : Model; var s : Session; l : int64) {
    let c = t.config
    let dim = c.dim
    let hidden = layer_hidden(t, l)   // gemma-4 E2B varies FFN width per layer
    let ts_ffn = prof_ticks()
    let f1 = fmt_at(t.w1_fmt, l)
    let f2 = fmt_at(t.w2_fmt, l)
    let f3 = fmt_at(t.w3_fmt, l)
    if (f1 != KqFmt.q8 || f2 != KqFmt.q8 || f3 != KqFmt.q8) {
        // K-quant FFN (formats mix, e.g. Q4_K_M keeps ffn_down at Q6_K): one bs-quantize serves every format
        if (!fmt_reads_q8k(f1) || !fmt_reads_q8k(f3)) {
            quantize_q8_0_into(s.xb, dim, s.xq, s.xs, 0l, 0l)
        }
        if (fmt_reads_q8k(f1) || fmt_reads_q8k(f3)) {   // kq v2: every kq format reads the Q8_K form
            quantize_q8_k_into(s.xb, dim, s.kxq, s.kxs, s.kxbs, 0l, 0l, 0l)
        }
        mm_pre_f(s.hb, t, f1, t.w1_offs[l], s.xq, s.xs, s.kxq, s.kxs, s.kxbs, dim, hidden)
        mm_pre_f(s.hb2, t, f3, t.w3_offs[l], s.xq, s.xs, s.kxq, s.kxs, s.kxbs, dim, hidden)
        prof_add("mm_ffn", ts_ffn)
        let ts_act = prof_ticks()
        gate_batch(s.hb, s.hb2, c.ffn_act, hidden, 1l)
        prof_add("act", ts_act)
        let ts_down = prof_ticks()
        if (!fmt_reads_q8k(f2)) {
            quantize_q8_0_into(s.hb, hidden, s.xq, s.xs, 0l, 0l)
        } else {   // kq v2
            quantize_q8_k_into(s.hb, hidden, s.kxq, s.kxs, s.kxbs, 0l, 0l, 0l)
        }
        mm_pre_f(s.xb, t, f2, t.w2_offs[l], s.xq, s.xs, s.kxq, s.kxs, s.kxbs, hidden, dim)
        prof_add("mm_ffn_down", ts_down)
    } elif (t.quant == QuantMode.q8) {
        // gate+up share the activation: ONE quantize + ONE region-list dispatch into ffn_gu's halves
        quantize_q8_0_into(s.xb, dim, s.xq, s.xs, 0l, 0l)
        s.ffn_offs[0] = t.w1_offs[l]
        s.ffn_offs[1] = 0l
        s.ffn_offs[2] = t.w3_offs[l]
        s.ffn_offs[3] = 0l
        mm_at_q8_groupn(s.ffn_gu, t, s.ffn_offs, 2l, s.xq, s.xs, dim, hidden)
        prof_add("mm_ffn", ts_ffn)
        let ts_act = prof_ticks()
        unsafe {
            gate_batch(addr(s.ffn_gu[0]), addr < float const? >(s.ffn_gu[hidden]), c.ffn_act, hidden, 1l)
        }
        prof_add("act", ts_act)
        // down projection off the gated half
        let ts_down = prof_ticks()
        quantize_q8_0_into(s.ffn_gu, hidden, s.xq, s.xs, 0l, 0l)
        mm_at_q8_pre(s.xb, t, t.w2_offs[l], s.xq, s.xs, hidden, dim)
        prof_add("mm_ffn_down", ts_down)
    } else {
        mm(s.hb, t, t.w1_offs[l], s.xb, s.xq, s.xs, dim, hidden)
        mm(s.hb2, t, t.w3_offs[l], s.xb, s.xq, s.xs, dim, hidden)
        prof_add("mm_ffn", ts_ffn)
        let ts_act = prof_ticks()
        gate_batch(s.hb, s.hb2, c.ffn_act, hidden, 1l)   // fused act*gate; same kernel as prefill (npos=1 → inline)
        prof_add("act", ts_act)
        let ts_ffn2 = prof_ticks()
        mm(s.xb, t, t.w2_offs[l], s.hb, s.xq, s.xs, hidden, dim)
        prof_add("mm_ffn_down", ts_ffn2)
    }
}

[no_alloc, no_env, no_io]
def ffn_dense_decode(t : Model; var s : Session; l : int64) {
    if (fused_ffn_ok(t, l)) {
        ffn_chain_decode(t, s, l)
        return
    }
    trace_tag(TRACE_TAG_FFN_STD)
    let c = t.config
    let dim = c.dim
    // ffn rmsnorm
    let ts_norm1 = prof_ticks()
    rms_at(s.xb, t, t.rms_ffn_off + l * dim, s.x, dim)
    prof_add("norm", ts_norm1)
    // gated FFN: hb = act(W1·xb) * (W3·xb) — silu (SwiGLU) or gelu (GeGLU, Gemma2)
    dense_ffn_inplace(t, s, l)
    let ts_resid1 = prof_ticks()
    if (c.pre_post_norm) {  // Gemma2: post-FFN RMSNorm before the residual add
        rms_at(s.xb, t, t.rms_post_ffn_off + l * dim, s.xb, dim)
    }
    // gemma4: E-series applies layer-output scale AFTER its PLE block, so skip it here when PLE is on
    if (c.layer_out_scale && !has_ple(c)) {
        add_scale_inplace(unsafe(addr(s.x[0])), unsafe(addr(s.xb[0])), t.fblob[t.out_scale_off + l], dim)
    } else {
        add_inplace(unsafe(addr(s.x[0])), unsafe(addr(s.xb[0])), dim)
    }
    prof_add("act_resid", ts_resid1)
}

// Fused dense FFN block: ONE team rendezvous runs [w1+w3 rows + act + requant] -> [w2 rows +
// residual add] as two stages, gate/up rows PAIRED per chunk (requant lands in xq2/xs2, not
// xq/xs — other stage-0 chunks still read the input quants). Bit-identical to ffn_dense_decode.
[arch(at="../ARCHITECTURE_ENGINE_FORMATS_NV4.md#nv4-site-scale")]
def ffn_chain_decode(t : Model; var s : Session; l : int64) { // nolint:STYLE038 — ONE team rendezvous: the two stages and their paired gate/up chunking share hoisted scratch and must not be split across a barrier
    let c = t.config
    let dim = c.dim
    let hidden = layer_hidden(t, l)   // gemma-4 E2B varies FFN width per layer
    // per-weight formats (kq layers reach here only off a repacked load — fused_ffn_ok)
    let f1 = fmt_at(t.w1_fmt, l)
    let f2 = fmt_at(t.w2_fmt, l)
    let f3 = fmt_at(t.w3_fmt, l)
    let any_sb = kq_sb(f1) || kq_sb(f2) || kq_sb(f3)
    let sb2 = kq_sb(f2)
    let ts_norm1 = prof_ticks()
    rms_at(s.xb, t, t.rms_ffn_off + l * dim, s.x, dim)
    // one input quantize per consumed form: q8 and per-32 gate/up read Q8_0, superblock kq gate/up read Q8_K (kq v2)
    if (!kq_sb(f1) || !kq_sb(f3)) {
        quantize_q8_0_into(s.xb, dim, s.xq, s.xs, 0l, 0l)
    }
    if (kq_sb(f1) || kq_sb(f3)) {
        quantize_q8_k_into(s.xb, dim, s.kxq, s.kxs, s.kxbs, 0l, 0l, 0l)
    }
    prof_add("norm", ts_norm1)
    let ts_chain = prof_ticks()
    trace_tag(TRACE_TAG_FFN_CHAIN)
    let mmrows = mm_q8q8_rows_fn()
    let is_gelu = c.ffn_act == FfnAct.gelu
    let is_oai = c.ffn_act == FfnAct.swiglu_oai
    let vec = g_act_vec
    // Gemma2/3 post-FFN norm is a whole-vector reduction, so the chain defers the residual add to a serial tail
    let post_norm = c.pre_post_norm
    let out_scale_here = c.layer_out_scale && !has_ple(c)
    let defer_add = post_norm || out_scale_here
    // stage-0 grain: 32 rows for a q8 or per-32 down-proj; 256 for a superblock kq one (Q8_K quantizes whole superblocks)
    let grain0 = sb2 ? KQ_SB_ELEMS : KQ_B32_ELEMS
    let ngrp0 = int(hidden / grain0)
    let ngrp1 = int(dim / 32l)
    let n0 = chain_stage_chunks(ngrp0, int(hidden), 2l * dim * hidden)
    let n1 = chain_stage_chunks(ngrp1, int(dim), hidden * dim)
    s.chain_stages |> resize(2)
    s.chain_stages[0] = int3(0, ngrp0, n0)
    s.chain_stages[1] = int3(0, ngrp1, n1)
    count_parallel_dispatch(min(n0, ngrp0) + min(n1, ngrp1))
    unsafe {
        var xp = addr(s.x[0])
        var xbp = addr(s.xb[0])
        var gup = addr(s.ffn_gu[0])
        var xqp = addr(s.xq[0])
        var xsp = addr(s.xs[0])
        var xq2p = addr(s.xq2[0])
        var xs2p = addr(s.xs2[0])
        let f16w = t.wscale_f16
        let mmrows16 = mm_q8q8_rows16_fn()
        // all-kq layers skip the q8 bases — qblob/qscales can be EMPTY on an all-K-quant file
        let has_q8w = f1 == KqFmt.q8 || f2 == KqFmt.q8 || f3 == KqFmt.q8
        let wqb = has_q8w ? addr < int8 const? >(t.qblob[0]) : null
        let w1o = t.w1_offs[l]
        let w3o = t.w3_offs[l]
        let w2o = t.w2_offs[l]
        var ws1 : float const? = null
        var ws3 : float const? = null
        var ws2 : float const? = null
        var ws116 : uint16 const? = null
        var ws316 : uint16 const? = null
        var ws216 : uint16 const? = null
        if (f16w && has_q8w) {
            let wsb16 = addr < uint16 const? >(t.qscales16[0])
            ws116 = wsb16 + w1o / 32l
            ws316 = wsb16 + w3o / 32l
            ws216 = wsb16 + w2o / 32l
        } elif (has_q8w) {
            let wsb = addr < float const? >(t.qscales[0])
            ws1 = wsb + w1o / 32l
            ws3 = wsb + w3o / 32l
            ws2 = wsb + w2o / 32l
        }
        let wp1 = wqb + w1o
        let wp3 = wqb + w3o
        let wp2 = wqb + w2o
        // kq-tagged weights: plane bases + rows cores + the Q8_K activation image (kq v2); q8 rows cores keep Q8_0
        let kxqp : int8? = any_sb ? addr(s.kxq[0]) : null
        let kxsp : float? = any_sb ? addr(s.kxs[0]) : null
        let kxbsp : int? = any_sb ? addr(s.kxbs[0]) : null
        let a1 = chain_acts(f1, kxqp, kxsp, kxbsp, xqp, xsp)
        let a3 = chain_acts(f3, kxqp, kxsp, kxbsp, xqp, xsp)
        var xbs2w : int? = sb2 ? addr(s.xbs2[0]) : null
        let kqp1 = kq_plane_q(t, f1, w1o)
        let ksp1 = kq_plane_s(t, f1, w1o)
        let rows1 = kq_rows_for(f1)
        let kqp3 = kq_plane_q(t, f3, w3o)
        let ksp3 = kq_plane_s(t, f3, w3o)
        let rows3 = kq_rows_for(f3)
        let kqp2 = kq_plane_q(t, f2, w2o)
        let ksp2 = kq_plane_s(t, f2, w2o)
        let rows2 = kq_rows_for(f2)
        let sc1 = site_scale(t, f1, w1o)
        let sc3 = site_scale(t, f3, w3o)
        let sc2 = site_scale(t, f2, w2o)
        team_parallel_stages(s.chain_stages) <| @(stage : int; jb : int; je : int) {   // nolint:PERF026 — dispatch-API lambda capture, see attention_chain_decode
            unsafe {
                let grain = stage == 0 ? grain0 : 32l
                let r0 = int64(jb) * grain
                let r1 = int64(je) * grain
                if (stage == 0) {
                    // paired gate/up rows, then act + requant on exactly these rows
                    if (f1 != KqFmt.q8) {
                        invoke(rows1, gup, kqp1, ksp1, a1.xq, a1.xs, a1.xbs, dim, r0, r1)
                        if (sc1 != 1.0) {
                            scale_inplace(gup + r0, sc1, r1 - r0)
                        }
                    } elif (f16w) {
                        invoke(mmrows16, gup, wp1, ws116, xqp, xsp, dim, r0, r1)
                    } else {
                        invoke(mmrows, gup, wp1, ws1, xqp, xsp, dim, r0, r1)
                    }
                    if (f3 != KqFmt.q8) {
                        invoke(rows3, gup + hidden, kqp3, ksp3, a3.xq, a3.xs, a3.xbs, dim, r0, r1)
                        if (sc3 != 1.0) {
                            scale_inplace(gup + hidden + r0, sc3, r1 - r0)
                        }
                    } elif (f16w) {
                        invoke(mmrows16, gup + hidden, wp3, ws316, xqp, xsp, dim, r0, r1)
                    } else {
                        invoke(mmrows, gup + hidden, wp3, ws3, xqp, xsp, dim, r0, r1)
                    }
                    if (vec) {
                        if (is_gelu) {
                            geglu4(gup + r0, gup + hidden + r0, r1 - r0)
                        } elif (is_oai) {
                            swiglu_oai4(gup + r0, gup + hidden + r0, r1 - r0)
                        } else {
                            swiglu4(gup + r0, gup + hidden + r0, r1 - r0)
                        }
                    } else {
                        if (is_gelu) {
                            geglu(gup + r0, gup + hidden + r0, r1 - r0)
                        } elif (is_oai) {
                            swiglu_oai(gup + r0, gup + hidden + r0, r1 - r0)
                        } else {
                            swiglu(gup + r0, gup + hidden + r0, r1 - r0)
                        }
                    }
                    if (sb2) {   // superblock kq down-proj: Q8_K requant, whole superblocks (grain 256)
                        quantize_q8_k_into_ptr(gup + r0, r1 - r0, xq2p, xs2p, xbs2w, r0, r0 / 256l, r0 / 16l)
                    } else {
                        quantize_q8_0_into_ptr(gup + r0, r1 - r0, xq2p, xs2p, r0, r0 / 32l)
                    }
                } else {
                    // down-projection rows + residual add (post-norm/layer_out_scale arches defer the add)
                    if (f2 != KqFmt.q8) {
                        invoke(rows2, xbp, kqp2, ksp2, xq2p, xs2p, xbs2w, hidden, r0, r1)
                        if (sc2 != 1.0) {
                            scale_inplace(xbp + r0, sc2, r1 - r0)
                        }
                    } elif (f16w) {
                        invoke(mmrows16, xbp, wp2, ws216, xq2p, xs2p, hidden, r0, r1)
                    } else {
                        invoke(mmrows, xbp, wp2, ws2, xq2p, xs2p, hidden, r0, r1)
                    }
                    if (!defer_add) {
                        add_inplace(xp + r0, xbp + r0, r1 - r0)
                    }
                }
            }
        }
    }
    prof_add("ffn_chain", ts_chain)
    if (defer_add) {  // same serial tail as the un-fused path (dim-sized, microseconds), bit-identical order
        let ts_resid = prof_ticks()
        if (post_norm) {  // Gemma2/3/4: post-FFN RMSNorm before the residual add
            rms_at(s.xb, t, t.rms_post_ffn_off + l * dim, s.xb, dim)
        }
        if (out_scale_here) {  // gemma4 12B/31B: residual + per-layer output scale, one pass
            add_scale_inplace(unsafe(addr(s.x[0])), unsafe(addr(s.xb[0])), t.fblob[t.out_scale_off + l], dim)
        } else {
            add_inplace(unsafe(addr(s.x[0])), unsafe(addr(s.xb[0])), dim)
        }
        prof_add("act_resid", ts_resid)
    }
}

def std_blocks() : ArchBlocks {
    return ArchBlocks(std_chain = true, attn_decode = @@attention_std_decode, ffn_decode = @@ffn_dense_decode,
                      attn_prefill = @@attention_std_prefill, ffn_prefill = @@ffn_dense_prefill)
}

//! The MoE block set: standard attention + the routed-experts FFN (decode and naive-per-token
//! prefill). Arches whose configure sets `moe` register these instead of std_blocks.
def moe_blocks() : ArchBlocks {
    return ArchBlocks(std_chain = true, attn_decode = @@attention_std_decode, ffn_decode = @@ffn_moe_decode,
                      attn_prefill = @@attention_std_prefill, ffn_prefill = @@ffn_moe_prefill,
                      ffn_is_dense = false)
}
