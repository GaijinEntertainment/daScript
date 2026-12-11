options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_arch_qwen4exp shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_common
require dasllama/dasllama_blocks       // ffn_moe_decode / ffn_moe_prefill: the routed FFN inside the mixers
require dasllama/dasllama_arch_qwen35  // the hybrid deltanet / gated-attention dispatch + configure_qwen35moe
require dasllama/dasllama_kqformat     // GGML_TYPE_* + iq4nl_lut: the hash table's rows decode from their disk blocks
require dasllama/dasllama_math
require dasllama/dasllama_gpu_math
require dasllama/dasllama_convert   // dequant_q8_blocks: the hash table's Q8_0 rows
require dasllama/dasllama_par            // maybe_parallel_for: the n-gram rows gather a position a lane
require dasllama/dasllama_math_default   // mlx_half / mlx_code: the n-gram table's BF16 halves and 4-bit codes, the mlx4b member's decode
require daslib/f16_cvt      // f16_to_f32: the hash table's block scales
require daslib/array_boost  // nolint:STYLE030 — temp_array: the decode token as a one-row token array (a generic instance the lint does not see)
require math

// qwen4exp (Qwen3.8-Flash-Next, "a preview of the Qwen4 architecture"): the qwen35moe hybrid MoE
// (3 DeltaNet layers per gated-attention layer, 512 routed experts + a gated shared expert) inside
// hyper-connections - hc parallel residual streams a low-rank mixer collapses before every block and
// scatters into after it - with an n-gram hash side input before layer 1 and a σ(z) deltanet out-gate.
def private configure_qwen4exp(var c : Config) {
    configure_qwen35moe(c)
    c.hyper_conn = true
    c.dn_z_sigmoid = true
    c.ple_ngram = true
}

[init]
def register_arch_qwen4exp() {
    var d = ArchDesc(name = "qwen4exp", configure = @@configure_qwen4exp)
    d.blocks = qwen4exp_blocks()
    chatml_chat(d.chat)
    hermes_tools(d.chat)
    register_arch("qwen4exp", d)
}

// ===== the n-gram PLE side input =====

//! the mixer site index of layer l: attention first, ffn second
def private hc_site(l : int64; ffn : bool) : int64 => l * 2l + (ffn ? 1l : 0l)

//! row `row` of a sharded affine table (`GGML_TYPE_NGRAM_A4G32`, `n` elements a row in 32-groups, `shard_rows` rows a shard)
//! decoded off `tab` into dst: the shard `row / shard_rows`, then its local row in the shard's codes, scales and biases; element
//! k is the low nibble of code byte k / 2 for even k, the high one for odd, as scale x q + bias of its 32-group
def ngram_row_a4g32(tab : uint8 const?; row, shard_rows, n : int64; var dst : float?) {
    let groups = n / 32l
    let code_row = n / 2l
    let pair_row = groups * 2l
    let shard = row / shard_rows
    let lr = row % shard_rows
    unsafe {
        let sbase = tab + shard * shard_rows * (code_row + 2l * pair_row)
        let cp = sbase + lr * code_row
        let sp = sbase + shard_rows * code_row + lr * pair_row
        let bp = sp + shard_rows * pair_row
        for (g in range64(groups)) {
            let sc = mlx_half(sp[2l * g], sp[2l * g + 1l], KqTag_mlx4b())
            let bi = mlx_half(bp[2l * g], bp[2l * g + 1l], KqTag_mlx4b())
            let gq = cp + g * 16l
            for (k in range64(32l)) {
                dst[g * 32l + k] = sc * float(mlx_code(gq, k, KqTag_mlx4b())) + bi
            }
        }
    }
}

//! Decode one hash-table row (ple_head_dim elements, the disk block form) into dst
def private ngram_row(t : Model; row : int64; var dst : float?) {
    let n = t.config.ple_head_dim
    if (t.ngram_type == GGML_TYPE_NGRAM_A4G32) {
        ngram_row_a4g32(unsafe(addr<uint8 const?>(t.ngram_tab[0])), row, t.ngram_shard_rows, n, dst)
        return
    }
    let bo = row * t.ngram_row_bytes
    let ty = t.ngram_type
    unsafe {
        let tab = addr < uint8 const? >(t.ngram_tab[bo])
        if (ty == GGML_TYPE_IQ4_NL) {   // 18-byte blocks of 32: f16 d + 16 nibble bytes (low = elems 0..15, high = 16..31), value = d * lut[nibble]
            let lut = iq4nl_lut()
            for (blk in range64(n / 32l)) {
                let bp = tab + blk * 18l
                let d = f16_to_f32(uint(bp[0]) | (uint(bp[1]) << 8u))
                for (k in range64(16l)) {
                    let b = int(bp[2l + k])
                    dst[blk * 32l + k] = float(lut[b & 15]) * d
                    dst[blk * 32l + k + 16l] = float(lut[b >> 4]) * d
                }
            }
        } elif (ty == GGML_TYPE_Q8_0) {
            dequant_q8_blocks(tab, n / KQ_B32_ELEMS, dst)
        } elif (ty == GGML_TYPE_F8_E4M3) {
            let sc = t.ngram_scale
            for (i in range64(n)) {
                dst[i] = f8_e4m3_f32(uint(tab[i])) * sc
            }
        } elif (ty == GGML_TYPE_F16) {
            for (i in range64(n)) {
                dst[i] = f16_to_f32(uint(tab[2l * i]) | (uint(tab[2l * i + 1l]) << 8u))
            }
        } elif (ty == GGML_TYPE_BF16) {
            for (i in range64(n)) {
                dst[i] = reinterpret<float>((uint(tab[2l * i]) | (uint(tab[2l * i + 1l]) << 8u)) << 16u)
            }
        } else {   // F32 (the loader admits no other type)
            let fp = reinterpret<float const?>(tab)
            for (i in range64(n)) {
                dst[i] = fp[i]
            }
        }
    }
}

//! The predecessor s positions back from batch row p: an earlier row of the batch, else the
//! session's window (oldest first), else -1 (none)
def private ngram_pred(s : Session; tokens : array<int64>; p, back : int64) : int64 {
    let idx = p - back
    if (idx >= 0l) {
        return tokens[idx]
    }
    let nprev = long_length(s.ple_prev)
    let wi = nprev + idx   // idx < 0: -1 = the newest window slot
    return wi >= 0l ? s.ple_prev[wi] : -1l
}

//! Batch row p's ctx: ctx[0] = the token, ctx[s] = the predecessor s back (an EOS or a missing one reads as EOS and cuts
//! everything older; the token's own EOS cuts nothing)
def ngram_ctx(c : Config; s : Session; tokens : array<int64>; p : int64) : int64[8] {
    let eos = c.ple_eos_token
    var ctx : int64[8]
    ctx[0] = tokens[p]
    var cut = false
    for (k in range64(1l, c.ple_ngram_size)) {
        let raw = cut ? -1l : ngram_pred(s, tokens, p, k)
        cut = cut || raw < 0l || raw == eos
        ctx[k] = cut ? eos : raw
    }
    return ctx
}

//! Gather one token's heads into dst off its ctx (`ngram_ctx`). Bigram heads hash ctx[0..1], trigram
//! heads ctx[0..2] - mixed = XOR of token x multiplier - and head h lands on row mixed % vocab[h] + offset[h]
def ngram_gather(t : Model; s : Session; tokens : array<int64>; p : int64; var dst : float?) {
    let c = t.config
    let n = c.ple_ngram_size
    let ctx = ngram_ctx(c, s, tokens, p)
    let per = c.ple_heads_per_ngram
    let hd = c.ple_head_dim
    for (ng in range64(2l, n + 1l)) {
        var mixed = uint64(ctx[0]) * t.ple_mult[0]
        for (j in range64(1l, ng)) {
            mixed ^= uint64(ctx[j]) * t.ple_mult[j]
        }
        let base = (ng - 2l) * per
        for (g in range64(per)) {
            let h = base + g
            let row = int64(mixed % uint64(t.ple_head_vocab[h])) + t.ple_head_off[h]
            ngram_row(t, row, unsafe(dst + h * hd))
        }
    }
}

//! Slide the window over the batch's last rows (a batch shorter than the window keeps its older slots)
def private ngram_advance(var s : Session; tokens : array<int64>; npos : int64) {
    ngram_window_at(s.ple_prev, tokens, npos, s.ple_prev)
}

def private ple_reset(var s : Session) {
    for (i in range64(long_length(s.ple_prev))) {
        s.ple_prev[i] = -1l
    }
    for (i in range64(long_length(s.ple_conv_hist))) {
        s.ple_conv_hist[i] = 0.0
    }
}

//! The side input of one row into the wide residual res[roff..], key/value already projected from the gathered heads
//! (key: hc x dim, val: dim): a per-stream gate (signed sqrt of the normed key·query dot) scales the value into every
//! stream; a dilated depthwise causal conv over the normed gated rows (ring history, zero before the sequence) adds its silu
def private ple_apply_row(t : Model; var s : Session; var res : array<float>; roff : int64; var key : float?; val : float const?; pos : int64) {
    let c = t.config
    let dim = c.dim
    let nh = c.hc_count
    let hcd = hc_dim(c)
    let kern = c.ple_conv_kernel
    let dil = c.ple_ngram_size
    let nrows = ple_hist_rows(c)
    let inv_sq = 1.0 / sqrt(float(dim))
    unsafe {
        // the normed key in place, the normed query (the residual) in the mixer scratch
        var kn = key
        var qn = addr(s.hc_xn[0])
        for (ch in range64(nh)) {
            rmsnorm(kn + ch * dim, reinterpret<float const?>(kn + ch * dim), addr < float const? >(t.fblob[t.ple_nkey_off + ch * dim]), dim, c.norm_eps)
            rmsnorm(qn + ch * dim, addr < float const? >(res[roff + ch * dim]), addr < float const? >(t.fblob[t.ple_nquery_off + ch * dim]), dim, c.norm_eps)
        }
        var gated = addr(s.ple_gated[0])
        for (ch in range64(nh)) {
            let sv = dot(reinterpret<float const?>(kn + ch * dim), reinterpret<float const?>(qn + ch * dim), dim) * inv_sq
            let mag = sqrt(max(abs(sv), 1.0e-6))
            let sg = sv > 0.0 ? mag : (sv < 0.0 ? -mag : 0.0)
            let g = sigmoid_f32(sg)
            for (i in range64(dim)) {
                gated[ch * dim + i] = val[i] * g
            }
        }
        // the conv input row is the grouped-normed gated row; it lands in the ring at this position's slot
        var slot = addr(s.ple_conv_hist[(pos % nrows) * hcd])
        for (ch in range64(nh)) {
            rmsnorm(slot + ch * dim, reinterpret<float const?>(gated + ch * dim), addr < float const? >(t.fblob[t.ple_nconv_off + ch * dim]), dim, c.norm_eps)
        }
        var co = addr(s.ple_conv_out[0])
        let w = addr < float const? >(t.fblob[t.ple_conv_off])
        for (chn in range64(hcd)) {
            co[chn] = 0.0
        }
        for (k in range64(kern)) {   // tap k reads (kern - 1 - k) x dilation positions back; before the sequence = zero
            let src_pos = pos - (kern - 1l - k) * dil
            if (src_pos < 0l) {
                continue
            }
            let hrow = addr < float const? >(s.ple_conv_hist[(src_pos % nrows) * hcd])
            for (chn in range64(hcd)) {
                co[chn] += w[chn * kern + k] * hrow[chn]
            }
        }
        silu(co, hcd)
        add_inplace(addr(res[roff]), reinterpret<float const?>(gated), hcd)
        add_inplace(addr(res[roff]), reinterpret<float const?>(co), hcd)
    }
}

// ===== the block set =====

//! the wide residual starts as hc copies of the embedding row
def private hc_init_row(t : Model; x : array<float>; xoff : int64; var res : array<float>; roff : int64) {
    let c = t.config
    unsafe {
        for (ch in range64(c.hc_count)) {
            copy_floats(addr(res[roff + ch * c.dim]), addr < float const? >(x[xoff]), c.dim)
        }
    }
}

def private pre_stack_decode_qwen4exp(t : Model; var s : Session; token, pos : int64) {
    if (pos == 0l) {
        ple_reset(s)
    }
    if (!s.device_kv) {   // a device-home session's streams are made on the card, from the row it gathers or the row the driver sends
        hc_init_row(t, s.x, 0l, s.hc_res, 0l)
    }
    var tok : int64[1]
    tok[0] = token
    let nprev = long_length(s.ple_prev)
    for (i in range64(nprev)) {
        s.ple_ids[i] = s.ple_prev[i]
    }
    s.ple_ids[nprev] = token
    let ts_gather = prof_ticks()
    s.ple_step_ctx = s.device_kv && rdec_ngram_device()
    unsafe {
        let toks = temp_array(addr(tok[0]), 1l, type<int64>)
        if (s.ple_step_ctx) {
            let n = t.config.ple_ngram_size
            let ctx = ngram_ctx(t.config, s, toks, 0l)
            s.ple_ctx_b |> resize(n)
            for (k in range64(n)) {
                s.ple_ctx_b[k] = uint(ctx[k])
            }
        } else {
            ngram_gather(t, s, toks, 0l, addr(s.ple_emb[0]))
        }
        ngram_advance(s, toks, 1l)
    }
    prof_add("ple_gather", ts_gather)
}

def private pre_stack_prefill_qwen4exp(t : Model; var s : Session; tokens : array<int64>; npos, start_pos : int64) {
    let c = t.config
    if (start_pos == 0l) {
        ple_reset(s)
    }
    let hcd = hc_dim(c)
    let ind = ple_in_dim(c)
    if (!s.device_kv) {   // a device-home session's streams are made on the card from `x_b`
        for (p in range64(npos)) {
            hc_init_row(t, s.x_b, p * c.dim, s.hc_res_b, p * hcd)
        }
    }
    if (s.ple_side_ctx) {
        let n = c.ple_ngram_size
        s.ple_ctx_b |> resize(npos * n)
        for (p in range64(npos)) {
            let ctx = ngram_ctx(c, s, tokens, p)
            for (k in range64(n)) {
                s.ple_ctx_b[p * n + k] = uint(ctx[k])
            }
        }
        ngram_advance(s, tokens, npos)
        return
    }
    let ts_gather = prof_ticks()
    let tp = unsafe(addr(t))
    let sp = unsafe(addr(s))
    let tkp = unsafe(addr(tokens[0]))
    var ep = unsafe(addr(s.ple_emb_b[0]))
    // a position's rows read the tokens and the session's window alone, so the positions gather apart
    maybe_parallel_for(ind * npos >= get_embed_par_threshold(), 0, int(npos), get_dispatch_lanes()) $(rb, re) {
        unsafe {
            for (p in range(rb, re)) {
                ngram_gather(*tp, *sp, temp_array(tkp, npos, type<int64>), int64(p), ep + int64(p) * ind)
            }
        }
    }
    ngram_advance(s, tokens, npos)
    prof_add("ple_gather", ts_gather)
}

//! the side input of one decode token, before layer ple_layer's attention mixer
def private ple_step_decode(t : Model; var s : Session; pos : int64) {
    let c = t.config
    let ind = ple_in_dim(c)
    let f = ple_kv_fmts(t)
    mm_f(s.ple_key, t, f.key, t.ple_key_off, s.ple_emb, s.xq, s.xs, s.xbs, ind, hc_dim(c))
    mm_f(s.ple_val, t, f.val, t.ple_val_off, s.ple_emb, s.xq, s.xs, s.xbs, ind, c.dim)
    unsafe {
        ple_apply_row(t, s, s.hc_res, 0l, addr(s.ple_key[0]), addr < float const? >(s.ple_val[0]), pos)
    }
}

def private ple_step_prefill(t : Model; var s : Session; npos, start_pos : int64) {
    let c = t.config
    let ind = ple_in_dim(c)
    let hcd = hc_dim(c)
    let f = ple_kv_fmts(t)
    mm_b_f(s, s.ple_key_b, t, f.key, t.ple_key_off, s.ple_emb_b, ind, hcd, npos)
    mm_b_f(s, s.ple_val_b, t, f.val, t.ple_val_off, s.ple_emb_b, ind, c.dim, npos)
    unsafe {
        for (p in range64(npos)) {   // in order: the conv ring reads the rows this loop wrote
            ple_apply_row(t, s, s.hc_res_b, p * hcd, addr(s.ple_key_b[p * hcd]), addr < float const? >(s.ple_val_b[p * c.dim]), start_pos + p)
            let ci = dn_capture_at(s, start_pos + p + 1l)
            if (ci >= 0l) {
                copy_floats(s.ple_conv_hist, 0l, s.dn_captures[ci].ple_hist, 0l, long_length(s.ple_conv_hist))
            }
        }
    }
}

def private mix_decode(t : Model; var s : Session; l : int64; ffn : bool) {
    let site = hc_site(l, ffn)
    let hcd = hc_dim(t.config)
    hc_mix(t, s, t.hc_norm_off + site * hcd, t.hc_down_offs[site], t.hc_up_offs[site], t.hc_inject_off + site * hcd * t.config.hc_count, site)
}

def private mix_prefill(t : Model; var s : Session; l, npos : int64; ffn : bool) {
    let site = hc_site(l, ffn)
    let hcd = hc_dim(t.config)
    hc_mix_b(t, s, t.hc_norm_off + site * hcd, t.hc_down_offs[site], t.hc_up_offs[site], t.hc_inject_off + site * hcd * t.config.hc_count, site, npos)
}

[no_alloc, no_env, no_io]
def private attention_qwen4exp_decode(t : Model; var s : Session; l : int64; pos : int64) {
    if (l == t.config.ple_layer) {
        let ts_ple = prof_ticks()
        ple_step_decode(t, s, pos)
        prof_add("ple", ts_ple)
    }
    let ts_mix = prof_ticks()
    mix_decode(t, s, l, false)
    prof_add("hc_mix", ts_mix)
    attention_qwen35_decode(t, s, l, pos)
}

[no_alloc, no_env, no_io]
def private ffn_qwen4exp_decode(t : Model; var s : Session; l : int64) {
    let ts_mix = prof_ticks()
    mix_decode(t, s, l, true)
    prof_add("hc_mix", ts_mix)
    ffn_moe_decode(t, s, l)
}

[no_alloc, no_env, no_io]
def private attention_qwen4exp_prefill(t : Model; var s : Session; l : int64; npos : int64; start_pos : int64) {
    if (l == t.config.ple_layer) {
        let ts_ple = prof_ticks()
        ple_step_prefill(t, s, npos, start_pos)
        prof_add("ple", ts_ple)
    }
    let ts_mix = prof_ticks()
    mix_prefill(t, s, l, npos, false)
    prof_add("hc_mix", ts_mix)
    attention_qwen35_prefill(t, s, l, npos, start_pos)
}

[no_alloc, no_env, no_io]
def private ffn_qwen4exp_prefill(t : Model; var s : Session; l : int64; npos : int64) {
    let ts_mix = prof_ticks()
    mix_prefill(t, s, l, npos, true)
    prof_add("hc_mix", ts_mix)
    ffn_moe_prefill(t, s, l, npos)
}

//! the head mixer stands where output_norm would: the classifier's row into xb
def private final_norm_qwen4exp(t : Model; var s : Session; row : int64; batched : bool) {
    if (batched) {
        hc_mix_row(t, s, s.hc_res_b, row * hc_dim(t.config), t.hc_head_norm_off, t.hc_head_down_off, t.hc_head_up_off, -1l, hc_head_site(t.config))
    } else {
        hc_mix_row(t, s, s.hc_res, 0l, t.hc_head_norm_off, t.hc_head_down_off, t.hc_head_up_off, -1l, hc_head_site(t.config))
    }
}

//! qwen4exp's block set: the qwen35moe hybrid inside the hyper-connection mixers, the n-gram side
//! input before layer ple_layer, the head mixer as the final norm. No batched decode form yet
//! (eval_batch falls back to per-row forward) and no dense-FFN gate for the GPU drivers.
def qwen4exp_blocks() : ArchBlocks {
    return ArchBlocks(attn_decode = @@attention_qwen4exp_decode, ffn_decode = @@ffn_qwen4exp_decode,
                      attn_prefill = @@attention_qwen4exp_prefill, ffn_prefill = @@ffn_qwen4exp_prefill,
                      attn_is_std = false, ffn_is_dense = false,
                      pre_stack_decode = @@pre_stack_decode_qwen4exp, pre_stack_prefill = @@pre_stack_prefill_qwen4exp,
                      final_norm = @@final_norm_qwen4exp)
}
