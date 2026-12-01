options gen2
options indenting = 4
options _comment_hygiene = true
options _dasllama_internal = true
options loop_unroll_cost = 0    // kernel source: the emitter gets loops and locals as written
options disable_forward

module dasllama_metal_nmt shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_mint_only public
require math
require dasllama/dasllama_common
require dasllama/dasllama_layout   // q8_src_region_append - the source form's 34-byte Q8_0 blocks
require dasllama/dasllama_math   // reserve_resize
require dasllama/dasllama_tower   // TowerSrc, TowerDevBuild, tower_dev_find: the Metal image's block
require dasllama/dasllama_gemm_schema   // Q8_BLOCK_ELEMS, Q8_QPB, Q8_SPB - the Q8_0 block's elements and bytes
require dasllama/dasllama_nmt
require metal/msl_shader
require metal/das_metal_boost
require daslib/typemacro_boost
require dasllama/dasllama_metal_common
require dasllama/dasllama_metal_lens   // release_handles
require dasllama/dasllama_gpu_math   // the row stamps' activation codes
require dasllama/dasllama_gpu_kernels_common
require dasllama/dasllama_metal_kernels
require dasllama/dasllama_metal_prefill   // pf_enc_q8_mm, tw_half - the borrowed GEMM ladder

//! The step's embed rows on the template every home stamps (`GkNmtEmbedQ8`), off the classifier's 34-byte Q8_0 blocks, the q8
//! image's one token table: the blob bound from byte 0 at both views, the table's first block at byte `emb_off`
[metal_dispatch(name = "enc_nmt_embed_q8", pso = "g_nm_pso_embed", tg = 64, grid = "total/64", params = "total : int64")]
class MetalNmtEmbedQ8 : GkNmtEmbedQ8 {
    def override q8_at(e : uint) : float => (float(int(wq[pa.emb_off + (e / 32u) * 34u + 2u + e % 32u]))
        * float(wsh[(pa.emb_off + (e / 32u) * 34u) / 2u]))

    [metal_kernel(name = "metal_nmt_embed_q8_msl")]
    def metal_nmt_embed_q8 {
        nmt_embed_q8_body()
    }
}

//! The SSRU cell on the template both homes stamp (`GkNmtSsru`)
[metal_dispatch(name = "enc_nmt_ssru", pso = "g_nm_pso_ssru", tg = 64, grid = "total/64", params = "total : int64")]
class MetalNmtSsru : GkNmtSsru {
    [metal_kernel(name = "metal_nmt_ssru_msl")]
    def metal_nmt_ssru {
        nmt_ssru_body()
    }
}

//! The greedy pick on the template both homes stamp (`GkNmtPick`): one threadgroup of 256
[metal_dispatch(name = "enc_nmt_pick", pso = "g_nm_pso_pick", tgmem = "metal_nmt_pick_msl_tgmem", tg = 256, grid = "1")]
class MetalNmtPick : GkNmtPick {
    [metal_kernel(name = "metal_nmt_pick_msl")]
    def metal_nmt_pick {
        nmt_pick_body()
    }
}

var private g_nm_pso_embed : MetalComputePipeline?
var private g_nm_pso_ssru : MetalComputePipeline?
var private g_nm_pso_pick : MetalComputePipeline?
var private g_nm_tried = false
var private g_nm_pool : MetalBufferPool
var private g_nm_refusals = 0l
var private g_nm_sentences = 0l
var private g_nm_steps = 0l
var private g_nm_cbs = 0l
var private g_nm_tokens = 0l
var private g_nm_us_gpu = 0l
var private g_nm_us_encode = 0l

var private g_nm_key = 0ul   //! the attached model's generation (`NmtModel.gen`); 0 with none attached
var private g_nm_mblob : MetalBuffer?
var private g_nm_nvpad = 0l
// driver-chosen byte offsets into the blob, per layer: the encoder's [q | k | v], o, w1, w2; the decoder's ssru [W | Wf], q,
// [k | v], o, w1, w2; then the classifier
var private @exact_size g_nm_enc_boffs : array<uint64>
var private @exact_size g_nm_dec_boffs : array<uint64>
var private g_nm_cls_boff = 0ul
//! a Q8_0 block's bytes on the device: the quants and the f16 scale
let private NM_Q8_BLOCK_BYTES = Q8_QPB + Q8_SPB
let private NM_ENC_MATS = 4l
let private NM_DEC_MATS = 6l

enum private MetalNmtDecline {
    quant_mode   //! the exact lane: the driver serves the q8 planes
    device       //! no device, a pipeline failed to compile, or a buffer failed
    gpu_error
}

let private NM_WORDS_DEVICE = "no Metal device, a pipeline that failed to compile or a buffer the device refused"   //! the `device` reason's words

//! the refusal of a model or a sentence the driver cannot serve, naming `why`; `detail` the device's own words
def private nm_refusal(why : MetalNmtDecline; detail : string) : string {
    let words = (why == MetalNmtDecline.quant_mode ? NMT_WORDS_QUANT_MODE
        : why == MetalNmtDecline.device ? NM_WORDS_DEVICE : "a command buffer failed")
    let tail = empty(detail) ? "" : " - {detail}"
    return nmt_refusal_text(TowerDev.metal, "{why}", "{words}{tail}")
}

[cold_path]
def private nm_refuse_by(why : string) : bool {
    g_nm_refusals++
    panic(why)
}

[cold_path]
def private nm_refuse(why : MetalNmtDecline; detail : string = "") : bool => nm_refuse_by(nm_refusal(why, detail))

//! `sentences` served whole on the device, the greedy `steps` they ran (a command buffer's tail past a sentence's end
//! included), the command buffers, the tokens they landed and the `refusals` (each a panic naming its reason).
def metal_nmt_stats : tuple<sentences : int64; steps : int64; cbs : int64; tokens : int64; refusals : int64>
    => (sentences = g_nm_sentences, steps = g_nm_steps, cbs = g_nm_cbs, tokens = g_nm_tokens, refusals = g_nm_refusals)

//! The command buffers' device-busy and host-encode microseconds, summed.
def metal_nmt_times : tuple<gpu_us : int64; encode_us : int64> => (gpu_us = g_nm_us_gpu, encode_us = g_nm_us_encode)

// one command buffer on a serial encoder: a step is one dependency chain, which a concurrent encoder's barriers only lengthen
def private nm_run_cb(var err : string&; blk : block<(enc : MetalComputeEncoder?) : void>) : bool {
    var gpu_ms = 0.0lf
    var encode_ms = 0.0lf
    let ok = with_compute_encoder_timed(g_queue, err, gpu_ms, encode_ms) $(enc) {
        invoke(blk, enc)
    }
    g_nm_us_gpu += int64(gpu_ms * 1000.0lf)
    g_nm_us_encode += int64(encode_ms * 1000.0lf)
    return ok
}

def private nm_release_all {
    release_handles(g_nm_mblob)
    g_nm_key = 0ul
}

//! Release the driver's device objects, its pipelines with them - the leak gate's rail and the model-switch seat; the next sentence re-attaches and recompiles.
def metal_nmt_shutdown {
    nm_release_all()
    pool_drain(g_nm_pool)
    release_handles(g_nm_pso_embed, g_nm_pso_ssru, g_nm_pso_pick)
    g_nm_tried = false
    g_nm_sched = NmtStepSchedule()
}

//! this context's translator down at its end, as the decode and prefill drivers' `metal_context_shutdown`
[finalize, arch(at="../ARCHITECTURE_GPU_METAL_LIFECYCLE.md#metal-family-lifecycle")]
def private metal_nmt_context_shutdown {
    metal_nmt_shutdown()
}

//! Probe seam: the attached classifier's quants zeroed on the device, so every step's logits are the output bias alone - the
//! device cells' control that the device served the compare; `metal_nmt_shutdown` drops the poisoned blob.
def metal_nmt_zero_cls_probe_(m : NmtModel) {
    if (g_nm_mblob != null) {
        unsafe {
            memset8(reinterpret<uint8?>(metal_buffer_contents(g_nm_mblob)) + int64(g_nm_cls_boff), 0u8, int(m.n_vocab * (m.d / Q8_BLOCK_ELEMS) * NM_Q8_BLOCK_BYTES))
        }
    }
}

[cold_path]
def private nm_init : bool {
    if (!metal_common_init() || !metal_prefill_pso_init()) {
        return false
    }
    if (!g_nm_tried) {
        g_nm_tried = true
        var ok = true
        g_nm_pso_embed = compile_stamp(metal_nmt_embed_q8_msl, ok)
        g_nm_pso_ssru = compile_stamp(metal_nmt_ssru_msl, ok)
        g_nm_pso_pick = compile_stamp(metal_nmt_pick_msl, ok)
    }
    return g_nm_pso_embed != null && g_nm_pso_ssru != null && g_nm_pso_pick != null && g_pso_wdec_kv_h != null
}

// regions laid back to back, read by one GEMM as `rows` x n: the stacked [q | k | v] and [k | v]
[mint_only(description = "this converts the translator's stacked q8 regions into back-to-back Metal 34-byte blocks")]
def private nm_stack(src : TowerSrc; offs : array<int64>; n, rows : int64; var staging : array<uint8>; var cur : uint64&) : uint64 {
    let first = q8_src_region_append(src.q, src.s16, offs[0], n, rows, staging, cur)
    for (i in range(1, length(offs))) {
        let at = q8_src_region_append(src.q, src.s16, offs[i], n, rows, staging, cur)
        assert(at == first + uint64(i) * uint64((rows * n / Q8_BLOCK_ELEMS) * NM_Q8_BLOCK_BYTES), "metal nmt: a stacked region is not contiguous")
    }
    return first
}

//! the classifier's rows padded to the 64-wide GEMV tile: the pad rows are zero blocks whose logits go unread
def private nm_nvpad(m : NmtModel) : int64 => (m.n_vocab + 63l) & ~63l

//! the regions' byte offsets the Metal image's block records: a layer's encoder GEMMs, then the decoder's, then the classifier
def private nm_boff_words(m : NmtModel) : int64 => m.n_enc * NM_ENC_MATS + m.n_dec * NM_DEC_MATS + 1l

//! The q8 model's Metal image block (`#tower-dev-block`): the source form's GEMMs as the file's 34-byte Q8_0 blocks, a layer's
//! [q | k | v] and [k | v] back to back, the classifier and its zero pad rows (`nmt.mblob`), their byte offsets (`nmt.boffs`);
//! a geometry off the 64-wide GEMM tiles fails the load naming `shape`
[cold_path, arch(at = "../ARCHITECTURE_IMAGE_GPU_PLANES.md#tower-dev-block"), mint_only(root = true, description = "this mints the translator's Metal device block")]
def private metal_nmt_bake(m : NmtModel; src : TowerSrc; var b : TowerDevBuild) : bool {
    if (!nmt_device_shape_ok(m)) {
        return tower_flavor_fails(TowerDev.metal, NMT_ARCH, "d {m.d} ff {m.ff} with {m.n_head} heads is a geometry off the 64-wide GEMM tiles (shape)")
    }
    let d = m.d
    let ff = m.ff
    let pad = (nm_nvpad(m) - m.n_vocab) * (d / Q8_BLOCK_ELEMS) * NM_Q8_BLOCK_BYTES
    var @exact_size staging : array<uint8>
    staging |> reserve_resize((src.q.n / Q8_BLOCK_ELEMS) * NM_Q8_BLOCK_BYTES + pad + 16l * nm_boff_words(m))
    var @exact_size boffs : array<uint64>
    boffs |> reserve(nm_boff_words(m))
    var cur = 0ul
    for (l in range64(m.n_enc)) {
        let o = nmt_enc_offsets(m, l)
        boffs |> push(nm_stack(src, [o.wq, o.wk, o.wv], d, d, staging, cur))
        boffs |> push(q8_src_region_append(src.q, src.s16, o.wo, d, d, staging, cur))
        boffs |> push(q8_src_region_append(src.q, src.s16, o.w1, d, ff, staging, cur))
        boffs |> push(q8_src_region_append(src.q, src.s16, o.w2, ff, d, staging, cur))
    }
    for (l in range64(m.n_dec)) {
        let o = nmt_dec_offsets(m, l)
        boffs |> push(q8_src_region_append(src.q, src.s16, o.wrnn, d, 2l * d, staging, cur))
        boffs |> push(q8_src_region_append(src.q, src.s16, o.wq, d, d, staging, cur))
        boffs |> push(nm_stack(src, [o.wk, o.wv], d, d, staging, cur))
        boffs |> push(q8_src_region_append(src.q, src.s16, o.wo, d, d, staging, cur))
        boffs |> push(q8_src_region_append(src.q, src.s16, o.w1, d, ff, staging, cur))
        boffs |> push(q8_src_region_append(src.q, src.s16, o.w2, ff, d, staging, cur))
    }
    boffs |> push(q8_src_region_append(src.q, src.s16, m.cls_off, d, m.n_vocab, staging, cur))
    cur += uint64(pad)
    tower_dev_put(b, "nmt.mblob", unsafe(addr<uint8 const?>(staging[0])), int64(cur))
    tower_dev_put(b, "nmt.boffs", boffs)
    delete staging
    delete boffs
    return true
}

//! the Metal image's block bound on the device: its 34-byte block piece copied as stored into the driver's buffer, the
//! regions' offsets read off its offsets piece
[cold_path]
def private nm_attach(m : NmtModel) : bool {
    if (g_nm_mblob != null && m.gen == g_nm_key) {
        return true
    }
    nm_release_all()
    let blk = tower_dev_find(m.devplan, "nmt.mblob")
    let offs = tower_dev_find(m.devplan, "nmt.boffs")
    if (blk.off < 0l || offs.off < 0l || offs.bytes != nm_boff_words(m) * 8l) {
        panic("dasLLAMA metal nmt: the Metal image carries no translation block of this geometry - mint it again from the source model")
    }
    g_nm_nvpad = nm_nvpad(m)
    let words = unsafe(reinterpret<uint64 const?>(plane_at(m.dev, offs.off)))
    g_nm_enc_boffs |> reserve(m.n_enc * NM_ENC_MATS)
    g_nm_enc_boffs |> resize(m.n_enc * NM_ENC_MATS)
    g_nm_dec_boffs |> reserve(m.n_dec * NM_DEC_MATS)
    g_nm_dec_boffs |> resize(m.n_dec * NM_DEC_MATS)
    unsafe {
        for (i in range64(m.n_enc * NM_ENC_MATS)) {
            g_nm_enc_boffs[i] = words[i]
        }
        let dec0 = m.n_enc * NM_ENC_MATS
        for (i in range64(m.n_dec * NM_DEC_MATS)) {
            g_nm_dec_boffs[i] = words[dec0 + i]
        }
        g_nm_cls_boff = words[nm_boff_words(m) - 1l]
    }
    g_nm_mblob = metal_new_buffer(g_dev, uint64(blk.bytes))
    if (g_nm_mblob == null) {
        return false
    }
    unsafe {
        memcpy(metal_buffer_contents(g_nm_mblob), reinterpret<void?>(plane_at(m.dev, blk.off)), blk.bytes)
    }
    g_nm_key = m.gen
    g_nm_sched = NmtStepSchedule()   // the previous model's steps a token sized nothing of this one
    return true
}

//! A sentence's width uniforms, held until its last command buffer completes.
struct private NmUniforms {
    d : MetalBuffer?
    d2 : MetalBuffer?
    d3 : MetalBuffer?
    ff : MetalBuffer?
    nv : MetalBuffer?
}

def private nm_uniforms(m : NmtModel) : NmUniforms {
    return NmUniforms(d = uniform_u32(uint(m.d)), d2 = uniform_u32(uint(2l * m.d)), d3 = uniform_u32(uint(3l * m.d)),
                      ff = uniform_u32(uint(m.ff)), nv = uniform_u32(uint(g_nm_nvpad)))
}

def private nm_uniforms_give(var u : NmUniforms) {
    pool_release(g_upool, u.d, 4ul)
    pool_release(g_upool, u.d2, 4ul)
    pool_release(g_upool, u.d3, 4ul)
    pool_release(g_upool, u.ff, 4ul)
    pool_release(g_upool, u.nv, 4ul)
}

// one q8 GEMM over `mp` rows, `uk` / `un` the uniforms of `kdim` / `n`: the half twin of `bx` converted first where the
// ladder reads one
def private nm_mm(enc : MetalComputeEncoder?; boff : uint64; bx, bxh, by, uk, un : MetalBuffer?; mp, kdim, n : int64) {
    if (bxh != null) {
        tw_half(enc, bx, bxh, mp * kdim)
    }
    pf_enc_q8_mm(enc, g_nm_mblob, boff, bx, bxh, by, uk, un, mp, n, kdim)
}

//! The steps a command buffer carries after the first: a sentence's tail is short, and a step past its end is wasted work.

// the served sentences' steps a source token so far (the end token included), the first command buffer's estimate
var private g_nm_sched = NmtStepSchedule()

//! the driver's one gate (`nmt_device_gate`): the Metal chain serves every geometry the CPU chain does
def private metal_nmt_load_why(m : NmtModel) : string => nmt_device_gate(m, TowerDev.metal, false, NM_WORDS_DEVICE) <| $() => nm_init()

//! The whole sentence on the device: the encode and every decoder layer's cross keys and values in one command buffer, then
//! command buffers of greedy steps - the argmax and the state on the device - until the pick marks the sentence done.
def private metal_nmt_translate(m : NmtModel; var st : NmtState; src : array<int64>; var out : array<int64>) : bool {   // nolint:STYLE038 — the dispatch chain is the shape
    let why = metal_nmt_load_why(m)
    if (!empty(why)) {
        return nm_refuse_by(why)
    }
    let d = m.d
    let ff = m.ff
    let hh = m.n_head
    let hs = d / hh
    if (!nm_attach(m)) {
        return nm_refuse(MetalNmtDecline.device, "the weight blob's buffer")
    }
    let s = long_length(src)
    let cap = NMT_MAX_LEN_FACTOR * s
    let mp = (s + 31l) / 32l * 32l
    nmt_positions(m, st, max(s, cap))
    let mapped = m.image_map != null
    var wb = plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(m.blob, 0l))), uint64(length(m.blob) * 4l), mapped)
    var b = MetalBufSet(no_pin = true)   //! the shutdown drains the pool with the residency set standing
    let half = pf_q8_mm_half()
    let wide = max(3l * d, ff)
    var bids = buf_set_take(b, g_nm_pool, uint64(mp * 4l))
    var bpos = buf_set_take(b, g_nm_pool, uint64(max(s, cap) * d * 4l))
    var bx = buf_set_take(b, g_nm_pool, uint64(mp * d * 4l))
    var by = buf_set_take(b, g_nm_pool, uint64(mp * d * 4l))
    var bat = buf_set_take(b, g_nm_pool, uint64(mp * d * 4l))
    var bh = buf_set_take(b, g_nm_pool, uint64(mp * wide * 4l))
    var bxh = half ? buf_set_take(b, g_nm_pool, uint64(mp * wide * 2l)) : null
    var bk = buf_set_take(b, g_nm_pool, uint64(d * s * 2l))
    var bv = buf_set_take(b, g_nm_pool, uint64(d * s * 2l))
    var bck = buf_set_take(b, g_nm_pool, uint64(m.n_dec * d * s * 2l))
    var bcv = buf_set_take(b, g_nm_pool, uint64(m.n_dec * d * s * 2l))
    let nch = (s + 255l) / 256l
    var bpms = buf_set_take(b, g_nm_pool, uint64(nch * hh * s * 2l * 4l))
    var bpy = buf_set_take(b, g_nm_pool, uint64(nch * hh * s * hs * 4l))
    var bcell = buf_set_take(b, g_nm_pool, uint64(m.n_dec * d * 4l))
    var bst = buf_set_take(b, g_nm_pool, uint64(NMT_ST_WORDS) * 4ul)
    var btoks = buf_set_take(b, g_nm_pool, uint64(max(cap, 1l) * 4l))
    var blg = buf_set_take(b, g_nm_pool, uint64(g_nm_nvpad * 4l))
    if (b.short) {
        buf_set_release(b, g_nm_pool)
        return nm_refuse(MetalNmtDecline.device, "a sentence's scratch past the device's largest buffer")
    }
    unsafe {
        var ip = reinterpret<uint?>(metal_buffer_contents(bids))
        for (r in range64(mp)) {
            ip[r] = r < s ? uint(src[r]) : 0u
        }
        memcpy(metal_buffer_contents(bpos), addr(st.pos[0]), max(s, cap) * d * 4l)
        memset8(reinterpret<uint8?>(metal_buffer_contents(bcell)), 0u8, int(m.n_dec * d * 4l))
        var sp = reinterpret<uint?>(metal_buffer_contents(bst))
        nmt_state_words_start(sp)
    }
    zero_rows(bx, 0l, mp, d)
    var u = nm_uniforms(m)
    let scale = 1.0 / sqrt(float(hs))
    var err = ""
    // the encode, then every decoder layer's cross keys and values (staged as halves, biases folded)
    let encoded = nm_run_cb(err) $(enc : MetalComputeEncoder?) {
        enc_nmt_embed_q8(enc, bids, g_nm_mblob, g_nm_mblob, bpos, bx, GkNmtEmbedArgs(d = uint(d), rows = uint(s), emb_off = uint(g_nm_cls_boff), scale = sqrt(float(d)), from_state = 0u), s * d)
        for (l in range64(m.n_enc)) {
            let o = nmt_enc_offsets(m, l)
            let bo = l * NM_ENC_MATS
            nm_mm(enc, g_nm_enc_boffs[bo], bx, bxh, bh, u.d, u.d3, mp, d, 3l * d)
            var kv = GkWdecKvArgs(rows = uint(s), sstride = uint(3l * d), soff = uint(d), nheads = uint(hh), tstride = uint(s), p0 = 0u, dst_off = 0u, boff = uint(o.bk), bias_on = 1u, mode = WDEC_KV_F16, hs = uint(hs), kscale = 1.0)
            enc_wdec_kv_h(enc, bh, bk, wb, kv, s * d)
            kv.soff = uint(2l * d)
            kv.boff = uint(o.bv)
            enc_wdec_kv_h(enc, bh, bv, wb, kv, s * d)
            enc_wdec_attn_part(enc, bh, bk, bv, bpms, bpy, wb, GkWdecAttnArgs(dim = uint(3l * d), tstride = uint(s), len0 = uint(s),
                causal = 0u, nheads = uint(hh), nrows = uint(s), koff = 0u, voff = 0u, qboff = uint(o.bq), hs = uint(hs), scale = scale), nch * hh * s)
            enc_wdec_attn_comb(enc, bpms, bpy, bat, GkWdecCombArgs(dim = uint(d), nchunks = uint(nch), nheads = uint(hh), nrows = uint(s), hs = uint(hs)), hh * s)
            nm_mm(enc, g_nm_enc_boffs[bo + 1l], bat, bxh, by, u.d, u.d, mp, d, d)
            enc_tw_add_ln(enc, bx, by, bx, wb, gk_add_ln_args(uint(d), uint(s), NMT_LN_EPS, uint(o.bo), true, uint(o.ln1_s), uint(o.ln1_b)), s)
            nm_mm(enc, g_nm_enc_boffs[bo + 2l], bx, bxh, bh, u.d, u.ff, mp, d, ff)
            tw_bias(enc, bh, wb, GkBiasActArgs(d = uint(ff), nelem = uint(s * ff), boff = uint(o.b1), act = BIAS_ACT_RELU))
            nm_mm(enc, g_nm_enc_boffs[bo + 3l], bh, bxh, by, u.ff, u.d, mp, ff, d)
            enc_tw_add_ln(enc, bx, by, bx, wb, gk_add_ln_args(uint(d), uint(s), NMT_LN_EPS, uint(o.b2), true, uint(o.ln2_s), uint(o.ln2_b)), s)
        }
        for (l in range64(m.n_dec)) {
            let o = nmt_dec_offsets(m, l)
            nm_mm(enc, g_nm_dec_boffs[l * NM_DEC_MATS + 2l], bx, bxh, bh, u.d, u.d2, mp, d, 2l * d)
            var kv = GkWdecKvArgs(rows = uint(s), sstride = uint(2l * d), soff = 0u, nheads = uint(hh), tstride = uint(s), p0 = 0u, dst_off = uint(l * d * s), boff = uint(o.bk), bias_on = 1u, mode = WDEC_KV_F16, hs = uint(hs), kscale = 1.0)
            enc_wdec_kv_h(enc, bh, bck, wb, kv, s * d)
            kv.soff = uint(d)
            kv.boff = uint(o.bv)
            enc_wdec_kv_h(enc, bh, bcv, wb, kv, s * d)
        }
    }
    var ok = encoded
    var steps = 0l
    var cbs = 1l
    let stp = unsafe(reinterpret<uint const?>(metal_buffer_contents(bst)))
    while (ok && steps < cap) {
        let n = nmt_batch_steps(g_nm_sched, steps, s, cap)
        ok = nm_run_cb(err) $(enc : MetalComputeEncoder?) {
            for (_t in range64(n)) {
                enc_nmt_embed_q8(enc, bst, g_nm_mblob, g_nm_mblob, bpos, bx, GkNmtEmbedArgs(d = uint(d), rows = 1u, emb_off = uint(g_nm_cls_boff), scale = sqrt(float(d)), from_state = 1u), d)
                for (l in range64(m.n_dec)) {
                    let o = nmt_dec_offsets(m, l)
                    let bo = l * NM_DEC_MATS
                    enc_gemv(enc, g_nm_mblob, g_nm_dec_boffs[bo], bx, bh, u.d, u.d2, 2l * d)
                    enc_nmt_ssru(enc, bh, wb, bcell, by, GkNmtSsruArgs(d = uint(d), bf_off = uint(o.bf), cell_off = uint(l * d)), d)
                    enc_pk_add_ln(enc, bx, by, bx, wb, gk_add_ln_args(uint(d), 1u, NMT_LN_EPS, 0u, true, uint(o.rnn_ln_s), uint(o.rnn_ln_b)), 1l)
                    enc_gemv(enc, g_nm_mblob, g_nm_dec_boffs[bo + 1l], bx, by, u.d, u.d, d)
                    enc_wdec_attn_part(enc, by, bck, bcv, bpms, bpy, wb, GkWdecAttnArgs(dim = uint(d), tstride = uint(s), len0 = uint(s),
                        causal = 0u, nheads = uint(hh), nrows = 1u, koff = uint(l * d * s), voff = uint(l * d * s), qboff = uint(o.bq), hs = uint(hs), scale = scale), nch * hh)
                    enc_wdec_attn_comb(enc, bpms, bpy, bat, GkWdecCombArgs(dim = uint(d), nchunks = uint(nch), nheads = uint(hh), nrows = 1u, hs = uint(hs)), hh)
                    enc_gemv(enc, g_nm_mblob, g_nm_dec_boffs[bo + 3l], bat, by, u.d, u.d, d)
                    enc_tw_add_ln(enc, bx, by, bx, wb, gk_add_ln_args(uint(d), 1u, NMT_LN_EPS, uint(o.bo), true, uint(o.ctx_ln_s), uint(o.ctx_ln_b)), 1l)
                    enc_gemv(enc, g_nm_mblob, g_nm_dec_boffs[bo + 4l], bx, bh, u.d, u.ff, ff)
                    tw_bias(enc, bh, wb, GkBiasActArgs(d = uint(ff), nelem = uint(ff), boff = uint(o.b1), act = BIAS_ACT_RELU))
                    enc_gemv(enc, g_nm_mblob, g_nm_dec_boffs[bo + 5l], bh, by, u.ff, u.d, d)
                    enc_tw_add_ln(enc, bx, by, bx, wb, gk_add_ln_args(uint(d), 1u, NMT_LN_EPS, uint(o.b2), true, uint(o.ffn_ln_s), uint(o.ffn_ln_b)), 1l)
                }
                enc_gemv(enc, g_nm_mblob, g_nm_cls_boff, bx, blg, u.d, u.nv, g_nm_nvpad)
                enc_nmt_pick(enc, blg, wb, bst, btoks, GkNmtPickArgs(nv = uint(m.n_vocab), boff = uint(m.out_b), eos = uint(m.eos_id), cap = uint(cap)))
            }
        }
        cbs++
        steps += n
        break if (unsafe(stp[NMT_ST_DONE]) != 0u)
    }
    if (ok) {
        let nt = int64(unsafe(stp[NMT_ST_NTOK]))
        let tp = unsafe(reinterpret<uint const?>(metal_buffer_contents(btoks)))
        out |> reserve(nt)
        for (i in range64(nt)) {
            out |> push(int64(unsafe(tp[i])))
        }
        g_nm_sentences++
        g_nm_steps += steps
        g_nm_cbs += cbs
        g_nm_tokens += nt
        g_nm_sched |> nmt_schedule_learn(nt, s)
    }
    buf_set_release(b, g_nm_pool)
    nm_uniforms_give(u)
    return ok ? true : nm_refuse(MetalNmtDecline.gpu_error, err)
}

[init]
def private register_metal_nmt {
    register_nmt_gpu("metal", @@metal_nmt_translate, @@metal_nmt_bake)
    register_nmt_gpu_gate("metal", @@metal_nmt_load_why)
    register_nmt_q8_embed("metal")
}
