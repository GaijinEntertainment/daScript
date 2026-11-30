options gen2
options indenting = 4
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_cuda_nmt shared public

require dasllama/dasllama_lint public
require math
require dasllama/dasllama_kqformat
require dasllama/dasllama_math   // grow_resize
require dasllama/dasllama_plane
require dasllama/dasllama_nmt
require dasllama/dasllama_tower   // TowerDev, NO_CLAMP, tower_fold_words
require dasllama/dasllama_gpu_tier   // gpu_want_cuda, register_gpu_home
require dasllama/dasllama_gpu_math
require dasllama/dasllama_gpu_kernels_common
require dasllama/dasllama_gpu_kernels_discrete
require dasllama/dasllama_cuda_common
require dasllama/dasllama_cuda_classes
require dasllama/dasllama_cuda_classes_asr
require dasllama/dasllama_cuda_classes_blocks   // tower_post_add_ln_nb: the SSRU's unbiased seam
require dasllama/dasllama_cuda_tower_seat

//! The Bergamot translation CUDA driver, the Vulkan driver's form on the CUDA stamps: a sentence's encode and every decoder
//! layer's cross keys and values, then batches of greedy steps - the argmax and the state words on the device (`NmtPick`) -
//! until the pick marks the sentence done. Every block GEMM is the q8 GEMV over the row-major gather, its N-column form over
//! the encoder's rows; each row pass is followed by its Q8_0 requant, the next GEMV's feed. The scratch grows with the
//! source, so a sentence of any length serves; what the driver cannot serve on the asked home fails naming the reason.

let private CN_ENC_SITES = 4l   //! an encoder layer's GEMV sites: [q | k | v], o, w1, w2
let private CN_DEC_SITES = 6l   //! a decoder layer's: the cross [k | v] (the encode's), the SSRU's [W | Wf], q, o, w1, w2
let private CN_SITE_BYTES = 8l  //! a site's region record: its first weight block, its activation rows at block 0

enum private CudaNmtRefusal {
    quant_mode   //! the exact lane: the driver serves the q8 planes
    shape        //! a head width off the attention's 4 lattice, or a width off the requant's 32 blocks
    length       //! a source of no tokens
    device       //! the home has no device, or a class failed to build
    memory       //! a device allocation failed
}

//! The driver's device objects: the seat record's `wq` / `ws` (the q8 gather), `norms` (the f32 rows: the embedding table,
//! every bias and norm row, the output bias) and `sched` (every GEMV site's region record), then the scratch at the
//! longest source served so far.
struct private CnResident {
    t : CutResident = CutResident(family = "nmt")
    d : int64
    ff : int64
    hh : int64
    hs : int64
    nenc : int64
    ndec : int64
    nvocab : int64
    ids : CutBuf
    pos : CutBuf
    x : CutBuf
    xq : CutBuf
    xs : CutBuf
    h : CutBuf
    y : CutBuf
    q : CutBuf
    at : CutBuf
    k : CutBuf
    v : CutBuf
    ck : CutBuf
    cv : CutBuf
    pms : CutBuf
    py : CutBuf
    cell : CutBuf
    st : CutBuf
    toks : CutBuf
    lg : CutBuf
}

var private g_cn = CnResident()
var private g_cn_sentences = 0l
var private g_cn_steps = 0l
var private g_cn_tokens = 0l
var private g_cn_refusals = 0l
var private g_cn_sched = NmtStepSchedule()
var private @scratch @exact_size g_cn_in : array<uint>      //! a sentence's source ids, then its starting state words
var private @scratch @exact_size g_cn_words : array<uint>   //! the state words, then the token records, read back

//! `sentences` served whole on the device, the greedy `steps` they ran (a batch's tail past a sentence's end included), the
//! tokens they landed, the `refusals` (each a panic naming its reason).
def cuda_nmt_stats : tuple<sentences : int64; steps : int64; tokens : int64; refusals : int64>
    => (sentences = g_cn_sentences, steps = g_cn_steps, tokens = g_cn_tokens, refusals = g_cn_refusals)

//! a refusal's text: the home, the reason and its words
def private cn_refusal_text(why : CudaNmtRefusal) : string {
    let words = (why == CudaNmtRefusal.quant_mode ? NMT_WORDS_QUANT_MODE
        : why == CudaNmtRefusal.shape ? NMT_WORDS_SHAPE
        : why == CudaNmtRefusal.length ? "a source of no tokens"
        : why == CudaNmtRefusal.memory ? CUT_DECLINE_WORDS_MEMORY : CUT_DECLINE_WORDS_DEVICE)
    return nmt_refusal_text(TowerDev.cuda, "{why}", words)
}

[cold_path]
def private cn_refuse_by(why : string) : bool {
    g_cn_refusals++
    panic(why)
}

[cold_path]
def private cn_refuse(why : CudaNmtRefusal) : bool => cn_refuse_by(cn_refusal_text(why))

//! the driver's one gate (`nmt_device_gate`)
def private cuda_nmt_load_why(m : NmtModel) : string
    => nmt_device_gate(m, TowerDev.cuda, true, CUT_DECLINE_WORDS_DEVICE) <| $() => cuda_tower_arms() && cn_classes()

[cold_path]
def private cn_release {
    var r & = g_cn
    cut_release(r.t)
    for (b in fixed_array(r.ids, r.pos, r.x, r.xq, r.xs, r.h, r.y, r.q, r.at, r.k, r.v, r.ck, r.cv, r.pms, r.py, r.cell, r.st, r.toks, r.lg)) {
        cuda_mem_free(b.dev)
    }
    delete r
    r <- CnResident()
    g_cn_sched = NmtStepSchedule()
}

//! Release every device object the driver owns - the leak gate's rail and the model-switch seat; the next sentence re-attaches.
def cuda_nmt_shutdown {
    cn_release()
}

//! Probe seam: the attached classifier's quants zeroed on the device, so every step's logits are the output bias alone - the
//! device cells' control that the device served the compare; `cuda_nmt_shutdown` drops the poisoned planes.
def cuda_nmt_zero_cls_probe_(m : NmtModel) {
    if (g_cn.t.wq.dev != 0ul) {
        cuda_memset_d8(g_cn.t.wq.dev + uint64(m.cls_off), 0u8, uint64(m.n_vocab * m.d), g_cud.stream)
        cut_sync("bergamot probe")
    }
}

//! the GEMV site index of encoder layer `l`'s matrix `k`, decoder layer `l`'s, and the classifier's
def private cn_enc_site(l, k : int64) : int64 => l * CN_ENC_SITES + k

def private cn_dec_site(l, k : int64) : int64 => g_cn.nenc * CN_ENC_SITES + l * CN_DEC_SITES + k

def private cn_cls_site : int64 => g_cn.nenc * CN_ENC_SITES + g_cn.ndec * CN_DEC_SITES

//! every class a sentence dispatches, built
[cold_path]
def private cn_classes : bool {
    return (ensure_q8_gemv_cls() && ensure_q8_gemv_n2_cls() && ensure_q8_gemv_n4_cls() && ensure_q8_gemv_n8_cls() && ensure_nmt_embed_q8_cls()
        && ensure_nmt_ssru_cls() && ensure_nmt_pick_cls() && ensure_nmt_attn_part_cls() && ensure_nmt_attn_comb_cls()
        && ensure_tower_wdec_kv16_cls() && ensure_tower_post_add_ln_cls() && ensure_tower_post_add_ln_nb_cls() && ensure_tower_bias_act_cls()
        && ensure_tower_clamp_rq_cls())
}

//! The weight-binding step: the CUDA image's q8 pieces (`nmt_dev_bake`: the block GEMMs row-major at their own element
//! offsets, so a layer's [q | k | v] and [k | v] lie back to back and one site reads them as one region) uploaded as stored
//! with every site's region record and the f32 rows; false with the resident released on a refused allocation
[cold_path]
def private cn_bind_weights(m : NmtModel; key : uint64) : bool {
    var t & = g_cn.t
    if (!cut_upload_planes(t, key, m.blob, PlaneU16(), 0l)) {
        cn_release()
        return false
    }
    var woffs : array<int64>
    woffs |> reserve(m.n_enc * CN_ENC_SITES + m.n_dec * CN_DEC_SITES + 1l)
    for (l in range64(m.n_enc)) {
        let o = nmt_enc_offsets(m, l)
        woffs |> push_from(fixed_array(o.wq, o.wo, o.w1, o.w2))
    }
    for (l in range64(m.n_dec)) {
        let o = nmt_dec_offsets(m, l)
        woffs |> push_from(fixed_array(o.wk, o.wrnn, o.wq, o.wo, o.w1, o.w2))
    }
    woffs |> push(m.cls_off)
    let q8e = kq_elems(KqFmt.q8)   // nolint:LINT021 - the element offset divides in 64-bit ahead of the narrowing store
    var meta : array<uint>
    meta |> reserve(long_length(woffs) * 2l)
    for (w in woffs) {
        meta |> push(uint(w / q8e))
        meta |> push(0u)
    }
    if (!cut_upload_q8(t, m, "nmt")) {   //! the CUDA image's pieces (`nmt_dev_bake`), bound as stored
        delete meta
        delete woffs
        cn_release()
        return false
    }
    cut_up(t, t.sched, unsafe(addr<void?>(meta[0])), long_length(meta) * 4l)
    cut_sync("bergamot weights")
    delete meta
    delete woffs
    if (t.oom) {
        cn_release()
        return false
    }
    return true
}

//! the resident for `m`: the weights bound where the key is new; false where an allocation was refused
def private cn_attach(m : NmtModel) : bool {
    let key = cut_key_dev(m.dev, m.devplan, m.blob, m.n_enc + m.n_dec)
    return true if (g_cn.t.key != 0ul && key == g_cn.t.key)
    cn_release()
    var r & = g_cn
    r.d = m.d
    r.ff = m.ff
    r.hh = m.n_head
    r.hs = m.d / m.n_head
    r.nenc = m.n_enc
    r.ndec = m.n_dec
    r.nvocab = m.n_vocab
    return cn_bind_weights(m, key)
}

//! the scratch grown to a source of `s` tokens and `npos` position rows; false where an allocation was refused
def private cn_scratch(s, npos : int64) : bool {
    var r & = g_cn
    var t & = r.t
    let nch = (s + int64(WDEC_CHUNK) - 1l) / int64(WDEC_CHUNK)
    let bq = s * max(r.d, r.ff)
    let bx = s * r.d * 4l
    let bkv = s * r.d * 2l
    cut_grow(t, r.ids, s * 4l)
    cut_grow(t, r.pos, npos * r.d * 4l)
    cut_grow(t, r.x, bx)
    cut_grow(t, r.xq, bq)
    cut_grow(t, r.xs, bq / kq_elems(KqFmt.q8) * 4l)
    cut_grow(t, r.h, s * max(3l * r.d, r.ff) * 4l)
    cut_grow(t, r.y, bx)
    cut_grow(t, r.q, r.d * 4l)
    cut_grow(t, r.at, bx)
    cut_grow(t, r.k, bkv)
    cut_grow(t, r.v, bkv)
    cut_grow(t, r.ck, r.ndec * bkv)
    cut_grow(t, r.cv, r.ndec * bkv)
    cut_grow(t, r.pms, nch * r.hh * s * 2l * 4l)
    cut_grow(t, r.py, nch * r.hh * s * r.hs * 4l)
    cut_grow(t, r.cell, r.ndec * r.d * 4l)
    cut_grow(t, r.st, int64(NMT_ST_WORDS) * 4l)
    cut_grow(t, r.toks, NMT_MAX_LEN_FACTOR * s * 4l)
    cut_grow(t, r.lg, r.nvocab * 4l)
    return !t.oom
}

//! `nelem` floats of `src` as the GEMVs' Q8_0 feed
def private cn_rq(src : uint64; nelem : int64) {
    let r & = g_cn
    var pc = RqArgs(inbase = 0u, nblk = uint(nelem / kq_elems(KqFmt.q8)), lo = -NO_CLAMP, hi = NO_CLAMP)
    enc_tower_clamp_rq_cls(g_cud.stream, fixed_array(src, r.xq.dev, r.xs.dev), pc, rq_wgs(false, nelem))
}

//! site `site`'s q8 GEMV over `ncols` feed rows of `n_in` into `y`, `d_out` outputs a row
def private cn_gemv(site, n_in, d_out, ncols : int64; y : uint64) {
    let r & = g_cn
    var pc = GemvArgs(n = uint(n_in), d = uint(d_out), nreg = 1u, ybase = 0u, ncols = uint(ncols), ystride = uint(d_out))
    let meta = r.t.sched.dev + uint64(site * CN_SITE_BYTES)
    cud_gemv_enc(int(KqFmt.q8), g_cud.stream, fixed_array(r.t.wq.dev, r.t.ws.dev, meta, r.xq.dev, r.xs.dev, y), pc, d_out)
}

//! the post-norm seam over `rows` rows: x = LN(x + y (+ the bias row at `boff`)), the norm's rows at `ln_s` / `ln_b`, then x's feed
def private cn_seam(biased : bool; rows, boff, ln_s, ln_b : int64) {
    let r & = g_cn
    var pc = gk_add_ln_args(uint(r.d), uint(rows), NMT_LN_EPS, uint(boff), true, uint(ln_s), uint(ln_b))
    let bufs = fixed_array(r.x.dev, r.y.dev, r.x.dev, r.t.norms.dev)
    if (biased) {
        enc_tower_post_add_ln_cls(g_cud.stream, bufs, pc, rows)
    } else {
        enc_tower_post_add_ln_nb_cls(g_cud.stream, bufs, pc, rows)
    }
    cn_rq(r.x.dev, rows * r.d)
}

//! the ReLU FFN over `rows` rows with its seam: x = LN(x + W2 relu(W1 x + b1) + b2)
def private cn_ffn(rows, site_w1, b1, b2, ln_s, ln_b : int64) {
    let r & = g_cn
    cn_gemv(site_w1, r.d, r.ff, rows, r.h.dev)
    var pb = GkBiasActArgs(d = uint(r.ff), nelem = uint(rows * r.ff), boff = uint(b1), act = BIAS_ACT_RELU, xoff = 0u)
    enc_tower_bias_act_cls(g_cud.stream, fixed_array(r.h.dev, r.t.norms.dev), pb, (rows * r.ff / 4l + 255l) / 256l)
    cn_rq(r.h.dev, rows * r.ff)
    cn_gemv(site_w1 + 1l, r.ff, r.d, rows, r.y.dev)
    cn_seam(true, rows, b2, ln_s, ln_b)
}

//! the attention of `nrows` query rows of `q` `dim` apart over `len` keys - the K/V planes at element `kvoff`, the q bias row
//! at `qboff` folded - into `at`, then its feed
def private cn_attn(q, kk, vv : uint64; dim, len, nrows, kvoff, qboff : int64) {
    let r & = g_cn
    let nch = (len + int64(WDEC_CHUNK) - 1l) / int64(WDEC_CHUNK)
    var pa = GkWdecAttnArgs(dim = uint(dim), tstride = uint(len), len0 = uint(len), causal = 0u, nheads = uint(r.hh), nrows = uint(nrows),
        koff = uint(kvoff), voff = uint(kvoff), qboff = uint(qboff), hs = uint(r.hs), scale = 1.0 / sqrt(float(r.hs)))
    enc_nmt_attn_part_cls(g_cud.stream, fixed_array(q, kk, vv, r.pms.dev, r.py.dev, r.t.norms.dev), pa, nch * r.hh * nrows)
    var pc = GkWdecCombArgs(dim = uint(r.d), nchunks = uint(nch), nheads = uint(r.hh), nrows = uint(nrows), hs = uint(r.hs))
    enc_nmt_attn_comb_cls(g_cud.stream, fixed_array(r.pms.dev, r.py.dev, r.at.dev), pc, r.hh * nrows)
    cn_rq(r.at.dev, nrows * r.d)
}

//! `rows` rows of `h`'s K or V slice at column `soff` of rows `sstride` wide into the f16 plane `dst` at element `dst_off`,
//! the bias row at `boff` folded
def private cn_kv(dst : uint64; rows, sstride, soff, dst_off, boff : int64) {
    let r & = g_cn
    var pc = GkWdecKvArgs(rows = uint(rows), sstride = uint(sstride), soff = uint(soff), nheads = uint(r.hh), tstride = uint(rows), p0 = 0u,
        dst_off = uint(dst_off), boff = uint(boff), bias_on = 1u, mode = WDEC_KV_F16, hs = uint(r.hs), kscale = 1.0)
    enc_tower_wdec_kv16_cls(g_cud.stream, fixed_array(r.h.dev, dst, r.t.norms.dev), pc, (rows * r.d + 255l) / 256l)
}

//! the sentence's inputs landed (the ids and the starting state words off `g_cn_in`, the position rows off `st`), the cells
//! zeroed, the encode, then every decoder layer's cross keys and values (staged as halves, biases folded)
def private cn_encode(m : NmtModel; var st : NmtState; s, npos : int64) {
    let r & = g_cn
    let d = r.d
    cut_htod(r.ids.dev, unsafe(addr<void?>(g_cn_in[0])), s * 4l)
    cut_htod(r.st.dev, unsafe(addr<void?>(g_cn_in[s])), int64(NMT_ST_WORDS) * 4l)
    cut_htod(r.pos.dev, unsafe(addr<void?>(st.pos[0])), npos * d * 4l)
    cuda_memset_d8(r.cell.dev, 0u8, uint64(r.ndec * d * 4l), g_cud.stream)
    var pe = GkNmtEmbedArgs(d = uint(d), rows = uint(s), emb_off = uint(m.cls_off), scale = sqrt(float(d)), from_state = 0u)
    enc_nmt_embed_q8_cls(g_cud.stream, fixed_array(r.ids.dev, r.t.wq.dev, r.t.ws.dev, r.pos.dev, r.x.dev), pe, (s * d + 255l) / 256l)
    cn_rq(r.x.dev, s * d)
    for (l in range64(r.nenc)) {
        let o = nmt_enc_offsets(m, l)
        cn_gemv(cn_enc_site(l, 0l), d, 3l * d, s, r.h.dev)
        cn_kv(r.k.dev, s, 3l * d, d, 0l, o.bk)
        cn_kv(r.v.dev, s, 3l * d, 2l * d, 0l, o.bv)
        cn_attn(r.h.dev, r.k.dev, r.v.dev, 3l * d, s, s, 0l, o.bq)
        cn_gemv(cn_enc_site(l, 1l), d, d, s, r.y.dev)
        cn_seam(true, s, o.bo, o.ln1_s, o.ln1_b)
        cn_ffn(s, cn_enc_site(l, 2l), o.b1, o.b2, o.ln2_s, o.ln2_b)
    }
    for (l in range64(r.ndec)) {
        let o = nmt_dec_offsets(m, l)
        cn_gemv(cn_dec_site(l, 0l), d, 2l * d, s, r.h.dev)
        cn_kv(r.ck.dev, s, 2l * d, 0l, l * d * s, o.bk)
        cn_kv(r.cv.dev, s, 2l * d, d, l * d * s, o.bv)
    }
}

//! one greedy step: the embed off the state words, every decoder layer, the classifier and the pick
def private cn_step(m : NmtModel; s, cap : int64) {
    let r & = g_cn
    let d = r.d
    var pe = GkNmtEmbedArgs(d = uint(d), rows = 1u, emb_off = uint(m.cls_off), scale = sqrt(float(d)), from_state = 1u)
    enc_nmt_embed_q8_cls(g_cud.stream, fixed_array(r.st.dev, r.t.wq.dev, r.t.ws.dev, r.pos.dev, r.x.dev), pe, (d + 255l) / 256l)
    cn_rq(r.x.dev, d)
    for (l in range64(r.ndec)) {
        let o = nmt_dec_offsets(m, l)
        cn_gemv(cn_dec_site(l, 1l), d, 2l * d, 1l, r.h.dev)
        var ps = GkNmtSsruArgs(d = uint(d), bf_off = uint(o.bf), cell_off = uint(l * d))
        enc_nmt_ssru_cls(g_cud.stream, fixed_array(r.h.dev, r.t.norms.dev, r.cell.dev, r.y.dev), ps, (d + 255l) / 256l)
        cn_seam(false, 1l, 0l, o.rnn_ln_s, o.rnn_ln_b)
        cn_gemv(cn_dec_site(l, 2l), d, d, 1l, r.q.dev)
        cn_attn(r.q.dev, r.ck.dev, r.cv.dev, d, s, 1l, l * d * s, o.bq)
        cn_gemv(cn_dec_site(l, 3l), d, d, 1l, r.y.dev)
        cn_seam(true, 1l, o.bo, o.ctx_ln_s, o.ctx_ln_b)
        cn_ffn(1l, cn_dec_site(l, 4l), o.b1, o.b2, o.ffn_ln_s, o.ffn_ln_b)
    }
    cn_gemv(cn_cls_site(), d, r.nvocab, 1l, r.lg.dev)
    var pp = GkNmtPickArgs(nv = uint(r.nvocab), boff = uint(m.out_b), eos = uint(m.eos_id), cap = uint(cap))
    enc_nmt_pick_cls(g_cud.stream, fixed_array(r.lg.dev, r.t.norms.dev, r.st.dev, r.toks.dev), pp, 1l)
}

//! the sentence's ids, then its starting state words, into `g_cn_in`
def private cn_stage_inputs(src : array<int64>) {
    let s = long_length(src)
    g_cn_in |> grow_resize(s + int64(NMT_ST_WORDS))
    for (i, id in count(), src) {
        g_cn_in[i] = uint(id)
    }
    nmt_state_words_start(unsafe(addr(g_cn_in[s])))
}

[cold_path]
def private cn_announce {
    g_cn.t.served_said = true
    to_log(LOG_INFO, "dasLLAMA cuda nmt: the translation family serves on the device (d {g_cn.d}, {g_cn.nenc}+{g_cn.ndec} layers)\n")
}

//! The whole sentence on the device: the encode and every decoder layer's cross keys and values, then batches of greedy
//! steps - the argmax and the state on the device - until the pick marks the sentence done; a sentence the driver cannot
//! serve panics naming the reason.
def private cuda_nmt_translate(m : NmtModel; var st : NmtState; src : array<int64>; var out : array<int64>) : bool {
    let why = cuda_nmt_load_why(m)
    return cn_refuse_by(why) if (!empty(why))
    let s = long_length(src)
    return cn_refuse(CudaNmtRefusal.length) if (s < 1l)
    cud_bind()
    return cn_refuse(CudaNmtRefusal.memory) if (!cn_attach(m))
    let cap = NMT_MAX_LEN_FACTOR * s
    let npos = max(s, cap)
    nmt_positions(m, st, npos)
    return cn_refuse(CudaNmtRefusal.memory) if (!cn_scratch(s, npos))
    let r & = g_cn
    cn_stage_inputs(src)
    cn_encode(m, st, s, npos)
    g_cn_words |> grow_resize(int64(NMT_ST_WORDS) + cap)
    var steps = 0l
    while (steps < cap) {
        let n = nmt_batch_steps(g_cn_sched, steps, s, cap)
        for (_t in range64(n)) {
            cn_step(m, s, cap)
        }
        cut_dtoh(unsafe(addr<void?>(g_cn_words[0])), r.st.dev, int64(NMT_ST_WORDS) * 4l)
        cut_dtoh(unsafe(addr<void?>(g_cn_words[int64(NMT_ST_WORDS)])), r.toks.dev, cap * 4l)
        cut_sync("bergamot steps")
        steps += n
        break if (g_cn_words[int64(NMT_ST_DONE)] != 0u)
    }
    let nt = int64(g_cn_words[int64(NMT_ST_NTOK)])
    out |> reserve(nt)
    for (i in range64(nt)) {
        out |> push(int64(g_cn_words[int64(NMT_ST_WORDS) + i]))
    }
    if (!r.t.served_said) {
        cn_announce()
    }
    g_cn_sentences++
    g_cn_steps += steps
    g_cn_tokens += nt
    g_cn_sched |> nmt_schedule_learn(nt, s)
    return true
}

//! the CUDA home's translate seat, its load gate and its embed off the q8 table's rows
def private cuda_nmt_install {
    register_nmt_gpu("cuda", @@cuda_nmt_translate)
    register_nmt_gpu_gate("cuda", @@cuda_nmt_load_why)
    register_nmt_q8_embed("cuda")
}

[init]
def private dasllama_cuda_nmt_register {
    cut_on_release(@@cn_release)
    register_gpu_home("cuda", @@cuda_nmt_install)
    return if (!gpu_want_cuda())
    cuda_nmt_install()
}
