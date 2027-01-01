options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_load shared public

// THE GGUF LOAD WALK: metadata -> Config, the plane layout, disk-format detection, the eager and
// streamed conversion ladders, and the load entry points every caller reaches the engine through.
// It owns nothing the forward path touches at run time — a loaded Model is the whole handoff.
// It requires dasllama_common back for Model/Session, so the transformer umbrella requires it and
// breaks the cycle, exactly like the GPU residency rail and the Metal drivers.

require dasllama/dasllama_lint public
require dasllama/dasllama_mint_only public
require dasllama/dasllama_ple   // ple_check_table — the E-series table go-live tripwire
require dasllama/dasllama_common
require dasllama/dasllama_kqformat
require dasllama/dasllama_gguf
require dasllama/dasllama_safetensors   // with_hf_snapshot - a snapshot directory loads through a synthesized meta
require dasllama/dasllama_convert
require dasllama/dasllama_math
require dasllama/dasllama_rope   // rope_factor_tensor - the LongRoPE set the file's context picks
require dasllama/dasllama_gemm_schema
require dasllama/dasllama_tune
require dasllama/dasllama_env
require dasllama/dasllama_par
require dasllama/dasllama_gpu_tier
require daslib/f16_cvt
require daslib/json_boost
require daslib/array_boost
require dasllama/dasllama_tokenizer   // load_tokenizer_auto — load_model_ populates the Model's tokenizer
require dasllama/dasllama_gpu_knee   // refuse_draft_rows
require daslib/fio
require strings
require daslib/strings_boost   // join - the plane-size log line
require daslib/enum_trait   // the plane table walks the KqFmt enum
require math
require daslib/cmp


struct private LayoutSizes {
    fblob_n : int64   // element count of the fp32 aux region
    wblob_n : int64   // element count of the big-weight region
    mx_n : int64      // element count of the native-MXFP4 expert planes (0 unless experts_mx4)
    bf16_n : int64    // halfword count of the native-BF16 region (0 unless ple_model_bf16)
    @safe_when_uninitialized kq_n : int64[KQ_FMT_COUNT]   //! element count per lattice, affine, q20 or q10 plane pair, by int(KqFmt) (0 unless kquant_native)
    q51_n : int64
    iq4nl32_n : int64
    q4032_n : int64
    q5032_n : int64
    pleq8_n : int64   // the dedicated q8 plane holding ONLY the PLE table (fp32 serving)
}

// The big-weight layout cursors: one element cursor per storage plane. kq_take advances the
// cursor a weight's format tag selects, so layout_offsets stays a single linear walk.
struct private KqCursors {
    wo : int64   // qblob / wblob (the classic parallel-offset region)
    @safe_when_uninitialized kq : int64[KQ_FMT_COUNT]   // the lattice planes, by int(KqFmt)
    q51 : int64
    iq4nl32 : int64
    q4032 : int64
    q5032 : int64
}

def private kq_take(var cur : KqCursors; f : KqFmt; n : int64) : int64 {
    if (kq_sb(f) || kq_mlx_affine(f) || kq_grouped_b32(f)) {   // the affine and grouped pairs' cursors share the slot table: their slots are no lattice plane's
        let o = cur.kq[int(f)]
        cur.kq[int(f)] += n
        return o
    }
    if (f == KqFmt.q51) {
        let o = cur.q51
        cur.q51 += n
        return o
    }
    if (f == KqFmt.iq4nl32) {
        let o = cur.iq4nl32
        cur.iq4nl32 += n
        return o
    }
    if (f == KqFmt.q4032) {
        let o = cur.q4032
        cur.q4032 += n
        return o
    }
    if (f == KqFmt.q5032) {
        let o = cur.q5032
        cur.q5032 += n
        return o
    }
    let o = cur.wo
    cur.wo += n
    return o
}



var private g_blob_scale_land : BlobScaleLandFn
var private g_blob_scale_bytes : BlobScaleBytesFn

// Fill the dense FFN offset tables (w1/w2/w3), each a contiguous per-layer region. Per-layer FFN
// width (gemma-4 E2B) reads t.ffn_w; empty = uniform `hidden`. dense_below >= 0 limits the dense
// slots to layers below it (glm4moe leading dense; routed layers get -1).
def private fill_dense_ffn_offsets(var t : Model; var cur : KqCursors; layers, dim, hidden : int64; dense_below : int64 = -1l) {
    t.w1_offs |> clear(); t.w1_offs |> reserve(layers)
    for (l in range64(layers)) { t.w1_offs |> push(dense_below >= 0l && l >= dense_below ? -1l : kq_take(cur, fmt_at(t.w1_fmt, l), dim * (empty(t.ffn_w) ? hidden : t.ffn_w[l]))) }
    t.w2_offs |> clear(); t.w2_offs |> reserve(layers)
    for (l in range64(layers)) { t.w2_offs |> push(dense_below >= 0l && l >= dense_below ? -1l : kq_take(cur, fmt_at(t.w2_fmt, l), (empty(t.ffn_w) ? hidden : t.ffn_w[l]) * dim)) }
    t.w3_offs |> clear(); t.w3_offs |> reserve(layers)
    for (l in range64(layers)) { t.w3_offs |> push(dense_below >= 0l && l >= dense_below ? -1l : kq_take(cur, fmt_at(t.w3_fmt, l), dim * (empty(t.ffn_w) ? hidden : t.ffn_w[l]))) }
}

def private count_fmt(a : array<KqFmt>; f : KqFmt) : int {
    var n = 0
    for (x in a) {
        if (x == f) {
            n++
        }
    }
    return n
}

var private g_blob_hooks_set = false


// Fill both offset tables from the config; return the element counts of each region. Offsets are
// 32-aligned (every dim/kv/hidden is a multiple of 32), so Q8 scale indices divide cleanly.
// Attention tensors get PER-LAYER offsets (shapes differ per layer class on gemma4).
def private layout_offsets(var t : Model) : LayoutSizes {   // nolint:STYLE037,STYLE038 — one linear offset walk; every region's offset depends on the running cursor
    let c = t.config
    let dim = c.dim
    let hidden = c.hidden_dim
    // The MTP/NextN draft block is one extra trunk-shaped attention layer at index n_layers; every per-layer walk here covers it
    let layers = c.n_layers + c.n_layer_nextn
    var fo = 0l
    var bf16 = 0l
    if (t.emb_q8 || emb_kq(t)) {
        t.tok_emb_off = -1l   // no fp32 embedding table — rows dequant from emb_q8_off / the kq plane
    } else {
        t.tok_emb_off = fo
        fo += c.vocab_size * dim
    }
    t.rms_att_off = fo
    fo += layers * dim
    t.rms_ffn_off = fo
    fo += layers * dim
    if (c.pre_post_norm) {  // Gemma2: extra post-attention + post-FFN norms
        t.rms_post_att_off = fo
        fo += layers * dim
        t.rms_post_ffn_off = fo
        fo += layers * dim
    }
    if (c.qk_norm) {  // Qwen3/gemma4: per-head Q/K RMSNorm weights, one head_size(l) vector per layer
        t.rms_q_offs |> clear()
        t.rms_q_offs |> reserve(layers)
        for (l in range64(layers)) {
            t.rms_q_offs |> push(fo)
            fo += layer_head_size(c, l)
        }
        t.rms_k_offs |> clear()
        t.rms_k_offs |> reserve(layers)
        for (l in range64(layers)) {
            t.rms_k_offs |> push(fo)
            fo += layer_head_size(c, l)
        }
    }
    if (c.v_norm) {  // gemma4: a max-head-size vector of 1.0s so the weightless V-norm reuses rms_batch
        t.rms_ones_off = fo
        fo += max_head_size(c)
    }
    if (c.layer_out_scale) {  // gemma4: one output scalar per layer
        t.out_scale_off = fo
        fo += layers
    }
    if (c.attn_sinks) {  // gpt-oss: one sink logit per head per layer
        t.sinks_off = fo
        fo += layers * c.n_heads
    }
    if (c.recr_mask != 0ul) {  // qwen35 deltanet fp32 smalls (flat strides; attention layers' slots unused)
        t.dn_conv_off = fo
        fo += layers * c.ssm_d_conv * dn_conv_dim(c)
        t.dn_dt_off = fo
        fo += layers * c.ssm_dt_rank
        t.dn_a_off = fo
        fo += layers * c.ssm_dt_rank
        t.dn_norm_off = fo
        fo += layers * c.ssm_d_state
        if (t.dn_ba_f32) {  // F32-on-disk ssm_beta/ssm_alpha stay fp32 (their matmul runs in f32)
            t.dn_betaf_off = fo
            fo += layers * dim * c.ssm_dt_rank
            t.dn_alphaf_off = fo
            fo += layers * dim * c.ssm_dt_rank
        }
    }
    if (c.n_expert > 0l) {  // MoE: per-layer router matrices + shared-expert gate vectors - a discrete lane's halves, else fp32
        if (t.router_f16 || !empty(t.router_fmt)) {
            t.router_off = -1l
            t.shexp_gate_off = -1l
        } else {
            t.router_off = fo
            fo += layers * c.n_expert * dim
            if (router_gate_row(c)) {
                t.shexp_gate_off = fo
                fo += layers * dim
            }
        }
        if (c.moe_router_bias) {  // gpt-oss: router logits bias
            t.router_b_off = fo
            fo += layers * c.n_expert
        }
        if (c.moe_exp_probs) {  // DeepSeek-V3/glm4moe: per-expert selection bias
            t.exp_probs_off = fo
            fo += layers * c.n_expert
        }
        if (c.moe_exps_bias) {  // gpt-oss: per-expert gate/down/up biases (expert-major per layer)
            t.web1_off = fo
            fo += layers * c.n_expert * c.n_ff_exp
            t.web2_off = fo
            fo += layers * c.n_expert * dim
            t.web3_off = fo
            fo += layers * c.n_expert * c.n_ff_exp
        }
        if (c.moe_dense_shexp) {  // gemma4: router input scale + per-expert down scale + routed sandwich norms
            t.moe_router_scale_off = fo
            fo += layers * dim
            t.moe_down_scale_off = fo
            fo += layers * c.n_expert
            t.rms_pre_ffn2_off = fo
            fo += layers * dim
            t.rms_post_ffn1_off = fo
            fo += layers * dim
            t.rms_post_ffn2_off = fo
            fo += layers * dim
        }
    }
    t.rms_final_off = fo
    fo += dim
    // gemma-4 E-series PLE norms (fblob): the single proj-norm vector [ple] + the per-layer post-norm.
    if (has_ple(c)) {
        t.ple_pnorm_off = fo
        fo += c.n_embd_per_layer
        t.ple_post_off = fo
        fo += layers * dim
        if (t.ple_model_bf16 || t.ple_model_f16) {   //! the f16 rows ride `ple16blob` from 0, sized at the load
            t.ple_model_off = 0l
            bf16 = t.ple_model_bf16 ? dim * c.n_embd_per_layer * layers : 0l
        } else {
            t.ple_model_off = fo
            fo += dim * c.n_embd_per_layer * layers
        }
    }
    // Per-layer KV source + cache-row prefix. A shared layer (E-series) contributes NO width and aliases its source's slot
    t.kv_src |> clear()
    t.kv_src |> reserve(layers)
    for (l in range64(layers)) {
        t.kv_src |> push(layer_kv_source(c, l))
    }
    t.kv_row_prefix |> clear()
    t.kv_row_prefix |> reserve(layers)
    var kvrow = 0l
    for (l in range64(layers)) {
        if (t.kv_src[l] != l) {
            t.kv_row_prefix |> push(t.kv_row_prefix[t.kv_src[l]])
        } else {
            t.kv_row_prefix |> push(kvrow)
            kvrow += layer_kv_dim(c, l)
        }
    }
    var cur = KqCursors()
    t.wq_offs |> clear()
    t.wq_offs |> reserve(layers)
    for (l in range64(layers)) {
        if (layer_is_recurrent(c, l)) {
            t.wq_offs |> push(-1l)   // deltanet layer: no attention projections at all
        } else {
            // q_gated (qwen35): attn_q is 2x-wide — per head [q | gate]
            t.wq_offs |> push(kq_take(cur, fmt_at(t.wq_fmt, l), dim * layer_qd(c, l) * (c.q_gated ? 2l : 1l)))
        }
    }
    t.wk_offs |> clear()
    t.wk_offs |> reserve(layers)
    for (l in range64(layers)) {
        if (t.kv_src[l] != l || layer_is_recurrent(c, l)) {
            t.wk_offs |> push(-1l)   // shared-KV layer (E-series) or deltanet layer: no attn_k of its own
        } else {
            t.wk_offs |> push(kq_take(cur, fmt_at(t.wk_fmt, l), dim * layer_kv_dim(c, l)))
        }
    }
    t.wv_offs |> clear()
    t.wv_offs |> reserve(layers)
    for (l in range64(layers)) {
        // -1 marks V-from-K/shared-KV/deltanet; the l < n_layers guard kills the shift-by-64 wrap at the MTP index
        if (t.kv_src[l] != l || (l < c.n_layers && ((c.v_from_k_mask >> uint64(l)) & 1ul) != 0ul) || layer_is_recurrent(c, l)) {
            t.wv_offs |> push(-1l)
        } else {
            t.wv_offs |> push(kq_take(cur, fmt_at(t.wv_fmt, l), dim * layer_kv_dim(c, l)))
        }
    }
    t.wo_offs |> clear()
    t.wo_offs |> reserve(layers)
    for (l in range64(layers)) {
        if (layer_is_recurrent(c, l)) {
            t.wo_offs |> push(-1l)
        } else {
            t.wo_offs |> push(kq_take(cur, fmt_at(t.wo_fmt, l), layer_qd(c, l) * dim))
        }
    }
    if (c.recr_mask != 0ul) {
        let cd = dn_conv_dim(c)
        t.dnqkv_offs |> clear(); t.dnqkv_offs |> reserve(layers)
        for (l in range64(layers)) { t.dnqkv_offs |> push(layer_is_recurrent(c, l) ? kq_take(cur, fmt_at(t.dnqkv_fmt, l), dim * cd) : -1l) }
        t.dngate_offs |> clear(); t.dngate_offs |> reserve(layers)
        for (l in range64(layers)) { t.dngate_offs |> push(layer_is_recurrent(c, l) ? kq_take(cur, fmt_at(t.dngate_fmt, l), dim * c.ssm_d_inner) : -1l) }
        t.dnbeta_offs |> clear(); t.dnbeta_offs |> reserve(layers)
        t.dnalpha_offs |> clear(); t.dnalpha_offs |> reserve(layers)
        for (l in range64(layers)) {   //! a layer's alpha plane right after its beta plane: one 2 x dt_rank-row site where their formats agree
            t.dnbeta_offs |> push(layer_is_recurrent(c, l) && !t.dn_ba_f32 ? kq_take(cur, fmt_at(t.dnbeta_fmt, l), dim * c.ssm_dt_rank) : -1l)
            t.dnalpha_offs |> push(layer_is_recurrent(c, l) && !t.dn_ba_f32 ? kq_take(cur, fmt_at(t.dnalpha_fmt, l), dim * c.ssm_dt_rank) : -1l)
        }
        t.dnout_offs |> clear(); t.dnout_offs |> reserve(layers)
        for (l in range64(layers)) { t.dnout_offs |> push(layer_is_recurrent(c, l) ? kq_take(cur, fmt_at(t.dnout_fmt, l), c.ssm_d_inner * dim) : -1l) }
    }
    var mx = 0l
    var pleq8 = 0l
    //! the file's f32 gate / proj rows in fblob, where they ship F32 (`ple_gate_f32`, `ple_proj_f32`)
    let pg32 = ple_f32_base(has_ple(c) && t.ple_gate_f32, fo, layers * dim * c.n_embd_per_layer)
    let pp32 = ple_f32_base(has_ple(c) && t.ple_proj_f32, fo, layers * dim * c.n_embd_per_layer)
    if (c.n_expert > 0l) {
        // MoE: routed expert stacks — expert e of layer l is a normal 2D matrix at we*_off + (l*n_expert+e)*(dim*n_ff_exp)
        let ege = expert_elems(c)
        t.we1_offs |> clear(); t.we1_offs |> reserve(layers)
        t.we2_offs |> clear(); t.we2_offs |> reserve(layers)
        t.we3_offs |> clear(); t.we3_offs |> reserve(layers)
        if (t.experts_mx4) {
            for (_l in range64(layers)) { t.we1_offs |> push(mx); mx += c.n_expert * ege }
            for (_l in range64(layers)) { t.we2_offs |> push(mx); mx += c.n_expert * ege }
            for (_l in range64(layers)) { t.we3_offs |> push(mx); mx += c.n_expert * ege }
        } else {
            // dense-lead layers (glm4moe) carry no expert stacks: -1, no plane space
            for (l in range64(layers)) { t.we1_offs |> push(l < c.n_layer_dense_lead ? -1l : kq_take(cur, fmt_at(t.we1_fmt, l), c.n_expert * ege)) }
            for (l in range64(layers)) { t.we2_offs |> push(l < c.n_layer_dense_lead ? -1l : kq_take(cur, fmt_at(t.we2_fmt, l), c.n_expert * ege)) }
            for (l in range64(layers)) { t.we3_offs |> push(l < c.n_layer_dense_lead ? -1l : kq_take(cur, fmt_at(t.we3_fmt, l), c.n_expert * ege)) }
        }
        //! the router's slot in its own format's planes where the tags kept it (`router_kq`): a layer's rows, then its gate row
        t.router_offs |> clear()
        if (!empty(t.router_fmt)) {
            t.router_offs |> reserve(layers)
            for (l in range64(layers)) {
                let f = fmt_at(t.router_fmt, l)
                t.router_offs |> push(f == KqFmt.q8 ? -1l : kq_take(cur, f, router_plane_rows(c) * dim))
            }
        }
        if (c.n_ff_shexp > 0l) {
            let she = dim * c.n_ff_shexp
            let tq = shexp_reads_transcode(t) ? layers * she : 0l   //! no plane on q8: the transcode takes no room
            t.wsh1_off = cur.wo
            cur.wo += tq
            t.wsh2_off = cur.wo
            cur.wo += tq
            t.wsh3_off = cur.wo
            cur.wo += tq
            //! the K-quant plane offsets beside the transcode's, where the tags kept the file's format
            t.wshk1_offs |> clear(); t.wshk1_offs |> reserve(layers)
            for (l in range64(layers)) { t.wshk1_offs |> push(fmt_at(t.wsh1_fmt, l) == KqFmt.q8 ? -1l : kq_take(cur, fmt_at(t.wsh1_fmt, l), she)) }
            t.wshk2_offs |> clear(); t.wshk2_offs |> reserve(layers)
            for (l in range64(layers)) { t.wshk2_offs |> push(fmt_at(t.wsh2_fmt, l) == KqFmt.q8 ? -1l : kq_take(cur, fmt_at(t.wsh2_fmt, l), she)) }
            t.wshk3_offs |> clear(); t.wshk3_offs |> reserve(layers)
            for (l in range64(layers)) { t.wshk3_offs |> push(fmt_at(t.wsh3_fmt, l) == KqFmt.q8 ? -1l : kq_take(cur, fmt_at(t.wsh3_fmt, l), she)) }
        }
        if (c.moe_dense_shexp) {  // gemma4: the DENSE parallel shared expert (plain ffn gate/up/down)
            fill_dense_ffn_offsets(t, cur, layers, dim, hidden)
        } elif (c.n_layer_dense_lead > 0l) {  // glm4moe: plain dense FFN on the leading layer(s) only
            fill_dense_ffn_offsets(t, cur, layers, dim, hidden, c.n_layer_dense_lead)
        }
    } else {
        fill_dense_ffn_offsets(t, cur, layers, dim, hidden)
    }
    if (has_ple(c)) {  // gemma-4 E-series PLE big weights: the token table + the per-layer gate/proj
        let ple = c.n_embd_per_layer
        // gather-only rows, NOT repacked — pinned to the DISK-format plane in every serving mode (the mode owns the wo region, never the table)
        if (t.ple_emb_fmt == KqFmt.q8 && t.quant != QuantMode.q8) {
            t.ple_emb_off = 0l
            pleq8 = c.vocab_size * ple * layers
        } else {
            t.ple_emb_off = kq_take(cur, t.ple_emb_fmt, c.vocab_size * ple * layers)
        }
        ple_kind_offs(t.ple_gate_offs, cur, t.ple_gate_fmt, t.ple_gate_f32, pg32, layers, dim * ple)
        ple_kind_offs(t.ple_proj_offs, cur, t.ple_proj_fmt, t.ple_proj_f32, pp32, layers, ple * dim)
    }
    if (c.shared_weights) {
        if (t.cls_q8) {
            // tied Q8: ONE plane copy, the classifier's transcode, serves the matmul and the embedding row reads
            t.wcls_off = cur.wo
            cur.wo += c.vocab_size * dim
        } elif (cls_kq(t)) {
            // tied K-quant: ONE plane copy serves both the classifier matmul and the embedding row reads
            t.wcls_off = kq_take(cur, t.emb_fmt, c.vocab_size * dim)
        } else {
            t.wcls_off = 0l   // unused — the classifier reads the fp32 embedding from fblob
        }
    } else {
        t.wcls_off = kq_take(cur, t.wcls_fmt, c.vocab_size * dim)
        t.emb_kq_off = emb_kq(t) ? kq_take(cur, t.emb_fmt, c.vocab_size * dim) : -1l
    }
    if (t.cls_q8) {
        t.emb_q8_off = t.wcls_off
    } elif (t.emb_q8) {
        //! the q8 table's disk-order rows the embed dequants: an untied table's, or an embedding model's only copy
        t.emb_q8_off = cur.wo
        cur.wo += c.vocab_size * dim
    }
    if (c.hyper_conn) {   // qwen4exp mixers: two sites per layer (attn, ffn) + the head; norms and inject f32, down/up q8
        let hcd = hc_dim(c)
        let lr = c.hc_low_rank
        let sites = layers * 2l
        t.hc_norm_off = fo
        fo += sites * hcd
        t.hc_inject_off = fo
        fo += sites * hcd * c.hc_count
        t.hc_head_norm_off = fo
        fo += hcd
        t.hc_down_offs |> clear(); t.hc_down_offs |> reserve(sites)
        for (si in range64(sites)) { t.hc_down_offs |> push(kq_take(cur, hc_site_fmts(t, si).down, hcd * lr)) }
        t.hc_up_offs |> clear(); t.hc_up_offs |> reserve(sites)
        for (si in range64(sites)) { t.hc_up_offs |> push(kq_take(cur, hc_site_fmts(t, si).up, lr * hcd)) }
        t.hc_head_down_off = kq_take(cur, hc_site_fmts(t, hc_head_site(c)).down, hcd * lr)
        t.hc_head_up_off = kq_take(cur, hc_site_fmts(t, hc_head_site(c)).up, lr * hcd)
    }
    if (has_ple_ngram(c)) {   // qwen4exp n-gram side input: three grouped norms + the conv taps f32, key/value q8 (the table is its own byte array)
        let hcd = hc_dim(c)
        let ind = ple_in_dim(c)
        t.ple_nkey_off = fo
        fo += hcd
        t.ple_nquery_off = fo
        fo += hcd
        t.ple_nconv_off = fo
        fo += hcd
        t.ple_conv_off = fo
        fo += hcd * c.ple_conv_kernel
        t.ple_key_off = kq_take(cur, ple_kv_fmts(t).key, ind * hcd)
        t.ple_val_off = kq_take(cur, ple_kv_fmts(t).val, ind * dim)
    }
    if (c.indexer_n_head > 0l) {   // qwen4exp QSA indexer: f32 projections + norms on the attention layers (-1 on recurrent ones)
        let hs = c.indexer_head_size
        let qw = c.indexer_n_head * hs
        t.idx_q_offs |> clear(); t.idx_q_offs |> reserve(layers)
        t.idx_k_offs |> clear(); t.idx_k_offs |> reserve(layers)
        t.idx_qn_offs |> clear(); t.idx_qn_offs |> reserve(layers)
        t.idx_kn_offs |> clear(); t.idx_kn_offs |> reserve(layers)
        for (l in range64(layers)) {
            if (layer_is_recurrent(c, l)) {
                t.idx_q_offs |> push(-1l); t.idx_k_offs |> push(-1l); t.idx_qn_offs |> push(-1l); t.idx_kn_offs |> push(-1l)
                continue
            }
            if (qsa_halves_mint()) {   //! a home that reads the halves holds the projection rows as `qsa16blob` alone
                t.idx_q_offs |> push(-1l); t.idx_k_offs |> push(-1l)
            } else {
                t.idx_q_offs |> push(fo); fo += dim * qw
                t.idx_k_offs |> push(fo); fo += dim * hs
            }
            t.idx_qn_offs |> push(fo); fo += hs
            t.idx_kn_offs |> push(fo); fo += hs
        }
    }
    if (c.n_layer_nextn > 0l) {   // MTP/NextN extras (the block's standard tensors rode the walks above)
        t.mtp_ehproj_off = kq_take(cur, t.mtp_ehproj_fmt, 2l * dim * dim)
        t.mtp_enorm_off = fo
        fo += dim
        t.mtp_hnorm_off = fo
        fo += c.hyper_conn ? hc_dim(c) : dim   // hnorm spans the carry: the wide residual under hyper-connections
        t.mtp_headnorm_off = fo   // loaded only when the tensor exists; reads fall back to rms_final_off
        fo += dim
        if (c.hyper_conn) {   // the draft head's own head mixer: norm f32, down/up q8
            let hcd = hc_dim(c)
            t.mtp_hc_head_norm_off = fo
            fo += hcd
            t.mtp_hc_head_down_off = kq_take(cur, hc_site_fmts(t, hc_head_site(c) + 1l).down, hcd * c.hc_low_rank)
            t.mtp_hc_head_up_off = kq_take(cur, hc_site_fmts(t, hc_head_site(c) + 1l).up, c.hc_low_rank * hcd)
        }
    }
    return LayoutSizes(fblob_n = fo, wblob_n = cur.wo, mx_n = mx, bf16_n = bf16, kq_n = cur.kq, q51_n = cur.q51, iq4nl32_n = cur.iq4nl32, q4032_n = cur.q4032, q5032_n = cur.q5032, pleq8_n = pleq8)
}


//! Load a llama2.c checkpoint: the 7-int32 header, then fp32 weights in fixed file order, read through the meta
//! `with_llama2c_checkpoint` builds over them - the q8 form on the CPU home is the streamed mint into memory
def load_checkpoint(path : string; mode : QuantMode = QuantMode.q8) : Model => <- load_gguf(path, mode)

let private LLAMA2C_HEADER_BYTES = 28l

//! a llama2.c checkpoint: a `.bin` file of the 7-int32 header and its fp32 weights
def llama2c_checkpoint(path : string) : bool => ends_with(path, ".bin") && stat(path).is_reg

//! the checkpoint at `path` mapped, its meta built over the file's fp32 weights under the llama arch's tensor names, and `blk`
//! invoked with the meta and the bytes its KVs live in; the mapping dies when `blk` returns
def with_llama2c_checkpoint(path : string; blk : block<(m : GGUFMeta; bytes : array<uint8>) : void>) {
    var bases : array<void?>
    var sizes : array<int64>
    var inscope files <- [path]
    gguf_map_shards(files, 0, bases, sizes) {
        var synth : array<uint8>
        var m <- llama2c_meta(path, bases[0], sizes[0], synth)
        synth |> push(0u8)
        m.shard_base := bases
        m.shard_base |> push(unsafe(addr<void?>(synth[0])))
        m.shard_size := sizes
        m.shard_size |> push(long_length(synth))
        m.shard_data_off <- [LLAMA2C_HEADER_BYTES, 0l]
        invoke(blk, m, synth)
        m.shard_base |> clear()
        delete m
        delete synth
    }
    bases |> clear()
    delete bases
    delete sizes
}

//! one fp32 tensor of the checkpoint at float `at` past the header, `at` moved past it
def private llama2c_tensor(var m : GGUFMeta; name : string; dims : array<int64>; var at : int64&) {
    var n = 1l
    for (d in dims) {
        n *= d
    }
    var ti = GGUFTensorInfo(name = name, ggml_type = GGML_TYPE_F32, offset = at * 4l, n_elem = n, shard = 0)
    ti.dims := dims
    m.tensors |> emplace(ti)
    at += n
}

//! a per-layer kind of the checkpoint: every layer's `blk.<l>.<name>.weight` back to back
def private llama2c_layers(var m : GGUFMeta; name : string; dims : array<int64>; layers : int64; var at : int64&) {
    for (l in range64(layers)) {
        llama2c_tensor(m, "blk.{l}.{name}.weight", dims, at)
    }
}

//! The meta of the checkpoint mapped at `base`: the llama KVs its header names written to `synth`, and its tensors in the file's
//! order - emb, rms_att, wq, wk, wv, wo, rms_ffn, w1, w2, w3, rms_final, freq_cis (skipped), the classifier where unshared
def private llama2c_meta(path : string; base : void?; size : int64; var synth : array<uint8>) : GGUFMeta {
    if (size < LLAMA2C_HEADER_BYTES) {
        panic("dasLLAMA: checkpoint '{path}' is too small")
    }
    var m = GGUFMeta(alignment = 32l)
    var h : int64[7]
    unsafe {
        let hp = reinterpret<int const?>(base)
        for (i in range(7)) {
            h[i] = int64(hp[i])
        }
    }
    let dim = h[0]
    let hidden = h[1]
    let layers = h[2]
    let hs = dim / h[3]
    let kv = hs * h[4]
    let vocab = abs(h[5])   // a negative vocab is llama2.c's mark of an unshared classifier
    gguf_kv_put_str(m, synth, "general.architecture", "llama")
    gguf_kv_put_int(m, synth, "llama.context_length", h[6])
    gguf_kv_put_int(m, synth, "llama.embedding_length", dim)
    gguf_kv_put_int(m, synth, "llama.block_count", layers)
    gguf_kv_put_int(m, synth, "llama.feed_forward_length", hidden)
    gguf_kv_put_int(m, synth, "llama.attention.head_count", h[3])
    gguf_kv_put_int(m, synth, "llama.attention.head_count_kv", h[4])
    gguf_kv_put_int(m, synth, "llama.rope.dimension_count", hs)
    gguf_kv_put_f32(m, synth, "llama.rope.freq_base", 10000.0)   // llama2.c checkpoints predate configurable θ
    var at = 0l
    llama2c_tensor(m, "token_embd.weight", [dim, vocab], at)
    llama2c_layers(m, "attn_norm", [dim], layers, at)
    llama2c_layers(m, "attn_q", [dim, dim], layers, at)
    llama2c_layers(m, "attn_k", [dim, kv], layers, at)
    llama2c_layers(m, "attn_v", [dim, kv], layers, at)
    llama2c_layers(m, "attn_output", [dim, dim], layers, at)
    llama2c_layers(m, "ffn_norm", [dim], layers, at)
    llama2c_layers(m, "ffn_gate", [dim, hidden], layers, at)
    llama2c_layers(m, "ffn_down", [hidden, dim], layers, at)
    llama2c_layers(m, "ffn_up", [dim, hidden], layers, at)
    llama2c_tensor(m, "output_norm.weight", [dim], at)
    at += h[6] * hs
    if (h[5] < 0l) {
        llama2c_tensor(m, "output.weight", [dim, vocab], at)
    }
    if (LLAMA2C_HEADER_BYTES + at * 4l > size) {
        panic("dasLLAMA: checkpoint '{path}' holds {size} bytes, its header names {LLAMA2C_HEADER_BYTES + at * 4l}")
    }
    return <- m
}

// Read one big 2D weight tensor into the active representation: transcode straight from disk when
// the on-disk type already matches the target precision, otherwise dequant to a reused fp32 scratch
// and quantize into the shared blob. `fmt` != q8 routes into that native K-quant plane pair.

// ===== conversion-time accounting =====
// load_big's branches ARE the conversion kinds, so bucketing here answers "where does gguf -> image
// time go". DASLLAMA_CONV_PROF arms it: one clock pair per tensor, a dead branch when off.

struct private ConvBucket {
    nsec : int64
    elems : int64
    calls : int64
}

struct private ConvRow {
    name : string
    nsec : int64
    elems : int64
    calls : int64
}

var private g_conv_prof = false
var private g_conv : table<string; ConvBucket>

//! Arm per-conversion-kind timing over the gguf -> image weight walk (env DASLLAMA_CONV_PROF=1
//! arms it at load). Buckets reset on each arm; dump them with [[conv_profile_report]].
def set_conv_profile(on : bool) {
    g_conv_prof = on
    g_conv |> clear()
}

def private conv_note(kind : string; t0, n : int64) {
    if (!g_conv_prof) {
        return
    }
    let ns = get_time_nsec(t0)
    var b = g_conv[kind]
    b.nsec += ns
    b.elems += n
    b.calls++
    g_conv[kind] = b
}

//! Dump the conversion-kind breakdown gathered since the last [[set_conv_profile]] arm, slowest
//! first: wall ms, share of the accounted total, weights moved, and the arm's throughput.
def conv_profile_report() {
    if (!g_conv_prof || empty(g_conv)) {
        return
    }
    var rows : array<ConvRow>
    var total = 0l
    for (k, v in keys(g_conv), values(g_conv)) {
        rows |> emplace(ConvRow(name = clone_string(k), nsec = v.nsec, elems = v.elems, calls = v.calls))
        total += v.nsec
    }
    rows |> sort() <| cmp_by(-_.nsec)
    to_log(LOG_INFO, "dasLLAMA conv: {length(rows)} kinds, {double(total) / 1.0e6lf:.0f} ms accounted\n")
    for (r in rows) {
        let ms = double(r.nsec) / 1.0e6lf
        let pct = total > 0l ? 100.0lf * double(r.nsec) / double(total) : 0.0lf
        let mws = r.nsec > 0l ? double(r.elems) * 1000.0lf / double(r.nsec) : 0.0lf
        to_log(LOG_INFO, "dasLLAMA conv:   {r.name}: {ms:.0f} ms ({pct:.1f}%), "
            + "{double(r.elems) / 1.0e6lf:.0f} Mw over {r.calls} tensors, {mws:.0f} Mw/s\n")
    }
    delete rows
}

//! The form a converted tensor is served in: a kq plane, the q8 rail's quants and scales, or f32 rows.
enum ConvServed {
    kq
    q8
    f32
}

struct private ConvBytes {
    tensors : int64
    disk : int64
    elems : int64
    fmt : KqFmt
    served : ConvServed
}

struct private ConvReportRow {
    name : string
    tensors : int64
    disk_bytes : int64
    served_bytes : int64
}

var private g_conv_bytes : table<string; ConvBytes>

//! a tensor the load serves through the q8 rail although it is quantized on disk in a type other than Q8_0: its name,
//! its disk type, and the reason its demotion site named
struct MintDemotion {
    tensor : string
    disk_type : string
    reason : string
}

let private DEMOTE_EVERY_TENSOR = "*"   //! the `mint_demotion_note` key a model-wide reason sits under

var private g_mint_source = ""
var private g_demotion_why : table<string; string>
var private g_mint_demotions : array<MintDemotion>
var private g_demoted : table<string; bool>

def private conv_reset(path : string) {
    g_conv_bytes |> clear()
    g_mint_source = base_name(path)
    g_demotion_why |> clear()
    g_mint_demotions |> clear()
    g_demoted |> clear()
}

//! a demotion site's reason for tensor `what` - `DEMOTE_EVERY_TENSOR` for every tensor of the model; the first reason a
//! tensor is given stands
def private mint_demotion_note(what, why : string) {
    if (!key_exists(g_demotion_why, what)) {
        g_demotion_why |> insert(what, why)
    }
}

//! tensor `name` read onto the q8 rail: a demotion where the load serves q8 and the disk type is a quantized type other
//! than Q8_0, recorded once a tensor under the reason its site named
[arch(at="../ARCHITECTURE_ENGINE_FORMATS_TERMS.md#mint-demotions")]
def private note_q8_rail(t : Model; m : GGUFMeta; name : string) {
    return if (t.quant != QuantMode.q8 || key_exists(g_demoted, name))
    let gt = gguf_tensor_type(m, name)
    return if (gt < 0 || gt == GGML_TYPE_F32 || gt == GGML_TYPE_F16 || gt == GGML_TYPE_BF16 || gt == GGML_TYPE_Q8_0)
    g_demoted |> insert(name, true)
    let lane = kq_fmt_of(gt) == KqFmt.q8 ? "{ggml_type_name(gt)} has no native lane on this tensor" : "no demotion site named a reason"
    let why = g_demotion_why?[name] ?? g_demotion_why?[DEMOTE_EVERY_TENSOR] ?? lane
    g_mint_demotions |> emplace(MintDemotion(tensor = name, disk_type = ggml_type_name(gt), reason = why))
}

//! The tensors the last gguf load served through the q8 rail although quantized on disk in another type, in load order
def load_mint_demotions() : array<MintDemotion> => <- [for (d in g_mint_demotions); d]

//! The demotion report: one `LOG_WARNING` line a reason - its tensor count, disk types and first tensor - and one
//! `LOG_INFO` line a tensor
def private log_mint_demotions() {
    var reasons <- [for (d, i in g_mint_demotions, count()); d.reason; where find_index_if(g_mint_demotions, $(e) => e.reason == d.reason) == i]
    for (r in reasons) {
        var types : array<string>
        var n = 0
        var first = ""
        for (d in g_mint_demotions) {
            continue if (d.reason != r)
            n++
            first = n == 1 ? d.tensor : first
            if (find_index(types, d.disk_type) < 0) {
                types |> push(d.disk_type)
            }
        }
        to_log(LOG_WARNING, "dasLLAMA: {g_mint_source}: {n} tensor(s) served as q8, not as stored ({join(types, "/")}): {r} - first: {first}\n")
        delete types
    }
    for (d in g_mint_demotions) {
        to_log(LOG_INFO, "dasLLAMA: {g_mint_source}: {d.tensor} ({d.disk_type} on disk) served as q8: {d.reason}\n")
    }
    delete reasons
}

//! The tensors the last gguf load converted into a served form - 0 where it stopped before converting any
def load_converted_tensors() : int64 {
    var n = 0l
    for (b in values(g_conv_bytes)) {
        n += b.tensors
    }
    return n
}

//! A load report row's name: the tensor's site, its disk type, and the form it serves in - a kq plane by its `KqFmt` member, any
//! other form by the conversion that made it
def conv_row_name(tensor : string; disk_type : int; kind : string; served : ConvServed; fmt : KqFmt) : string {
    let form = served == ConvServed.kq ? "{fmt} plane" : kind
    return "{kq_site_words(gguf_tensor_role(tensor))}: {ggml_type_name(disk_type)} -> {form}"
}

def private conv_account(m : GGUFMeta; name, kind : string; served : ConvServed; fmt : KqFmt; n : int64) {
    let gt = gguf_tensor_type(m, name)
    let key = conv_row_name(name, gt, kind, served, fmt)
    var b = g_conv_bytes[key]
    b.tensors++
    b.disk += ggml_type_bytes(gt, n)
    b.elems += n
    b.fmt = fmt
    b.served = served
    g_conv_bytes[key] = b
}

//! Bytes the served form of `n` converted elements takes: kq planes by their stride sizes, q8 as
//! the quants plus the scale plane the load leaves (f16 after the wscale pass, else f32), everything else as f32.
def private served_bytes(t : Model; served : ConvServed; fmt : KqFmt; n : int64) : int64 {
    if (served == ConvServed.kq) {
        let nb = n / kq_elems(fmt)
        return nb * kq_qsb(fmt) + kq_sbytes(fmt, nb)
    }
    if (served == ConvServed.q8) {
        return n + n / 32l * (t.wscale_f16 ? 2l : 4l)
    }
    return n * 4l
}

//! The load report: the file's bytes, then every (site: disk type -> served form) row as bytes on disk
//! against bytes served with the delta, biggest overhead first, and the q8-rail demotion count.
def private log_conversion_report(t : Model; file_bytes : int64) {
    if (empty(g_conv_bytes)) {
        return
    }
    var rows : array<ConvReportRow>
    var disk_total = 0l
    var served_total = 0l
    for (k, v in keys(g_conv_bytes), values(g_conv_bytes)) {
        let s = served_bytes(t, v.served, v.fmt, v.elems)
        rows |> emplace(ConvReportRow(name = clone_string(k), tensors = v.tensors, disk_bytes = v.disk, served_bytes = s))
        disk_total += v.disk
        served_total += s
    }
    rows |> sort() <| cmp_by(-(_.served_bytes - _.disk_bytes))
    to_log(LOG_INFO, "dasLLAMA load: {file_bytes >> 20l} MB on disk; converted weights {disk_total >> 20l} MB -> {served_total >> 20l} MB served ({mb_delta(served_total, disk_total)}); {length(g_mint_demotions)} q8-rail demotion(s)\n")
    for (r in rows) {
        to_log(LOG_INFO, "dasLLAMA load:   {r.name}: {r.disk_bytes >> 20l} MB -> {r.served_bytes >> 20l} MB ({mb_delta(r.served_bytes, r.disk_bytes)}) over {r.tensors} tensor(s)\n")
    }
    delete rows
}

// ===== streaming plan/fill (phase D of the .dlim arc) =====

//! One recorded big-tensor conversion: load_big's call args, replayable — the fill pass
//! re-derives the branch from (fmt, quant, disk type), so plan and fill cannot drift.
struct FillJob {
    name : string
    woff : int64
    n : int64
    src_off : int64
    fmt : KqFmt
    kdim : int64   // the source tensor's row width (dims[0]), so n / kdim is the panel's row count; 0 = the plan resolved no tensor
    piece : bool   //!< one of the jobs a token table is cut into: a run of its rows, never a dev-W panel of its own
    tile : bool    //!< one sub-slice of a tensor whose rows land permuted: the adjacent tile jobs of one name hold its repack regions together
    perm_nk : int64   //!< a grouped out plane: the k-head count its input columns permute over (0 = no column permute)
    perm_hv : int64   //!< a grouped out plane: the columns a v-head holds
}

//! One repack region over a plane (element offset + 2D shape). fmt is the format's stream code
//! (`kq_stream_code`), 0 = q8.
struct StreamReg {
    off : int64
    n : int64
    d : int64
    fmt : int
}

typedef StreamCollectFn = function<(t : Model; var regs : array<StreamReg>) : void>
//! `swidth`: a q8 region's scale bytes a block; `sqp` / `ssp` the halves' source rows (null = in place)
typedef StreamRepackFn = function<(fmt : int; qp, sp : void?; sqp, ssp : void const?; swidth, n, d : int64) : void>
typedef BlobEligibleFn = function<(t : Model) : string>
typedef BlobScaleLandFn = function<(f : KqFmt; rows : uint8 const?; nsb, sb0 : int64; var plane : array<uint8>) : bool>
typedef BlobScaleBytesFn = function<(f : KqFmt; n : int64) : int64>

[unused_argument(t, regs)]
def private stream_no_collect(t : Model; var regs : array<StreamReg>) {
    panic("dasLLAMA: no stream-layout hooks registered (dasllama_layout's [init] provides them)")
}

[unused_argument(fmt, qp, sp, sqp, ssp, swidth, n, d)]
def private stream_no_repack(fmt : int; qp, sp : void?; sqp, ssp : void const?; swidth, n, d : int64) {
    panic("dasLLAMA: no stream-repack hook registered (dasllama_layout's [init] provides it)")
}

//! one per-32 format's regions
typedef StreamCollectB32Fn = function<(t : Model; var regs : array<StreamReg>; fmt : KqFmt) : void>

[unused_argument(t, regs, fmt)]
def private stream_no_collect_b32(t : Model; var regs : array<StreamReg>; fmt : KqFmt) {
    panic("dasLLAMA: no stream-layout hooks registered (dasllama_layout's [init] provides them)")
}

var private g_stream_collect_q8 = @@stream_no_collect
var private g_stream_collect_kq = @@stream_no_collect
var private g_stream_collect_b32 = @@stream_no_collect_b32
var private g_stream_repack = @@stream_no_repack
var private g_blob_eligible : BlobEligibleFn

//! dasllama_layout's [init] registers the streamed fill's helpers:
//! the region collectors (the repack walkers' build halves), the
//! one-region repack, and the metal-blob pair that mints the blob.
def register_stream_layout(cq8, ckq : StreamCollectFn; cb32 : StreamCollectB32Fn;
                           rr : StreamRepackFn; be : BlobEligibleFn; bsl : BlobScaleLandFn; bsb : BlobScaleBytesFn) {
    g_stream_collect_q8 = cq8
    g_stream_collect_kq = ckq
    g_stream_collect_b32 = cb32
    g_stream_repack = rr
    g_blob_eligible = be
    g_blob_scale_land = bsl
    g_blob_scale_bytes = bsb
    g_blob_hooks_set = true
}

//! Can this model's streamed build mint the metal blob flavor? False on an unregistered layout
//! module too — a caller without the hooks takes the planar rail rather than a wrong image.
def blob_stream_eligible(t : Model) : bool => empty(blob_stream_why(t))

//! "" where this model's streamed build mints the metal blob flavor, else what refuses it
def blob_stream_why(t : Model) : string
    => g_blob_hooks_set ? invoke(g_blob_eligible, t) : "the layout module that mints the blob is not registered"

var private g_fill_plan_mode = false
// the streamed build should mint the METAL BLOB flavor, not the planar one. Set for the length of
// one load_gguf_streaming call; the sizing pass turns it into t.metal_blob once offsets exist.
var private g_stream_want_blob = false
var private g_fill_plan : array<FillJob>
// field -> the plane's LAYOUT byte total, recorded at sizing: a layout can hold allocated-but-
// never-written holes (glm4moe's dense-lead shexp slices), so the streamed plane must be sized
// and gap-filled from the layout — a job-sum concatenation SHIFTS everything past the first hole
var private g_stream_plane_total : table<string; int64>

//! The regions the eager repack stage WOULD build for `t` — same gates, same walkers (the
//! collector halves), so the streamed fill's per-job repack cannot drift from the eager one.
def stream_collect_regions(t : Model; var regs : array<StreamReg>) {
    // metal_blob first, and short-circuiting: the blob flavor is device-layout bytes, so a CPU
    // repack has no place in it and the backend must not even be selected for one
    if (t.metal_blob || t.quant != QuantMode.q8 || !select_matmul_backend_for_load_()) {
        return
    }
    invoke(g_stream_collect_q8, t, regs)
    for (f in type<KqFmt>) {
        if (kq_dense_b32(f) && active_b32_layout_mr(f) > 1l) {
            invoke(g_stream_collect_b32, t, regs, f)
        }
    }
    if (t.kquant_native && kernel_backend_has_kq()) {
        invoke(g_stream_collect_kq, t, regs)
    }
}

//! the per-32 formats with a plane pair of their own beside the lattice table
def kq_b32_planes(fmt : KqFmt) : bool => kq_dense_b32(fmt)

// the streamed destination field of a job (Model plane field name), "" = not streamed
def stream_field_of(t : Model; fmt : KqFmt) : string {
    if (kq_sb(fmt)) {
        return kq_plane_name(fmt, "q")
    } elif (fmt == KqFmt.q51) {
        return "q51q"
    } elif (fmt == KqFmt.iq4nl32) {
        return "iq4nl32q"
    } elif (fmt == KqFmt.q4032) {
        return "q4032q"
    } elif (fmt == KqFmt.q5032) {
        return "q5032q"
    } elif (kq_mlx_affine(fmt) || kq_grouped_b32(fmt)) {
        return "{fmt}q"
    } elif (fmt == KqFmt.mx4) {
        return "mxq"
    } elif (t.quant == QuantMode.q8) {
        // the blob flavor carries q8 as gguf-native 34B blocks in ONE plane, never the split pair
        return t.metal_blob ? "mblob" : "qblob"
    }
    return ""
}

//! a format whose streamed planes stride per superblock or per 32-block: the kq table's, the per-32 pairs, the native-MXFP4 pair
def private stream_strided(fmt : KqFmt) : bool => kq_sb(fmt) || kq_b32_planes(fmt) || fmt == KqFmt.mx4

// (q plane bytes, scale plane bytes, region fmt id) for one streamed job — pure taxonomy reads
def private stream_job_shape(t : Model; j : FillJob) : tuple<qb : int64; sb : int64; rfmt : int> {
    if (stream_strided(j.fmt)) {
        let e = kq_elems(j.fmt)
        return (qb = (j.n / e) * kq_qsb(j.fmt), sb = kq_sbytes(j.fmt, j.n / e), rfmt = kq_stream_code(j.fmt))
    }
    if (t.metal_blob) {   // scale and quants land interleaved, so there is no separate scale half
        return (qb = (j.n / Q8_BLOCK_ELEMS) * (Q8_QPB + Q8_SPB), sb = 0l, rfmt = 0)
    }
    return (qb = j.n, sb = 0l, rfmt = 0)   // q8: 1 byte/elem quants; scales handled as floats
}

// a job's byte offset within its plane (woff is elems; kq/q51 planes stride per superblock/block)
def private stream_job_qoff(t : Model; j : FillJob) : int64 {
    if (stream_strided(j.fmt)) {
        return (j.woff / kq_elems(j.fmt)) * kq_qsb(j.fmt)
    }
    if (t.metal_blob) {
        return (j.woff / Q8_BLOCK_ELEMS) * (Q8_QPB + Q8_SPB)
    }
    return j.woff
}

//! Total bytes the streamed fill will append for `field` (page padding NOT included) — the
//! LAYOUT size when the sizing pass recorded one (holes included), else the job sum.
def stream_plane_bytes(t : Model; jobs : array<FillJob>; field : string) : int64 {
    if (empty(jobs)) return 0l   // no plan: the save must degrade to the eager walk EXACTLY (its contract)
    let lt = g_stream_plane_total?[field] ?? 0l
    if (lt > 0l) {
        return lt
    }
    var total = 0l
    for (j in jobs) {
        if (stream_field_of(t, j.fmt) == field) {
            total += stream_job_shape(t, j).qb
        }
    }
    return total
}

// append `gap` zero bytes — a layout hole the jobs never cover (never-written plane space)
def private stream_zero_fill(gap : int64; var zeros : array<uint8>;
                             append : block<(p : void?; nbytes : uint64) : void>) {
    var left = gap
    if (left > 0l && empty(zeros)) {
        zeros |> resize(1048576)
    }
    while (left > 0l) {
        let chunk = min(left, long_length(zeros))
        invoke(append, unsafe(addr<void?>(zeros[0])), uint64(chunk))
        left -= chunk
    }
}

//! the per-job temps one streamed fill reuses across its jobs: the q half in `q` (the kq and per-32 formats) or `q8` (the q8
//! family, int8), the repacked q half staged in `rq` / `rq8` before it takes their place, the scale half in `s`, `sf` (f32
//! scales) or `s16` (the q8 family's served halfwords), the blob flavor's 34B blocks in `m`
struct StreamTemps {
    @exact_size q : array<uint8>
    @exact_size q8 : array<int8>
    @exact_size rq : array<uint8>
    @exact_size rq8 : array<int8>
    @exact_size s : array<uint8>
    @exact_size sf : array<float>
    @exact_size m : array<uint8>
    @exact_size s16 : array<uint16>
    @exact_size scratch : array<float>
}

//! the regions of code `rfmt` inside elements [woff, woff + n), in element order; a region an edge of the span cuts panics,
//! `what` named
def private stream_held_regions(regs : array<StreamReg>; rfmt : int; woff, n : int64; what : string) : array<StreamReg> {
    var held : array<StreamReg>
    for (r in regs) {
        let fit = r.fmt == rfmt ? stream_region_in_job(r.off, r.n * r.d, woff, n) : StreamRegionFit.outside
        continue if (fit == StreamRegionFit.outside)
        if (fit == StreamRegionFit.crosses) {
            panic("dasLLAMA: a repack region of {r.d} rows of {r.n} at element {r.off} crosses the edge of its streamed job '{what}' ({n} elements at {woff}) - a job holds whole regions")
        }
        held |> push(r)
    }
    sort(held) <| cmp_by(_.off)
    return <- held
}

//! the byte offset of element `e` (a block's first) in a quant half: the q8 family's byte an element, else `rf`'s blocks
def private stream_qoff(q8 : bool; rf : KqFmt; e : int64) : int64 => q8 ? e : (e / kq_elems(rf)) * kq_qsb(rf)

//! ... in a scale half: the q8 family's `sw` bytes a block, else `rf`'s scale units
def private stream_soff(q8 : bool; rf : KqFmt; sw, e : int64) : int64 => q8 ? (e / Q8_BLOCK_ELEMS) * sw : kq_soff(rf, e / kq_elems(rf))

//! `blk` over the base of `dst`'s scale plane for format `rf` (the q8 family's f32 or halfword plane where `q8`) and the base
//! of the decode temp's scale half (null where empty)
def private with_scale_halves(var dst : Model; q8, s16 : bool; rf : KqFmt; var tmp : StreamTemps;
                              blk : block<(var dp : uint8?; sp : uint8 const?) : void>) {
    unsafe {
        if (q8 && s16) {
            invoke(blk, empty(dst.qscales16) ? null : addr<uint8?>(dst.qscales16[0]),
                empty(tmp.s16) ? null : addr<uint8 const?>(tmp.s16[0]))
        } elif (q8) {
            invoke(blk, empty(dst.qscales) ? null : addr<uint8?>(dst.qscales[0]),
                empty(tmp.sf) ? null : addr<uint8 const?>(tmp.sf[0]))
        } else {
            let paired = kq_plane_pair(dst, rf) $(var _q : array<uint8>; var s : array<uint8>) {
                invoke(blk, empty(s) ? null : addr(s[0]), empty(tmp.s) ? null : addr<uint8 const?>(tmp.s[0]))
            }
            if (!paired) {
                panic("dasLLAMA: a streamed job of {rf} has no plane pair for its scale half")
            }
        }
    }
}

//! The job of code `rfmt` over elements [woff, woff + n) past its decode, each region read from the temps and written once: the
//! quant half (`qb` bytes) into the staging that takes the temp's place, the scale half where `land` from the temp into `dst`'s
//! plane at the offset less `rebase` (else in place there), the gaps between regions copied; `what` names a cut region
def private stream_apply_regions(var dst : Model; regs : array<StreamReg>; rfmt : int; woff, n, qb, rebase : int64; var tmp : StreamTemps;
                                 land : bool; what : string) {
    var inscope held <- stream_held_regions(regs, rfmt, woff, n, what)
    return if (n <= 0l || (empty(held) && !land))
    let q8 = rfmt == Q8_STREAM_TAG
    var rf = KqFmt.q8
    if (!q8 && !kq_fmt_of_stream_code(rfmt, rf)) {
        panic("dasLLAMA: a streamed repack region carries code {rfmt}, which names no plane-pair format")
    }
    let s16 = q8 && stream_q8_halves(dst)
    let sw = s16 ? 2l : 4l
    let staged = !empty(held)
    if (staged && q8) {
        tmp.rq8 |> grow_resize(qb)
    } elif (staged) {
        tmp.rq |> grow_resize(qb)
    }
    with_scale_halves(dst, q8, s16, rf, tmp) $(var dsp; ssp) {
        unsafe {
            var qd = !staged ? null : q8 ? addr<uint8?>(tmp.rq8[0]) : addr(tmp.rq[0])
            let qs = !staged ? null : q8 ? addr<uint8 const?>(tmp.q8[0]) : addr<uint8 const?>(tmp.q[0])
            var e = woff
            for (i in range(length(held) + 1)) {
                let e1 = i < length(held) ? held[i].off : woff + n
                if (e1 > e) {
                    let q0 = stream_qoff(q8, rf, e - woff)
                    if (staged) {
                        let q1 = i < length(held) ? stream_qoff(q8, rf, e1 - woff) : qb
                        memcpy(qd + q0, qs + q0, q1 - q0)
                    }
                    if (land) {
                        let s0 = stream_soff(q8, rf, sw, e - woff)
                        memcpy(dsp + stream_soff(q8, rf, sw, e - rebase), ssp + s0, stream_soff(q8, rf, sw, e1 - woff) - s0)
                    }
                }
                if (i < length(held)) {
                    let r & = held[i]
                    let qo = stream_qoff(q8, rf, r.off - woff)
                    let sq = land ? reinterpret<void const?>(ssp + stream_soff(q8, rf, sw, r.off - woff)) : null
                    invoke(g_stream_repack, rfmt, reinterpret<void?>(qd + qo), reinterpret<void?>(dsp + stream_soff(q8, rf, sw, r.off - rebase)),
                        reinterpret<void const?>(qs + qo), sq, sw, r.n, r.d)
                    e = r.off + r.n * r.d
                }
            }
        }
    }
    if (staged && q8) {
        var t <- tmp.q8
        tmp.q8 <- tmp.rq8
        tmp.rq8 <- t
    } elif (staged) {
        var t <- tmp.q
        tmp.q <- tmp.rq
        tmp.rq <- t
    }
}

//! a streamed q8 load serves its scale plane as binary16: the switch is on and the load's kernel backend reads f16 scales
def private stream_scales_f16() : bool {
    return false if (!g_wscale_f16)
    select_matmul_backend_for_load_()
    return kernel_backend_has_wscale16()
}

//! the q8 family's scales land as binary16 halfwords: the blob flavor's blocks, or a scale plane the load serves as f16
def private stream_q8_halves(t : Model) : bool => t.metal_blob || t.wscale_f16

//! A q8-family job into `tmp.q8` and its scales into `tmp.s16` (`halves`) or `tmp.sf`: a Q8_0 / Q5_0 block's halfword as the file
//! holds it, a requantized block's f32 scale through one cvt_f32_to_f16. Returns the conversion kind
def private stream_q8_job_transcode(m : GGUFMeta; bytes : array<uint8> | #; j : FillJob; halves : bool; var tmp : StreamTemps) : string {
    let nb = j.n / Q8_BLOCK_ELEMS
    tmp.q8 |> grow_resize(j.n)
    if (halves && j.perm_hv == 0l) {
        tmp.s16 |> grow_resize(nb)
        let exact = transcode_q8_exact(m, bytes, j.name, tmp.q8, tmp.s16, 0l, 0l, j.n, j.src_off)
        return exact if (!empty(exact))
    }
    tmp.sf |> grow_resize(nb)
    var kind = GROUPED_OUT_REQUANT
    if (j.perm_hv > 0l) {
        read_grouped_out_f32(m, bytes, j.name, j.n, j.kdim, j.perm_nk, j.perm_hv, tmp.scratch)
        quantize_q8_0_into(tmp.scratch, j.n, tmp.q8, tmp.sf, 0l, 0l)
    } else {
        kind = transcode_q8_tensor(m, bytes, j.name, tmp.q8, tmp.sf, 0l, 0l, j.n, j.src_off, tmp.scratch)
    }
    if (halves && nb > 0l) {
        tmp.s16 |> grow_resize(nb)
        unsafe {
            cvt_f32_to_f16(addr(tmp.s16[0]), addr < float const? >(tmp.sf[0]), nb)
        }
    }
    return kind
}

//! `j` transcoded: the q half into `tmp` at offset 0, the scale half into `dst`'s plane at `j.woff - rebase` (`rebase`: the element
//! `dst`'s planes start at), the job's repack regions applied to both; `account` books the job in the conversion profile - the
//! fill does, a view of a booked job does not
[mint_only(description = "this converts one fill job's source blocks into the CPU image's q8 planes, its repack regions applied")]
def private stream_job_transcode(m : GGUFMeta; bytes : array<uint8> | #; var dst : Model; j : FillJob; regs : array<StreamReg>;
                                 rebase : int64; var tmp : StreamTemps; account : bool) {
    let sh = stream_job_shape(dst, j)
    tmp.q |> grow_resize(sh.qb)
    let t0 = g_conv_prof ? ref_time_ticks() : 0l
    var kind = ""
    var served = ConvServed.q8
    if (j.fmt == KqFmt.mx4) {   // the file's own nibble and E8M0 bytes, no conversion to account
        tmp.s |> grow_resize(sh.sb)
        gguf_transcode_mx4(m, bytes, j.name, tmp.q, tmp.s, 0l, 0l, j.n, j.src_off)
    } elif (stream_strided(j.fmt)) {
        tmp.s |> grow_resize(sh.sb)
        kind = transcode_kq_tensor(m, bytes, j.name, j.fmt, tmp.q, tmp.s, 0l, j.n, j.src_off)
        served = ConvServed.kq
    } else {
        kind = stream_q8_job_transcode(m, bytes, j, stream_q8_halves(dst), tmp)
    }
    if (account && !empty(kind)) {
        conv_note(kind, t0, j.n)
        conv_account(m, j.name, kind, served, j.fmt, j.n)
    }
    let soff = j.woff - rebase
    var land = false   //! the scale half lands from the temp (`stream_apply_regions`), not the blob's scale form
    let paired = kq_plane_pair(dst, j.fmt) $(var _q : array<uint8>; var s : array<uint8>) {
        land = !(dst.metal_blob && kq_sb(j.fmt) && sh.sb > 0l
            && invoke(g_blob_scale_land, j.fmt, unsafe(addr<uint8 const?>(tmp.s[0])), j.n / kq_elems(j.fmt), soff / kq_elems(j.fmt), s))
    }
    if (!paired) {
        land = sh.sb == 0l && j.n > 0l && !dst.metal_blob
    }
    stream_apply_regions(dst, regs, sh.rfmt, j.woff, j.n, sh.qb, rebase, tmp, land, j.name)
}

//! the index of the last job of the tile unit `mine[at]` opens: the run of tile jobs of one tensor name, each starting where the
//! one before it ends; `at` itself where the job is no tile or stands alone
def private tile_unit_last(mine : array<FillJob>; at : int) : int {
    var last = at
    while (mine[at].tile && last + 1 < length(mine) && mine[last + 1].tile && mine[last + 1].name == mine[at].name
            && mine[last + 1].woff == mine[last].woff + mine[last].n) {
        last++
    }
    return last
}

//! The tile unit `mine[first .. last]` filled: each job transcoded into the unit's staging at its own offset, then the unit's
//! repack regions applied over the whole of it - a region spans the permuted slices - and the staging appended. Returns the
//! plane bytes appended
[mint_only(root = true, description = "this mints a tile unit's streamed jobs into the image")]
def private fill_tile_unit(m : GGUFMeta; bytes : array<uint8> | #; var t : Model; mine : array<FillJob>; first, last : int;
                           regs : array<StreamReg>; var tmp : StreamTemps; var unit : StreamTemps;
                           append : block<(p : void?; nbytes : uint64) : void>) : int64 {
    let none : array<StreamReg>
    let uoff = stream_job_qoff(t, mine[first])
    let rfmt = stream_job_shape(t, mine[first]).rfmt
    var qb = 0l
    var n = 0l
    for (k in first .. last + 1) {
        qb += stream_job_shape(t, mine[k]).qb
        n += mine[k].n
    }
    if (rfmt != 0) {
        unit.q |> grow_resize(qb)
    } else {
        unit.q8 |> grow_resize(qb)
    }
    for (k in first .. last + 1) {
        stream_job_transcode(m, bytes, t, mine[k], none, 0l, tmp, true)
        let at = stream_job_qoff(t, mine[k]) - uoff
        let jb = stream_job_shape(t, mine[k]).qb
        unsafe {
            if (rfmt != 0) {
                memcpy(addr<void?>(unit.q[at]), addr<void?>(tmp.q[0]), jb)
            } else {
                memcpy(addr<void?>(unit.q8[at]), addr<void?>(tmp.q8[0]), jb)
            }
        }
    }
    stream_apply_regions(t, regs, rfmt, mine[first].woff, n, qb, 0l, unit, false, mine[first].name)
    unsafe {
        if (rfmt != 0) {
            invoke(append, addr<void?>(unit.q[0]), uint64(qb))
        } else {
            invoke(append, addr<void?>(unit.q8[0]), uint64(qb))
        }
    }
    return qb
}

//! Execute every recorded job targeting `field`: transcode into a job-sized temp (load_big's
//! own arms at temp offset 0), land scales in the RAM plane in their served width, apply the job's
//! repack regions (temp-biased q, in-place s), hand the temp to `append`.
[mint_only(root = true, description = "this mints a model plane's streamed jobs into the image")]
def fill_stream_plane(m : GGUFMeta; bytes : array<uint8> | #; var t : Model; field : string;
                      jobs : array<FillJob>; regs : array<StreamReg>;
                      append : block<(p : void?; nbytes : uint64) : void>) : bool {
    // jobs for this field, ascending woff — plane order IS ascending source order
    var mine : array<FillJob>
    for (j in jobs) {
        if (stream_field_of(t, j.fmt) == field) {
            mine |> push(j)
        }
    }
    if (empty(mine)) {
        return true
    }
    mine |> sort() $(a, b : FillJob) => a.woff < b.woff
    var tmp, unit : StreamTemps
    var zeros : array<uint8>
    var cursor = 0l   // plane bytes appended so far — layout holes between jobs zero-fill
    var at = 0
    while (at < length(mine)) {
        let j = mine[at]
        let sh = stream_job_shape(t, j)
        stream_zero_fill(stream_job_qoff(t, j) - cursor, zeros, append)
        let last = empty(regs) ? at : tile_unit_last(mine, at)
        if (last > at) {
            cursor = stream_job_qoff(t, j) + fill_tile_unit(m, bytes, t, mine, at, last, regs, tmp, unit, append)
            at = last + 1
            continue
        }
        at++
        cursor = stream_job_qoff(t, j) + sh.qb
        if (t.metal_blob && sh.rfmt == 0 && sh.qb > 0l && j.perm_hv == 0l && gguf_tensor_type(m, j.name) == GGML_TYPE_Q8_0) {
            //! the blob's block is the file's block: the tensor's bytes are the plane's
            let t0 = g_conv_prof ? ref_time_ticks() : 0l
            gguf_q8_0_blocks(m, bytes, j.name, j.n, j.src_off) $(p, nbytes) {
                invoke(append, p, nbytes)
            }
            conv_note(Q8_0_VERBATIM, t0, j.n)
            conv_account(m, j.name, Q8_0_VERBATIM, ConvServed.q8, j.fmt, j.n)
            continue
        }
        stream_job_transcode(m, bytes, t, j, regs, 0l, tmp, true)
        unsafe {
            if (sh.rfmt != 0) {
                invoke(append, addr<void?>(tmp.q[0]), uint64(sh.qb))
            } elif (t.metal_blob) {
                blob_pack_job(tmp.q8, tmp.s16, j.n / Q8_BLOCK_ELEMS, tmp.m)
                invoke(append, addr<void?>(tmp.m[0]), uint64(sh.qb))
            } else {
                invoke(append, addr<void?>(tmp.q8[0]), uint64(sh.qb))
            }
        }
    }
    // the layout's tail past the last job (never-written space) completes the plane
    stream_zero_fill(stream_plane_bytes(t, jobs, field) - cursor, zeros, append)
    delete mine
    delete tmp
    delete unit
    delete zeros
    return true
}

//! The ascending run of jobs on `fmt`'s plane that together hold elements [woff, woff + n) - one job, or the adjacent jobs an
//! entry spans (a MoE stack loaded one expert at a time); empty = no such run, which with no jobs at all means the planes are
//! whole in RAM
def stream_job_span(t : Model; jobs : array<FillJob>; fmt : KqFmt; woff, n : int64) : array<int> {
    let field = stream_field_of(t, fmt)
    var run : array<int>
    if (empty(field)) {
        return <- run
    }
    for (j, i in jobs, count()) {
        if (stream_field_of(t, j.fmt) == field && j.woff < woff + n && woff < j.woff + j.n) {
            run |> push(i)
        }
    }
    run |> sort() <| cmp_by(jobs[_].woff)
    var end = empty(run) ? woff + 1l : jobs[run[0]].woff + jobs[run[0]].n
    var covered = !empty(run) && jobs[run[0]].woff <= woff
    for (k in range(1, length(run))) {
        covered = covered && jobs[run[k]].woff == end
        end += jobs[run[k]].n
    }
    if (!covered || end < woff + n) {
        run |> clear()
    }
    return <- run
}

//! true where every job of `run` is a Q8_0 tensor on disk: the run's blocks split into a discrete home's q8 pair as they are
def stream_run_q8_on_disk(m : GGUFMeta; jobs : array<FillJob>; run : array<int>) : bool {
    for (i in run) {
        return false if (jobs[i].fmt != KqFmt.q8 || jobs[i].perm_hv > 0l || gguf_tensor_type(m, jobs[i].name) != GGML_TYPE_Q8_0)
    }
    return !empty(run)
}

//! elements [woff, woff + n) of the Q8_0 run `run` split straight off the file into the q8 pair a discrete home serves: `wq`
//! the quant bytes row-major, `ws` a halfword scale a block
[mint_only(description = "this converts a Q8_0 run's file blocks into a discrete home's quant and halfword scale planes")]
def stream_run_split_q8(m : GGUFMeta; bytes : array<uint8> | #; jobs : array<FillJob>; run : array<int>; woff, n : int64;
                        var wq : array<uint8>; var ws : array<uint8>) {
    wq |> grow_resize(n)
    ws |> grow_resize((n / Q8_BLOCK_ELEMS) * Q8_SPB)
    for (i in run) {
        let j = jobs[i]
        let lo = max(woff, j.woff)
        let hi = min(woff + n, j.woff + j.n)
        continue if (hi <= lo)
        gguf_split_q8_0(m, bytes, j.name, wq, ws, lo - woff, (lo - woff) / Q8_BLOCK_ELEMS, hi - lo, j.src_off + (lo - j.woff))
    }
}

//! The adjacent jobs of `run` transcoded into `sv`, a view of `t`'s planes in the file's own order whose offset 0 is the first
//! job's `woff` (returned): a gather over `sv` at `woff - rebase` reads `t` at `woff` - a discrete home's mint
[arch(at = "../ARCHITECTURE_IMAGE_VULKAN.md#image-vulkan-mint"), mint_only(root = true, description = "this mints a run of fill jobs into a view a discrete home's mint gathers from")]
def stream_job_view(m : GGUFMeta; bytes : array<uint8> | #; t : Model; jobs : array<FillJob>; run : array<int>; var sv : Model) : int64 {
    sv.quant = t.quant
    sv.metal_blob = false
    sv.wscale_f16 = t.wscale_f16
    sv.kquant_native = t.kquant_native
    for (p, i in t.kq, count()) {
        sv.kq[i].mr = p.mr
    }
    let f = jobs[run[0]].fmt
    let rebase = jobs[run[0]].woff
    var total = 0l
    for (i in run) {
        total += jobs[i].n
    }
    let strided = stream_strided(f)
    let qb = strided ? (total / kq_elems(f)) * kq_qsb(f) : total
    let sb = strided ? kq_sbytes(f, total / kq_elems(f)) : total / Q8_BLOCK_ELEMS
    let paired = kq_plane_pair(sv, f) $(var q : array<uint8>; var s : array<uint8>) {
        q |> grow_resize(qb)
        s |> grow_resize(sb)
    }
    if (!paired) {
        sv.qblob |> grow_resize(qb)
        if (sv.wscale_f16) {
            sv.qscales16 |> grow_resize(sb)
        } else {
            sv.qscales |> grow_resize(sb)
        }
    }
    var tmp : StreamTemps
    for (i in run) {
        let j = jobs[i]
        let none : array<StreamReg>
        stream_job_transcode(m, bytes, sv, j, none, rebase, tmp, false)
        let sh = stream_job_shape(sv, j)
        let qoff = strided ? ((j.woff - rebase) / kq_elems(f)) * kq_qsb(f) : j.woff - rebase
        let landed = kq_plane_pair(sv, f) $(var q : array<uint8>; var s : array<uint8>) {
            unsafe {
                memcpy(addr<void?>(q[qoff]), addr<void?>(tmp.q[0]), sh.qb)
            }
        }
        if (!landed) {
            unsafe {
                memcpy(addr<void?>(sv.qblob[qoff]), addr<void?>(tmp.q8[0]), sh.qb)
            }
        }
    }
    delete tmp
    return rebase
}

//! `nsb` engine scale rows at `sp` laid at superblock `sb0` of the split form `dp` of a plane of `nsb_total` superblocks: a k3/k6
//! source row carries its strip first and the d last, every other split format the d first and the strip at 4
def kq_split_scale_rows(f : KqFmt; sp : uint8 const?; nsb, sb0, nsb_total : int64; var dp : uint8?) {
    let ssb = kq_ssb(f)
    let tail = kq_split_tail_bytes(f)
    let strip_at = f == KqFmt.k3 || f == KqFmt.k6 ? 0l : 4l
    let tail_at = f == KqFmt.k3 || f == KqFmt.k6 ? 16l : 0l
    unsafe {
        for (sb in range64(nsb)) {
            let at = sb0 + sb
            memcpy(reinterpret<void?>(dp + at * KQ_STRIP_BYTES), reinterpret<void const?>(sp + sb * ssb + strip_at), KQ_STRIP_BYTES)
            for (h in range64(tail)) {
                dp[nsb_total * KQ_STRIP_BYTES + at * tail + h] = sp[sb * ssb + tail_at + h]
            }
        }
    }
}

//! a whole plane of `nsb` engine scale rows into its split form
def kq_split_scale_plane(f : KqFmt; sp : uint8 const?; nsb : int64; var dst : array<uint8>) {
    dst |> reserve_resize(kq_split_scale_bytes(f, nsb))
    kq_split_scale_rows(f, sp, nsb, 0l, nsb, unsafe(addr(dst[0])))
}

//! a token table whose f16 form is at most this many bytes streams as one job; a larger one is cut into pieces of rows
let TABLE_WHOLE_JOB_BYTES = 48ul * 1024ul * 1024ul

//! one job's q8 quants and halfword scales -> the gguf-native 34B blocks the blob plane carries
[mint_only(description = "this converts one job's q8 quants and halfword scales into the Metal blob's 34-byte blocks")]
def private blob_pack_job(q : array<int8>; s16 : array<uint16>; nblk : int64; var dst : array<uint8>) {
    if (nblk <= 0l) {
        return
    }
    let mbb = Q8_QPB + Q8_SPB
    dst |> ensure_capacity(nblk * mbb)
    dst |> resize_no_init(nblk * mbb)
    unsafe {
        var dp = addr(dst[0])
        let qp = addr < int8 const? >(q[0])
        let sp = addr < uint16 const? >(s16[0])
        let nch = int(clamp(nblk / 262144l, 1l, 64l))
        maybe_parallel_for(0, int(nblk / 32l) + (nblk % 32l != 0l ? 1 : 0), is_job_que_available() ? nch : 1) $(cb, ce) {
            unsafe {
                for (b in range64(int64(cb) * 32l, min(int64(ce) * 32l, nblk))) {
                    var ph = reinterpret<uint16?>(dp + b * mbb)
                    ph[0] = sp[b]
                    memcpy(reinterpret<void?>(dp + b * mbb + Q8_SPB), reinterpret<void const?>(qp + b * Q8_QPB), 32)
                }
            }
        }
    }
}

//! Arm plan recording: subsequent load_big calls append FillJobs instead of transcoding
//! (smalls still load eagerly — fblob is small and every flavor keeps it).
var private g_ngram_stream = (ti = -1, bytes = 0l)   //! the PLE n-gram table a streamed load left on the mapping for its plane's turn

//! the n-gram table's tensor and bytes where the streamed load deferred it to the image's turn; `bytes` 0 where it read it whole
def ngram_stream_source : tuple<ti : int; bytes : int64> => g_ngram_stream

def fill_plan_begin {
    g_fill_plan_mode = true
    g_fill_plan |> clear()
    g_ngram_stream = (ti = -1, bytes = 0l)
    // plane totals are THIS plan's sizing — a load that disarms must not save under the previous one's
    g_stream_plane_total |> clear()
}

//! Disarm and move the recorded plan out (empty = nothing recorded).
def fill_plan_take(var out : array<FillJob>) {
    g_fill_plan_mode = false
    delete out   // a take replaces whatever the caller brought, so release it rather than drop it
    out <- g_fill_plan   // nolint:PERF030,LINT019 — released on the line above; the rule has no delete tracking, and fires only in downstream compiles
}

// ONE source for the (fmt, disk type) -> kq transcode decision. load_big and fill_stream_plane
// used to carry this tree as two independent copies that could drift; both now dispatch here.
// Destinations are caller-picked (Model planes at eloff=woff, or stream temps at eloff=0).
def private transcode_kq_tensor(m : GGUFMeta; bytes : array<uint8> | #; name : string; fmt : KqFmt;
                                var kq : array<uint8>; var ks : array<uint8>; eloff, n, src_off : int64) : string {
    gguf_transcode_kq(m, bytes, name, fmt, kq, ks, eloff, n, src_off)
    return g_conv_prof ? "{fmt} transcode ({ggml_type_name(kq_ggml_type(fmt))})" : "kq transcode"
}

let private Q8_0_VERBATIM = "q8 transcode (Q8_0 verbatim)"
let private GROUPED_OUT_REQUANT = "q8 REQUANT (grouped column permute)"   //! the conversion profile's row for a Q8_0 tensor's blocks kept as stored

//! the q8 family's exact arms - verbatim Q8_0, exact Q5_0->Q8 - into an f32 or a halfword scale plane; "" = the tensor is
//! neither, a requant's
[mint_only(root = true, description = "this mints a q8 family tensor's exact arms into its planes")]
def private transcode_q8_exact(m : GGUFMeta; bytes : array<uint8> | #; name : string; var q : array<int8>; var s : array<auto(ST)>;
                               qoff, soff, n, src_off : int64) : string {
    let gt = gguf_tensor_type(m, name)
    if (gt == GGML_TYPE_Q8_0) {
        gguf_transcode_q8_0(m, bytes, name, q, s, qoff, soff, n, src_off)
        return Q8_0_VERBATIM
    } elif (gt == GGML_TYPE_Q5_0) {
        gguf_transcode_q5_0_to_q8(m, bytes, name, q, s, qoff, soff, n, src_off)
        return "q8 transcode (Q5_0 exact)"
    }
    return ""
}

// The q8-family half of the same tree: verbatim Q8_0, exact Q5_0->Q8, or dequant+requant.
def private transcode_q8_tensor(m : GGUFMeta; bytes : array<uint8> | #; name : string;
                                var q : array<int8>; var s : array<float>; qoff, soff, n, src_off : int64;
                                var scratch : array<float>) : string {
    let exact = transcode_q8_exact(m, bytes, name, q, s, qoff, soff, n, src_off)
    return exact if (!empty(exact))
    scratch |> grow_resize(n)
    gguf_read_tensor_f32(m, bytes, name, scratch, 0l, n, src_off)
    quantize_q8_0_into(scratch, n, q, s, qoff, soff)
    return "q8 REQUANT (dequant+quant)"
}


//! the row width a fill job records; 0 where the name resolves to no tensor of this meta
def private fill_job_kdim(m : GGUFMeta; name : string) : int64 {
    let ti = gguf_find_tensor(m, name)
    return ti >= 0 ? m.tensors[ti].dims[0] : 0l
}

//! where a repack region of `elems` elements at `off` sits against a streamed job's [woff, woff + n)
enum StreamRegionFit {
    outside   //!< no element in common: another job's
    inside    //!< wholly the job's: repacked in its staging
    crosses   //!< an edge of the job cuts it: no staging holds it whole
}

//! Non-private: the job-shape cell reads it
def stream_region_in_job(off, elems, woff, n : int64) : StreamRegionFit {
    return StreamRegionFit.outside if (off + elems <= woff || off >= woff + n)
    return off >= woff && off + elems <= woff + n ? StreamRegionFit.inside : StreamRegionFit.crosses
}

//! the elements a job of a token table of `n` elements in rows of `kdim` holds: `TABLE_PIECE_ROWS` rows where the table's
//! f16 form is past `TABLE_WHOLE_JOB_BYTES`, the whole table where it is not or the plan resolved no row width.
//! Non-private: the job-shape cell reads it
def table_job_elems(n, kdim : int64) : int64 {
    let cut = kdim > 0l && n > TABLE_PIECE_ROWS * kdim && uint64(n * 2l) > TABLE_WHOLE_JOB_BYTES
    return cut ? TABLE_PIECE_ROWS * kdim : n
}

//! a token table's load: the plan-load records a job a piece of rows where the table is past `TABLE_WHOLE_JOB_BYTES` - a
//! smaller one stays one job - and any other load reads the table whole
[arch(at="../ARCHITECTURE_ENGINE_MEMORY.md#table-piece-jobs")]
def private load_table(m : GGUFMeta; bytes : array<uint8> | #; name : string; var t : Model; woff, n : int64; var scratch : array<float>; fmt : KqFmt) {
    if (fmt == KqFmt.q8) {
        note_q8_rail(t, m, name)
    }
    if (!g_fill_plan_mode) {
        load_big(m, bytes, name, t, woff, n, scratch, 0l, fmt)
        return
    }
    let kdim = fill_job_kdim(m, name)
    let piece = table_job_elems(n, kdim)
    let cut = piece < n
    var at = 0l
    while (at < n) {
        let pn = min(piece, n - at)
        g_fill_plan |> push(FillJob(name = name, woff = woff + at, n = pn, src_off = at, fmt = fmt, kdim = kdim, piece = cut))
        at += pn
    }
}

def private load_big(m : GGUFMeta; bytes : array<uint8> | #; name : string; var t : Model; woff, n : int64; var scratch : array<float>; src_off : int64 = 0l; fmt : KqFmt = KqFmt.q8;
                     tile : bool = false) {
    if (fmt == KqFmt.q8) {
        note_q8_rail(t, m, name)
    }
    if (g_fill_plan_mode) {
        g_fill_plan |> push(FillJob(name = name, woff = woff, n = n, src_off = src_off, fmt = fmt, kdim = fill_job_kdim(m, name), tile = tile))
        return
    }
    let t0 = g_conv_prof ? ref_time_ticks() : 0l
    var kind = "f32 read (no quant)"
    if (kq_sb(fmt)) {
        kind = transcode_kq_tensor(m, bytes, name, fmt, t.kq[int(fmt)].q, t.kq[int(fmt)].s, woff, n, src_off)
    } elif (fmt == KqFmt.q51) {
        kind = transcode_kq_tensor(m, bytes, name, fmt, t.q51q, t.q51s, woff, n, src_off)
    } elif (fmt == KqFmt.iq4nl32) {
        kind = transcode_kq_tensor(m, bytes, name, fmt, t.iq4nl32q, t.iq4nl32s, woff, n, src_off)
    } elif (fmt == KqFmt.q4032) {
        kind = transcode_kq_tensor(m, bytes, name, fmt, t.q4032q, t.q4032s, woff, n, src_off)
    } elif (fmt == KqFmt.q5032) {
        kind = transcode_kq_tensor(m, bytes, name, fmt, t.q5032q, t.q5032s, woff, n, src_off)
    } elif (kq_mlx_affine(fmt) || kq_grouped_b32(fmt)) {
        kq_plane_pair(t, fmt) $(var q : array<uint8>; var s : array<uint8>) {
            kind = transcode_kq_tensor(m, bytes, name, fmt, q, s, woff, n, src_off)
        }
    } elif (mlx_affine_bits(gguf_tensor_type(m, name)) > 0l) {
        panic("dasLLAMA load: {name} is {ggml_type_name(gguf_tensor_type(m, name))} - an affine plane serves on its own planes alone (a q8-mode load with native planes), never a converted copy")
    } elif (t.quant == QuantMode.q8) {
        kind = transcode_q8_tensor(m, bytes, name, t.qblob, t.qscales, woff, woff / 32l, n, src_off, scratch)
    } else {
        gguf_read_tensor_f32(m, bytes, name, t.wblob, woff, n, src_off)
    }
    conv_note(kind, t0, n)
    conv_account(m, name, kind, big_served_form(t, fmt), fmt, n)
}

//! The form load_big's ladder serves a tensor in: a kq plane by its format, else the model's q8
//! rail, else f32 rows.
def private big_served_form(t : Model; fmt : KqFmt) : ConvServed {
    if (fmt != KqFmt.q8) {
        return ConvServed.kq
    }
    return t.quant == QuantMode.q8 ? ConvServed.q8 : ConvServed.f32
}

//! A grouped out tensor's `n` elements read as f32 into `out`, the input columns of each row of `din` moved from the file's
//! grouped v-head order to the tiled one (tiled j*nk+g <- grouped g*nvpk+j, `hv` columns a head)
def private read_grouped_out_f32(m : GGUFMeta; bytes : array<uint8> | #; name : string; n, din, nk, hv : int64; var out : array<float>) {
    let nvpk = din / hv / nk
    var raw : array<float>
    raw |> reserve_resize(n)
    gguf_read_tensor_f32(m, bytes, name, raw, 0l, n)
    out |> grow_resize(n)
    unsafe {
        let rawp = addr < float const? >(raw[0])
        var outp = addr(out[0])
        maybe_parallel_for(0, int(n / din), is_job_que_available() ? 16 : 1) $(rb, re) {
            unsafe {
                for (r in range64(int64(rb), int64(re))) {
                    for (g in range64(nk)) {
                        for (j in range64(nvpk)) {
                            let src = r * din + (g * nvpk + j) * hv
                            let dst = r * din + (j * nk + g) * hv
                            for (x in range64(hv)) {
                                outp[dst + x] = rawp[src + x]
                            }
                        }
                    }
                }
            }
        }
    }
    delete raw
}

// qwen3next-layout deltanet big weights: same planes as the qwen35 arm, but the file's v-indexed
// rows arrive GROUPED by k-head — sub-slice reads land each v-head chunk at its TILED position
// (tiled j*nk+g <- grouped g*nvpk+j); ssm_out (an INPUT-column permute) round-trips through f32.
def private load_dn_grouped(m : GGUFMeta; bytes : array<uint8> | #; var t : Model; l, dim : int64; var scratch : array<float>) {
    let nk = t.config.ssm_n_group
    let nvh = t.config.ssm_dt_rank
    let nvpk = nvh / nk
    let hv = t.config.ssm_d_inner / nvh
    let qkr = 2l * nk * t.config.ssm_d_state    // fused qkv: the q+k rows stay put, v rows permute
    let fqkv = fmt_at(t.dnqkv_fmt, l)
    let fz = fmt_at(t.dngate_fmt, l)
    let fba = fmt_at(t.dnbeta_fmt, l)
    load_big(m, bytes, "blk.{l}.attn_qkv.weight", t, t.dnqkv_offs[l], dim * qkr, scratch, 0l, fqkv, true)
    for (g in range64(nk)) {
        for (j in range64(nvpk)) {
            let vg = g * nvpk + j
            let vt = j * nk + g
            load_big(m, bytes, "blk.{l}.attn_qkv.weight", t, t.dnqkv_offs[l] + (qkr + vt * hv) * dim, hv * dim, scratch, (qkr + vg * hv) * dim, fqkv, true)
            load_big(m, bytes, "blk.{l}.attn_gate.weight", t, t.dngate_offs[l] + vt * hv * dim, hv * dim, scratch, vg * hv * dim, fz, true)
            if (!t.dn_ba_f32) {   // fused ba rows per k-head group: [beta j.. ; alpha j..]
                load_big(m, bytes, "blk.{l}.ssm_ba.weight", t, t.dnbeta_offs[l] + vt * dim, dim, scratch, (g * 2l * nvpk + j) * dim, fba, true)
                load_big(m, bytes, "blk.{l}.ssm_ba.weight", t, t.dnalpha_offs[l] + vt * dim, dim, scratch, ((g * 2l + 1l) * nvpk + j) * dim, fba, true)
            }
        }
    }
    let n = t.config.ssm_d_inner * dim
    let woff = t.dnout_offs[l]
    note_q8_rail(t, m, "blk.{l}.ssm_out.weight")
    if (g_fill_plan_mode) {
        g_fill_plan |> push(FillJob(name = "blk.{l}.ssm_out.weight", woff = woff, n = n, fmt = KqFmt.q8, kdim = t.config.ssm_d_inner,
            perm_nk = nk, perm_hv = hv))
        return
    }
    read_grouped_out_f32(m, bytes, "blk.{l}.ssm_out.weight", n, t.config.ssm_d_inner, nk, hv, scratch)
    if (t.quant == QuantMode.q8) {
        quantize_q8_0_into(scratch, n, t.qblob, t.qscales, woff, woff / 32l)
    } else {
        for (i in range64(n)) {
            t.wblob[woff + i] = scratch[i]
        }
    }
}



def private tally_fmt(t : Model; f : KqFmt) : int {
    return (count_fmt(t.wq_fmt, f) + count_fmt(t.wk_fmt, f) + count_fmt(t.wv_fmt, f)
        + count_fmt(t.wo_fmt, f) + count_fmt(t.w1_fmt, f) + count_fmt(t.w2_fmt, f)
        + count_fmt(t.w3_fmt, f) + count_fmt(t.we1_fmt, f) + count_fmt(t.we2_fmt, f)
        + count_fmt(t.we3_fmt, f))
}

// The load's self-report: knob states, per-tensor format tags, and plane bytes. Plane bytes are
// the ONLY direct evidence that a format tag actually engaged — a timing delta can never prove it.
def private log_load_report(t : Model) {
    if (!dasllama_noisy()) {
        return
    }
    let mb = 1048576.0
    to_log(LOG_INFO, "dasLLAMA noisy: backend '{active_kernel_backend()}' | kquant_native {t.kquant_native}\n")
    // the tier arms at [init], before a --noisy CLI flag can land — restate it here so the flag alone suffices
    to_log(LOG_INFO, "dasLLAMA noisy: GPU tier installed {moe_gpu_tier_installed()} | want auto {gpu_want_auto()}, stream {gpu_want_moe_stream()}\n")
    to_log(LOG_INFO, "dasLLAMA noisy: format tags - q8 {tally_fmt(t, KqFmt.q8)}, k4 {tally_fmt(t, KqFmt.k4)}, k5 {tally_fmt(t, KqFmt.k5)}, k6 {tally_fmt(t, KqFmt.k6)}, q40 {tally_fmt(t, KqFmt.q40)}, q51 {tally_fmt(t, KqFmt.q51)}, iq4xs {tally_fmt(t, KqFmt.iq4xs)}, k3 {tally_fmt(t, KqFmt.k3)}, iq3s {tally_fmt(t, KqFmt.iq3s)}, iq3xxs {tally_fmt(t, KqFmt.iq3xxs)}, iq4nl {tally_fmt(t, KqFmt.iq4nl)}, k2 {tally_fmt(t, KqFmt.k2)}, iq2s {tally_fmt(t, KqFmt.iq2s)}, iq2xs {tally_fmt(t, KqFmt.iq2xs)}, iq2xxs {tally_fmt(t, KqFmt.iq2xxs)}, iq4nl32 {tally_fmt(t, KqFmt.iq4nl32)}, q4032 {tally_fmt(t, KqFmt.q4032)}, q5032 {tally_fmt(t, KqFmt.q5032)}\n")
    let planes <- [for (f in type<KqFmt>); "{f} {float(long_length(t.kq[int(f)].q) + long_length(t.kq[int(f)].s)) / mb}"; where kq_sb(f)]
    to_log(LOG_INFO, "dasLLAMA noisy: plane MB - q8 {float(long_length(t.qblob)) / mb} (+scales {float(long_length(t.qscales) * 4l) / mb}), {join(planes, ", ")}, q51 {float(long_length(t.q51q) + long_length(t.q51s)) / mb}, iq4nl32 {float(long_length(t.iq4nl32q) + long_length(t.iq4nl32s)) / mb}, q4032 {float(long_length(t.q4032q) + long_length(t.q4032s)) / mb}, q5032 {float(long_length(t.q5032q) + long_length(t.q5032s)) / mb}, f32 {float(long_length(t.wblob) * 4l) / mb}\n")
}

//! GGML disk type -> plane format tag (non-K-quant types ride the classic q8 path); the one mapping every site tags a
//! plane's format through, the towers' kq lanes included
def kq_fmt_of(gt : int) : KqFmt {
    let native = gguf_kq_fmt_of_type(gt)
    if (native == KqFmt.iq3s && iq3s_serve_lut()) {
        return KqFmt.iq3s4
    }
    if (native != KqFmt.q8) {
        return native
    }
    if (gt == GGML_TYPE_Q4_K) {
        return KqFmt.k4
    }
    if (gt == GGML_TYPE_Q5_K) {
        return KqFmt.k5
    }
    if (gt == GGML_TYPE_Q6_K) {
        return KqFmt.k6
    }
    if (gt == GGML_TYPE_Q4_0) {
        return KqFmt.q40
    }
    if (gt == GGML_TYPE_Q5_0) {
        return KqFmt.q5032
    }
    if (gt == GGML_TYPE_Q5_1) {
        return KqFmt.q51
    }
    return KqFmt.q8
}


//! where a tensor some files store merged lives: its own tensor `own`, or `off` elements into the file's merged tensor `whole`
def merged_src(m : GGUFMeta; own, whole : string; off : int64) : tuple<name : string; off : int64> =>
    gguf_find_tensor(m, whole) >= 0 ? (name = whole, off = off) : (name = own, off = 0l)

//! a recurrent layer's fused [q ; k ; v] rows, and its z gate `off` elements behind them in a file that stores the four merged
def private dn_qkv_src(m : GGUFMeta; l : int64) => merged_src(m, "blk.{l}.attn_qkv.weight", "blk.{l}.attn_qkv_gate.weight", 0l)
def private dn_gate_src(m : GGUFMeta; l, off : int64) => merged_src(m, "blk.{l}.attn_gate.weight", "blk.{l}.attn_qkv_gate.weight", off)
//! a recurrent layer's beta rows, and its alpha rows `off` elements behind them in a file that stores the pair merged
def private dn_beta_src(m : GGUFMeta; l : int64) => merged_src(m, "blk.{l}.ssm_beta.weight", "blk.{l}.ssm_beta_alpha.weight", 0l)
def private dn_alpha_src(m : GGUFMeta; l, off : int64) => merged_src(m, "blk.{l}.ssm_alpha.weight", "blk.{l}.ssm_beta_alpha.weight", off)
//! a mixer's down rows under `stem`, and its inject rows `off` elements behind them in a file that stores the pair merged
def private hc_down_src(m : GGUFMeta; stem : string) => merged_src(m, "{stem}down.weight", "{stem}down_inject.weight", 0l)
def private hc_inject_src(m : GGUFMeta; stem : string; off : int64) => merged_src(m, "{stem}inject.weight", "{stem}down_inject.weight", off)

//! The format tensor `name`'s plane serves in on a `rows`-wide row: its disk type's tag where the row admits it, else the
//! demotion `note_demotion` logs
[arch(at="../ARCHITECTURE_ENGINE_FORMATS.md#per-32-tables")]
def kq_tag(m : GGUFMeta; name : string; rows : int64) : KqFmt {
    let disk_fmt = kq_fmt_of(gguf_tensor_type(m, name))
    let unit = kq_block32(disk_fmt) ? kq_group_elems(disk_fmt) : (disk_fmt == KqFmt.iq4nl ? KQ_B32_ELEMS : KQ_SB_ELEMS)
    let why = "a {rows}-wide row is no multiple of {unit}"
    return note_demotion(name, disk_fmt, kq_fmt_row_ok(disk_fmt, rows), why)
}

//! A tag that is not the disk format is a demotion to the q8 rail, its reason noted - unless it
//! is the disk format's own per-32 plane form (iq4nl -> iq4nl32), which serves the bytes exactly.
def private note_demotion(name : string; disk_fmt, tag_fmt : KqFmt; why : string) : KqFmt {
    if (tag_fmt != disk_fmt && tag_fmt == KqFmt.q8) {
        mint_demotion_note(name, why)
    }
    return tag_fmt
}

//! the hyper-connection mixers' and the n-gram projections' tags off the file: every layer's two mixer sites (the NextN
//! block's included), the head mixer, the draft head's; true when any is not q8
def private detect_hc_formats(var t : Model; m : GGUFMeta) : bool {
    let c = t.config
    return false if (!c.hyper_conn)
    let hcd = hc_dim(c)
    let head = hc_head_site(c)
    t.hc_down_fmt |> resize(head + 2l)
    t.hc_up_fmt |> resize(head + 2l)
    for (si in range64(head + 2l)) {
        let stem = si < head ? "blk.{si / 2l}.hc_{si % 2l == 0l ? "attn" : "ffn"}_" : (si == head ? "output_hc_" : "blk.{c.n_layers}.nextn.hc_head_")
        t.hc_down_fmt[si] = kq_tag(m, hc_down_src(m, stem).name, hcd)
        t.hc_up_fmt[si] = kq_tag(m, "{stem}up.weight", c.hc_low_rank)
    }
    if (has_ple_ngram(c)) {
        t.ple_kv_fmt <- [kq_tag(m, "blk.{c.ple_layer}.ple_key.weight", ple_in_dim(c)), kq_tag(m, "blk.{c.ple_layer}.ple_value.weight", ple_in_dim(c))]
    }
    var any = false
    for (a, b in t.hc_down_fmt, t.hc_up_fmt) {
        any = any || a != KqFmt.q8 || b != KqFmt.q8
    }
    for (f in t.ple_kv_fmt) {
        any = any || f != KqFmt.q8
    }
    return any
}

//! the MoE expert stacks' tags, a tag per (layer, kind), true when any is not q8; biased (gpt-oss: no kq bias form) and
//! native-MXFP4 (`experts_mx4`) stacks take none, and a stack that takes none for a bias or the lattice notes its demotion
def private detect_expert_formats(var t : Model; m : GGUFMeta; layers : int64) : bool {
    var any = false
    if (t.config.n_expert > 0l && !t.config.moe_exps_bias && !t.experts_mx4
            && (t.config.dim * t.config.n_ff_exp) % 256l == 0l) {
        t.we1_fmt |> resize(layers)
        t.we2_fmt |> resize(layers)
        t.we3_fmt |> resize(layers)
        let fused_gu = t.config.moe_dense_shexp   // gemma4: experts ship fused as ffn_gate_up_exps
        for (l in range64(layers)) {
            if (fused_gu) {
                let f = kq_tag(m, "blk.{l}.ffn_gate_up_exps.weight", t.config.dim)
                t.we1_fmt[l] = f
                t.we3_fmt[l] = f
            } else {
                t.we1_fmt[l] = kq_tag(m, "blk.{l}.ffn_gate_exps.weight", t.config.dim)
                t.we3_fmt[l] = kq_tag(m, "blk.{l}.ffn_up_exps.weight", t.config.dim)
            }
            t.we2_fmt[l] = kq_tag(m, "blk.{l}.ffn_down_exps.weight", t.config.n_ff_exp)
            any ||= t.we1_fmt[l] != KqFmt.q8 || t.we2_fmt[l] != KqFmt.q8 || t.we3_fmt[l] != KqFmt.q8
        }
    } elif (t.config.n_expert > 0l && !t.experts_mx4) {
        let why = (t.config.moe_exps_bias ? "the routed expert stacks carry a bias, which no native expert form holds"
            : "an expert stack's {t.config.dim} x {t.config.n_ff_exp} is off the 256 lattice")
        for (l in range64(layers)) {
            for (stem in ["gate_up", "gate", "up", "down"]) {
                mint_demotion_note("blk.{l}.ffn_{stem}_exps.weight", why)
            }
        }
    }
    return any
}

// Fill the per-kind weight format tags from the file's tensor types (q8-mode loads). Fused-projection
// arches (Phi3) split attn_qkv/ffn_up at row-aligned slice offsets, so every slice stays
// superblock-aligned; one disk tensor = one tag for its slices.
[arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#hybrid-token-command"), arch(at="../ARCHITECTURE_ENGINE_FORMATS.md#kq-token-table")]
def private detect_kq_formats(var t : Model; m : GGUFMeta) {   // nolint:STYLE038 — a flat tag-assignment run: one weight kind per line
    return if (t.quant != QuantMode.q8)
    if (t.config.fused_qkv && t.config.dim % 256l != 0l) {   // fused slice offsets are dim-multiples
        mint_demotion_note(DEMOTE_EVERY_TENSOR, "the fused qkv / gate-up slices of a {t.config.dim}-wide model are off the 256 lattice, so every K-quant and per-32 tensor of the model serves as q8")
        return
    }
    let layers = t.config.n_layers + t.config.n_layer_nextn   // + the MTP block's tags at index n_layers
    t.wq_fmt |> resize(layers)
    t.wk_fmt |> resize(layers)
    t.wv_fmt |> resize(layers)
    t.wo_fmt |> resize(layers)
    t.w1_fmt |> resize(layers)
    t.w2_fmt |> resize(layers)
    t.w3_fmt |> resize(layers)
    var any = false
    // q40 tags additionally demote per tensor when the row length isn't % 256 — Q4_0 only guarantees % 32
    for (l in range64(layers)) {
        if (t.config.fused_qkv) {
            let fqkv = kq_tag(m, "blk.{l}.attn_qkv.weight", t.config.dim)
            t.wq_fmt[l] = fqkv
            t.wk_fmt[l] = fqkv
            t.wv_fmt[l] = fqkv
            let fgu = kq_tag(m, "blk.{l}.ffn_up.weight", t.config.dim)
            t.w1_fmt[l] = fgu
            t.w3_fmt[l] = fgu
        } else {
            t.wq_fmt[l] = kq_tag(m, "blk.{l}.attn_q.weight", t.config.dim)
            t.wk_fmt[l] = kq_tag(m, "blk.{l}.attn_k.weight", t.config.dim)
            t.wv_fmt[l] = kq_tag(m, "blk.{l}.attn_v.weight", t.config.dim)
            t.w1_fmt[l] = kq_tag(m, "blk.{l}.ffn_gate.weight", t.config.dim)
            t.w3_fmt[l] = kq_tag(m, "blk.{l}.ffn_up.weight", t.config.dim)
        }
        t.wo_fmt[l] = kq_tag(m, "blk.{l}.attn_output.weight", layer_qd(t.config, l))
        t.w2_fmt[l] = kq_tag(m, "blk.{l}.ffn_down.weight", layer_hidden(t, l))
        any ||= t.wq_fmt[l] != KqFmt.q8 || t.wk_fmt[l] != KqFmt.q8 || t.wv_fmt[l] != KqFmt.q8
        any ||= t.wo_fmt[l] != KqFmt.q8 || t.w1_fmt[l] != KqFmt.q8 || t.w2_fmt[l] != KqFmt.q8
        any ||= t.w3_fmt[l] != KqFmt.q8
    }
    let ex_kq = detect_expert_formats(t, m, layers)   //! its own statement: `||=` would skip the tags once `any` holds
    any ||= ex_kq
    //! the shared expert's tags: its planes in the file's format, on every load - the CPU chain and the devices read them (`shexp_plane`)
    if (t.config.n_expert > 0l && t.config.n_ff_shexp > 0l) {
        t.wsh1_fmt |> reserve(layers)
        t.wsh1_fmt |> resize(layers)
        t.wsh2_fmt |> reserve(layers)
        t.wsh2_fmt |> resize(layers)
        t.wsh3_fmt |> reserve(layers)
        t.wsh3_fmt |> resize(layers)
        for (l in range64(layers)) {
            let has = l >= t.config.n_layer_dense_lead && gguf_find_tensor(m, "blk.{l}.ffn_gate_shexp.weight") >= 0   //! the NextN head's triple too
            t.wsh1_fmt[l] = has ? kq_tag(m, "blk.{l}.ffn_gate_shexp.weight", t.config.dim) : KqFmt.q8
            t.wsh3_fmt[l] = has ? kq_tag(m, "blk.{l}.ffn_up_shexp.weight", t.config.dim) : KqFmt.q8
            t.wsh2_fmt[l] = has ? kq_tag(m, "blk.{l}.ffn_down_shexp.weight", t.config.n_ff_shexp) : KqFmt.q8
            any ||= t.wsh1_fmt[l] != KqFmt.q8 || t.wsh2_fmt[l] != KqFmt.q8 || t.wsh3_fmt[l] != KqFmt.q8
        }
    }
    //! the router's tags on a Metal blob mint: a file that quantizes every routed layer's router - and its gate row alike - keeps
    //! them in that format (`router_kq`); any other file's router is read as halves
    if (t.config.n_expert > 0l && g_stream_want_blob) {
        t.router_fmt |> reserve(layers)
        t.router_fmt |> resize(layers)
        var kept = true
        for (l in range64(layers)) {
            t.router_fmt[l] = KqFmt.q8
            continue if (l < t.config.n_layer_dense_lead || gguf_find_tensor(m, "blk.{l}.ffn_gate_inp.weight") < 0)
            let f = kq_tag(m, "blk.{l}.ffn_gate_inp.weight", t.config.dim)
            let gate_alike = !router_gate_row(t.config) || kq_tag(m, "blk.{l}.ffn_gate_inp_shexp.weight", t.config.dim) == f
            kept &&= f != KqFmt.q8 && gate_alike
            t.router_fmt[l] = f
        }
        if (kept) {
            any = true
        } else {
            delete t.router_fmt
        }
    }
    t.emb_fmt = kq_tag(m, "token_embd.weight", t.config.dim)
    any ||= t.emb_fmt != KqFmt.q8
    if (!t.config.shared_weights) {
        t.wcls_fmt = kq_tag(m, "output.weight", t.config.dim)
        any ||= t.wcls_fmt != KqFmt.q8
    }
    if (t.config.n_layer_nextn > 0l) {
        t.mtp_ehproj_fmt = kq_tag(m, "blk.{t.config.n_layers}.nextn.eh_proj.weight", 2l * t.config.dim)
        any ||= t.mtp_ehproj_fmt != KqFmt.q8
    }
    let hc_kq = detect_hc_formats(t, m)   //! its own statement: `||=` would skip the tags once `any` holds
    any ||= hc_kq
    let dn_kq = detect_dn_formats(t, m, layers)
    any ||= dn_kq
    if (has_ple(t.config)) {
        let ple_kq = detect_ple_formats(t, m)   //! its own statement: `||=` would skip the tags once `any` holds
        any ||= ple_kq
    }
    // E-series PLE token table: gather-only whole rows; row length must be superblock-aligned
    if (has_ple(t.config) && (t.config.n_layers * t.config.n_embd_per_layer) % 256l == 0l) {
        t.ple_emb_fmt = kq_fmt_of(gguf_tensor_type(m, "per_layer_token_embd.weight"))
        any ||= t.ple_emb_fmt != KqFmt.q8
    } elif (has_ple(t.config)) {
        mint_demotion_note("per_layer_token_embd.weight", "the per-layer token table's {t.config.n_layers} x {t.config.n_embd_per_layer}-wide row is off the 256 lattice")
    }
    if (!any) {   // nothing K-quant in the file: drop the tags so fmt_at short-circuits on empty
        delete t.wq_fmt
        delete t.wk_fmt
        delete t.wv_fmt
        delete t.wo_fmt
        delete t.w1_fmt
        delete t.w2_fmt
        delete t.w3_fmt
        delete t.we1_fmt
        delete t.we2_fmt
        delete t.we3_fmt
        delete t.dnqkv_fmt
        delete t.dngate_fmt
        delete t.dnout_fmt
        delete t.dnbeta_fmt
        delete t.dnalpha_fmt
        delete t.hc_down_fmt
        delete t.hc_up_fmt
        delete t.ple_kv_fmt
        delete t.ple_gate_fmt
        delete t.ple_proj_fmt
    }
    t.kquant_native = any
}

//! the per-layer-embedding gate and projection planes' tags, one a layer each, true when any is not q8; a kind whose every layer
//! ships F32 keeps the file's f32 rows (`ple_gate_f32` / `ple_proj_f32`), and a kind mixing F32 with another type declines the load
def detect_ple_formats(var t : Model; m : GGUFMeta) : bool {
    let c = t.config
    let gate = detect_ple_kind(m, c.n_layers, "inp_gate", c.dim, t.ple_gate_fmt, t.ple_gate_f32)
    let proj = detect_ple_kind(m, c.n_layers, "proj", c.n_embd_per_layer, t.ple_proj_fmt, t.ple_proj_f32)
    return gate || proj
}

//! one per-layer-embedding kind's tags into `fmts`, `rows` a tensor's row width, and whether it keeps the file's f32 rows into
//! `f32`: true when any layer's tag is not q8
def private detect_ple_kind(m : GGUFMeta; layers : int64; kind : string; rows : int64; var fmts : array<KqFmt>; var f32 : bool&) : bool {
    f32 = ple_kind_f32(m, layers, kind)
    fmts |> reserve(layers)
    fmts |> resize(layers)
    var any = false
    for (l in range64(layers)) {
        fmts[l] = f32 ? KqFmt.q8 : kq_tag(m, "blk.{l}.{kind}.weight", rows)
        any ||= fmts[l] != KqFmt.q8
    }
    return any
}

//! where a per-layer-embedding kind ships F32 (`on`) the base of its `n` floats in fblob at the cursor `fo`, which moves past them;
//! -1 elsewhere
def private ple_f32_base(on : bool; var fo : int64&; n : int64) : int64 {
    return -1l if (!on)
    let base = fo
    fo += n
    return base
}

//! one per-layer-embedding kind's plane offsets, a layer each: its f32 rows `n` floats a layer from `base`, or its plane in its own
//! format off the cursors
def private ple_kind_offs(var offs : array<int64>; var cur : KqCursors; fmts : array<KqFmt>; f32 : bool; base, layers, n : int64) {
    offs |> clear()
    offs |> reserve(layers)
    for (l in range64(layers)) {
        offs |> push(f32 ? base + l * n : kq_take(cur, fmt_at(fmts, l), n))
    }
}

//! whether the per-layer tensors `blk.N.<kind>.weight` ship F32, layer 0's answer; the first layer that answers otherwise
//! declines the load, naming that tensor and both element types
def private ple_kind_f32(m : GGUFMeta; layers : int64; kind : string) : bool {
    let first = "blk.0.{kind}.weight"
    let gt0 = gguf_tensor_type(m, first)
    let f32 = gt0 == GGML_TYPE_F32
    for (l in range64(1l, layers)) {
        let name = "blk.{l}.{kind}.weight"
        let gt = gguf_tensor_type(m, name)
        if ((gt == GGML_TYPE_F32) != f32) {
            panic("dasLLAMA: the per-layer-embedding {kind} planes mix F32 with other types - tensor '{name}' is {ggml_type_name(gt)}, '{first}' is {ggml_type_name(gt0)}; no site serves a mixed stack, requantize the kind whole")
        }
    }
    return f32
}

//! the file's index of `name`'s `.scale` companion, -1 when it carries none; a companion on a plane served in any other format
//! is refused, since only the NVFP4 planes' epilogue applies it
def private scale_tensor_index(m : GGUFMeta; name : string; fmt : KqFmt) : int {
    let ti = gguf_find_tensor(m, gguf_scale_name(name))
    if (ti >= 0 && fmt != KqFmt.nv4) {
        panic("dasLLAMA load: {name} carries a per-tensor scale ({gguf_scale_name(name)}) and serves as {ggml_type_name(kq_ggml_type(fmt))} - the scale lands only on the NVFP4 planes' epilogue")
    }
    return ti
}

[arch(at="../ARCHITECTURE_ENGINE_FORMATS_NV4.md#nv4-site-scale")]
def private note_site_scale(var t : Model; m : GGUFMeta; bytes : array<uint8> | #; name : string; fmt : KqFmt; woff : int64) {
    return if (scale_tensor_index(m, name, fmt) < 0)
    var v : array<float>
    v |> resize(1)
    gguf_read_tensor_f32(m, bytes, gguf_scale_name(name), v, 0l, 1l, 0l)
    t.site_scale[site_scale_key(fmt, woff)] = v[0]
    delete v
}

[arch(at="../ARCHITECTURE_ENGINE_FORMATS_NV4.md#nv4-site-scale")]
def private note_stack_scales(var t : Model; m : GGUFMeta; bytes : array<uint8> | #; name : string; fmt : KqFmt; offs : array<int64>; l : int64) {
    return if (l >= long_length(offs) || offs[l] < 0l)
    let ti = scale_tensor_index(m, name, fmt)
    return if (ti < 0)
    let ne = t.config.n_expert
    let cnt = m.tensors[ti].n_elem
    if (cnt != 1l && cnt != ne) {
        panic("dasLLAMA load: {gguf_scale_name(name)} holds {cnt} scales for a stack of {ne} experts - one per expert or one for the whole stack")
    }
    var @exact_size v : array<float>
    reserve_resize(v, ne)
    gguf_read_tensor_f32(m, bytes, gguf_scale_name(name), v, 0l, cnt)
    if (cnt == 1l) {
        for (e in range64(1l, ne)) {
            v[e] = v[0]
        }
    }
    let ege = expert_elems(t.config)
    for (e in range64(ne)) {
        t.site_scale[site_scale_key(fmt, offs[l] + e * ege)] = v[e]
    }
    t.exps_scale[offs[l]] <- v
}

[arch(at="../ARCHITECTURE_ENGINE_FORMATS_NV4.md#nv4-site-scale")]
def private refuse_site_scale(m : GGUFMeta; name : string) {
    if (gguf_find_tensor(m, gguf_scale_name(name)) >= 0) {
        panic("dasLLAMA load: {name} carries a per-tensor scale ({gguf_scale_name(name)}) at a site the engine applies no per-tensor scale to (a fused gate-up stack, the token table, the classifier, the NextN projection, the PLE table)")
    }
}

//! a site the layout did not place (a routed layer with no dense FFN, a shared-KV layer's k and v) carries no scale to note
def private note_plane_scale(var t : Model; m : GGUFMeta; bytes : array<uint8> | #; name : string; fmts : array<KqFmt>; offs : array<int64>; l : int64) {
    return if (l >= long_length(offs) || offs[l] < 0l)
    note_site_scale(t, m, bytes, name, fmt_at(fmts, l), offs[l])
}

[arch(at = "../ARCHITECTURE_ENGINE_FORMATS_NV4.md#nv4-site-scale")]
def private detect_site_scales(var t : Model; m : GGUFMeta; bytes : array<uint8> | #) {
    t.site_scale |> clear()
    let layers = t.config.n_layers + t.config.n_layer_nextn
    for (l in range64(layers)) {
        if (t.config.fused_qkv) {
            note_plane_scale(t, m, bytes, "blk.{l}.attn_qkv.weight", t.wq_fmt, t.wq_offs, l)
            note_plane_scale(t, m, bytes, "blk.{l}.attn_qkv.weight", t.wk_fmt, t.wk_offs, l)
            note_plane_scale(t, m, bytes, "blk.{l}.attn_qkv.weight", t.wv_fmt, t.wv_offs, l)
            note_plane_scale(t, m, bytes, "blk.{l}.ffn_up.weight", t.w1_fmt, t.w1_offs, l)
            note_plane_scale(t, m, bytes, "blk.{l}.ffn_up.weight", t.w3_fmt, t.w3_offs, l)
        } else {
            note_plane_scale(t, m, bytes, "blk.{l}.attn_q.weight", t.wq_fmt, t.wq_offs, l)
            note_plane_scale(t, m, bytes, "blk.{l}.attn_k.weight", t.wk_fmt, t.wk_offs, l)
            note_plane_scale(t, m, bytes, "blk.{l}.attn_v.weight", t.wv_fmt, t.wv_offs, l)
            note_plane_scale(t, m, bytes, "blk.{l}.ffn_gate.weight", t.w1_fmt, t.w1_offs, l)
            note_plane_scale(t, m, bytes, "blk.{l}.ffn_up.weight", t.w3_fmt, t.w3_offs, l)
        }
        note_plane_scale(t, m, bytes, "blk.{l}.attn_output.weight", t.wo_fmt, t.wo_offs, l)
        note_plane_scale(t, m, bytes, "blk.{l}.ffn_down.weight", t.w2_fmt, t.w2_offs, l)
        if (layer_is_recurrent(t.config, l) && l < long_length(t.dnqkv_offs)) {
            note_site_scale(t, m, bytes, dn_qkv_src(m, l).name, fmt_at(t.dnqkv_fmt, l), t.dnqkv_offs[l])
            note_site_scale(t, m, bytes, dn_gate_src(m, l, 0l).name, fmt_at(t.dngate_fmt, l), t.dngate_offs[l])
            if (!t.dn_grouped) {
                note_site_scale(t, m, bytes, "blk.{l}.ssm_out.weight", fmt_at(t.dnout_fmt, l), t.dnout_offs[l])
            }
            if (!t.dn_ba_f32) {
                note_site_scale(t, m, bytes, t.dn_grouped ? "blk.{l}.ssm_ba.weight" : dn_beta_src(m, l).name, fmt_at(t.dnbeta_fmt, l), t.dnbeta_offs[l])
                if (!t.dn_grouped) {
                    note_site_scale(t, m, bytes, dn_alpha_src(m, l, 0l).name, fmt_at(t.dnalpha_fmt, l), t.dnalpha_offs[l])
                }
            }
        }
        if (t.config.n_expert > 0l && l >= t.config.n_layer_dense_lead && l < t.config.n_layers) {
            note_stack_scales(t, m, bytes, "blk.{l}.ffn_gate_exps.weight", fmt_at(t.we1_fmt, l), t.we1_offs, l)
            note_stack_scales(t, m, bytes, "blk.{l}.ffn_up_exps.weight", fmt_at(t.we3_fmt, l), t.we3_offs, l)
            if (!t.config.moe_dense_shexp) {   // gemma4's `ffn_down_exps.scale` is the routed block's per-expert output weight (`moe_down_scale_off`), not a dequant scale
                note_stack_scales(t, m, bytes, "blk.{l}.ffn_down_exps.weight", fmt_at(t.we2_fmt, l), t.we2_offs, l)
            }
            if (t.config.n_ff_shexp > 0l) {
                for (kind, stem in [1, 3, 2], ["gate", "up", "down"]) {
                    let sp = shexp_plane(t, l, kind)
                    note_site_scale(t, m, bytes, "blk.{l}.ffn_{stem}_shexp.weight", sp.f, sp.off)
                }
            }
        }
        for (stem in ["ffn_gate_up_exps", "nextn.eh_proj"]) {
            refuse_site_scale(m, "blk.{l}.{stem}.weight")
        }
    }
    refuse_site_scale(m, "token_embd.weight")
    refuse_site_scale(m, "output.weight")
    if (gguf_find_tensor(m, "per_layer_token_embd.weight") < 0 || gguf_tensor_type(m, "per_layer_token_embd.weight") != GGML_TYPE_F8_E4M3) {
        refuse_site_scale(m, "per_layer_token_embd.weight")
    }
    if (!empty(t.site_scale)) {
        to_log(LOG_INFO, "dasLLAMA load: {length(t.site_scale)} planes carry a site scale (NVFP4's per-tensor scale) - the matmul epilogues apply it\n")
    }
}

//! the deltanet planes' tags off the file on every load; true when any is not q8
def private detect_dn_formats(var t : Model; m : GGUFMeta; layers : int64) : bool {
    var any = false
    if (t.config.recr_mask != 0ul) {
        t.dnqkv_fmt |> resize(layers)
        t.dngate_fmt |> resize(layers)
        t.dnout_fmt |> resize(layers)
        t.dnbeta_fmt |> resize(layers)
        t.dnalpha_fmt |> resize(layers)
        for (l in range64(layers)) {
            if (layer_is_recurrent(t.config, l)) {
                t.dnqkv_fmt[l] = kq_tag(m, dn_qkv_src(m, l).name, t.config.dim)
                t.dngate_fmt[l] = kq_tag(m, dn_gate_src(m, l, 0l).name, t.config.dim)
                if (!t.dn_grouped) {
                    t.dnout_fmt[l] = kq_tag(m, "blk.{l}.ssm_out.weight", t.config.ssm_d_inner)
                } else {
                    mint_demotion_note("blk.{l}.ssm_out.weight", "a grouped deltanet file's out plane has its input columns permuted across superblocks")
                }
                if (!t.dn_ba_f32) {
                    t.dnbeta_fmt[l] = kq_tag(m, t.dn_grouped ? "blk.{l}.ssm_ba.weight" : dn_beta_src(m, l).name, t.config.dim)
                    t.dnalpha_fmt[l] = t.dn_grouped ? t.dnbeta_fmt[l] : kq_tag(m, dn_alpha_src(m, l, 0l).name, t.config.dim)
                }
                any ||= t.dnqkv_fmt[l] != KqFmt.q8 || t.dngate_fmt[l] != KqFmt.q8 || t.dnout_fmt[l] != KqFmt.q8
                any ||= t.dnbeta_fmt[l] != KqFmt.q8 || t.dnalpha_fmt[l] != KqFmt.q8
            }
        }
    }
    return any
}



def load_gguf(path : string; mode : QuantMode = QuantMode.q8) : Model {
    //! The conversion passes (transcode/repack/wscale) thread across the jobque; spin a scoped,
    //! configured one for the load when the caller hasn't (the server/tools start theirs after the model loads).
    if (mode != QuantMode.q8 && discrete_home_asked()) {
        panic("dasLLAMA: a {mode} load of '{path}' with the {moe_gpu_backend_name()} home asked - a discrete home serves the q8 load alone: load it q8, or load it on the CPU home")
    }
    return <- home_minted(path) if (home_mints(mode))
    return <- discrete_home_minted(path) if (discrete_home_mints(mode))
    if (is_job_que_available()) {
        return <- load_gguf_impl(path, mode)
    }
    var t = Model()
    with_dasllama_jobque_() {
        t <- load_gguf_impl(path, mode) // nolint:PERF030
    }
    return <- t
}

//! Streaming-conversion entry: plan-load `t`, then invoke `blk(m, bytes)` with the source
//! mapping(s) STILL ALIVE — split shards included, every shard stays mapped; the caller streams
//! the save inside. Fails open: unstreamable models materialize + save eagerly through the same blk.
def load_gguf_streaming(path : string; mode : QuantMode; var t : Model; var jobs : array<FillJob>;   // nolint:STYLE038 — one linear plan-then-stream sequence under a live mapping
                        want_blob : bool = false;
                        blk : block<(m : GGUFMeta; bytes : array<uint8>) : bool>) : bool {
    if (!is_job_que_available()) {
        var okj = false
        with_dasllama_jobque_() {
            okj = load_gguf_streaming(path, mode, t, jobs, want_blob, blk)
        }
        return okj
    }
    g_stream_want_blob = want_blob
    t.quant = mode
    conv_reset(path)
    if (g_env_engine.conv_prof) {
        set_conv_profile(true)
    }
    let ts_load = ref_time_ticks()
    let lmode0 = mode
    if (hf_snapshot(path)) {
        var hok = false
        with_hf_snapshot(path) $(m, bytes) {
            fill_plan_begin()
            load_gguf_parsed(t, m, bytes, lmode0, ts_load)
            fill_plan_take(jobs)
            t.tok <- load_tokenizer_auto(path)
            hok = invoke(blk, m, bytes)
        }
        g_stream_want_blob = false
        return hok
    }
    if (llama2c_checkpoint(path)) {   //! the checkpoint carries no tokenizer: its model serves ids
        var cok = false
        with_llama2c_checkpoint(path) $(m, bytes) {
            fill_plan_begin()
            load_gguf_parsed(t, m, bytes, lmode0, ts_load)
            fill_plan_take(jobs)
            cok = invoke(blk, m, bytes)
        }
        g_stream_want_blob = false
        return cok
    }
    var shards <- gguf_shard_paths(path)
    if (length(shards) > 1) {
        // split gguf: every shard mapping stays alive across the plan-load AND the blk-save
        // (the transcode kernels resolve per-shard bases through the meta)
        to_log(LOG_INFO, "dasLLAMA: split gguf - {length(shards)} shards (streaming)\n")
        var sok = false
        var bases : array<void?>
        var sizes : array<int64>
        gguf_map_shards(shards, 0, bases, sizes) {
            if (g_env_engine.prefetch && !source_release()) {
                var pf_mb = 0l
                for (bi in range(length(bases))) {
                    if (unsafe(prefetch_map(bases[bi], uint64(sizes[bi])))) {
                        pf_mb += sizes[bi] >> 20l
                    }
                }
                if (pf_mb > 0l) {
                    to_log(LOG_INFO, "dasLLAMA: source prefetch armed ({pf_mb} MB across {length(bases)} shards)\n")
                }
            }
            var m <- parse_gguf_meta_shards(bases, sizes)
            fill_plan_begin()
            unsafe {
                load_gguf_parsed(t, m, temp_array(reinterpret<uint8?>(bases[0]), sizes[0], type<uint8>), lmode0, ts_load)
            }
            fill_plan_take(jobs)
            t.tok <- load_tokenizer_auto(path)
            unsafe {
                sok = invoke(blk, m, temp_array(reinterpret<uint8?>(bases[0]), sizes[0], type<uint8>))
            }
            delete m
        }
        bases |> clear()   // borrowed mapping bases — clear so delete frees only the buffer
        delete bases
        delete sizes
        delete shards
        g_stream_want_blob = false
        return sok
    }
    delete shards
    let f = fopen(path, "rb")
    if (f == null) {
        return false
    }
    var ok = false
    let lmode = mode
    fmap(f) $(var bytes : array<uint8>#) {
        let base = gguf_source_begin(bytes)
        var inscope m <- parse_gguf_meta(bytes)
        fill_plan_begin()
        load_gguf_parsed(t, m, bytes, lmode, ts_load)
        fill_plan_take(jobs)
        t.tok <- load_tokenizer_auto(path)
        unsafe {
            ok = invoke(blk, m, temp_array(addr<uint8?>(bytes[0]), long_length(bytes), type<uint8>))
        }
        gguf_release_disarm(base)
    }
    fclose(f)
    g_stream_want_blob = false
    return ok
}

def private load_gguf_impl(path : string; var mode : QuantMode) : Model {
    var t = Model()
    t.quant = mode
    conv_reset(path)
    if (g_env_engine.conv_prof) {
        set_conv_profile(true)
    }
    let ts_load = ref_time_ticks()
    if (hf_snapshot(path)) {
        with_hf_snapshot(path) $(m, bytes) {
            load_gguf_parsed(t, m, bytes, mode, ts_load)
        }
        return <- t
    }
    if (llama2c_checkpoint(path)) {
        with_llama2c_checkpoint(path) $(m, bytes) {
            load_gguf_parsed(t, m, bytes, mode, ts_load)
        }
        return <- t
    }
    let shards <- gguf_shard_paths(path)
    if (length(shards) > 1) {
        to_log(LOG_INFO, "dasLLAMA: split gguf - {length(shards)} shards\n")
        var bases : array<void?>
        var sizes : array<int64>
        gguf_map_shards(shards, 0, bases, sizes) {
            // fault the source in AHEAD of the parallel transcode (in-loop faults serialize lanes)
            if (g_env_engine.prefetch && !source_release()) {
                var pf_mb = 0l
                for (bi in range(length(bases))) {
                    if (unsafe(prefetch_map(bases[bi], uint64(sizes[bi])))) {
                        pf_mb += sizes[bi] >> 20l
                    }
                }
                if (pf_mb > 0l) {
                    to_log(LOG_INFO, "dasLLAMA: source prefetch armed ({pf_mb} MB across {length(shards)} shards)\n")
                }
            }
            var m <- parse_gguf_meta_shards(bases, sizes)
            unsafe {
                load_gguf_parsed(t, m, temp_array(reinterpret<uint8?>(bases[0]), sizes[0], type<uint8>), mode, ts_load)
            }
            delete m
        }
        bases |> clear()   // borrowed mapping bases — clear so delete frees only the buffer
        delete bases
        delete sizes
        return <- t
    }
    let f = fopen(path, "rb")
    if (f == null) {
        panic("dasLLAMA: cannot open gguf '{path}'")
    }
    fmap(f) $(var bytes : array<uint8>#) {
        let base = gguf_source_begin(bytes)
        var inscope m <- parse_gguf_meta(bytes)
        load_gguf_parsed(t, m, bytes, mode, ts_load)
        gguf_release_disarm(base)
    }
    fclose(f)
    return <- t
}

//! `n` MXFP4 elements of tensor `name`, from its element `src`, into the native planes at element `off`: the nibble plane
//! `MX4_QB` bytes a 32-block, the E8M0 plane `MX4_SB`; under a streaming plan the job is recorded and the fill writes it
def private mx4_transcode_at(m : GGUFMeta; bytes : array<uint8> | #; name : string; var t : Model; off, n : int64; src : int64 = 0l) {
    if (g_fill_plan_mode) {
        g_fill_plan |> push(FillJob(name = name, woff = off, n = n, src_off = src, fmt = KqFmt.mx4, kdim = fill_job_kdim(m, name)))
        return
    }
    let blk = off / KQ_B32_ELEMS
    gguf_transcode_mx4(m, bytes, name, t.mxq, t.mxs, blk * MX4_QB, blk * MX4_SB, n, src)
}

let NGRAM_TOUCH_STRIDE = 4096l   //! the page touch's step: no supported system's page is smaller

let MAPPED_TOUCH_CHUNK = 268_435_456l   //! the span one job reads ahead and touches

//! the most jobs a table's chunks ride, `DASLLAMA_NGRAM_TOUCH_JOBS` and at least one; logged, since the knob moves it
def private ngram_touch_jobs() : int {
    let jobs = max(g_env_engine.ngram_touch_jobs, 1)
    to_log(LOG_INFO, "dasLLAMA: the PLE n-gram table's page touch rides up to {jobs} job(s) (DASLLAMA_NGRAM_TOUCH_JOBS={g_env_engine.ngram_touch_jobs}, at least 1; unset rides the default)\n")
    return jobs
}

//! Reads one byte of every page of a MAPPED n-gram table, so the table's pages stand in the process's working set.
[arch(at="../ARCHITECTURE_ENGINE_MEMORY.md#ngram-page-touch")]
def touch_ngram_table(base : void?; nb : int64; read_ahead : bool) {
    return if (nb <= 0l)
    let ts = ref_time_ticks()
    let sum = touch_mapped_span(base, nb, MAPPED_TOUCH_CHUNK, ngram_touch_jobs(), read_ahead)
    to_log(LOG_INFO, "dasLLAMA: PLE n-gram table's pages touched into the working set, {(nb + NGRAM_TOUCH_STRIDE - 1l) / NGRAM_TOUCH_STRIDE} steps in {get_time_usec(ts) / 1000} ms (byte sum {sum})\n")
}

var private g_token_table_touched_bytes = 0l

//! the token-table bytes `touch_token_table` has touched since the process began
def token_table_touched_bytes() : int64 => g_token_table_touched_bytes

//! Reads one byte of every page of the mapped planes `quants` and `scales`; returns the bytes' sum
[arch(at="../ARCHITECTURE_ENGINE_MEMORY.md#token-table-page-touch")]
def touch_token_table(quants, scales : array<uint8>; read_ahead : bool) : uint {
    let ts = ref_time_ticks()
    let jobs = max(g_env_engine.ngram_touch_jobs, 1)
    var sum = 0u
    var nb = 0l
    unsafe {
        if (!empty(quants)) {
            sum += touch_mapped_span(addr<void?>(quants[0]), long_length(quants), MAPPED_TOUCH_CHUNK, jobs, read_ahead)
            nb += long_length(quants)
        }
        if (!empty(scales)) {
            sum += touch_mapped_span(addr<void?>(scales[0]), long_length(scales), MAPPED_TOUCH_CHUNK, jobs, read_ahead)
            nb += long_length(scales)
        }
    }
    g_token_table_touched_bytes += nb
    if (nb > 0l) {
        to_log(LOG_INFO, "dasLLAMA: the token table's pages touched into the working set, {nb >> 20l} MB in {get_time_usec(ts) / 1000} ms (byte sum {sum})\n")
    }
    return sum
}

let NGRAM_STREAM_GROUP = 2_147_483_648l   //! the span of a mapped n-gram table a streamed save hands on at a time

var private g_ngram_ahead_jobs = 0l

//! the groups a streamed n-gram table's jobs were asked to read ahead, since the process began
def ngram_stream_ahead_jobs() : int64 => g_ngram_ahead_jobs

[arch(at="../ARCHITECTURE_ENGINE_MEMORY.md#ngram-page-touch")]
def stream_ngram_table(base : void?; nb : int64; read_ahead : bool; sink : block<(p : void?; nbytes : int64) : void>) {
    stream_ngram_groups(base, nb, NGRAM_STREAM_GROUP, read_ahead, sink)
}

//! `stream_ngram_table` at groups of `group` bytes
def stream_ngram_groups(base : void?; nb, group : int64; read_ahead : bool; sink : block<(p : void?; nbytes : int64) : void>) {
    let ahead = read_ahead && map_jobs_on()
    let jobs = ngram_touch_jobs()
    var at = 0l
    while (at < nb) {
        let len = min(group, nb - at)
        let next_len = min(group, nb - at - len)
        unsafe {
            let p = reinterpret<void?>(reinterpret<uint8?>(base) + at)
            if (ahead && next_len > 0l) {
                let pn = reinterpret<void?>(reinterpret<uint8?>(base) + (at + len))
                with_wait_group() $(wg) {
                    map_range_job(wg, pn, next_len)
                    g_ngram_ahead_jobs++
                    touch_mapped_span(p, len, MAPPED_TOUCH_CHUNK, jobs, read_ahead)
                    invoke(sink, p, len)
                }
            } else {
                touch_mapped_span(p, len, MAPPED_TOUCH_CHUNK, jobs, read_ahead)
                invoke(sink, p, len)
            }
        }
        at += len
    }
}

//! `chunk` is a whole number of touch steps, `max_jobs` the most jobs the chunks ride; returns the bytes' sum
def touch_mapped_span(base : void?; nb, chunk : int64; max_jobs : int; read_ahead : bool) : uint {
    let nch = int((nb + chunk - 1l) / chunk)
    let jobs = is_job_que_available() ? min(nch, max_jobs) : 1
    var sums : array<uint>   // summed and returned, so the loops' reads stay live
    sums |> reserve(nch)
    sums |> resize_no_init(nch)
    unsafe {
        let sp = reinterpret<uint8?>(base)
        var psum = addr(sums[0])
        maybe_parallel_for(0, nch, jobs) $(cb, ce) {
            unsafe {
                for (c in range(cb, ce)) {
                    let at = int64(c) * chunk
                    let len = min(chunk, nb - at)
                    if (read_ahead) {
                        prefetch_map(reinterpret<void?>(sp + at), uint64(len))
                    }
                    var s = 0u
                    var i = 0l
                    while (i < len) {
                        s += uint(*(sp + (at + i)))
                        i += NGRAM_TOUCH_STRIDE
                    }
                    psum[c] = s
                }
            }
        }
    }
    var sum = 0u
    for (s in sums) {
        sum += s
    }
    delete sums
    return sum
}

//! the snapshot's sharded n-gram table `m.tensors[ti]` as `t.ngram_tab`: a view over its bytes in a mapping of its file the
//! model holds for its life (`ngram_map`, closed by the finalizer) - no copy - read ahead at map, since the gather's rows are
//! random pages of it
def map_ngram_table(var t : Model; m : GGUFMeta; ti : int) {
    let rows = m.ngram_shard_rows
    if (rows <= 0l || t.ngram_rows % rows != 0l || empty(m.ngram_path)) {
        panic("dasLLAMA: the sharded n-gram table names no file or {rows} rows a shard over its {t.ngram_rows} rows")
    }
    var msize = 0ul
    var base : void?
    unsafe {
        base = fmap_open(m.ngram_path, addr(msize))
    }
    let off = m.shard_data_off[m.tensors[ti].shard] + m.tensors[ti].offset
    let nbytes = ggml_type_bytes(t.ngram_type, m.tensors[ti].n_elem)
    if (base == null || off + nbytes > int64(msize)) {
        if (base != null) {
            unsafe(fmap_close(base, msize))
        }
        panic("dasLLAMA: cannot map the n-gram table's {nbytes >> 20l} MB at {off} of '{m.ngram_path}'")
    }
    t.ngram_map = base
    t.ngram_map_bytes = msize
    t.ngram_shard_rows = rows
    var tab : void?
    unsafe {
        tab = reinterpret<void?>(reinterpret<uint8?>(base) + off)
        _builtin_make_temp_array_i64(t.ngram_tab, tab, nbytes)
    }
    to_log(LOG_INFO, "dasLLAMA: PLE n-gram table {t.ngram_rows} rows x {t.config.ple_head_dim} in {t.ngram_rows / rows} row shards, {nbytes >> 20l} MB mapped in place\n")
    touch_ngram_table(tab, nbytes, true)
}

//! the first hyper-connection-carrier plane this load cannot serve, named; "" when it serves every one: off the `native` q8
//! rail (no plane tags) the mixers and the n-gram projections ride q8 planes, which an affine triplet never converts to; on it
//! each rides its tag's planes. The n-gram table must be a tensor either way
def hc_planes_unserved(m : GGUFMeta; native : bool) : string {
    var names <- [hc_down_src(m, "blk.0.hc_attn_").name, "output_hc_down.weight"]
    var ple = false
    for (tn in m.tensors) {
        if (tn.name |> ends_with(".ple_key.weight")) {
            names |> push(tn.name)
            ple = true
            break
        }
    }
    for (name in names) {
        let gt = gguf_tensor_type(m, name)
        return "'{name}' is {ggml_type_name(gt)}: off the native q8 rail the hyper-connection mixers and the n-gram projections serve on q8 planes only" if (!native && mlx_affine_bits(gt) > 0l)
    }
    return ple && gguf_find_tensor(m, "per_layer_token_embd.weight") < 0 ? "the n-gram table per_layer_token_embd.weight is missing" : ""
}

[arch(at = "../ARCHITECTURE_ENGINE.md#qsa")]
def private qsa_one_ratio(ratios : array<int64>; top_k : int64; arch : string) : int64 {
    var ratio = 0l
    for (r in ratios) {
        if (r > 0l && ratio > 0l && r != ratio) {
            panic("dasLLAMA: {arch}.attention.compress_ratios holds {ratio} and {r} - the indexer reads one block size")
        }
        ratio = max(ratio, r)
    }
    if (ratio > 0l && top_k % ratio != 0l) {
        panic("dasLLAMA: {arch}.attention.compress_ratios' {ratio} does not divide the indexer's budget {top_k}")
    }
    return ratio
}

// The load once metadata is parsed and the byte view carrying the KVs (shard 0 for splits) is
// mapped — config, vocab, plane sizing, tensor reads/transcodes, repack, wscale.
[arch(at="../ARCHITECTURE_ENGINE_FORMATS.md#kq-token-table"), mint_only(root = true, description = "this mints the CPU image off a parsed gguf")]
def private load_gguf_parsed(var t : Model; m : GGUFMeta; bytes : array<uint8> | #; var mode : QuantMode; ts_load : int64) {   // nolint:STYLE037,STYLE038 — the load pipeline: ordered phases over one shared cursor; splitting it needs its own pass
    var ts_stage = ref_time_ticks()
    gguf_decline_unread_types(m)
    {
        let arch = gguf_str(m, bytes, "general.architecture")
        resolve_arch(t, arch)   // registry lookup: apply config flags + bind the arch's block kernels
        t.config.rope_neox ||= m.hf_rope_halves
        if (gguf_has(m, "tokenizer.chat_template")) {
            t.chat_template_str = gguf_str(m, bytes, "tokenizer.chat_template")
        }
        // GGUF uses the architecture name as the metadata key prefix (llama.*, qwen2.*, gemma2.*, ...)
        let dim = gguf_int(m, bytes, "{arch}.embedding_length")
        //! an in-file head's block_count includes the draft block(s), a split head's does not - `layers` is the TRUNK count every per-layer walk uses
        let nextn_in = gguf_has(m, "{arch}.nextn_predict_layers") ? gguf_int(m, bytes, "{arch}.nextn_predict_layers") : 0l
        let nextn = m.nextn_sidecar > 0l ? m.nextn_sidecar : nextn_in
        if (nextn < 0l || nextn > 1l) {
            panic("dasLLAMA: nextn_predict_layers = {nextn} not supported (single NextN head only)")
        }
        if (m.nextn_sidecar > 0l) {
            to_log(LOG_INFO, "dasLLAMA: NextN draft head attached from a split head shard\n")
        }
        if (nextn > 0l && g_env_engine.mtp_chain_min_p != 0.0) {
            to_log(LOG_INFO, "dasLLAMA: DASLLAMA_MTP_CHAIN_MIN_P={g_env_engine.mtp_chain_min_p} - a round of several drafts stops drafting at the first draft the head holds under it\n")
        }
        let layers = gguf_int(m, bytes, "{arch}.block_count") - nextn_in
        if (layers < 1l) {   // fail closed on a malformed file before "blk.-1..." confusion downstream
            panic("dasLLAMA: {arch}.block_count = {layers + nextn_in} with nextn_predict_layers = {nextn_in} leaves no trunk layers")
        }
        t.config.n_layer_nextn = nextn
        t.config.nextn_h_pre_norm = nextn > 0l && gguf_int_or(m, bytes, "{arch}.nextn_hidden_pre_norm", 0l) != 0l
        //! an embedding model names its pooling (Qwen3-Embedding: last); a chat model used as an embedder keeps the mean
        t.config.pooling = gguf_int_or(m, bytes, "{arch}.pooling_type", POOLING_MEAN)
        let embeds = mode == QuantMode.q8 && gguf_int_or(m, bytes, "{arch}.pooling_type", POOLING_NONE) != POOLING_NONE
        // FFN width: a scalar for uniform arches, or a per-layer array (gemma-4 E2B: the elastic
        // MatFormer sub-model, 6144 for layers 0-14 then 12288). ffn_w holds the per-layer widths;
        // hidden_dim is the MAX (scratch sizing). Set before layout_offsets so the offsets vary per layer.
        var hidden = 0l
        if (gguf_is_array(m, "{arch}.feed_forward_length")) {
            t.ffn_w <- gguf_int_array(m, bytes, "{arch}.feed_forward_length")
            if (long_length(t.ffn_w) != layers) {
                panic("dasLLAMA: feed_forward_length array has {long_length(t.ffn_w)} entries, expected {layers}")
            }
            for (w in t.ffn_w) { hidden = max(hidden, w) }
        } elif (gguf_has(m, "{arch}.feed_forward_length")) {
            hidden = gguf_int(m, bytes, "{arch}.feed_forward_length")
        } elif (!t.config.moe) {
            // pure-MoE files (qwen35moe) drop the key — every FFN is router + experts; a dense
            // arch without it is a broken file
            panic("dasLLAMA: {arch}.feed_forward_length missing")
        }
        let n_heads = gguf_int(m, bytes, "{arch}.attention.head_count")
        let seq_len = gguf_int(m, bytes, "{arch}.context_length")
        // vocab from the token-embedding tensor: rows = vocab, cols = dim
        let temb = gguf_find_tensor(m, "token_embd.weight")
        if (temb < 0) {
            panic("dasLLAMA: token_embd.weight missing")
        }
        let vocab = m.tensors[temb].n_elem / dim
        t.config.dim = dim
        t.config.hidden_dim = hidden
        t.config.n_layers = layers
        t.config.n_heads = n_heads
        t.config.vocab_size = vocab
        t.config.seq_len = seq_len
        // head_size from metadata key_length when present (Gemma2: 256, != dim/n_heads=288);
        // kv_dim = n_kv_heads * head_size. Both reduce to the llama formulas when head_size = dim/n_heads.
        t.config.head_size = (gguf_has(m, "{arch}.attention.key_length")
            ? gguf_int(m, bytes, "{arch}.attention.key_length")
            : dim / n_heads)
        // Gemma scales the embedding by sqrt(dim); configure can't (dim unknown there)
        if (t.config.embed_scale_sqrt_dim) {
            t.config.embed_scale = sqrt(float(dim))
        }
        // sliding-window span + per-layer pattern from metadata, for arches that opted in via
        // configure (Gemma2/3 alternating; gemma4 an explicit per-layer bool array -> swa_mask).
        // Resolved BEFORE the kv-head classes below, which key off layer_is_sliding.
        if (t.config.sliding_window > 0l) {
            if (gguf_has(m, "{arch}.attention.sliding_window")) {
                t.config.sliding_window = gguf_int(m, bytes, "{arch}.attention.sliding_window")
            }
            if (gguf_is_array(m, "{arch}.attention.sliding_window_pattern")) {
                if (layers > 64l) {
                    panic("dasLLAMA: per-layer sliding_window_pattern needs n_layers <= 64 (got {layers})")
                }
                let pat <- gguf_int_array(m, bytes, "{arch}.attention.sliding_window_pattern")
                for (l in range64(layers)) {
                    if (pat[l] != 0l) {
                        t.config.swa_mask |= 1ul << uint64(l)
                    }
                }
            } elif (gguf_has(m, "{arch}.attention.sliding_window_pattern")) {
                t.config.swa_pattern = gguf_int(m, bytes, "{arch}.attention.sliding_window_pattern")
            }
        }
        // qwen35 hybrid: the per-layer recurrent (Gated-DeltaNet) mask + ssm geometry. Mask from the
        // explicit bool array when present, else every layer except each full_attention_interval-th.
        // Parsed BEFORE the kv-head classes below, whose walk skips recurrent layers.
        if (t.config.hybrid_deltanet) {
            if (layers > 64l) {
                panic("dasLLAMA: the hybrid recurrent-layer mask needs n_layers <= 64 (got {layers})")
            }
            if (gguf_is_array(m, "{arch}.attention.recurrent_layers")) {
                let rl <- gguf_int_array(m, bytes, "{arch}.attention.recurrent_layers")
                //! a file with its draft head inside lists the head's block too
                if (long_length(rl) != layers && long_length(rl) != layers + nextn_in) {
                    panic("dasLLAMA: recurrent_layers array has {long_length(rl)} entries, expected {layers}")
                }
                for (l in range64(layers)) {
                    if (rl[l] != 0l) {
                        t.config.recr_mask |= 1ul << uint64(l)
                    }
                }
            } else {
                let interval = (gguf_has(m, "{arch}.full_attention_interval")
                    ? gguf_int(m, bytes, "{arch}.full_attention_interval") : 4l)
                if (interval <= 0l) {
                    panic("dasLLAMA: full_attention_interval must be positive (got {interval})")
                }
                for (l in range64(layers)) {
                    if ((l + 1l) % interval != 0l) {
                        t.config.recr_mask |= 1ul << uint64(l)
                    }
                }
            }
            t.config.ssm_d_conv = gguf_int(m, bytes, "{arch}.ssm.conv_kernel")
            t.config.ssm_d_state = gguf_int(m, bytes, "{arch}.ssm.state_size")
            t.config.ssm_n_group = gguf_int(m, bytes, "{arch}.ssm.group_count")
            t.config.ssm_dt_rank = gguf_int(m, bytes, "{arch}.ssm.time_step_rank")
            t.config.ssm_d_inner = gguf_int(m, bytes, "{arch}.ssm.inner_size")
            if (t.config.ssm_d_inner != t.config.ssm_dt_rank * t.config.ssm_d_state) {
                panic("dasLLAMA: deltanet inner_size {t.config.ssm_d_inner} != time_step_rank {t.config.ssm_dt_rank} * state_size {t.config.ssm_d_state}")
            }
            if (t.config.ssm_d_state <= 0l || t.config.ssm_n_group <= 0l || t.config.ssm_dt_rank <= 0l
                    || t.config.ssm_d_conv < 2l || t.config.ssm_dt_rank % t.config.ssm_n_group != 0l) {
                panic("dasLLAMA: unsupported deltanet geometry (conv_kernel {t.config.ssm_d_conv}, state {t.config.ssm_d_state}, v-heads {t.config.ssm_dt_rank}, k-heads {t.config.ssm_n_group})")
            }
            if (dn_conv_dim(t.config) % 4l != 0l) {   // the batched conv reads float4 rows (validate-at-load, kv_validate_q8 precedent)
                panic("dasLLAMA: deltanet conv_dim {dn_conv_dim(t.config)} must be a multiple of 4")
            }
        }
        // qwen4exp: the hyper-connection geometry, the n-gram PLE hash constants (Model arrays - a
        // Config travels by value) and the QSA indexer geometry
        if (t.config.hyper_conn) {
            t.config.hc_count = gguf_int(m, bytes, "{arch}.hyper_connection.count")
            t.config.kv_trained_nvfp4 = (kv_trained_nvfp4_name(gguf_str_or(m, bytes, "general.name", ""))
                || kv_trained_nvfp4_name(gguf_str_or(m, bytes, "general.base_model.0.name", "")))
            t.config.hc_low_rank = gguf_int(m, bytes, "{arch}.hyper_connection.low_rank")
            if (t.config.hc_count < 2l || t.config.hc_low_rank <= 0l || t.config.hc_low_rank % 32l != 0l) {
                panic("dasLLAMA: unsupported hyper-connection geometry (count {t.config.hc_count}, low_rank {t.config.hc_low_rank} - the low rank rides the q8 GEMV, a multiple of 32)")
            }
            let unserved = hc_planes_unserved(m, t.quant == QuantMode.q8)
            if (!empty(unserved)) {
                panic("dasLLAMA: {unserved} - the load declines before it reads a weight")
            }
            if (gguf_has(m, "{arch}.attention.indexer.head_count")) {
                t.config.indexer_n_head = gguf_int(m, bytes, "{arch}.attention.indexer.head_count")
                t.config.indexer_head_size = gguf_int(m, bytes, "{arch}.attention.indexer.key_length")
                t.config.indexer_top_k = gguf_int(m, bytes, "{arch}.attention.indexer.top_k")
                if (t.config.indexer_n_head <= 0l || t.config.indexer_head_size <= 0l || t.config.indexer_top_k <= 0l) {
                    panic("dasLLAMA: bad QSA indexer geometry (heads {t.config.indexer_n_head}, key {t.config.indexer_head_size}, top_k {t.config.indexer_top_k})")
                }
                if (gguf_is_array(m, "{arch}.attention.compress_ratios")) {
                    t.qsa_ratio <- gguf_int_array(m, bytes, "{arch}.attention.compress_ratios")
                    if (long_length(t.qsa_ratio) < layers) {
                        panic("dasLLAMA: {arch}.attention.compress_ratios has {long_length(t.qsa_ratio)} entries, expected {layers}")
                    }
                    t.config.indexer_ratio = qsa_one_ratio(t.qsa_ratio, t.config.indexer_top_k, arch)
                }
            }
        }
        if (t.config.ple_ngram && gguf_is_array(m, "{arch}.ple.layers")) {
            let pl <- gguf_int_array(m, bytes, "{arch}.ple.layers")
            if (length(pl) != 1) {
                panic("dasLLAMA: {arch}.ple.layers lists {length(pl)} layers - one PLE layer is supported")
            }
            t.config.ple_layer = pl[0]
            if (t.config.ple_layer < 0l || t.config.ple_layer >= layers || !layer_is_recurrent(t.config, t.config.ple_layer)) {
                panic("dasLLAMA: PLE layer {t.config.ple_layer} is not a recurrent layer of the {layers}-layer trunk")
            }
            t.config.ple_ngram_size = gguf_int(m, bytes, "{arch}.ple.ngram_size")
            t.config.ple_heads_per_ngram = gguf_int(m, bytes, "{arch}.ple.heads_per_ngram")
            t.config.ple_conv_kernel = gguf_int(m, bytes, "{arch}.ple.conv_kernel")
            t.config.ple_eos_token = gguf_int(m, bytes, "{arch}.ple.eos_token_id")
            t.config.ple_image_token = gguf_has(m, "{arch}.ple.image_token_id") ? gguf_int(m, bytes, "{arch}.ple.image_token_id") : 0l
            t.config.ple_head_dim = gguf_int(m, bytes, "{arch}.embedding_length_per_layer_input")
            if (t.config.ple_ngram_size < 2l || t.config.ple_ngram_size > 8l || t.config.ple_heads_per_ngram <= 0l
                    || t.config.ple_conv_kernel <= 0l || t.config.ple_head_dim <= 0l
                    || ple_in_dim(t.config) % 32l != 0l) {   //! the gathered row feeds a q8 requant: whole blocks; a head's own width is the table's row decoder's concern
                panic("dasLLAMA: unsupported PLE n-gram geometry (ngram {t.config.ple_ngram_size}, heads/ngram {t.config.ple_heads_per_ngram}, head dim {t.config.ple_head_dim}, conv {t.config.ple_conv_kernel})")
            }
            let nheads = ple_n_heads(t.config)
            let mult <- gguf_int_array(m, bytes, "{arch}.ple.layer_multipliers")
            t.ple_head_off <- gguf_int_array(m, bytes, "{arch}.ple.head_offsets")
            t.ple_head_vocab <- gguf_int_array(m, bytes, "{arch}.ple.head_vocab_sizes")
            if (long_length(mult) < t.config.ple_ngram_size || long_length(t.ple_head_off) < nheads || long_length(t.ple_head_vocab) < nheads) {
                panic("dasLLAMA: the PLE hash constants are shorter than the n-gram size / head count ({long_length(mult)} multipliers, {long_length(t.ple_head_off)} offsets, {long_length(t.ple_head_vocab)} vocab sizes)")
            }
            t.ple_mult |> resize(length(mult))
            for (i, v in count(), mult) {
                t.ple_mult[i] = uint64(v)
            }
            for (h in range64(nheads)) {
                if (t.ple_head_vocab[h] <= 0l || t.ple_head_off[h] < 0l) {
                    panic("dasLLAMA: PLE head {h} has an empty row range")
                }
            }
        }
        // MTP/NextN consistency (arch-agnostic — qwen35 hybrids AND glm4moe carry draft blocks):
        // the metadata and the tensor directory must agree, and an MTP-only sidecar (trunk
        // stripped) is not loadable standalone
        if (t.config.n_layer_nextn > 0l) {
            if (gguf_find_tensor(m, "blk.{layers}.nextn.eh_proj.weight") < 0) {
                panic("dasLLAMA: nextn_predict_layers = {t.config.n_layer_nextn} but blk.{layers}.nextn.eh_proj.weight is missing")
            }
            if (gguf_find_tensor(m, t.config.hyper_conn ? "blk.0.hc_attn_norm.weight" : "blk.0.attn_norm.weight") < 0) {
                panic("dasLLAMA: MTP-only sidecar GGUF (no trunk tensors) is not supported - use the full -MTP file")
            }
            // glm4moe's MTP shares the trunk's embedding and classifier with the draft head, and the
            // GGUF materializes copies of both — so draft through the TRUNK's tables and skip them.
            // A shape disagreement means it is NOT that sharing, so fail closed.
            let nemb = gguf_find_tensor(m, "blk.{layers}.nextn.embed_tokens.weight")
            let nhead = gguf_find_tensor(m, "blk.{layers}.nextn.shared_head_head.weight")
            if ((nemb >= 0 && m.tensors[nemb].n_elem != vocab * dim)
                    || (nhead >= 0 && m.tensors[nhead].n_elem != vocab * dim)) {
                to_log(LOG_WARNING, "dasLLAMA: NextN embed_tokens/shared_head_head are not the trunk's shape - MTP draft head disabled\n")
                t.config.n_layer_nextn = 0l
            }
        } elif (gguf_find_tensor(m, "blk.{layers}.nextn.eh_proj.weight") >= 0
                || gguf_find_tensor(m, "blk.{layers - 1l}.nextn.eh_proj.weight") >= 0) {
            // the second probe catches a malformed file whose block_count already counts the
            // draft block — its nextn tensors sit one below the first probe's index
            panic("dasLLAMA: file ships NextN tensors but no nextn_predict_layers key - refusing to guess")
        }
        t.nextn_ask = nextn_head_()
        if (t.config.n_layer_nextn > 0l && !t.nextn_ask) {
            to_log(LOG_INFO, "dasLLAMA: the NextN draft head is left out of the load ({NEXTN_OFF_ASK}): the trunk serves plain decode\n")
            t.config.n_layer_nextn = 0l
        }
        // KV-head count: scalar (uniform), or gemma4's per-layer array — which must collapse to the
        // TWO layer classes (one value on sliding layers, one on global) the engine models
        if (gguf_is_array(m, "{arch}.attention.head_count_kv")) {
            let kvh <- gguf_int_array(m, bytes, "{arch}.attention.head_count_kv")
            var full_v = -1l
            var swa_v = -1l
            for (l in range64(layers)) {
                if (layer_is_recurrent(t.config, l)) {  // deltanet layers have no KV heads (0 or absent)
                    continue
                }
                if (layer_is_sliding(t.config, l)) {
                    if (swa_v < 0l) {
                        swa_v = kvh[l]
                    } elif (swa_v != kvh[l]) {
                        panic("dasLLAMA: per-layer head_count_kv beyond two sliding/global classes is not supported")
                    }
                } elif (full_v < 0l) {
                    full_v = kvh[l]
                } elif (full_v != kvh[l]) {
                    panic("dasLLAMA: per-layer head_count_kv beyond two sliding/global classes is not supported")
                }
            }
            t.config.n_kv_heads = full_v >= 0l ? full_v : swa_v
            if (swa_v >= 0l && swa_v != t.config.n_kv_heads) {
                t.config.n_kv_heads_swa = swa_v
            }
        } else {
            t.config.n_kv_heads = gguf_int(m, bytes, "{arch}.attention.head_count_kv")
        }
        // sliding layers' head size (gemma4: 256 vs the global 512); K and V widths must agree
        if (gguf_has(m, "{arch}.attention.key_length_swa")) {
            let hs_swa = gguf_int(m, bytes, "{arch}.attention.key_length_swa")
            if (gguf_has(m, "{arch}.attention.value_length_swa")
                    && gguf_int(m, bytes, "{arch}.attention.value_length_swa") != hs_swa) {
                panic("dasLLAMA: key_length_swa != value_length_swa is not supported")
            }
            if (hs_swa != t.config.head_size) {
                t.config.head_size_swa = hs_swa
            }
        }
        t.config.kv_dim = t.config.n_kv_heads * t.config.head_size
        // the engine ropes over the full head unless the arch opted into partial rotary (qwen35:
        // rotate the first rope_dim of head_size dims; text-only M-RoPE sections degenerate to
        // this, see the qwen3vl precedent) — anything else refuses instead of mis-running
        if (gguf_has(m, "{arch}.rope.dimension_count")
                && gguf_int(m, bytes, "{arch}.rope.dimension_count") != t.config.head_size) {
            if (t.config.partial_rope) {
                t.config.rope_dim = gguf_int(m, bytes, "{arch}.rope.dimension_count")
                if (t.config.rope_dim <= 0l || t.config.rope_dim % 2l != 0l || t.config.rope_dim > t.config.head_size) {
                    panic("dasLLAMA: bad partial rotary width {t.config.rope_dim} (head_size {t.config.head_size})")
                }
                if (!t.config.rope_neox) {   // only the NEOX _part leaves exist (qwen35/glm4moe are NEOX)
                    panic("dasLLAMA: partial rotary is only supported with NEOX rope")
                }
            } else {
                panic("dasLLAMA: partial rotary (rope.dimension_count != head_size) is not supported")
            }
        }
        if (gguf_has(m, "{arch}.rope.dimension_count_swa")) {
            let swa_hs = t.config.head_size_swa > 0l ? t.config.head_size_swa : t.config.head_size
            if (gguf_int(m, bytes, "{arch}.rope.dimension_count_swa") != swa_hs) {
                panic("dasLLAMA: partial rotary (rope.dimension_count_swa != the sliding head size) is not supported")
            }
        }
        // qwen3vl IMROPE sections: text-only serving stays plain NEOX (all sections read one
        // position); the sections feed image-span rope tables (build_rope_tabs_imrope)
        if (gguf_has(m, "{arch}.rope.dimension_sections")) {
            var sect <- gguf_int_array(m, bytes, "{arch}.rope.dimension_sections")
            if (length(sect) != 4) {
                panic("dasLLAMA: {arch}.rope.dimension_sections has {length(sect)} entries - expected 4 (t,h,w,e)")
            }
            t.config.rope_sections = int4(int(sect[0]), int(sect[1]), int(sect[2]), int(sect[3]))
            let span = t.config.rope_dim > 0l ? t.config.rope_dim : t.config.head_size
            let ssum = int64(t.config.rope_sections.x + t.config.rope_sections.y + t.config.rope_sections.z + t.config.rope_sections.w)
            if (2l * ssum != span) {
                panic("dasLLAMA: rope.dimension_sections sum {ssum} half-dims does not cover the {span}-dim rotary span")
            }
            delete sect
        }
        // qwen3vl deepstack: the image quantum's wide-row slice count (0 on every other arch)
        if (gguf_has(m, "{arch}.n_deepstack_layers")) {
            t.config.n_deepstack = gguf_int(m, bytes, "{arch}.n_deepstack_layers")
            if (t.config.n_deepstack < 0l || t.config.n_deepstack > 8l || t.config.n_deepstack >= layers) {
                panic("dasLLAMA: {arch}.n_deepstack_layers = {t.config.n_deepstack} - expected 0..min(8, n_layer)")
            }
        }
        // gemma-4 E-series: cross-layer KV sharing — the last N layers reuse an earlier layer's KV
        // cache (n_layer_kv_from_start = layers - shared), and their own attn_k/attn_v are dead weights
        // (skipped by layout_offsets).
        if (gguf_has(m, "{arch}.attention.shared_kv_layers")) {
            let n_shared = gguf_int(m, bytes, "{arch}.attention.shared_kv_layers")
            if (n_shared > 0l) {
                t.config.n_layer_kv_from_start = layers - n_shared
            }
        }
        // gemma-4 E-series: per-layer embeddings (PLE) — a per-(token, layer) side input mixed into
        // each layer's output. n_embd_per_layer = 0 on the dense 12B/31B (feature off). qwen4exp
        // carries the same key for its n-gram table's row width - a different rail (ple_head_dim)
        if (!t.config.ple_ngram && gguf_has(m, "{arch}.embedding_length_per_layer_input")) {
            t.config.n_embd_per_layer = gguf_int(m, bytes, "{arch}.embedding_length_per_layer_input")
        }
        // gemma4 is MoE only when the file carries experts (12B/31B dense, 26B-A4B MoE)
        if (t.config.moe_optional
                && gguf_has(m, "{arch}.expert_count") && gguf_int(m, bytes, "{arch}.expert_count") > 0l) {
            t.config.moe = true
        }
        if (t.config.moe_optional && !t.config.moe) {
            // the moe-optional arch registers ffn_is_dense = false for the shared descriptor, but
            // THIS file resolved dense (12B/31B/E-series) — its ffn IS the std dense stack
            // (+ out_scale; the E-series PLE epilogue is MetalNeed.ple, not a MoE graph)
            t.blocks.ffn_is_dense = true
        }
        if (t.config.moe) {
            // MoE geometry from metadata (qwen2moe A2.7B: 60 experts, top-4, 1408-wide experts
            // + a 5632-wide shared expert)
            if (!gguf_has(m, "{arch}.expert_count") || gguf_int(m, bytes, "{arch}.expert_count") <= 0l) {
                panic("dasLLAMA: '{arch}' is a MoE arch but the GGUF has no {arch}.expert_count")
            }
            t.config.n_expert = gguf_int(m, bytes, "{arch}.expert_count")
            t.config.n_expert_used = gguf_has(m, "{arch}.expert_used_count") ? gguf_int(m, bytes, "{arch}.expert_used_count") : 0l
            if (t.config.n_expert_used <= 0l || t.config.n_expert_used > t.config.n_expert) {
                panic("dasLLAMA: bad expert_used_count {t.config.n_expert_used} (expert_count {t.config.n_expert})")
            }
            t.config.n_ff_exp = (gguf_has(m, "{arch}.expert_feed_forward_length")
                ? gguf_int(m, bytes, "{arch}.expert_feed_forward_length")
                : hidden / t.config.n_expert_used)   // the fallback for files without the key
            if (t.config.n_ff_exp <= 0l) {   // pure-MoE files may omit feed_forward_length (hidden 0) — then the expert key is mandatory
                panic("dasLLAMA: expert_feed_forward_length missing (and no dense feed_forward_length to derive it)")
            }
            // glm4moe: the first k layers are plain dense FFN — every MoE tensor probe below keys
            // off the FIRST ROUTED layer, not blk.0 (blk.0 is dense there and would misdetect)
            if (gguf_has(m, "{arch}.leading_dense_block_count")) {
                t.config.n_layer_dense_lead = gguf_int(m, bytes, "{arch}.leading_dense_block_count")
                if (t.config.n_layer_dense_lead < 0l || t.config.n_layer_dense_lead >= layers) {
                    panic("dasLLAMA: leading_dense_block_count = {t.config.n_layer_dense_lead} leaves no routed layers ({layers} trunk layers)")
                }
            }
            let lead = t.config.n_layer_dense_lead
            // shared expert: present iff its tensors are (qwen2moe always ships one; glm4moe's is
            // UNGATED — no ffn_gate_inp_shexp — and its width is n_ff_exp x expert_shared_count)
            if (gguf_find_tensor(m, "blk.{lead}.ffn_up_shexp.weight") >= 0) {
                t.config.n_ff_shexp = (gguf_has(m, "{arch}.expert_shared_feed_forward_length")
                    ? gguf_int(m, bytes, "{arch}.expert_shared_feed_forward_length")
                    : (gguf_has(m, "{arch}.expert_shared_count")
                        ? t.config.n_ff_exp * gguf_int(m, bytes, "{arch}.expert_shared_count")
                        : hidden))
                if (t.config.n_ff_shexp <= 0l) {
                    panic("dasLLAMA: expert_shared_feed_forward_length missing (and no dense feed_forward_length to derive it)")
                }
                t.config.moe_shexp_gated = gguf_find_tensor(m, "blk.{lead}.ffn_gate_inp_shexp.weight") >= 0
            }
            if (gguf_has(m, "{arch}.expert_weights_norm")) {
                t.config.norm_topk_prob = gguf_int(m, bytes, "{arch}.expert_weights_norm") != 0l
            }
            if (gguf_has(m, "{arch}.expert_weights_scale")) {
                t.config.expert_weights_scale = gguf_f32(m, bytes, "{arch}.expert_weights_scale")
            }
            if (gguf_has(m, "{arch}.expert_gating_func")) {
                // expert_gating_func enum: 1 = softmax over the logits, 2 = sigmoid, 3 = softmax over
                // the selected top-k weights (gpt-oss hardcodes 3 in its graph — no GGUF key there,
                // so its arch configure sets the default; bailingmoe2 files carry the key)
                let gf = gguf_int(m, bytes, "{arch}.expert_gating_func")
                if (gf == 2l) {
                    t.config.moe_gate = MoeGate.sigmoid
                } elif (gf == 3l) {
                    t.config.moe_gate = MoeGate.softmax_weight
                } elif (gf != 1l) {
                    panic("dasLLAMA: unsupported expert_gating_func {gf}")
                }
            }
            // DeepSeek-V3 grouped expert routing is not modeled — refuse instead of mis-routing
            if (gguf_has(m, "{arch}.expert_group_count") && gguf_int(m, bytes, "{arch}.expert_group_count") > 1l) {
                panic("dasLLAMA: grouped expert routing (expert_group_count > 1) is not yet supported")
            }
            // DeepSeek-V3/glm4moe expert-selection bias: added to the (sigmoid) probs for the top-k
            // PICK only; the mixing weights stay unbiased
            t.config.moe_exp_probs = gguf_find_tensor(m, "blk.{lead}.exp_probs_b.bias") >= 0
            // router / per-expert biases (gpt-oss) — detected from the tensor table; the gate/up
            // pair always ships together, so probing ffn_up_exps.bias covers all three stacks
            t.config.moe_router_bias = gguf_find_tensor(m, "blk.{lead}.ffn_gate_inp.bias") >= 0
            t.config.moe_exps_bias = gguf_find_tensor(m, "blk.{lead}.ffn_up_exps.bias") >= 0
            // gemma4 family: a DENSE parallel shared expert (plain ffn_gate/up/down alongside the routed
            // experts) plus the fused gate_up stacks + sandwich norms + custom router that ride with it
            // (probed at the first ROUTED layer — a glm4moe dense-lead blk.0.ffn_gate must not trip it)
            t.config.moe_dense_shexp = gguf_find_tensor(m, "blk.{lead}.ffn_gate.weight") >= 0
        } elif (gguf_has(m, "{arch}.expert_count") && gguf_int(m, bytes, "{arch}.expert_count") > 0l) {
            panic("dasLLAMA: MoE expert blocks are not supported for arch '{arch}'")
        }
        // attention output-projection bias + per-head sink logits (gpt-oss) — tensor-detected
        t.config.attn_out_bias = gguf_find_tensor(m, "blk.0.attn_output.bias") >= 0
        t.config.attn_sinks = gguf_find_tensor(m, "blk.0.attn_sinks.weight") >= 0
        // QK-norm ships per-FILE within some families (GLM-4.5 355B carries attn_q_norm, Air
        // doesn't) — an arch that didn't opt in would silently skip the norms, so refuse instead
        if (!t.config.qk_norm && gguf_find_tensor(m, "blk.0.attn_q_norm.weight") >= 0) {
            panic("dasLLAMA: file ships attn_q_norm but arch '{arch}' does not configure qk_norm - refusing to mis-run")
        }
        // llama4-style per-position attention temperature tuning (mistral3 carries the key, shipped
        // as 0 = disabled) — no Q-scaling path here, fail closed rather than silently mis-attend
        let tskey = "{arch}.attention.temperature_scale"
        if (gguf_has(m, tskey) && gguf_f32(m, bytes, tskey) != 0.0) {
            panic("dasLLAMA: {arch}.attention.temperature_scale != 0 (attention temperature tuning) is not supported")
        }
        // RoPE base frequency (θ): default 10000, but Llama-3 uses 500000
        t.config.rope_freq_base = gguf_has(m, "{arch}.rope.freq_base") ? gguf_f32(m, bytes, "{arch}.rope.freq_base") : 10000.0
        // the file's rope.scaling keys, or the serving override in their place
        let rope_ov = rope_scaling_override()
        let sc_key = "{arch}.rope.scaling.type"
        let rope_type = !empty(rope_ov.kind) ? rope_ov.kind : (gguf_has(m, sc_key) ? gguf_str(m, bytes, sc_key) : "")
        let rope_src = empty(rope_ov.kind) ? "the file's {sc_key}" : "the DASLLAMA_ROPE_SCALING override"
        if (rope_type != "" && rope_type != "none" && rope_type != "linear" && rope_type != "yarn") {
            panic("dasLLAMA: rope scaling '{rope_type}' is not none | linear | yarn ({rope_src})")
        }
        // the Qwen families publish the recipe (factor 4 over the trained context); nobody validates it elsewhere
        if (!empty(rope_ov.kind) && rope_ov.kind != "none" && !(arch |> starts_with("qwen"))) {
            to_log(LOG_WARNING, "dasLLAMA: rope scaling {rope_type} overrides a {arch} file - no vendor publishes a YaRN recipe for this family (the Qwen cards do), so expect degraded output\n")
        }
        let fac_key = "{arch}.rope.scaling.factor"
        let rope_factor = rope_ov.scale > 0.0 ? rope_ov.scale : (gguf_has(m, fac_key) ? gguf_f32(m, bytes, fac_key) : 0.0)
        // linear RoPE position scaling (Gemma3-4B: factor 8 on global layers); YaRN folds below
        if (rope_type == "linear" && rope_factor > 0.0) {
            t.config.rope_freq_scale = 1.0 / rope_factor
        }
        // sliding layers' θ: metadata override when present, else configure's value; the 0 sentinel
        // (arch didn't set it) resolves to the global θ so per-layer selection is uniform
        if (gguf_has(m, "{arch}.rope.freq_base_swa")) {
            t.config.rope_freq_base_swa = gguf_f32(m, bytes, "{arch}.rope.freq_base_swa")
        }
        if (t.config.rope_freq_base_swa == 0.0) {
            t.config.rope_freq_base_swa = t.config.rope_freq_base
            t.config.rope_freq_scale_swa = t.config.rope_freq_scale
        }
        // RMSNorm epsilon from metadata (Llama 1e-5; Qwen2 / Gemma2 1e-6); default matches Llama
        let epskey = "{arch}.attention.layer_norm_rms_epsilon"
        t.config.norm_eps = gguf_has(m, epskey) ? gguf_f32(m, bytes, epskey) : 1.0e-5
        // per-pair RoPE divisors (head_size/2 values): Llama-3.1's
        // rope_freqs or Phi3 LongRoPE's short/long sets
        let okey = "{arch}.rope.scaling.original_context_length"
        let orig_ctx = gguf_int_or(m, bytes, okey, 0l)
        let rf_name = rope_factor_tensor(gguf_find_tensor(m, ROPE_FACTORS_SHORT) >= 0,
                                         gguf_find_tensor(m, ROPE_FACTORS_LONG) >= 0,
                                         gguf_find_tensor(m, ROPE_FREQS) >= 0, seq_len, orig_ctx)
        if (rf_name != "") {
            let nff = t.config.head_size / 2l
            t.rope_freqs |> resize(nff)
            gguf_read_tensor_f32(m, bytes, rf_name, t.rope_freqs, 0l, nff)
            let span = "{seq_len} positions over an original {orig_ctx}"
            to_log(LOG_INFO, "dasLLAMA: rope factors {rf_name} ({span})\n")
            // the _part leaves take a factor pointer, but no partial-rope model ships factors —
            // the untested combination stays fail-closed (std paths pass has_ff=false when partial)
            if (t.config.rope_dim > 0l && t.config.rope_dim != t.config.head_size) {
                panic("dasLLAMA: partial rotary combined with per-pair rope factors is not supported")
            }
        }
        // Phi3 LongRoPE magnitude factor (attn_factor) scales the rope output; absent (=1.0) elsewhere
        let mskey = "{arch}.rope.scaling.attn_factor"
        t.config.rope_mscale = gguf_has(m, mskey) ? gguf_f32(m, bytes, mskey) : 1.0
        // YaRN (gpt-oss: factor 32 over a 4096 original context; the Qwen files as the override). Folds into
        // the per-pair machinery: rope_freqs[j] = 1/eff_j over the rotated span (factors DIVIDE θ), rope_freq_scale
        // stays 1, the magnitude correction 1 + 0.1·ln(factor) lands in rope_mscale
        if (rope_type == "yarn") {
            if (!empty(t.rope_freqs)) {
                panic("dasLLAMA: YaRN combined with per-pair rope factors is not supported")
            }
            if (rope_factor <= 0.0) {
                panic("dasLLAMA: YaRN needs a scaling factor - the file carries no rope.scaling.factor; set DASLLAMA_ROPE_SCALE (llama.cpp --rope-scale)")
            }
            // yarn_log_multiplier replaces the 0.1 in the mscale correction (DeepSeek-2 lineage);
            // mistral3 files carry it as 0, where the cancel-and-reapply dance nets out to
            // the plain 1 + 0.1·ln(factor) below — any other value needs that dance, fail closed
            let lmkey = "{arch}.rope.scaling.yarn_log_multiplier"
            if (gguf_has(m, lmkey) && gguf_f32(m, bytes, lmkey) != 0.0) {
                panic("dasLLAMA: {arch} YaRN yarn_log_multiplier != 0 is not supported")
            }
            let file_orig = orig_ctx > 0l ? orig_ctx : seq_len
            let yorig = rope_ov.orig_ctx > 0l ? rope_ov.orig_ctx : file_orig
            // NTK-by-parts correction band (beta_fast/slow from the override, the metadata, or 32/1)
            let bfkey = "{arch}.rope.scaling.yarn_beta_fast"
            let bskey = "{arch}.rope.scaling.yarn_beta_slow"
            let beta_fast = rope_ov.beta_fast > 0.0 ? rope_ov.beta_fast : (gguf_has(m, bfkey) ? gguf_f32(m, bytes, bfkey) : 32.0)
            let beta_slow = rope_ov.beta_slow > 0.0 ? rope_ov.beta_slow : (gguf_has(m, bskey) ? gguf_f32(m, bytes, bskey) : 1.0)
            if (beta_fast <= 0.0 || beta_slow <= 0.0) {   // divisors inside log() — fail closed on a malformed file
                panic("dasLLAMA: YaRN beta_fast/beta_slow must be > 0 (got {beta_fast}/{beta_slow})")
            }
            let rot = t.config.rope_dim > 0l ? t.config.rope_dim : t.config.head_size
            t.rope_freqs <- yarn_rope_freqs(rot, t.config.rope_freq_base, rope_factor, beta_fast, beta_slow, yorig)
            t.config.rope_mscale *= 1.0 + 0.1 * log(rope_factor)
            to_log(LOG_INFO, "dasLLAMA: rope scaling yarn x{rope_factor} over {yorig} positions, beta {beta_fast}/{beta_slow}, {rot} rotated dims ({rope_src})\n")
        }
        // a separate output.weight means the classifier is not tied to the embeddings
        t.config.shared_weights = gguf_find_tensor(m, "output.weight") < 0
        // ssm_beta/ssm_alpha disk type routes their matmul (must precede layout_offsets): F32
        // files keep them fp32 in fblob (their matmul runs in f32); quantized files ride qblob.
        // Also before detect_kq_formats — the dn tags demote on grouped (qwen3next) files.
        if (t.config.recr_mask != 0ul) {
            var frl = 0l
            while (!layer_is_recurrent(t.config, frl)) {
                frl++
            }
            t.dn_grouped = gguf_find_tensor(m, "blk.{frl}.ssm_ba.weight") >= 0
            let ba0 = t.dn_grouped ? "blk.{frl}.ssm_ba.weight" : dn_beta_src(m, frl).name
            t.dn_ba_f32 = gguf_tensor_type(m, ba0) == GGML_TYPE_F32
        }
        // Native-MXFP4 expert stacks (gpt-oss, a gemma-4 MXFP4_MOE file): on a q8 load whose routed expert stacks are all
        // MXFP4 on disk - the gate and up stacks apart or as gemma-4's fused gate_up stack - keep them in their native nibble +
        // E8M0 planes (see Model.experts_mx4) instead of transcoding to Q8: half the resident bytes and decode traffic, exact disk bits.
        let mx4_gu = ((gguf_tensor_type(m, "blk.0.ffn_gate_exps.weight") == GGML_TYPE_MXFP4
                && gguf_tensor_type(m, "blk.0.ffn_up_exps.weight") == GGML_TYPE_MXFP4)
            || gguf_tensor_type(m, "blk.0.ffn_gate_up_exps.weight") == GGML_TYPE_MXFP4)
        t.experts_mx4 = (t.config.n_expert > 0l && mode == QuantMode.q8 && mx4_gu
            && gguf_tensor_type(m, "blk.0.ffn_down_exps.weight") == GGML_TYPE_MXFP4)
        // per-tensor K-quant format tags (no-op on an fp32 load or a file with no K-quant
        // tensors) — must precede layout_offsets, which walks the tags
        detect_kq_formats(t, m)
        let emb_type = gguf_tensor_type(m, "token_embd.weight")
        let emb_disk_q8 = emb_type == GGML_TYPE_Q8_0
        let emb_minted_q8 = !embeds && (t.config.shared_weights ? !cls_kq(t) : ggml_float_type(emb_type))
        t.emb_q8 = mode == QuantMode.q8 && (emb_disk_q8 || emb_minted_q8)
        t.cls_q8 = t.config.shared_weights && t.emb_q8 && !embeds
        if (t.emb_q8 && !emb_disk_q8) {
            to_log(LOG_INFO, "dasLLAMA load: the token table ({ggml_type_name(emb_type)}{t.cls_q8 ? ", tied" : ""}) mints as q8 rows\n")
        }
        // fp32 serving: the PLE token table is STILL pinned to its disk format
        // (detect_kq_formats runs only on the q8 rail); same superblock-alignment gate
        if (t.quant != QuantMode.q8 && has_ple(t.config)
                && (t.config.n_layers * t.config.n_embd_per_layer) % 256l == 0l) {
            t.ple_emb_fmt = kq_fmt_of(gguf_tensor_type(m, "per_layer_token_embd.weight"))
        }
        // logit soft-caps from metadata when present (gemma2: 50/30, gemma4: final 30 only);
        // configure()'s values stay as the fallback for files without the keys
        if (gguf_has(m, "{arch}.attn_logit_softcapping")) {
            t.config.attn_logit_softcap = gguf_f32(m, bytes, "{arch}.attn_logit_softcapping")
        }
        if (gguf_has(m, "{arch}.final_logit_softcapping")) {
            t.config.final_logit_softcap = gguf_f32(m, bytes, "{arch}.final_logit_softcapping")
        }
        // suppressed token ids (gemma4: the checkpoint's known-bad <image|>/<audio|>) - their
        // logits are pinned to -inf, which parity requires
        if (gguf_has(m, "tokenizer.ggml.suppress_tokens")) {
            t.suppress <- gguf_i32_array(m, bytes, "tokenizer.ggml.suppress_tokens")
        }
        // layers with no attn_v tensor reuse the pre-norm K projection as V (gemma4 global layers);
        // detected from the tensor table so layout_offsets can skip their V slot
        if (!t.config.fused_qkv) {
            for (l in range64(layers)) {
                // recurrent (deltanet) layers legitimately have no attn_v — they are NOT V-from-K
                if (gguf_find_tensor(m, "blk.{l}.attn_v.weight") < 0 && !layer_is_recurrent(t.config, l)) {
                    if (l >= 64l) {
                        panic("dasLLAMA: V-from-K layers need n_layers <= 64 (got layer {l})")
                    }
                    t.config.v_from_k_mask |= 1ul << uint64(l)
                }
            }
        }
        // per-layer output scalars (gemma4 layer_output_scale) — presence detected from the tensors
        t.config.layer_out_scale = gguf_find_tensor(m, "blk.0.layer_output_scale.weight") >= 0
        // gemma-4 E-series: keep per_layer_model_proj in its native BF16 — half the per-token
        // read; dot_bf16's widen is the exact bit shift, so the values match the fp32 expand
        t.ple_model_f16 = has_ple(t.config) && discrete_lane_mints()
        t.router_f16 = t.config.n_expert > 0l && empty(t.router_fmt) && (discrete_lane_mints() || g_stream_want_blob)
        t.ple_model_bf16 = (has_ple(t.config) && !t.ple_model_f16
            && gguf_tensor_type(m, "per_layer_model_proj.weight") == GGML_TYPE_BF16)
        let kv = t.config.kv_dim
        let qd = t.config.n_heads * t.config.head_size   // query width (== dim except Gemma2)
        // streaming covers the q8-mode load_big rails and the native-MXFP4 expert stacks; another mode disarms HERE — before
        // sizing — so the eager path proceeds with fully materialized planes and an empty job list
        if (g_fill_plan_mode && mode != QuantMode.q8) {
            to_log(LOG_INFO, "dasLLAMA: streaming plan disarmed - unstreamed rail (mode {mode}); converting eagerly\n")
            g_fill_plan_mode = false
        }
        let sz = layout_offsets(t)
        if (embeds && t.config.shared_weights && !t.cls_q8 && !cls_kq(t) && !has_ple(t.config)) {
            t.wcls_off = -1l   //! `no_output_layer`: no classifier plane, the table held once in fblob
        }
        detect_site_scales(t, m, bytes)
        // fp32 aux (embedding + norms) is always present; the big-weight storage matches `mode`
        reserve_resize(t.fblob, sz.fblob_n)
        if (sz.bf16_n > 0l) {
            t.bf16blob |> reserve(sz.bf16_n)
            t.bf16blob |> resize(sz.bf16_n)
        }
        //! streaming: big q-halves never materialize (jobs stream them to the writer); small scale halves stay in RAM. A blob
        //! mint asks its two gates HERE - offsets exist, nothing is sized or converted yet - and a refusal ends the load: the
        //! caller names the gate off `t`, and no plane is converted for a mint that cannot happen
        if (g_fill_plan_mode && g_stream_want_blob) {
            t.metal_blob = metal_model_servable(t) && blob_stream_eligible(t)
            return if (!t.metal_blob)
        }
        let stream_q = g_fill_plan_mode
        if (stream_q) {
            // the streamed save sizes each q-plane from the LAYOUT (holes included), not the job sum
            g_stream_plane_total |> clear()
            for (f in type<KqFmt>) {
                if (kq_sb(f)) {
                    let nsb = sz.kq_n[int(f)] / KQ_SB_ELEMS
                    g_stream_plane_total[kq_plane_name(f, "q")] = nsb * kq_qsb(f)
                }
            }
            g_stream_plane_total["q51q"] = (sz.q51_n / KQ_B32_ELEMS) * Q51_QB
            g_stream_plane_total["iq4nl32q"] = (sz.iq4nl32_n / KQ_B32_ELEMS) * IQ4NL32_QB
            g_stream_plane_total["q4032q"] = (sz.q4032_n / KQ_B32_ELEMS) * Q4032_QB
            g_stream_plane_total["q5032q"] = (sz.q5032_n / KQ_B32_ELEMS) * Q5032_QB
            g_stream_plane_total["q20q"] = (sz.kq_n[int(KqFmt.q20)] / KQ_B32_ELEMS) * Q20_QB
            g_stream_plane_total["q10q"] = (sz.kq_n[int(KqFmt.q10)] / KQ_B32_ELEMS) * Q10_QB
            g_stream_plane_total["mxq"] = (sz.mx_n / KQ_B32_ELEMS) * MX4_QB
            let wb = mode == QuantMode.q8 ? sz.wblob_n : 0l
            g_stream_plane_total[t.metal_blob ? "mblob" : "qblob"] = (t.metal_blob
                ? (wb / Q8_BLOCK_ELEMS) * (Q8_QPB + Q8_SPB) : wb)
        }
        for (f in type<KqFmt>) {
            if (kq_sb(f) && sz.kq_n[int(f)] > 0l) {
                let nsb = sz.kq_n[int(f)] / KQ_SB_ELEMS
                if (!stream_q) {
                    reserve_resize(t.kq[int(f)].q, nsb * kq_qsb(f))
                }
                //! the blob flavor's jobs land their scale rows straight in the Metal device form
                let sbytes = nsb * kq_ssb(f)
                reserve_resize(t.kq[int(f)].s, stream_q && t.metal_blob ? invoke(g_blob_scale_bytes, f, sbytes) : sbytes)
            }
        }
        for (f, ne in [KqFmt.q51, KqFmt.iq4nl32, KqFmt.q4032, KqFmt.q5032, KqFmt.mx4, KqFmt.mlx4, KqFmt.mlx8, KqFmt.mlx4b, KqFmt.mlx8b, KqFmt.mlx6b, KqFmt.q20, KqFmt.q10],
                [sz.q51_n, sz.iq4nl32_n, sz.q4032_n, sz.q5032_n, sz.mx_n, sz.kq_n[int(KqFmt.mlx4)], sz.kq_n[int(KqFmt.mlx8)],
                 sz.kq_n[int(KqFmt.mlx4b)], sz.kq_n[int(KqFmt.mlx8b)], sz.kq_n[int(KqFmt.mlx6b)], sz.kq_n[int(KqFmt.q20)], sz.kq_n[int(KqFmt.q10)]]) {
            continue if (ne <= 0l)
            let nb = ne / KQ_B32_ELEMS
            kq_plane_pair(t, f) $(var q : array<uint8>; var s : array<uint8>) {
                if (!stream_q) {
                    q |> reserve_resize(nb * kq_qsb(f))
                }
                s |> reserve_resize(kq_sbytes(f, nb))
            }
        }
        if (mode == QuantMode.q8) {
            if (!stream_q) {
                t.qblob |> reserve(sz.wblob_n)
                t.qblob |> resize(sz.wblob_n)
            }
            if (!t.metal_blob && stream_q && sz.wblob_n > 0l && stream_scales_f16()) {
                t.wscale_f16 = true   //! the streamed jobs land their scales as the served halfwords
                t.qscales16 |> reserve_resize(sz.wblob_n / 32l)
            } elif (!t.metal_blob) {   // blob: scales ride inside mblob, so the split plane never exists
                t.qscales |> reserve(sz.wblob_n / 32l)
                t.qscales |> resize(sz.wblob_n / 32l)
            }
        } else {
            reserve_resize(t.wblob, sz.wblob_n)
        }
        if (sz.pleq8_n > 0l) {   // fp32: the dedicated q8 plane holding ONLY the PLE table
            t.qblob |> reserve(sz.pleq8_n)
            t.qblob |> resize(sz.pleq8_n)
            t.qscales |> reserve(sz.pleq8_n / 32l)
            t.qscales |> resize(sz.pleq8_n / 32l)
        }
        // embedding + norms -> fblob (decoded to fp32 from whatever the disk type is); emb_q8 /
        // cls_kq keep the embedding out of fblob — the quantized copies transcode with the big
        // weights below
        if (!t.emb_q8 && !emb_kq(t)) {
            gguf_read_tensor_f32(m, bytes, "token_embd.weight", t.fblob, t.tok_emb_off, vocab * dim)
            conv_account(m, "token_embd.weight", "f32 token table", ConvServed.f32, KqFmt.q8, vocab * dim)
        }
        // gpt-oss names its pre-FFN norm post_attention_norm (same graph role as ffn_norm)
        let ffn_norm_name = t.config.post_attn_is_ffn_norm ? "post_attention_norm" : "ffn_norm"
        // per-layer walks below include the MTP/NextN block (index n_layers) — a trunk-shaped
        // attention layer whose norms/weights load through the standard arms
        let layers_ld = layers + t.config.n_layer_nextn
        for (l in range64(layers_ld)) {
            if (!t.config.hyper_conn) {   // the hyper-connection mixers carry the norms - no per-layer norm tensors exist
                gguf_read_tensor_f32(m, bytes, "blk.{l}.attn_norm.weight", t.fblob, t.rms_att_off + l * dim, dim)
                gguf_read_tensor_f32(m, bytes, "blk.{l}.{ffn_norm_name}.weight", t.fblob, t.rms_ffn_off + l * dim, dim)
            }
            if (t.config.pre_post_norm) {  // Gemma2: post-attn + post-FFN norms (already +1-baked in the GGUF)
                gguf_read_tensor_f32(m, bytes, "blk.{l}.post_attention_norm.weight", t.fblob, t.rms_post_att_off + l * dim, dim)
                gguf_read_tensor_f32(m, bytes, "blk.{l}.post_ffw_norm.weight", t.fblob, t.rms_post_ffn_off + l * dim, dim)
            }
            if (t.config.qk_norm && !layer_is_recurrent(t.config, l)) {  // Qwen3/gemma4: per-head Q/K norms (head_size(l) each)
                let hs = layer_head_size(t.config, l)
                gguf_read_tensor_f32(m, bytes, "blk.{l}.attn_q_norm.weight", t.fblob, t.rms_q_offs[l], hs)
                if (t.wk_offs[l] >= 0l) {   // shared-KV layers (E-series) never project/norm their own K
                    gguf_read_tensor_f32(m, bytes, "blk.{l}.attn_k_norm.weight", t.fblob, t.rms_k_offs[l], hs)
                }
            }
            if (layer_is_recurrent(t.config, l)) {  // qwen35 deltanet fp32 smalls
                let cd = dn_conv_dim(t.config)
                let nvh = t.config.ssm_dt_rank
                gguf_read_tensor_f32(m, bytes, "blk.{l}.ssm_norm.weight", t.fblob, t.dn_norm_off + l * t.config.ssm_d_state, t.config.ssm_d_state)
                if (t.dn_grouped) {  // permute v-indexed smalls grouped->tiled (see load_dn_grouped)
                    let nk = t.config.ssm_n_group
                    let nvpk = nvh / nk
                    let hv = t.config.ssm_d_inner / nvh
                    let dc = t.config.ssm_d_conv
                    let qkch = 2l * nk * t.config.ssm_d_state   // conv qk channels stay put
                    gguf_read_tensor_f32(m, bytes, "blk.{l}.ssm_conv1d.weight", t.fblob, t.dn_conv_off + l * dc * cd, qkch * dc)
                    for (g in range64(nk)) {
                        for (j in range64(nvpk)) {
                            let vg = g * nvpk + j
                            let vt = j * nk + g
                            gguf_read_tensor_f32(m, bytes, "blk.{l}.ssm_conv1d.weight", t.fblob, t.dn_conv_off + l * dc * cd + (qkch + vt * hv) * dc, hv * dc, (qkch + vg * hv) * dc)
                            gguf_read_tensor_f32(m, bytes, "blk.{l}.ssm_dt.bias", t.fblob, t.dn_dt_off + l * nvh + vt, 1l, vg)
                            gguf_read_tensor_f32(m, bytes, "blk.{l}.ssm_a", t.fblob, t.dn_a_off + l * nvh + vt, 1l, vg)
                            if (t.dn_ba_f32) {
                                gguf_read_tensor_f32(m, bytes, "blk.{l}.ssm_ba.weight", t.fblob, t.dn_betaf_off + l * dim * nvh + vt * dim, dim, (g * 2l * nvpk + j) * dim)
                                gguf_read_tensor_f32(m, bytes, "blk.{l}.ssm_ba.weight", t.fblob, t.dn_alphaf_off + l * dim * nvh + vt * dim, dim, ((g * 2l + 1l) * nvpk + j) * dim)
                            }
                        }
                    }
                } else {
                    gguf_read_tensor_f32(m, bytes, "blk.{l}.ssm_conv1d.weight", t.fblob, t.dn_conv_off + l * t.config.ssm_d_conv * cd, t.config.ssm_d_conv * cd)
                    gguf_read_tensor_f32(m, bytes, "blk.{l}.ssm_dt.bias", t.fblob, t.dn_dt_off + l * nvh, nvh)
                    gguf_read_tensor_f32(m, bytes, "blk.{l}.ssm_a", t.fblob, t.dn_a_off + l * nvh, nvh)
                    if (t.dn_ba_f32) {  // F32-on-disk beta/alpha stay fp32
                        let alpha = dn_alpha_src(m, l, dim * nvh)
                        gguf_read_tensor_f32(m, bytes, dn_beta_src(m, l).name, t.fblob, t.dn_betaf_off + l * dim * nvh, dim * nvh)
                        gguf_read_tensor_f32(m, bytes, alpha.name, t.fblob, t.dn_alphaf_off + l * dim * nvh, dim * nvh, alpha.off)
                    }
                }
            }
            if (t.config.layer_out_scale) {  // gemma4: one output scalar per layer
                gguf_read_tensor_f32(m, bytes, "blk.{l}.layer_output_scale.weight", t.fblob, t.out_scale_off + l, 1l)
            }
            if (t.config.moe_dense_shexp) {  // gemma4 MoE: custom-router scale, per-expert down scale, routed sandwich norms
                let ne = t.config.n_expert
                gguf_read_tensor_f32(m, bytes, "blk.{l}.ffn_gate_inp.scale", t.fblob, t.moe_router_scale_off + l * dim, dim)
                gguf_read_tensor_f32(m, bytes, "blk.{l}.ffn_down_exps.scale", t.fblob, t.moe_down_scale_off + l * ne, ne)
                gguf_read_tensor_f32(m, bytes, "blk.{l}.pre_ffw_norm_2.weight", t.fblob, t.rms_pre_ffn2_off + l * dim, dim)
                gguf_read_tensor_f32(m, bytes, "blk.{l}.post_ffw_norm_1.weight", t.fblob, t.rms_post_ffn1_off + l * dim, dim)
                gguf_read_tensor_f32(m, bytes, "blk.{l}.post_ffw_norm_2.weight", t.fblob, t.rms_post_ffn2_off + l * dim, dim)
            }
            if (t.config.attn_sinks) {  // gpt-oss: one sink logit per head
                gguf_read_tensor_f32(m, bytes, "blk.{l}.attn_sinks.weight", t.fblob, t.sinks_off + l * n_heads, n_heads)
            }
            if (has_ple(t.config)) {  // gemma-4 E-series: per-layer PLE output norm (fblob)
                gguf_read_tensor_f32(m, bytes, "blk.{l}.post_norm.weight", t.fblob, t.ple_post_off + l * dim, dim)
            }
        }
        if (t.config.v_norm) {  // the weightless V-norm's synthetic all-ones weight vector
            for (i in range64(max_head_size(t.config))) {
                t.fblob[t.rms_ones_off + i] = 1.0
            }
        }
        if (!t.config.hyper_conn) {   // the head mixer stands where output_norm would
            gguf_read_tensor_f32(m, bytes, "output_norm.weight", t.fblob, t.rms_final_off, dim)
        }
        if (has_ple(t.config)) {  // gemma-4 E-series PLE globals: model-proj (native bf16 when on disk) + proj-norm
            let ple = t.config.n_embd_per_layer
            if (t.ple_model_f16) {
                t.ple16blob <- gguf_read_tensor_f16_rows(m, bytes, "per_layer_model_proj.weight", ple * layers, dim)
            } elif (t.ple_model_bf16) {
                gguf_transcode_bf16(m, bytes, "per_layer_model_proj.weight", t.bf16blob, t.ple_model_off, dim * ple * layers)
            } else {
                gguf_read_tensor_f32(m, bytes, "per_layer_model_proj.weight", t.fblob, t.ple_model_off, dim * ple * layers)
            }
            gguf_read_tensor_f32(m, bytes, "per_layer_proj_norm.weight", t.fblob, t.ple_pnorm_off, ple)
        }
        to_log(LOG_INFO, "dasLLAMA: load stage meta+config+smalls: {get_time_usec(ts_stage) / 1000} ms\n")
        ts_stage = ref_time_ticks()
        // big 2D weights -> active precision. On-disk 2D weights are row-major [out x in] = our convention.
        var scratch : array<float>
        for (l in range64(layers_ld)) {
            let kv_l = layer_kv_dim(t.config, l)
            let qd_l = layer_qd(t.config, l)
            if (layer_is_recurrent(t.config, l)) {
                // qwen35 deltanet projections: fused [q;k;v] + z gate + per-v-head beta/alpha + out
                // (beta/alpha skip the big-weight path when they ship F32 — read into fblob above)
                if (t.dn_grouped) {
                    load_dn_grouped(m, bytes, t, l, dim, scratch)
                } else {
                    let cd = dn_conv_dim(t.config)
                    let gate = dn_gate_src(m, l, dim * cd)
                    load_big(m, bytes, dn_qkv_src(m, l).name, t, t.dnqkv_offs[l], dim * cd, scratch, 0l, fmt_at(t.dnqkv_fmt, l))
                    load_big(m, bytes, gate.name, t, t.dngate_offs[l], dim * t.config.ssm_d_inner, scratch, gate.off, fmt_at(t.dngate_fmt, l))
                    if (!t.dn_ba_f32) {
                        let alpha = dn_alpha_src(m, l, dim * t.config.ssm_dt_rank)
                        load_big(m, bytes, dn_beta_src(m, l).name, t, t.dnbeta_offs[l], dim * t.config.ssm_dt_rank, scratch, 0l, fmt_at(t.dnbeta_fmt, l))
                        load_big(m, bytes, alpha.name, t, t.dnalpha_offs[l], dim * t.config.ssm_dt_rank, scratch, alpha.off, fmt_at(t.dnalpha_fmt, l))
                    }
                    load_big(m, bytes, "blk.{l}.ssm_out.weight", t, t.dnout_offs[l], t.config.ssm_d_inner * dim, scratch, 0l, fmt_at(t.dnout_fmt, l))
                }
            } elif (t.config.fused_qkv) {
                // Phi3: attn_qkv rows are [q (qd) ; k (kv) ; v (kv)], ffn_up rows are [gate ; up] (hidden each).
                // src_off slices the fused tensor, preserving its Q8 blocks (no fp32 requantize); K-quant
                // slices stay superblock-aligned (offsets are dim-multiples, dim % 256 gated in detect).
                load_big(m, bytes, "blk.{l}.attn_qkv.weight", t, t.wq_offs[l], dim * qd_l, scratch, 0l, fmt_at(t.wq_fmt, l))
                load_big(m, bytes, "blk.{l}.attn_qkv.weight", t, t.wk_offs[l], dim * kv_l, scratch, dim * qd_l, fmt_at(t.wk_fmt, l))
                load_big(m, bytes, "blk.{l}.attn_qkv.weight", t, t.wv_offs[l], dim * kv_l, scratch, dim * qd_l + dim * kv_l, fmt_at(t.wv_fmt, l))
            } else {
                // q_gated (qwen35): attn_q ships 2x-wide — per head [q | gate]
                load_big(m, bytes, "blk.{l}.attn_q.weight", t, t.wq_offs[l], dim * qd_l * (t.config.q_gated ? 2l : 1l), scratch, 0l, fmt_at(t.wq_fmt, l))
                if (t.wk_offs[l] >= 0l) {   // absent on E-series shared-KV layers (reuse the source layer's K)
                    load_big(m, bytes, "blk.{l}.attn_k.weight", t, t.wk_offs[l], dim * kv_l, scratch, 0l, fmt_at(t.wk_fmt, l))
                }
                if (t.wv_offs[l] >= 0l) {   // absent on gemma4 global (V-from-K) + E-series shared-KV layers
                    load_big(m, bytes, "blk.{l}.attn_v.weight", t, t.wv_offs[l], dim * kv_l, scratch, 0l, fmt_at(t.wv_fmt, l))
                }
            }
            if (t.wo_offs[l] >= 0l) {   // absent on deltanet layers (ssm_out is their out projection)
                load_big(m, bytes, "blk.{l}.attn_output.weight", t, t.wo_offs[l], qd_l * dim, scratch, 0l, fmt_at(t.wo_fmt, l))
            }
            if (t.config.n_expert > 0l && l >= t.config.n_layer_dense_lead) {
                // MoE: the router (+ shared-expert gate vector) -> a discrete lane's halves, else fp32 in fblob; the 3D expert stacks are
                // expert-major on disk, so ONE contiguous load lands every expert's 2D matrix at its
                // we*_off + (l*n_expert + e) * (dim*n_ff_exp) slot
                let ne = t.config.n_expert
                let ege = dim * t.config.n_ff_exp
                if (router_kq(t)) {
                    load_big(m, bytes, "blk.{l}.ffn_gate_inp.weight", t, t.router_offs[l], ne * dim, scratch, 0l, fmt_at(t.router_fmt, l))
                } elif (t.router_f16) {
                    if (empty(t.router16blob)) {
                        t.router16blob |> reserve_resize(router_half_at(t.config, layers_ld))
                    }
                    gguf_read_tensor_f16_rows_into(m, bytes, "blk.{l}.ffn_gate_inp.weight", ne, dim, t.router16blob, router_half_at(t.config, l))
                } else {
                    gguf_read_tensor_f32(m, bytes, "blk.{l}.ffn_gate_inp.weight", t.fblob, t.router_off + l * ne * dim, ne * dim)
                }
                if (t.config.moe_router_bias) {
                    gguf_read_tensor_f32(m, bytes, "blk.{l}.ffn_gate_inp.bias", t.fblob, t.router_b_off + l * ne, ne)
                }
                if (t.config.moe_exp_probs) {   // DeepSeek/glm4moe selection bias (f32, one per expert)
                    gguf_read_tensor_f32(m, bytes, "blk.{l}.exp_probs_b.bias", t.fblob, t.exp_probs_off + l * ne, ne)
                }
                if (t.experts_mx4) {
                    // native MXFP4: raw nibble + scale bits straight into the planes (no dequant)
                    let mo1 = t.we1_offs[l]
                    let mo2 = t.we2_offs[l]
                    let mo3 = t.we3_offs[l]
                    if (gguf_find_tensor(m, "blk.{l}.ffn_gate_up_exps.weight") >= 0) {
                        //! gemma-4's fused stack: expert e's [gate | up] rows split into the gate and up planes, as the q8 rail splits them
                        for (e in range64(ne)) {
                            let dst = e * ege
                            let src = e * 2l * ege
                            mx4_transcode_at(m, bytes, "blk.{l}.ffn_gate_up_exps.weight", t, mo1 + dst, ege, src)
                            mx4_transcode_at(m, bytes, "blk.{l}.ffn_gate_up_exps.weight", t, mo3 + dst, ege, src + ege)
                        }
                    } else {
                        mx4_transcode_at(m, bytes, "blk.{l}.ffn_gate_exps.weight", t, mo1, ne * ege)
                        mx4_transcode_at(m, bytes, "blk.{l}.ffn_up_exps.weight", t, mo3, ne * ege)
                    }
                    mx4_transcode_at(m, bytes, "blk.{l}.ffn_down_exps.weight", t, mo2, ne * ege)
                } elif (t.config.moe_dense_shexp) {
                    // gemma4: experts ship FUSED as ffn_gate_up_exps {dim, 2*nfe, ne} — expert-major,
                    // each [2*nfe x dim] with rows [0..nfe)=gate, [nfe..2*nfe)=up. Split per expert
                    // into the separate we1(gate)/we3(up) stacks the routed GEMM seam expects.
                    for (e in range64(ne)) {
                        let dst = e * ege
                        let src = e * 2l * ege
                        load_big(m, bytes, "blk.{l}.ffn_gate_up_exps.weight", t, t.we1_offs[l] + dst, ege, scratch, src, fmt_at(t.we1_fmt, l))
                        load_big(m, bytes, "blk.{l}.ffn_gate_up_exps.weight", t, t.we3_offs[l] + dst, ege, scratch, src + ege, fmt_at(t.we3_fmt, l))
                    }
                    load_big(m, bytes, "blk.{l}.ffn_down_exps.weight", t, t.we2_offs[l], ne * ege, scratch, 0l, fmt_at(t.we2_fmt, l))
                } else {
                    load_big(m, bytes, "blk.{l}.ffn_gate_exps.weight", t, t.we1_offs[l], ne * ege, scratch, 0l, fmt_at(t.we1_fmt, l))
                    load_big(m, bytes, "blk.{l}.ffn_down_exps.weight", t, t.we2_offs[l], ne * ege, scratch, 0l, fmt_at(t.we2_fmt, l))
                    load_big(m, bytes, "blk.{l}.ffn_up_exps.weight", t, t.we3_offs[l], ne * ege, scratch, 0l, fmt_at(t.we3_fmt, l))
                }
                if (t.config.moe_exps_bias) {  // per-expert bias stacks, expert-major on disk like the weights
                    let nfe = t.config.n_ff_exp
                    gguf_read_tensor_f32(m, bytes, "blk.{l}.ffn_gate_exps.bias", t.fblob, t.web1_off + l * ne * nfe, ne * nfe)
                    gguf_read_tensor_f32(m, bytes, "blk.{l}.ffn_down_exps.bias", t.fblob, t.web2_off + l * ne * dim, ne * dim)
                    gguf_read_tensor_f32(m, bytes, "blk.{l}.ffn_up_exps.bias", t.fblob, t.web3_off + l * ne * nfe, ne * nfe)
                }
                if (t.config.n_ff_shexp > 0l) {
                    let she = dim * t.config.n_ff_shexp
                    if (t.config.moe_shexp_gated) {   // glm4moe's shared expert is ungated — no gate vector on disk
                        if (router_kq(t)) {
                            load_big(m, bytes, "blk.{l}.ffn_gate_inp_shexp.weight", t, t.router_offs[l] + ne * dim, dim, scratch, 0l, fmt_at(t.router_fmt, l))
                        } elif (t.router_f16) {
                            gguf_read_tensor_f16_rows_into(m, bytes, "blk.{l}.ffn_gate_inp_shexp.weight", 1l, dim, t.router16blob, router_half_at(t.config, l) + ne * dim)
                        } else {
                            gguf_read_tensor_f32(m, bytes, "blk.{l}.ffn_gate_inp_shexp.weight", t.fblob, t.shexp_gate_off + l * dim, dim)
                        }
                    }
                    if (shexp_plane_q8(t, l, 1)) {   //! the q8 transcode of the planes whose tags left them on q8 alone
                        load_big(m, bytes, "blk.{l}.ffn_gate_shexp.weight", t, t.wsh1_off + l * she, she, scratch, 0l, KqFmt.q8)
                    }
                    if (shexp_plane_q8(t, l, 2)) {
                        load_big(m, bytes, "blk.{l}.ffn_down_shexp.weight", t, t.wsh2_off + l * she, she, scratch, 0l, KqFmt.q8)
                    }
                    if (shexp_plane_q8(t, l, 3)) {
                        load_big(m, bytes, "blk.{l}.ffn_up_shexp.weight", t, t.wsh3_off + l * she, she, scratch, 0l, KqFmt.q8)
                    }
                    if (l < long_length(t.wshk1_offs)) {   //! the same planes again in the file's K-quant form, beside the transcode above
                        if (t.wshk1_offs[l] >= 0l) {
                            load_big(m, bytes, "blk.{l}.ffn_gate_shexp.weight", t, t.wshk1_offs[l], she, scratch, 0l, fmt_at(t.wsh1_fmt, l))
                        }
                        if (t.wshk2_offs[l] >= 0l) {
                            load_big(m, bytes, "blk.{l}.ffn_down_shexp.weight", t, t.wshk2_offs[l], she, scratch, 0l, fmt_at(t.wsh2_fmt, l))
                        }
                        if (t.wshk3_offs[l] >= 0l) {
                            load_big(m, bytes, "blk.{l}.ffn_up_shexp.weight", t, t.wshk3_offs[l], she, scratch, 0l, fmt_at(t.wsh3_fmt, l))
                        }
                    }
                }
                if (t.config.moe_dense_shexp) {  // gemma4: the DENSE parallel shared expert (plain ffn gate/up/down)
                    load_big(m, bytes, "blk.{l}.ffn_gate.weight", t, t.w1_offs[l], dim * hidden, scratch, 0l, fmt_at(t.w1_fmt, l))
                    load_big(m, bytes, "blk.{l}.ffn_up.weight", t, t.w3_offs[l], dim * hidden, scratch, 0l, fmt_at(t.w3_fmt, l))
                    load_big(m, bytes, "blk.{l}.ffn_down.weight", t, t.w2_offs[l], hidden * dim, scratch, 0l, fmt_at(t.w2_fmt, l))
                }
            } elif (t.config.fused_qkv) {
                load_big(m, bytes, "blk.{l}.ffn_up.weight", t, t.w1_offs[l], dim * hidden, scratch, 0l, fmt_at(t.w1_fmt, l))
                load_big(m, bytes, "blk.{l}.ffn_up.weight", t, t.w3_offs[l], dim * hidden, scratch, dim * hidden, fmt_at(t.w3_fmt, l))
                load_big(m, bytes, "blk.{l}.ffn_down.weight", t, t.w2_offs[l], hidden * dim, scratch, 0l, fmt_at(t.w2_fmt, l))
            } else {
                let h = layer_hidden(t, l)   // gemma-4 E2B varies this per layer
                load_big(m, bytes, "blk.{l}.ffn_gate.weight", t, t.w1_offs[l], dim * h, scratch, 0l, fmt_at(t.w1_fmt, l))
                load_big(m, bytes, "blk.{l}.ffn_up.weight", t, t.w3_offs[l], dim * h, scratch, 0l, fmt_at(t.w3_fmt, l))
                load_big(m, bytes, "blk.{l}.ffn_down.weight", t, t.w2_offs[l], h * dim, scratch, 0l, fmt_at(t.w2_fmt, l))
            }
            if (has_ple(t.config)) {  // gemma-4 E-series: per-layer PLE gate (dim->ple) + proj (ple->dim), each in its tag's planes
                let ple = t.config.n_embd_per_layer
                for (pp, name in ple_planes(t, l), ["blk.{l}.inp_gate.weight", "blk.{l}.proj.weight"]) {
                    if (pp.f32) {
                        gguf_read_tensor_f32(m, bytes, name, t.fblob, pp.off, dim * ple)
                    } else {
                        load_big(m, bytes, name, t, pp.off, dim * ple, scratch, 0l, pp.f)
                    }
                }
            }
        }
        if (t.config.n_layer_nextn > 0l) {   // MTP/NextN extras (block index n_layers = `layers`)
            load_big(m, bytes, "blk.{layers}.nextn.eh_proj.weight", t, t.mtp_ehproj_off, 2l * dim * dim, scratch, 0l, t.mtp_ehproj_fmt)
            gguf_read_tensor_f32(m, bytes, "blk.{layers}.nextn.enorm.weight", t.fblob, t.mtp_enorm_off, dim)
            gguf_read_tensor_f32(m, bytes, "blk.{layers}.nextn.hnorm.weight", t.fblob, t.mtp_hnorm_off, t.config.hyper_conn ? hc_dim(t.config) : dim)
            if (t.config.hyper_conn) {   // the draft head collapses its wide residual through its own head mixer
                let hcd = hc_dim(t.config)
                let lr = t.config.hc_low_rank
                gguf_read_tensor_f32(m, bytes, "blk.{layers}.nextn.hc_head_norm.weight", t.fblob, t.mtp_hc_head_norm_off, hcd)
                let hf = hc_site_fmts(t, hc_head_site(t.config) + 1l)
                load_big(m, bytes, "blk.{layers}.nextn.hc_head_down.weight", t, t.mtp_hc_head_down_off, hcd * lr, scratch, 0l, hf.down)
                load_big(m, bytes, "blk.{layers}.nextn.hc_head_up.weight", t, t.mtp_hc_head_up_off, lr * hcd, scratch, 0l, hf.up)
            }
            if (gguf_find_tensor(m, "blk.{layers}.nextn.shared_head_norm.weight") >= 0) {
                gguf_read_tensor_f32(m, bytes, "blk.{layers}.nextn.shared_head_norm.weight", t.fblob, t.mtp_headnorm_off, dim)
            } else {
                t.mtp_headnorm_off = -1l   // reads fall back to output_norm (rms_final_off)
            }
            // nextn.embed_tokens / nextn.shared_head_head are the trunk's own tables under the
            // head's prefix (shape-vetted at config parse) — deliberately never loaded
        }
        if (t.config.hyper_conn) {   // qwen4exp mixers: per (layer, site) norm + inject f32, down/up q8; the head mixer
            let hcd = hc_dim(t.config)
            let nh = t.config.hc_count
            let lr = t.config.hc_low_rank
            for (l in range64(layers_ld)) {
                for (site in range64(2l)) {
                    let nm = site == 0l ? "attn" : "ffn"
                    let si = l * 2l + site
                    gguf_read_tensor_f32(m, bytes, "blk.{l}.hc_{nm}_norm.weight", t.fblob, t.hc_norm_off + si * hcd, hcd)
                    let inject = hc_inject_src(m, "blk.{l}.hc_{nm}_", hcd * lr)
                    gguf_read_tensor_f32(m, bytes, inject.name, t.fblob, t.hc_inject_off + si * hcd * nh, hcd * nh, inject.off)
                    load_big(m, bytes, hc_down_src(m, "blk.{l}.hc_{nm}_").name, t, t.hc_down_offs[si], hcd * lr, scratch, 0l, hc_site_fmts(t, si).down)
                    load_big(m, bytes, "blk.{l}.hc_{nm}_up.weight", t, t.hc_up_offs[si], lr * hcd, scratch, 0l, hc_site_fmts(t, si).up)
                }
            }
            gguf_read_tensor_f32(m, bytes, "output_hc_norm.weight", t.fblob, t.hc_head_norm_off, hcd)
            let hf = hc_site_fmts(t, hc_head_site(t.config))
            load_big(m, bytes, "output_hc_down.weight", t, t.hc_head_down_off, hcd * lr, scratch, 0l, hf.down)
            load_big(m, bytes, "output_hc_up.weight", t, t.hc_head_up_off, lr * hcd, scratch, 0l, hf.up)
        }
        if (has_ple_ngram(t.config)) {   // qwen4exp n-gram side input: the layer's norms, taps and projections + the raw hash table
            let hcd = hc_dim(t.config)
            let ind = ple_in_dim(t.config)
            let l = t.config.ple_layer
            gguf_read_tensor_f32(m, bytes, "blk.{l}.ple_norm_key.weight", t.fblob, t.ple_nkey_off, hcd)
            gguf_read_tensor_f32(m, bytes, "blk.{l}.ple_norm_query.weight", t.fblob, t.ple_nquery_off, hcd)
            gguf_read_tensor_f32(m, bytes, "blk.{l}.ple_norm_conv.weight", t.fblob, t.ple_nconv_off, hcd)
            gguf_read_tensor_f32(m, bytes, "blk.{l}.ple_conv1d.weight", t.fblob, t.ple_conv_off, hcd * t.config.ple_conv_kernel)
            load_big(m, bytes, "blk.{l}.ple_key.weight", t, t.ple_key_off, ind * hcd, scratch, 0l, ple_kv_fmts(t).key)
            load_big(m, bytes, "blk.{l}.ple_value.weight", t, t.ple_val_off, ind * dim, scratch, 0l, ple_kv_fmts(t).val)
            let ti = gguf_find_tensor(m, "per_layer_token_embd.weight")
            if (ti < 0) {
                panic("dasLLAMA: per_layer_token_embd.weight (the PLE n-gram hash table) is missing")
            }
            let hd = t.config.ple_head_dim
            if (!gguf_is_matrix(m.tensors[ti].dims, hd)) {
                panic("dasLLAMA: per_layer_token_embd.weight is not [{hd} x rows]")
            }
            t.ngram_type = m.tensors[ti].ggml_type
            let sharded = t.ngram_type == GGML_TYPE_NGRAM_A4G32
            if (t.ngram_type != GGML_TYPE_IQ4_NL && t.ngram_type != GGML_TYPE_Q8_0 && t.ngram_type != GGML_TYPE_F8_E4M3 && t.ngram_type != GGML_TYPE_F16
                    && t.ngram_type != GGML_TYPE_BF16 && t.ngram_type != GGML_TYPE_F32 && !sharded) {
                panic("dasLLAMA: per_layer_token_embd.weight type {t.ngram_type} has no row decoder (IQ4_NL / Q8_0 / F8_E4M3 / F16 / BF16 / F32 / the affine row shards)")
            }
            t.ngram_scale = 1.0
            if (t.ngram_type == GGML_TYPE_F8_E4M3 && gguf_find_tensor(m, gguf_scale_name("per_layer_token_embd.weight")) >= 0) {
                var sv : array<float>
                sv |> resize(1)
                gguf_read_tensor_f32(m, bytes, gguf_scale_name("per_layer_token_embd.weight"), sv, 0l, 1l, 0l)
                t.ngram_scale = sv[0]
                delete sv
            }
            if ((t.ngram_type == GGML_TYPE_IQ4_NL || t.ngram_type == GGML_TYPE_Q8_0 || sharded) && hd % 32l != 0l) {   //! a block-typed row decodes in whole blocks of 32
                panic("dasLLAMA: per_layer_token_embd.weight rows of {hd} are not whole blocks of 32 for type {t.ngram_type}")
            }
            t.ngram_rows = m.tensors[ti].dims[1]
            t.ngram_row_bytes = ggml_type_bytes(t.ngram_type, hd)
            for (h in range64(ple_n_heads(t.config))) {
                if (t.ple_head_off[h] + t.ple_head_vocab[h] > t.ngram_rows) {
                    panic("dasLLAMA: PLE head {h} rows [{t.ple_head_off[h]}, +{t.ple_head_vocab[h]}) exceed the table's {t.ngram_rows} rows")
                }
            }
            if (sharded) {
                map_ngram_table(t, m, ti)
            } elif (g_fill_plan_mode) {
                g_ngram_stream = (ti = ti, bytes = ggml_type_bytes(t.ngram_type, m.tensors[ti].n_elem))
                to_log(LOG_INFO, "dasLLAMA: PLE n-gram table {t.ngram_rows} rows x {hd}, {g_ngram_stream.bytes >> 20l} MB raw: streamed to the image\n")
            } else {
                let ts_tab = ref_time_ticks()
                let nbytes = gguf_read_tensor_raw(m, bytes, "per_layer_token_embd.weight", t.ngram_tab)
                to_log(LOG_INFO, "dasLLAMA: PLE n-gram table {t.ngram_rows} rows x {hd}, {nbytes >> 20l} MB raw: {get_time_usec(ts_tab) / 1000} ms\n")
            }
        }
        if (t.config.indexer_n_head > 0l) {   // qwen4exp QSA indexer: f32 (BF16 on disk widens exactly)
            let hs = t.config.indexer_head_size
            let qw = t.config.indexer_n_head * hs
            for (l in range64(layers_ld)) {
                if (t.idx_qn_offs[l] < 0l) {
                    continue
                }
                if (t.idx_q_offs[l] >= 0l) {
                    gguf_read_tensor_f32(m, bytes, "blk.{l}.indexer.q_proj.weight", t.fblob, t.idx_q_offs[l], dim * qw)
                    gguf_read_tensor_f32(m, bytes, "blk.{l}.indexer.k_proj.weight", t.fblob, t.idx_k_offs[l], dim * hs)
                }
                if (qsa_halves_mint()) {
                    let prow = hs + qw
                    if (empty(t.qsa16blob)) {
                        t.qsa16blob |> reserve_resize(qsa_slot_below(t, layers_ld) * prow * dim)
                    }
                    let slot = qsa_slot_below(t, l)
                    gguf_read_tensor_f16_rows_into(m, bytes, "blk.{l}.indexer.k_proj.weight", hs, dim, t.qsa16blob, slot * prow * dim)
                    gguf_read_tensor_f16_rows_into(m, bytes, "blk.{l}.indexer.q_proj.weight", qw, dim, t.qsa16blob, (slot * prow + hs) * dim)
                }
                gguf_read_tensor_f32(m, bytes, "blk.{l}.indexer.q_norm.weight", t.fblob, t.idx_qn_offs[l], hs)
                gguf_read_tensor_f32(m, bytes, "blk.{l}.indexer.k_norm.weight", t.fblob, t.idx_kn_offs[l], hs)
            }
        }
        if (has_ple(t.config)) {  // the per-layer token-embedding table [vocab x (ple*layers)], gathered per token, never repacked
            let pn = vocab * t.config.n_embd_per_layer * layers
            if (t.ple_emb_fmt == KqFmt.q8 && t.quant != QuantMode.q8) {
                // fp32: the table stays on its q8 plane. Exact only from Q8_0/Q5_0 disk bits,
                // and fp32 is the exactness instrument, so a lossy requant there fails closed.
                let gt = gguf_tensor_type(m, "per_layer_token_embd.weight")
                if (gt != GGML_TYPE_Q8_0 && gt != GGML_TYPE_Q5_0) {
                    panic("dasLLAMA: fp32 serving keeps the PLE table on its disk plane, and this file's table type ({gt}) has no exact q8 form - serve q8, or use a Q8_0/K-quant-table file")
                }
                let t0 = g_conv_prof ? ref_time_ticks() : 0l
                let kind = transcode_q8_tensor(m, bytes, "per_layer_token_embd.weight", t.qblob, t.qscales, t.ple_emb_off, t.ple_emb_off / 32l, pn, 0l, scratch)
                conv_note(kind, t0, pn)
            } else {
                load_table(m, bytes, "per_layer_token_embd.weight", t, t.ple_emb_off, pn, scratch, t.ple_emb_fmt)
            }
        }
        if (!t.config.shared_weights) {
            load_table(m, bytes, "output.weight", t, t.wcls_off, vocab * dim, scratch, t.wcls_fmt)
            if (emb_kq(t)) {
                load_table(m, bytes, "token_embd.weight", t, t.emb_kq_off, vocab * dim, scratch, t.emb_fmt)
            }
        } elif (t.cls_q8) {
            // tied Q8: the classifier plane (repacked below), through load_big so the streaming plan records it
            load_table(m, bytes, "token_embd.weight", t, t.wcls_off, vocab * dim, scratch, KqFmt.q8)
        } elif (cls_kq(t)) {
            // tied K-quant: ONE plane copy serves the classifier matmul and embedding row reads
            // (the kq planes stay in disk order — no repack, so no second linear copy)
            load_table(m, bytes, "token_embd.weight", t, t.wcls_off, vocab * dim, scratch, t.emb_fmt)
        }
        if (t.emb_q8 && !t.cls_q8) {
            // the disk-order q8 rows the embed dequants (never repacked)
            load_table(m, bytes, "token_embd.weight", t, t.emb_q8_off, vocab * dim, scratch, KqFmt.q8)
        }
        // Qwen2 Q/K/V projection biases — small fp32 tensors, kept dense
        if (t.config.attn_qkv_bias) {
            t.bq |> resize(layers_ld * qd)
            t.bk |> resize(layers_ld * kv)
            t.bv |> resize(layers_ld * kv)
            for (l in range64(layers_ld)) {
                gguf_read_tensor_f32(m, bytes, "blk.{l}.attn_q.bias", t.bq, l * qd, qd)
                gguf_read_tensor_f32(m, bytes, "blk.{l}.attn_k.bias", t.bk, l * kv, kv)
                gguf_read_tensor_f32(m, bytes, "blk.{l}.attn_v.bias", t.bv, l * kv, kv)
            }
        }
        // gpt-oss attention output-projection bias (dim per layer)
        if (t.config.attn_out_bias) {
            t.bo |> resize(layers_ld * dim)
            for (l in range64(layers_ld)) {
                gguf_read_tensor_f32(m, bytes, "blk.{l}.attn_output.bias", t.bo, l * dim, dim)
            }
        }
        delete scratch
        to_log(LOG_INFO, "dasLLAMA: load stage weights: {get_time_usec(ts_stage) / 1000} ms\n")
        conv_profile_report()   // the per-conversion-kind split of the stage just reported
        ts_stage = ref_time_ticks()
        // arm64: the laneq backend reads the q8 planes in its interleaved layout. A q8 load is the streamed mint's plan, whose
        // fill lays each job's region in that layout: set the marks the meta serializes BEFORE the planes fill
        if (mode == QuantMode.q8 && select_matmul_backend_for_load_()) {
            t.mx4_repacked = true
            if (t.kquant_native && kernel_backend_has_kq()) {
                t.kq_repacked = true
                kq_freeze_repack_mr(t)
            }
        }
        to_log(LOG_INFO, "dasLLAMA: load stage repack: {get_time_usec(ts_stage) / 1000} ms\n")
        ts_stage = ref_time_ticks()
        if (mode == QuantMode.q8 && g_wscale_f16 && t.metal_blob) {
            // the blob flavor marks the f16 scale plane here (empty scales = no flag); the planar flavor marked at sizing
            t.wscale_f16 = (g_stream_plane_total?["mblob"] ?? 0l) > 0l && kernel_backend_has_wscale16()
        }
        to_log(LOG_INFO, "dasLLAMA: load stage wscale: {get_time_usec(ts_stage) / 1000} ms, total {get_time_usec(ts_load) / 1000} ms\n")
        log_conversion_report(t, long_length(bytes))
        log_mint_demotions()
        log_load_report(t)
        if (!g_fill_plan_mode) {   // streaming converts only — no serving, no gathers over unmade planes
            ple_check_table(t, "gguf load")
            gpu_upload_resident(t)
        }
    }
}

//! A load's tier arm: a want set after [init] (a worker's, the server's) arms here - the env path armed at [init], the image
//! rail's identity probe arms on its own, and a load with neither must not fall to the CPU
def load_arm_tier {
    if (!moe_gpu_tier_installed() && gpu_want_arms_tier()) {
        moe_gpu_tier_arm_()
    }
    if (get_metal_mode() == MetalMode.off) {
        gpu_home_unarmed_fail()
    }
}

//! no model loads under a setting that says nothing a home can go by: fails the load of `path` naming the setting
def refuse_settings(path : string) {
    let unread = refuse_draft_rows()
    if (!empty(unread)) {
        panic("dasLLAMA: '{path}' is not loaded - {unread}")
    }
}

//! Load a model AND its tokenizer from a GGUF — the full user-facing entry point. Arch and
//! tokenizer backend are both auto-selected from GGUF metadata; `mode` picks the weight quant.
//! Applies the tune sidecar's "runtime" knobs first (see apply_box_profile_runtime).
def load_model_(path : string; mode : QuantMode = QuantMode.q8) : Model {
    refuse_settings(path)
    metal_refuse_quant(path, mode)
    apply_box_profile_runtime()   // before load: a backend pin must precede the backend-for-load select
    load_arm_tier()
    // same guard rail as load_model_cached: a GPU-armed env whose backend never registered
    // (tier module not required, shared_module load swallowed) says so instead of resolving CPU
    if (get_metal_mode() == MetalMode.off) {
        warn_gpu_backend_absent()
    }
    return <- home_minted(path) if (home_mints(mode))   //! the image carries the tokenizer
    return <- discrete_home_minted(path) if (discrete_home_mints(mode))
    var m <- load_gguf(path, mode)
    m.tok <- load_tokenizer_auto(path)
    return <- m
}

//! A home's in-memory mint of a source file - the Metal home's blob flavor (`metal`), else the CPU home's planar one: "" where
//! `out` serves the image the streamed mint builds, else the gate the home declined the model at. dasllama_image's [init]
//! registers it
typedef HomeMintFn = function<(path : string; metal : bool; var out : Model) : string>

[unused_argument(path, metal, out)]
def private home_mint_unregistered(path : string; metal : bool; var out : Model) : string {
    panic("dasLLAMA: no home mint registered (dasllama_image's [init] provides it)")
}

var private g_home_mint = @@home_mint_unregistered

def register_home_mint(f : HomeMintFn) {
    g_home_mint = f
}

//! a q8 load the discrete home does not take: the streamed mint into memory of the home asked - the Metal home's under the
//! Metal mode (it wins over an armed discrete home, as the image rail's does), else the CPU home's
def home_mints(mode : QuantMode) : bool
    => mode == QuantMode.q8 && !discrete_home_mints(mode)

//! the Metal mode's refusal of a load outside the q8 mode: the Metal home serves the q8 load alone, so `path` asked under `mode`
//! fails naming both
def metal_refuse_quant(path : string; mode : QuantMode) {
    if (get_metal_mode() != MetalMode.off && mode != QuantMode.q8) {
        panic("dasLLAMA: metal mode `required`, and '{path}' was asked under QuantMode.{mode} - the Metal home serves the q8 load alone; load it with QuantMode.q8")
    }
}

//! a q8 load the CPU home serves: `home_mints` with the Metal home off
def cpu_home_mints(mode : QuantMode) : bool
    => home_mints(mode) && get_metal_mode() == MetalMode.off

//! a discrete GPU home is asked for this load: its tier installed and the want on (never inside `with_cpu_home_`)
def discrete_home_asked() : bool => moe_gpu_tier_installed() && gpu_want_auto()

//! the load builds a discrete home's model: a q8 load that home serves (`discrete_home_mints`) with its lane tag armed - the
//! E-series projection and the router rows are then minted in that home's f16 form (`ple16blob`, `router16blob`)
def discrete_lane_mints() : bool => discrete_home_mints(QuantMode.q8) && moe_gpu_bake_tag() != ""

//! the load reads the indexer's projection rows as halves (`qsa16blob`): a discrete home's model and the Metal blob, the homes
//! whose indexer kernels read that one plane
def qsa_halves_mint() : bool => discrete_lane_mints() || g_stream_want_blob

//! the indexer layers below layer `l`: an indexer layer's slot, and at the layer count the slots a model holds
def private qsa_slot_below(t : Model; l : int64) : int64 {
    var n = 0l
    for (i in range64(l)) {
        n += t.idx_qn_offs[i] >= 0l ? 1l : 0l
    }
    return n
}

//! a q8 load the armed discrete home serves: the gguf streamed onto the card, no CPU plane built
def discrete_home_mints(mode : QuantMode) : bool
    => mode == QuantMode.q8 && discrete_home_asked() && get_metal_mode() == MetalMode.off

//! The discrete home's load of a source file with no image written; dasllama_image's [init] registers it, and it fails the
//! load naming why where the home cannot serve the model
typedef DiscreteMintFn = function<(path : string) : Model>

[unused_argument(path)]
def private discrete_mint_unregistered(path : string) : Model {
    panic("dasLLAMA: no discrete-home mint registered (dasllama_image's [init] provides it)")
}

var private g_discrete_mint = @@discrete_mint_unregistered

def register_discrete_mint(f : DiscreteMintFn) {
    g_discrete_mint = f
}

//! `path` streamed onto the armed discrete home and served; panics naming why where the home cannot serve it
def discrete_home_minted(path : string) : Model => <- invoke(g_discrete_mint, path)

//! `path`'s image of the home the Metal mode asks for, minted into memory and served
def home_minted(path : string) : Model => <- home_minted(path, get_metal_mode() != MetalMode.off)

//! `path`'s Metal (`metal`) or CPU image minted into memory and served; panics naming the gate where that home declines the model
def home_minted(path : string; metal : bool) : Model {
    var out = Model()
    let why = invoke(g_home_mint, path, metal, out)
    if (!empty(why)) {
        panic("dasLLAMA: '{path}' has no {metal ? "Metal" : "CPU"} image - {why}")
    }
    return <- out
}

// Function values do not survive the -exe bake's global serialization (the
// dasllama_config restore names the defect) — every @@-defaulted seam in this
// module boot-restores here; a real registrar wins via the null guards.
[init]
def private restore_load_fn_defaults {
    if (g_stream_collect_q8 == null) {
        g_stream_collect_q8 = @@stream_no_collect
    }
    if (g_stream_collect_kq == null) {
        g_stream_collect_kq = @@stream_no_collect
    }
    if (g_stream_collect_b32 == null) {
        g_stream_collect_b32 = @@stream_no_collect_b32
    }
    if (g_stream_repack == null) {
        g_stream_repack = @@stream_no_repack
    }
    if (g_home_mint == null) {
        g_home_mint = @@home_mint_unregistered
    }
    if (g_discrete_mint == null) {
        g_discrete_mint = @@discrete_mint_unregistered
    }
}
