options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_layout shared public
options _cyclomatic_complexity = 0   // format/schema dispatch ladders are the domain shape
options _function_length = 0   // same

require dasllama/dasllama_lint public
require dasllama/dasllama_mint_only public
require dasllama/dasllama_common
require dasllama/dasllama_math          // g_repack_* backend pointers + active_* layout knobs
require dasllama/dasllama_math_default  // k4_sc_mn — the k4 6-bit sc/mn decoder
require dasllama/dasllama_repack        // k45_nib/k5_hbit/k6_nib — the disk-order K-quant accessors
require dasllama/dasllama_gguf          // K6_SSB — the k6 disk scale stride
require dasllama/dasllama_gemm_schema   // kq_qsb/kq_ssb — the fmt-id plane strides
require dasllama/dasllama_plane   // PlaneI8/PlaneU16 - q8_src_region_append reads the source form
require dasllama/dasllama_par           // maybe_parallel_for + jobque probes
require dasllama/dasllama_load   // StreamReg + the streaming-fill hook contract this file registers into
require dasllama/dasllama_ple   // ple_planes: the per-layer-embedding planes the walkers pack
require daslib/enum_trait   // the plane table walks the KqFmt enum
require daslib/math_bits    // float_bits_to_uint: the nv4 device row's per-tensor scale word
require strings   // the scale-plane name's format prefix
require math

// Disk-format -> compute-layout transforms: the metal-flavor blob transform, the CPU repack
// walkers, and the GPU tier gathers. Requires dasllama_common back for Model/KqFmt; the loader
// reaches the entry points through the hooks registered at [init] (register_model_layout).

//! The pack-code version folded into every .dlim identity: bump it with ANY edit to a pack or
//! repack walker in this file, so a cached image baked by the old code re-bakes instead of
//! being mapped and served (an image's filename hash carries model + schema + this).
let PACK_VERSION = 3

// ===== metal-flavor blob transform (the blob-only .dlim redesign) =====

// A q8 region's blob bind offset (off/32)*34 lands 16B-aligned iff off % 256 == 0; a k6
// region's d-plane bind (NSB*16 + (off/256)*2) needs 4B alignment iff off % 512 == 0.
// k4/k5/q40 quant + scale binds are 16B-multiples by construction.
[arch(at = "../ARCHITECTURE_GPU_QUANT_PLANES.md#metal-kq-split-scale-plane")]
def private metal_blob_off_ok(off : int64; fmt : KqFmt) : bool {
    if (off < 0l) return true
    if (fmt == KqFmt.q8) return off % 256l == 0l
    if (fmt == KqFmt.k6 || fmt == KqFmt.iq4xs || fmt == KqFmt.iq3s4 || fmt == KqFmt.k3 || fmt == KqFmt.iq3s || fmt == KqFmt.iq3xxs || fmt == KqFmt.iq2s || fmt == KqFmt.iq2xs || fmt == KqFmt.iq2xxs || kq_sb(fmt) && metal_kq_scale_row(fmt) < METAL_KQ_SCALE_ROW) return off % (2l * KQ_SB_ELEMS) == 0l   // a kept 2B d row is 4B-aligned, a kept 8B row 16B-aligned, at an even superblock
    if (fmt == KqFmt.q51) return off % 128l == 0l   // (off/32)*20 and (off/32)*4 both 16B-aligned
    if (fmt == KqFmt.iq4nl32 || fmt == KqFmt.q4032 || fmt == KqFmt.q5032 || kq_mlx_affine(fmt)) return off % 256l == 0l   // (off/32)*16, *20 or *32, and (off/32)*2, all 16B-aligned
    if (fmt == KqFmt.q20 || fmt == KqFmt.q10) return off % kq_group_align_elems(fmt, KQ_METAL_BIND_ALIGN) == 0l   // the quant blocks and the 2B d a group, both 16B-aligned
    return true
}

//! "" where the plane at element `off` in `fmt` binds on the GPU, else the plane `what` named with its format and offset
def private blob_off_why(what : string; off : int64; fmt : KqFmt) : string
    => metal_blob_off_ok(off, fmt) ? "" : "{what} ({fmt}) at element {off} violates the GPU bind alignment"

//! the first of `whys` that is not "", else ""
def private first_why(whys : array<string>) : string {
    for (w in whys) {
        return w if (!empty(w))
    }
    return ""
}

//! "" where every weight plane binds on the GPU, else the first one that does not, named
def private metal_blob_layout_why(t : Model) : string {
    let c = t.config
    let nl = c.n_layers + c.n_layer_nextn   //! the NextN head's planes bind like a trunk layer's
    if (long_length(t.wq_offs) < nl) {
        return "the attention planes cover {long_length(t.wq_offs)} of the {nl} layers the drivers bind"
    }
    //! a pure-MoE file carries no dense FFN arrays - its expert stacks bind instead
    let has_ffn = long_length(t.w1_offs) >= nl
    let has_exps = (c.moe && long_length(t.we1_offs) >= nl &&
        long_length(t.we2_offs) >= nl && long_length(t.we3_offs) >= nl)
    let has_dn = c.recr_mask != 0ul && long_length(t.dnqkv_offs) >= nl
    if (!has_ffn && !has_exps) {
        return "neither dense FFN planes nor expert stacks cover the {nl} layers"
    }
    for (l in range64(nl)) {
        //! recurrent layers carry no attention tensors (offs -1, off_ok true); each dn plane binds at its own format
        if (has_dn && layer_is_recurrent(c, l)) {
            var inscope dn <- [blob_off_why("layer {l} dn_qkv", t.dnqkv_offs[l], fmt_at(t.dnqkv_fmt, l)),
                blob_off_why("layer {l} dn_gate", t.dngate_offs[l], fmt_at(t.dngate_fmt, l)),
                blob_off_why("layer {l} dn_beta", t.dnbeta_offs[l], fmt_at(t.dnbeta_fmt, l)),
                blob_off_why("layer {l} dn_alpha", t.dnalpha_offs[l], fmt_at(t.dnalpha_fmt, l)),
                blob_off_why("layer {l} dn_out", t.dnout_offs[l], fmt_at(t.dnout_fmt, l))]
            let w = first_why(dn)
            return w if (!empty(w))
        }
        var inscope attn <- [blob_off_why("layer {l} attn_q", t.wq_offs[l], fmt_at(t.wq_fmt, l)),
            blob_off_why("layer {l} attn_k", t.wk_offs[l], fmt_at(t.wk_fmt, l)),
            blob_off_why("layer {l} attn_v", t.wv_offs[l], fmt_at(t.wv_fmt, l)),
            blob_off_why("layer {l} attn_output", t.wo_offs[l], fmt_at(t.wo_fmt, l))]
        let wa = first_why(attn)
        return wa if (!empty(wa))
        if (has_ffn) {
            var inscope ffn <- [blob_off_why("layer {l} ffn_gate", t.w1_offs[l], fmt_at(t.w1_fmt, l)),
                blob_off_why("layer {l} ffn_down", t.w2_offs[l], fmt_at(t.w2_fmt, l)),
                blob_off_why("layer {l} ffn_up", t.w3_offs[l], fmt_at(t.w3_fmt, l))]
            let wf = first_why(ffn)
            return wf if (!empty(wf))
        }
        if (has_exps) {
            var inscope exps <- [blob_off_why("layer {l} ffn_gate_exps", t.we1_offs[l], fmt_at(t.we1_fmt, l)),
                blob_off_why("layer {l} ffn_down_exps", t.we2_offs[l], fmt_at(t.we2_fmt, l)),
                blob_off_why("layer {l} ffn_up_exps", t.we3_offs[l], fmt_at(t.we3_fmt, l))]
            let we = first_why(exps)
            return we if (!empty(we))
        }
    }
    //! shexp planes: the q8 transcode contiguous at base + l*she (base + stride covers every layer), and each plane the loader kept in its file format
    if (c.n_ff_shexp > 0l) {
        let she = c.dim * c.n_ff_shexp
        if ((she % 256l) != 0l) {
            return "the shared expert's plane of {she} elements is not a whole 256-element run"
        }
        var inscope sh <- [blob_off_why("ffn_gate_shexp", t.wsh1_off, KqFmt.q8),
            blob_off_why("ffn_down_shexp", t.wsh2_off, KqFmt.q8),
            blob_off_why("ffn_up_shexp", t.wsh3_off, KqFmt.q8)]
        let ws = first_why(sh)
        return ws if (!empty(ws))
        for (l in range64(nl)) {
            for (kind in fixed_array(1, 2, 3)) {
                let p = shexp_plane(t, l, kind)
                let wp = blob_off_why("layer {l} shared expert plane {kind}", p.off, p.f)
                return wp if (!empty(wp))
            }
        }
    }
    if (!c.shared_weights && emb_kq(t)) {
        let we = blob_off_why("token_embd", t.emb_kq_off, t.emb_fmt)
        return we if (!empty(we))
    }
    //! E-series PLE gate/proj planes bind per layer at their tags (the f32 rows ride fblob); the token table / model-proj stay CPU-side
    if (has_ple(c)) {
        let ples = c.dim * c.n_embd_per_layer
        if ((ples % KQ_SB_ELEMS) != 0l) {
            return "the per-layer embedding planes of {ples} elements are not whole superblocks"
        }
        for (l in range64(c.n_layers)) {
            for (pp in ple_planes(t, l)) {
                continue if (pp.f32)
                let wp = blob_off_why("layer {l} per-layer embedding plane", pp.off, pp.f)
                return wp if (!empty(wp))
            }
        }
    }
    if (c.hyper_conn) {
        for (si in range64(long_length(t.hc_down_offs))) {
            let f = hc_site_fmts(t, si)
            let wh = first_why([blob_off_why("hyper-connection site {si} down", t.hc_down_offs[si], f.down),
                blob_off_why("hyper-connection site {si} up", t.hc_up_offs[si], f.up)])
            return wh if (!empty(wh))
        }
        let hf = hc_site_fmts(t, hc_head_site(c))
        let mf = hc_site_fmts(t, hc_head_site(c) + 1l)
        var inscope hh <- [blob_off_why("hyper-connection head down", t.hc_head_down_off, hf.down),
            blob_off_why("hyper-connection head up", t.hc_head_up_off, hf.up)]
        if (c.n_layer_nextn > 0l) {
            hh |> push(blob_off_why("NextN hyper-connection head down", t.mtp_hc_head_down_off, mf.down))
            hh |> push(blob_off_why("NextN hyper-connection head up", t.mtp_hc_head_up_off, mf.up))
        }
        let wh = first_why(hh)
        return wh if (!empty(wh))
    }
    if (has_ple_ngram(c)) {
        let wn = first_why([blob_off_why("n-gram key table", t.ple_key_off, ple_kv_fmts(t).key),
            blob_off_why("n-gram value table", t.ple_val_off, ple_kv_fmts(t).val)])
        return wn if (!empty(wn))
    }
    let cls_fmt = c.shared_weights ? t.emb_fmt : t.wcls_fmt
    return first_why([blob_off_why("output (the classifier)", t.wcls_off, cls_fmt),
        t.emb_q8 ? blob_off_why("the q8 token table", t.emb_q8_off, KqFmt.q8) : ""])
}

//! Can `t`'s LAYOUT take the blob form - the packing flags and the bind-alignment gate? What the streamed plan asks before it
//! mints the blob, and what a mapped planar image answers before the rail mints the metal flavor.
[arch(at = "../ARCHITECTURE_IMAGE.md#image-flavor-rebake")]
def metal_blob_form_ok(t : Model) : bool => empty(metal_blob_form_why(t))

//! "" where `t`'s layout takes the blob form, else what refuses it: the load mode, a packing flag, a repacking kernel
//! backend, or the first weight plane off the GPU bind alignment
def metal_blob_form_why(t : Model) : string {
    return "the weights are loaded under QuantMode.{t.quant}, the blob form is the q8 load's" if (t.quant != QuantMode.q8)
    return "the K-quant planes are repacked for a CPU kernel backend" if (t.kq_repacked)
    return "the MXFP4 expert planes are repacked for a CPU kernel backend" if (t.mx4_repacked)
    if (kernel_backend_needs_repack(active_kernel_backend())) {
        return "the active kernel backend {active_kernel_backend()} interleaves the weight planes"
    }
    return metal_blob_layout_why(t)
}

//! `nsb` scale rows of `f` at the engine stride, `rows`, landed at superblock `sb0` of `plane`, a scale plane sized at its Metal
//! device form (`metal_kq_scale_form_bytes`): the strip a superblock, or the split rows. False = the form is the engine plane
[arch(at = "../ARCHITECTURE_GPU_QUANT_PLANES.md#metal-kq-split-scale-plane"), mint_only(description = "this converts engine-stride K-quant scale rows into the Metal scale plane's form")]
def metal_kq_scale_land(f : KqFmt; rows : uint8 const?; nsb, sb0 : int64; var plane : array<uint8>) : bool {
    let form = metal_kq_scale_form_of(f)
    return false if (form == KqScaleForm.kept)
    let ssb = kq_ssb(f)
    unsafe {
        var dp = addr(plane[0])
        if (form == KqScaleForm.strip) {
            for (sb in range64(nsb)) {
                memcpy(dp + (sb0 + sb) * KQ_STRIP_BYTES, rows + sb * ssb, KQ_STRIP_BYTES)
            }
        } else {
            kq_split_scale_rows(f, rows, nsb, sb0, long_length(plane) / (KQ_STRIP_BYTES + kq_split_tail_bytes(f)), dp)
        }
    }
    return true
}

//! whether a superblock format's Metal scale form differs from its engine plane: all but q40, iq4nl, nv4, the ternary pair
//! (a bare f16 d a superblock, with no strip to split from it) and the in-place members
def metal_kq_scale_moves(f : KqFmt) : bool =>
    f != KqFmt.q40 && f != KqFmt.iq4nl && f != KqFmt.nv4 && f != KqFmt.tq2 && f != KqFmt.tq1 && !kq_dev_is_plane(f)

//! the Metal device form of a K-quant scale plane: left as the engine holds it, the strip a superblock, or scale and d rows
enum KqScaleForm {
    kept
    strip
    split
}

//! the form `f`'s scale plane takes on the Metal device: k4/k5 the strip a superblock, a format off the superblock
//! lattice and one `metal_kq_scale_moves` leaves kept, every other format split (`kq_split_scale_plane`) - the one place a
//! format's Metal scale form is decided, for every caller.
def metal_kq_scale_form_of(f : KqFmt) : KqScaleForm {
    return KqScaleForm.kept if (!kq_sb(f) || !metal_kq_scale_moves(f))
    return f == KqFmt.k4 || f == KqFmt.k5 ? KqScaleForm.strip : KqScaleForm.split
}

//! the bytes `metal_kq_scale_form` leaves of a scale plane of `n` bytes at `f`'s engine stride
def metal_kq_scale_form_bytes(f : KqFmt; n : int64) : int64 {
    let form = metal_kq_scale_form_of(f)
    return n if (form == KqScaleForm.kept || n == 0l)
    let nsb = n / kq_ssb(f)
    return form == KqScaleForm.strip ? nsb * KQ_STRIP_BYTES : kq_split_scale_bytes(f, nsb)
}

//! A K-quant scale plane `ks` of `f` put into its Metal device form (`metal_kq_scale_form_of`) in place; an empty plane
//! stays empty.
[arch(at = "../ARCHITECTURE_GPU_QUANT_PLANES.md#metal-kq-split-scale-plane"), mint_only(description = "this converts a K-quant scale plane into its Metal device form")]
def metal_kq_scale_form(f : KqFmt; var ks : array<uint8>) {
    let form = metal_kq_scale_form_of(f)
    return if (form == KqScaleForm.kept || empty(ks))
    if (form == KqScaleForm.strip) {
        compact_kq_scale_strip(ks, kq_ssb(f))
    } else {
        var @exact_size xc : array<uint8>
        kq_split_scale_plane(f, unsafe(addr<uint8 const?>(ks[0])), long_length(ks) / kq_ssb(f), xc)
        delete ks
        ks <- xc
    }
}

let METAL_KQ_SCALE_ROW = 16l   //! a superblock's scale row in a K-quant scale plane's strip and split Metal forms, the d tails behind every row

//! a superblock's scale row in `f`'s Metal form: the engine's own row where the plane is kept (2 bytes on tq2, tq1 and iq1s, 8
//! on iq1m, 16 on q40, iq4nl and nv4), the 16-byte strip in the strip and split forms
[arch(at="../ARCHITECTURE_ENGINE_FORMATS_TQ2.md#tq-metal-row")]
def metal_kq_scale_row(f : KqFmt) : int64 => kq_sb(f) && !metal_kq_scale_moves(f) ? kq_ssb(f) : METAL_KQ_SCALE_ROW

def kq_scale_d_tail(fmt : KqFmt) : int64 {
    //! A superblock's packed d-tail bytes in a kq format's split scale plane: 0 for the compact formats (k4/k5 and every kept
    //! plane - one row a superblock, no tail), 4 for k2 (d and dmin), 2 for every other format.
    let compact = fmt == KqFmt.k4 || fmt == KqFmt.k5 || (kq_sb(fmt) && !metal_kq_scale_moves(fmt))
    return compact ? 0l : (fmt == KqFmt.k2 ? 4l : 2l)
}

//! The d-tail bind offset of superblock `sb0` in a split scale plane of `nsb_total` superblocks - 0 for the compact formats.
[arch(at = "../ARCHITECTURE_GPU_QUANT_PLANES.md#metal-kq-split-scale-plane")]
def kq_scale_doff(fmt : KqFmt; nsb_total, sb0 : int64) : int64 {
    let tail = kq_scale_d_tail(fmt)
    return tail == 0l ? 0l : nsb_total * METAL_KQ_SCALE_ROW + sb0 * tail
}

[mint_only(description = "this converts a K-quant region's disk-order planes into the Metal home's quant and scale planes")]
def kq_region_to_metal_planes(f : KqFmt; qp, sp : uint8 const?; live, sb : int64; var wq, ws : array<uint8>) {
    //! `live` superblocks of a K-quant plane in disk order - `qp` its quants, `sp` its scale rows - laid at superblock `sb` of a
    //! Metal plane pair: the quants as they lie, the scale rows ahead of the pair's Metal form (`metal_kq_scale_form`, once every
    //! leaf is in)
    let qsb = kq_qsb(f)
    let ssb = kq_ssb(f)
    unsafe {
        memcpy(addr(wq[sb * qsb]), qp, uint64(live * qsb))
        memcpy(addr(ws[sb * ssb]), sp, uint64(live * ssb))
    }
}

[arch(at = "../ARCHITECTURE_GPU_QUANT_PLANES.md#metal-kq-split-scale-plane")]
def kq_bind_offs(fmt : KqFmt; plane_sb, off : int64) : tuple<qoff : uint64; soff : uint64; doff : uint64> {
    //! A kq tensor's bind offsets at element offset `off` of a plane pair of `plane_sb` superblocks in the device form: its quants,
    //! its scale rows, and its packed d row (0 for the compact formats) - the binds `kq_quants_of` / `kq_scales_of` hand back
    let sb0 = off / KQ_SB_ELEMS
    return (qoff = uint64(sb0 * kq_qsb(fmt)), soff = uint64(sb0 * metal_kq_scale_row(fmt)), doff = uint64(kq_scale_doff(fmt, plane_sb, sb0)))
}


// a superblock's `ssb` scale bytes down to its strip, in place: keep the first KQ_STRIP_BYTES of every superblock, then
// shrink. Forward byte moves are safe — every destination sits below its source (regions can overlap).
def private compact_kq_scale_strip(var ks : array<uint8>; ssb : int64) {
    let nsb = long_length(ks) / ssb
    unsafe {
        var p = addr(ks[0])
        for (sb in range64(1l, nsb)) {   // sb 0 already sits at 0
            for (i in range64(KQ_STRIP_BYTES)) {
                p[sb * KQ_STRIP_BYTES + i] = p[sb * ssb + i]
            }
        }
    }
    ks |> resize(nsb * KQ_STRIP_BYTES)
}

// ===== CPU repack regions (the backend's grp<mr> interleave, laid by the streamed mint) =====

// A repack work item is common's StreamReg (fmt: the format's stream code, 0 = q8).
// Chunking splits huge regions (the classifier) for load balance; 1024 is a multiple of every
// backend mr, so row groups never straddle a boundary.
def private push_repack(var regs : array<StreamReg>; fmt : int; off, n, d : int64) {
    var r0 = 0l
    while (r0 < d) {
        let rc = min(1024l, d - r0)
        regs |> push(StreamReg(off = off + r0 * n, n = n, d = rc, fmt = fmt))
        r0 += rc
    }
}

// Every Q8 2D weight tensor's region in qblob/qscales the mint lays in the active backend's interleaved layout. Mirrors
// forward()'s per-tensor offsets/shapes exactly; the embedding + norms live in fblob and are never touched.
def private collect_q8_regions(t : Model; var regs : array<StreamReg>) {
    let c = t.config
    let dim = c.dim
    let hidden = c.hidden_dim
    for (l in range64(c.n_layers + c.n_layer_nextn)) {   // + the MTP/NextN block at index n_layers
        let kv = layer_kv_dim(c, l)
        let qd = layer_qd(c, l)
        // K-quant-tagged weights live in the kq planes (disk order, never repacked here) — their offsets are NOT qblob offsets
        if (t.wq_offs[l] >= 0l && fmt_at(t.wq_fmt, l) == KqFmt.q8) {
            push_repack(regs, 0, t.wq_offs[l], dim, qd * (c.q_gated ? 2l : 1l))
        }
        if (t.wk_offs[l] >= 0l && fmt_at(t.wk_fmt, l) == KqFmt.q8) {   // absent on E-series shared-KV layers
            push_repack(regs, 0, t.wk_offs[l], dim, kv)
        }
        if (t.wv_offs[l] >= 0l && fmt_at(t.wv_fmt, l) == KqFmt.q8) {
            push_repack(regs, 0, t.wv_offs[l], dim, kv)
        }
        if (t.wo_offs[l] >= 0l && fmt_at(t.wo_fmt, l) == KqFmt.q8) {
            push_repack(regs, 0, t.wo_offs[l], qd, dim)
        }
        if (layer_is_recurrent(c, l)) {  // deltanet projections (kq-tagged planes repack in the kq walk)
            let cd = dn_conv_dim(c)
            if (fmt_at(t.dnqkv_fmt, l) == KqFmt.q8) {
                push_repack(regs, 0, t.dnqkv_offs[l], dim, cd)
            }
            if (fmt_at(t.dngate_fmt, l) == KqFmt.q8) {
                push_repack(regs, 0, t.dngate_offs[l], dim, c.ssm_d_inner)
            }
            if (t.dnbeta_offs[l] >= 0l && fmt_at(t.dnbeta_fmt, l) == KqFmt.q8) {   // -1 when beta/alpha ship F32 (fblob, no repack)
                push_repack(regs, 0, t.dnbeta_offs[l], dim, c.ssm_dt_rank)
            }
            if (t.dnalpha_offs[l] >= 0l && fmt_at(t.dnalpha_fmt, l) == KqFmt.q8) {
                push_repack(regs, 0, t.dnalpha_offs[l], dim, c.ssm_dt_rank)
            }
            if (fmt_at(t.dnout_fmt, l) == KqFmt.q8) {
                push_repack(regs, 0, t.dnout_offs[l], c.ssm_d_inner, dim)
            }
        }
        if (has_ple(c) && l < c.n_layers) {  // gemma-4 E-series per-layer PLE gate/proj (the emb table stays linear, unpacked)
            for (pp in ple_planes(t, l)) {
                if (!pp.f32 && pp.f == KqFmt.q8) {
                    push_repack(regs, 0, pp.off, pp.n, pp.d)
                }
            }
        }
        if (c.n_expert > 0l && l >= c.n_layer_dense_lead) {   // MoE: each expert slice is its own 2D tensor, repacked per its shape
            let ege = dim * c.n_ff_exp
            if (t.experts_mx4) {   //! native-MXFP4 stacks live in mxq/mxs and take the mx layout of the q8 walk's backend
                for (e in range64(c.n_expert)) {
                    push_repack(regs, MX4_STREAM_TAG, t.we1_offs[l] + e * ege, dim, c.n_ff_exp)
                    push_repack(regs, MX4_STREAM_TAG, t.we2_offs[l] + e * ege, c.n_ff_exp, dim)
                    push_repack(regs, MX4_STREAM_TAG, t.we3_offs[l] + e * ege, dim, c.n_ff_exp)
                }
            } else {
                for (e in range64(c.n_expert)) {
                    if (fmt_at(t.we1_fmt, l) == KqFmt.q8) {
                        push_repack(regs, 0, t.we1_offs[l] + e * ege, dim, c.n_ff_exp)
                    }
                    if (fmt_at(t.we2_fmt, l) == KqFmt.q8) {
                        push_repack(regs, 0, t.we2_offs[l] + e * ege, c.n_ff_exp, dim)
                    }
                    if (fmt_at(t.we3_fmt, l) == KqFmt.q8) {
                        push_repack(regs, 0, t.we3_offs[l] + e * ege, dim, c.n_ff_exp)
                    }
                }
            }
            if (c.n_ff_shexp > 0l) {
                let she = dim * c.n_ff_shexp
                if (shexp_plane_q8(t, l, 1)) {   //! the transcode regions the load filled: a q8-tagged plane's alone
                    push_repack(regs, 0, t.wsh1_off + l * she, dim, c.n_ff_shexp)
                }
                if (shexp_plane_q8(t, l, 2)) {
                    push_repack(regs, 0, t.wsh2_off + l * she, c.n_ff_shexp, dim)
                }
                if (shexp_plane_q8(t, l, 3)) {
                    push_repack(regs, 0, t.wsh3_off + l * she, dim, c.n_ff_shexp)
                }
            }
            if (c.moe_dense_shexp) {  // gemma4: the dense parallel shared expert repacks like a plain FFN
                if (fmt_at(t.w1_fmt, l) == KqFmt.q8) {
                    push_repack(regs, 0, t.w1_offs[l], dim, hidden)
                }
                if (fmt_at(t.w2_fmt, l) == KqFmt.q8) {
                    push_repack(regs, 0, t.w2_offs[l], hidden, dim)
                }
                if (fmt_at(t.w3_fmt, l) == KqFmt.q8) {
                    push_repack(regs, 0, t.w3_offs[l], dim, hidden)
                }
            }
        } else {
            // dense arch layer OR a glm4moe dense-lead layer (a plain FFN, no expert stacks)
            let h = layer_hidden(t, l)
            if (fmt_at(t.w1_fmt, l) == KqFmt.q8) {
                push_repack(regs, 0, t.w1_offs[l], dim, h)
            }
            if (fmt_at(t.w2_fmt, l) == KqFmt.q8) {
                push_repack(regs, 0, t.w2_offs[l], h, dim)
            }
            if (fmt_at(t.w3_fmt, l) == KqFmt.q8) {
                push_repack(regs, 0, t.w3_offs[l], dim, h)
            }
        }
    }
    if ((!c.shared_weights && t.wcls_fmt == KqFmt.q8) || t.cls_q8) {
        //! a tied table's embed reads its rows through this interleave (`embed_q8_row`)
        push_repack(regs, 0, t.wcls_off, dim, c.vocab_size)
    }
    if (c.n_layer_nextn > 0l && t.mtp_ehproj_fmt == KqFmt.q8) {   // NextN eh_proj: 2*dim -> dim
        push_repack(regs, 0, t.mtp_ehproj_off, 2l * dim, dim)
    }
    if (c.hyper_conn) {
        let hcd = hc_dim(c)
        for (si in range64(long_length(t.hc_down_offs))) {
            push_q8_repack(regs, hc_site_fmts(t, si).down, t.hc_down_offs[si], hcd, c.hc_low_rank)
            push_q8_repack(regs, hc_site_fmts(t, si).up, t.hc_up_offs[si], c.hc_low_rank, hcd)
        }
        let hf = hc_site_fmts(t, hc_head_site(c))
        push_q8_repack(regs, hf.down, t.hc_head_down_off, hcd, c.hc_low_rank)
        push_q8_repack(regs, hf.up, t.hc_head_up_off, c.hc_low_rank, hcd)
        if (c.n_layer_nextn > 0l) {   // the draft head's own head mixer pair
            let mf = hc_site_fmts(t, hc_head_site(c) + 1l)
            push_q8_repack(regs, mf.down, t.mtp_hc_head_down_off, hcd, c.hc_low_rank)
            push_q8_repack(regs, mf.up, t.mtp_hc_head_up_off, c.hc_low_rank, hcd)
        }
    }
    if (has_ple_ngram(c)) {   // qwen4exp n-gram side input: key [hc_dim x in] + value [dim x in] (the hash table is raw bytes, never repacked)
        push_q8_repack(regs, ple_kv_fmts(t).key, t.ple_key_off, ple_in_dim(c), hc_dim(c))
        push_q8_repack(regs, ple_kv_fmts(t).val, t.ple_val_off, ple_in_dim(c), dim)
    }
}

// route one kq-tagged tensor to its format's plane pair (q8 tags no-op — those live in qblob)
//! a q8-tagged plane's repack regions; a plane in another member's tag rides its own planes, which the q8 repack never reads
def private push_q8_repack(var regs : array<StreamReg>; fmt : KqFmt; off, n, d : int64) {
    if (fmt == KqFmt.q8) {
        push_repack(regs, 0, off, n, d)
    }
}

def private push_repack_kq(var regs : array<StreamReg>; fmt : KqFmt; woff, n, d : int64) {
    if (kq_sb(fmt)) {
        push_repack(regs, kq_stream_code(fmt), woff, n, d)
    }
}

// Every K-quant-tagged weight tensor's region the mint lays in the active backend's grp<mr> kq layout - the kq sibling of
// collect_q8_regions, used only when the backend carries kq slots. The tied/untied classifier is laid so too: embed_row
// gathers its rows through the grp layout.
def private collect_kq_regions(t : Model; var regs : array<StreamReg>) {
    let c = t.config
    let dim = c.dim
    for (l in range64(c.n_layers + c.n_layer_nextn)) {   // + the MTP/NextN block at index n_layers
        let kv = layer_kv_dim(c, l)
        let qd = layer_qd(c, l)
        // recurrent (deltanet) layers carry no attention projections — their kq planes are the dn triple and beta/alpha
        if (layer_is_recurrent(c, l)) {
            let cd = dn_conv_dim(c)
            push_repack_kq(regs, fmt_at(t.dnqkv_fmt, l), t.dnqkv_offs[l], dim, cd)
            push_repack_kq(regs, fmt_at(t.dngate_fmt, l), t.dngate_offs[l], dim, c.ssm_d_inner)
            push_repack_kq(regs, fmt_at(t.dnout_fmt, l), t.dnout_offs[l], c.ssm_d_inner, dim)
            if (!t.dn_ba_f32) {
                push_repack_kq(regs, fmt_at(t.dnbeta_fmt, l), t.dnbeta_offs[l], dim, c.ssm_dt_rank)
                push_repack_kq(regs, fmt_at(t.dnalpha_fmt, l), t.dnalpha_offs[l], dim, c.ssm_dt_rank)
            }
        }
        if (t.wq_offs[l] >= 0l) {
            push_repack_kq(regs, fmt_at(t.wq_fmt, l), t.wq_offs[l], dim, qd * (c.q_gated ? 2l : 1l))
        }
        if (t.wk_offs[l] >= 0l) {
            push_repack_kq(regs, fmt_at(t.wk_fmt, l), t.wk_offs[l], dim, kv)
        }
        if (t.wv_offs[l] >= 0l) {
            push_repack_kq(regs, fmt_at(t.wv_fmt, l), t.wv_offs[l], dim, kv)
        }
        if (t.wo_offs[l] >= 0l) {
            push_repack_kq(regs, fmt_at(t.wo_fmt, l), t.wo_offs[l], qd, dim)
        }
        if (has_ple(c) && l < c.n_layers) {
            for (pp in ple_planes(t, l)) {
                if (!pp.f32) {
                    push_repack_kq(regs, pp.f, pp.off, pp.n, pp.d)
                }
            }
        }
        if (c.n_expert > 0l && l >= c.n_layer_dense_lead) {
            if (!t.experts_mx4) {   // each expert slice grp-repacks independently, like the Q8 loop
                let ege = dim * c.n_ff_exp
                for (e in range64(c.n_expert)) {
                    push_repack_kq(regs, fmt_at(t.we1_fmt, l), t.we1_offs[l] + e * ege, dim, c.n_ff_exp)
                    push_repack_kq(regs, fmt_at(t.we2_fmt, l), t.we2_offs[l] + e * ege, c.n_ff_exp, dim)
                    push_repack_kq(regs, fmt_at(t.we3_fmt, l), t.we3_offs[l] + e * ege, dim, c.n_ff_exp)
                }
            }
            if (c.moe_dense_shexp) {
                push_repack_kq(regs, fmt_at(t.w1_fmt, l), t.w1_offs[l], dim, c.hidden_dim)
                push_repack_kq(regs, fmt_at(t.w2_fmt, l), t.w2_offs[l], c.hidden_dim, dim)
                push_repack_kq(regs, fmt_at(t.w3_fmt, l), t.w3_offs[l], dim, c.hidden_dim)
            }
            if (c.n_ff_shexp > 0l && l < long_length(t.wshk1_offs)) {
                if (t.wshk1_offs[l] >= 0l) {
                    push_repack_kq(regs, fmt_at(t.wsh1_fmt, l), t.wshk1_offs[l], dim, c.n_ff_shexp)
                }
                if (t.wshk2_offs[l] >= 0l) {
                    push_repack_kq(regs, fmt_at(t.wsh2_fmt, l), t.wshk2_offs[l], c.n_ff_shexp, dim)
                }
                if (t.wshk3_offs[l] >= 0l) {
                    push_repack_kq(regs, fmt_at(t.wsh3_fmt, l), t.wshk3_offs[l], dim, c.n_ff_shexp)
                }
            }
        } else {
            // dense arch layer OR a glm4moe dense-lead layer; pure-MoE arches never reach here
            let h = layer_hidden(t, l)
            push_repack_kq(regs, fmt_at(t.w1_fmt, l), t.w1_offs[l], dim, h)
            push_repack_kq(regs, fmt_at(t.w2_fmt, l), t.w2_offs[l], h, dim)
            push_repack_kq(regs, fmt_at(t.w3_fmt, l), t.w3_offs[l], dim, h)
        }
    }
    if ((!c.shared_weights && t.wcls_fmt != KqFmt.q8) || cls_kq(t)) {
        push_repack_kq(regs, c.shared_weights ? t.emb_fmt : t.wcls_fmt, t.wcls_off, dim, c.vocab_size)
    }
    if (!c.shared_weights && emb_kq(t)) {
        push_repack_kq(regs, t.emb_fmt, t.emb_kq_off, dim, c.vocab_size)
    }
    if (c.n_layer_nextn > 0l) {   // NextN eh_proj (no-op for q8 tags)
        push_repack_kq(regs, t.mtp_ehproj_fmt, t.mtp_ehproj_off, 2l * dim, dim)
    }
}

// A per-32 format's expert stacks -> the active backend's grp<mr> layout of that format (per-stack:
// a model can mix q51 downs with k4 gates, e.g. gemma-4-26B-A4B, or iq4nl32 downs with iq3s
// gates, Qwen3.8-Flash-Next). No-op unless a stack carries the tag.
def private collect_b32_regions(t : Model; var regs : array<StreamReg>; fmt : KqFmt) {
    let c = t.config
    let dim = c.dim
    let ege = dim * c.n_ff_exp
    let code = kq_stream_code(fmt)
    for (l in range64(c.n_layers)) {
        let f1q = fmt_at(t.we1_fmt, l) == fmt
        let f2q = fmt_at(t.we2_fmt, l) == fmt
        let f3q = fmt_at(t.we3_fmt, l) == fmt
        if (!(f1q || f2q || f3q)) {
            continue
        }
        for (e in range64(c.n_expert)) {
            let base = e * ege
            if (f1q) {
                push_repack(regs, code, t.we1_offs[l] + base, dim, c.n_ff_exp)
            }
            if (f2q) {
                push_repack(regs, code, t.we2_offs[l] + base, c.n_ff_exp, dim)
            }
            if (f3q) {
                push_repack(regs, code, t.we3_offs[l] + base, dim, c.n_ff_exp)
            }
        }
    }
    collect_b32_dense_regions(t, regs, fmt)
}

//! the dense attention and FFN planes tagged `fmt` (`kq_fmt_row_ok` keeps their per-32 tags), each its own 2D region
def private collect_b32_dense_regions(t : Model; var regs : array<StreamReg>; fmt : KqFmt) {
    let c = t.config
    let dim = c.dim
    let code = kq_stream_code(fmt)
    for (l in range64(c.n_layers + c.n_layer_nextn)) {
        let qd = layer_qd(c, l)
        let kv = layer_kv_dim(c, l)
        let h = layer_hidden(t, l)
        for (r in [(f = fmt_at(t.wq_fmt, l), off = l < long_length(t.wq_offs) ? t.wq_offs[l] : -1l, n = dim, d = qd * (c.q_gated ? 2l : 1l)),
                   (f = fmt_at(t.wk_fmt, l), off = l < long_length(t.wk_offs) ? t.wk_offs[l] : -1l, n = dim, d = kv),
                   (f = fmt_at(t.wv_fmt, l), off = l < long_length(t.wv_offs) ? t.wv_offs[l] : -1l, n = dim, d = kv),
                   (f = fmt_at(t.wo_fmt, l), off = l < long_length(t.wo_offs) ? t.wo_offs[l] : -1l, n = qd, d = dim),
                   (f = fmt_at(t.w1_fmt, l), off = l < long_length(t.w1_offs) ? t.w1_offs[l] : -1l, n = dim, d = h),
                   (f = fmt_at(t.w2_fmt, l), off = l < long_length(t.w2_offs) ? t.w2_offs[l] : -1l, n = h, d = dim),
                   (f = fmt_at(t.w3_fmt, l), off = l < long_length(t.w3_offs) ? t.w3_offs[l] : -1l, n = dim, d = h)]) {
            if (r.f == fmt && r.off >= 0l) {
                push_repack(regs, code, r.off, r.n, r.d)
            }
        }
    }
    collect_b32_table_regions(t, regs, fmt)
}

//! the table planes tagged `fmt` (`kq_tag` keeps their per-32 tags): the deltanet five, the shared expert's triple,
//! the classifier (the tied token table's plane), an untied token table and the NextN eh_proj, each its own 2D region
def private collect_b32_table_regions(t : Model; var regs : array<StreamReg>; fmt : KqFmt) {
    let c = t.config
    let dim = c.dim
    let code = kq_stream_code(fmt)
    for (l in range64(c.n_layers + c.n_layer_nextn)) {
        if (layer_is_recurrent(c, l)) {
            let cd = dn_conv_dim(c)
            for (r in [(f = fmt_at(t.dnqkv_fmt, l), off = t.dnqkv_offs[l], n = dim, d = cd),
                       (f = fmt_at(t.dngate_fmt, l), off = t.dngate_offs[l], n = dim, d = c.ssm_d_inner),
                       (f = fmt_at(t.dnout_fmt, l), off = t.dnout_offs[l], n = c.ssm_d_inner, d = dim),
                       (f = t.dn_ba_f32 ? KqFmt.q8 : fmt_at(t.dnbeta_fmt, l), off = t.dn_ba_f32 ? -1l : t.dnbeta_offs[l], n = dim, d = c.ssm_dt_rank),
                       (f = t.dn_ba_f32 ? KqFmt.q8 : fmt_at(t.dnalpha_fmt, l), off = t.dn_ba_f32 ? -1l : t.dnalpha_offs[l], n = dim, d = c.ssm_dt_rank)]) {
                if (r.f == fmt && r.off >= 0l) {
                    push_repack(regs, code, r.off, r.n, r.d)
                }
            }
        }
        if (has_ple(c) && l < c.n_layers) {
            for (pp in ple_planes(t, l)) {
                if (!pp.f32 && pp.f == fmt) {
                    push_repack(regs, code, pp.off, pp.n, pp.d)
                }
            }
        }
        if (c.n_ff_shexp > 0l && l < long_length(t.wshk1_offs)) {
            for (r in [(f = fmt_at(t.wsh1_fmt, l), off = t.wshk1_offs[l], n = dim, d = c.n_ff_shexp),
                       (f = fmt_at(t.wsh2_fmt, l), off = t.wshk2_offs[l], n = c.n_ff_shexp, d = dim),
                       (f = fmt_at(t.wsh3_fmt, l), off = t.wshk3_offs[l], n = dim, d = c.n_ff_shexp)]) {
                if (r.f == fmt && r.off >= 0l) {
                    push_repack(regs, code, r.off, r.n, r.d)
                }
            }
        }
    }
    if (cls_fmt_of(t) == fmt && (!c.shared_weights || emb_kq(t))) {
        push_repack(regs, code, t.wcls_off, dim, c.vocab_size)
    }
    if (!c.shared_weights && emb_kq(t) && t.emb_fmt == fmt) {
        push_repack(regs, code, t.emb_kq_off, dim, c.vocab_size)
    }
    if (c.n_layer_nextn > 0l && t.mtp_ehproj_fmt == fmt) {
        push_repack(regs, code, t.mtp_ehproj_off, 2l * dim, dim)
    }
}

//! StreamRepackFn: one region through the active backend's repack into `qp` / `sp`, read from `sqp` / `ssp` where given
//! (the streamed fill's decode temps), else in place
[mint_only(description = "this converts one streamed region's row-major planes into the active backend's interleave")]
def private stream_repack_one(fmt : int; qp, sp : void?; sqp, ssp : void const?; swidth, n, d : int64) {
    // inline on the loader/converter thread — the override-aware selectors are safe here
    unsafe {
        let sq = reinterpret<uint8 const?>(sqp)
        let ss = reinterpret<uint8 const?>(ssp)
        if (fmt == 0) {
            invoke(active_repack_q8q8(), reinterpret<int8?>(qp), reinterpret<uint8?>(sp), reinterpret<int8 const?>(sqp), ss, swidth, n, d)
            return
        }
        var rf = KqFmt.q8
        if (!kq_fmt_of_stream_code(fmt, rf)) {
            panic("stream_repack_one: region code {fmt} names no plane format")
        }
        var q = reinterpret<uint8?>(qp)
        var s = reinterpret<uint8?>(sp)
        if (rf == KqFmt.mx4) {
            invoke(active_repack_mx4(), q, s, sq, ss, n, d)
        } elif (kq_dense_b32(rf)) {
            invoke(active_repack_b32(rf), q, s, sq, ss, n, d)
        } else {
            invoke(active_repack_kq(), kq_schema_id(rf), q, s, sq, ss, n, d)
        }
    }
}

// ===== GPU tier gathers (prepared planes -> device-layout bytes) =====

//! Gather one Q8 weight stack in the file's row-major order into the GPU tier's two row-major planes - int8 quants + f16
//! halfword scales, cut into `slice_rows` parallel slices
[mint_only(description = "this converts a Q8 weight stack in file order into the GPU tier's row-major quant and halfword scale planes")]
def moe_gpu_gather_stack(t : Model; woff : int64; n, rows, slice_rows : int64; var wq : array<uint8>; var ws : array<uint8>) {
    let nb = n / Q8_BLOCK_ELEMS
    assert(rows * n <= 2147483647l, "GPU MoE stack exceeds the int32 gather-buffer rail")
    wq |> grow_resize(rows * n)
    ws |> grow_resize(rows * nb * Q8_SPB)
    unsafe {
        if (t.wscale_f16) {
            q8_gather_rows(addr<int8 const?>(t.qblob[woff]), addr<uint16 const?>(t.qscales16[woff / Q8_BLOCK_ELEMS]), null,
                n, rows, slice_rows, wq, ws)
        } else {
            q8_gather_rows(addr<int8 const?>(t.qblob[woff]), null, addr<float const?>(t.qscales[woff / Q8_BLOCK_ELEMS]),
                n, rows, slice_rows, wq, ws)
        }
    }
}

let Q8_GATHER_SLICE_ROWS = 64l   //! a cold gather's parallel slice, where a region's rows divide by it

//! a whole region's gather slice: the fixed slice where it divides the rows, else the whole region
def q8_gather_slice(rows : int64) : int64 => rows % Q8_GATHER_SLICE_ROWS == 0l ? Q8_GATHER_SLICE_ROWS : rows

//! The gather's core over raw planes: `rows` x `n` row-major Q8 rows at `wp` with their scales (f16 halfwords at `s16p`, else
//! f32 at `s32p`) into row-major int8 quants at `wq[dst_q..]` and f16 halfword scales at halfword `dst_s` of `ws`, cut into
//! `slice_rows` parallel slices
[mint_only(description = "this converts row-major Q8 rows and their scales into device quant and halfword scale planes")]
def q8_gather_rows(wp : int8 const?; s16p : uint16 const?; s32p : float const?; n, rows, slice_rows : int64;
                   var wq : array<uint8>; var ws : array<uint8>; dst_q : int64 = 0l; dst_s : int64 = 0l) {
    let nb = n / Q8_BLOCK_ELEMS
    let nslices = int(rows / slice_rows)
    unsafe {
        var wqp = addr(wq[dst_q])
        var wsp = addr<uint16?>(ws[dst_s * Q8_SPB])
        let njobs = is_job_que_available() ? min(nslices, 4 * (get_total_hw_jobs() + 1)) : 1
        maybe_parallel_for(0, nslices, njobs) $(sb, se) {
            unsafe {
                for (s in range(sb, se)) {
                    let swoff = int64(s) * slice_rows * n
                    let ssoff = int64(s) * slice_rows * nb
                    for (rr in range64(slice_rows)) {
                        for (bi in range64(nb)) {
                            //! the f32 scales take the clamped f16 rounding the mint's f16 scale plane takes
                            let si = ssoff + rr * nb + bi
                            wsp[si] = (s16p != null ? s16p[si] : uint16(f32_to_f16(clamp(s32p[si], -65504.0, 65504.0))))
                            var dst = wqp + swoff + rr * n + bi * 32l
                            let src = swoff + rr * n + bi * 32l
                            for (j in range64(32l)) {
                                dst[j] = uint8(wp[src + j])
                            }
                        }
                    }
                }
            }
        }
    }
}

//! the GGUF's 34-byte Q8_0 blocks of `tensors` (byte offset in `blob`, elements) split into the device plane pair the q8 GEMV
//! reads: 32 quant bytes a block, an f16 scale a block; each tensor's first block index back, in the list's order (the Vulkan
//! assistant drafter's upload form)
[mint_only(description = "this converts a GGUF's Q8_0 blocks into the device's quant and f16 scale planes")]
def q8_repack(blob : array<uint8>; tensors : array<tuple<boff : int64; n : int64>>; @exact_size var quants : array<uint8>;
              @exact_size var scales : array<uint16>) : array<int64> {
    var nblk = 0l
    for (te in tensors) {
        nblk += te.n / Q8_BLOCK_ELEMS
    }
    quants |> reserve(nblk * Q8_QPB)
    quants |> resize(nblk * Q8_QPB)
    scales |> reserve(nblk)
    scales |> resize(nblk)
    var bases : array<int64>
    bases |> reserve(long_length(tensors))
    var cur = 0l
    for (te in tensors) {
        bases |> push(cur)
        unsafe {
            let src = addr<uint8 const?>(blob[te.boff])
            for (b in range64(te.n / Q8_BLOCK_ELEMS)) {
                let bp = src + b * (Q8_SPB + Q8_QPB)
                scales[cur] = uint16(uint(bp[0]) | (uint(bp[1]) << 8u))
                memcpy(addr<void?>(quants[cur * Q8_QPB]), reinterpret<void?>(bp + Q8_SPB), Q8_QPB)
                cur++
            }
        }
    }
    return <- bases
}

//! One GEMM region of a GPU flavor's source form (`TowerSrc`: `rows` x `n` row-major quants at element `off` of `q`, halfword
//! scales at `off / 32` of `s16`) appended to `staging` as the Metal 34-byte block stream - the file's own Q8_0 block - at the
//! 16-byte-aligned cursor `cur`; answers the region's byte offset and advances the cursor
[mint_only(description = "this converts a source form's row-major q8 region and its halfword scales into the Metal 34-byte block stream")]
def q8_src_region_append(q : PlaneI8; s16 : PlaneU16; off, n, rows : int64; var staging : array<uint8>; var cur : uint64&) : uint64 {
    cur = (cur + 15ul) & ~15ul
    let at = cur
    let nblk = rows * n / Q8_BLOCK_ELEMS
    assert(int64(cur) + nblk * (Q8_QPB + Q8_SPB) <= long_length(staging) && off + rows * n <= q.n && off / Q8_BLOCK_ELEMS + nblk <= s16.n,
        "q8_src_region_append: the region lies past the source form or the staging")
    let qp = plane_at(q, off)
    let sp = plane_at(s16, off / Q8_BLOCK_ELEMS)
    unsafe {
        var dst = addr(staging[int64(cur)])
        let njobs = is_job_que_available() ? min(int(rows), 4 * (get_total_hw_jobs() + 1)) : 1
        let nb = n / Q8_BLOCK_ELEMS
        maybe_parallel_for(0, int(rows), njobs) $(rb, re) {
            unsafe {
                for (bi in range64(int64(rb) * nb, int64(re) * nb)) {
                    var blk = dst + bi * (Q8_QPB + Q8_SPB)
                    *reinterpret<uint16?>(blk) = sp[bi]
                    memcpy(blk + Q8_SPB, qp + bi * Q8_QPB, Q8_QPB)
                }
            }
        }
    }
    cur += uint64(nblk * (Q8_QPB + Q8_SPB))
    return at
}

//! One row-major Q8_0 region (int8 quants, halfword scales - a GPU staging's form) into the Metal 34-byte block stream: an
//! f16 scale and 32 quants a block, row-major, each scale copied as stored
[mint_only(description = "this converts a row-major Q8_0 region into the Metal 34-byte block stream")]
def q8_region_to_metal_blob(qp : int8 const?; hp : uint16 const?; n, rows : int64; var dst : uint8?) {
    let nb = n / Q8_BLOCK_ELEMS
    let njobs = is_job_que_available() ? min(int(rows), 4 * (get_total_hw_jobs() + 1)) : 1
    maybe_parallel_for(0, int(rows), njobs) $(rb, re) {
        unsafe {
            for (rr in range64(int64(rb), int64(re))) {
                for (bi in range64(nb)) {
                    var blk = dst + (rr * nb + bi) * 34l
                    *reinterpret<uint16?>(blk) = hp[rr * nb + bi]
                    memcpy(blk + 2l, qp + rr * n + bi * 32l, 32l)
                }
            }
        }
    }
}

//! The codebook formats' two-word device scale row: word 0 = the plane row's f16 d with iq4xs's
//! scales_h above it, word 1 = the eight 4-bit fields (scales_l, or s) packed from the row's eight
//! decoded sub-scale bytes (iq4xs's ls - 32 or the iq3 pair's 1 + 2s).
def private pack_iq_dev_row(fmt : KqFmt; var out : uint8?; d : uint8 const?; sc : uint8 const?) {
    unsafe {
        out[0] = d[0]
        out[1] = d[1]
        var hi = 0u
        var lo = 0u
        for (ib in range64(8l)) {
            let v = int(int8(sc[ib]))
            let f = uint(fmt == KqFmt.iq4xs ? v + 32 : (v - 1) >> 1)
            lo |= (f & 15u) << uint(4l * ib)
            hi |= ((f >> 4u) & 3u) << uint(2l * ib)
        }
        out[2] = uint8(hi & 0xFFu)
        out[3] = uint8(hi >> 8u)
        for (b in range64(4l)) {
            out[4l + b] = uint8((lo >> uint(8l * b)) & 0xFFu)
        }
    }
}

//! Gather one per-32 expert stack (q51, iq4nl32) in the file's order into the GPU tier's device planes: the disk layout
//! (`kq_qsb` quant bytes a 32-block, `kq_sbytes` scale bytes a row, row-major)
def private moe_gpu_gather_stack_b32(qplane, splane : array<uint8>; fmt : KqFmt; woff : int64; n, rows, slice_rows : int64;
                                     var wq : array<uint8>; var ws : array<uint8>) {
    let nb = n / Q8_BLOCK_ELEMS
    let qb = kq_qsb(fmt)
    assert(n % Q8_BLOCK_ELEMS == 0l, "GPU MoE per-32 gather: row length must be a 32-block multiple")
    assert(rows * nb * qb <= 2147483647l, "GPU MoE per-32 stack exceeds the int32 gather-buffer rail")
    let qrow = nb * qb
    let srow = kq_sbytes(fmt, nb)
    wq |> grow_resize(rows * qrow)
    ws |> grow_resize(rows * srow)
    let nslices = int(rows / slice_rows)
    unsafe {
        let b0 = woff / Q8_BLOCK_ELEMS
        let qp = addr<uint8 const?>(qplane[b0 * qb])
        let sp = addr<uint8 const?>(splane[kq_soff(fmt, b0)])
        var wqp = addr(wq[0])
        var wsp = addr(ws[0])
        let nrows = nslices * int(slice_rows)
        let njobs = is_job_que_available() ? min(nrows, 4 * (get_total_hw_jobs() + 1)) : 1
        maybe_parallel_for(0, nrows, njobs) $(rowb, rowe) {   //! a row a unit: one slice alone still spreads over the lanes
            unsafe {
                for (row in range(rowb, rowe)) {
                    let rr = int64(row)
                    let ri = rr % slice_rows
                    let sliceQ = (rr - ri) * qrow
                    let sliceS = (rr - ri) * srow
                    for (bi in range64(nb)) {
                        var dq = wqp + rr * qrow + bi * qb
                        let rq = qp + sliceQ + ri * qrow + bi * qb
                        for (m in range64(qb)) {
                            dq[m] = rq[m]
                        }
                    }
                    memcpy(reinterpret<void?>(wsp + rr * srow), reinterpret<void const?>(sp + sliceS + ri * srow), srow)
                }
            }
        }
    }
}

//! one stack of per-32 format `fmt` gathered off its own plane pair
[mint_only(description = "this converts a per-32 weight stack into the GPU tier's device layout")]
def moe_gpu_gather_b32_stack(t : Model; fmt : KqFmt; woff : int64; n, rows, slice_rows : int64; var wq : array<uint8>;
                             var ws : array<uint8>) {
    kq_plane_pair(t, fmt) $(q, s) {
        moe_gpu_gather_stack_b32(q, s, fmt, woff, n, rows, slice_rows, wq, ws)
    }
}

//! Gather one native-MXFP4 expert stack in the file's order into the GPU tier's device planes: the disk layout (16 nibble
//! bytes and one E8M0 byte a 32-block, row-major)
[mint_only(description = "this converts an MXFP4 expert stack in file order into the GPU tier's device planes")]
def moe_gpu_gather_stack_mx4(t : Model; woff : int64; n, rows, slice_rows : int64; var wq : array<uint8>; var ws : array<uint8>) {
    let nb = n / Q8_BLOCK_ELEMS
    assert(n % Q8_BLOCK_ELEMS == 0l, "GPU MoE mx4 gather: row length must be a 32-block multiple")
    assert(rows * nb * MX4_QB <= 2147483647l, "GPU MoE mx4 stack exceeds the int32 gather-buffer rail")
    wq |> grow_resize(rows * nb * MX4_QB)
    ws |> grow_resize(rows * nb * MX4_SB)
    let nslices = int(rows / slice_rows)
    let qrow = nb * MX4_QB
    let srow = nb * MX4_SB
    unsafe {
        let b0 = woff / Q8_BLOCK_ELEMS
        let qp = addr<uint8 const?>(t.mxq[b0 * MX4_QB])
        let sp = addr<uint8 const?>(t.mxs[b0 * MX4_SB])
        var wqp = addr(wq[0])
        var wsp = addr(ws[0])
        let nrows = nslices * int(slice_rows)
        let njobs = is_job_que_available() ? min(nrows, 4 * (get_total_hw_jobs() + 1)) : 1
        maybe_parallel_for(0, nrows, njobs) $(rowb, rowe) {   //! a row a unit: one slice alone still spreads over the lanes
            unsafe {
                for (row in range(rowb, rowe)) {
                    let rr = int64(row)
                    let ri = rr % slice_rows
                    let sliceQ = (rr - ri) * qrow
                    let sliceS = (rr - ri) * srow
                    for (bi in range64(nb)) {
                        var dq = wqp + rr * qrow + bi * MX4_QB
                        let rq = qp + sliceQ + ri * qrow + bi * MX4_QB
                        for (m in range64(MX4_QB)) {
                            dq[m] = rq[m]
                        }
                        wsp[rr * nb + bi] = sp[sliceS + ri * srow + bi]
                    }
                }
            }
        }
    }
}

// Gather one K-quant weight stack in the file's order into the GPU tier's device planes — quant payloads
// row-major per superblock in the k/k+16 nibble pairing, plus the device scale rows (decoded 20 B, or
// the codebook formats' two words).
[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#kq-subblock-planes"), arch(at = "../ARCHITECTURE_ENGINE_FORMATS_NV4.md#nv4-site-scale"), mint_only(description = "this converts a K-quant weight stack into the GPU tier's device layout")]
//! The MoE stack's kq gather: `rows` rows of format `fmt` from the Model's planes at `woff` into the device layout, `wq` and
//! `ws` grown to hold them; the nv4 rows' site-scale word read a slice off the model's table.
def moe_gpu_gather_stack_kq(t : Model; fmt : KqFmt; woff : int64; n, rows, slice_rows : int64;
                            @exact_size var wq : array<uint8>; @exact_size var ws : array<uint8>) {
    let nsb = n / KQ_SUPERBLOCK_ELEMS
    let qsb = kq_qsb(fmt)
    let dssb = kq_ssb(fmt)
    let dev_qsb = kq_dev_qsb(fmt)
    assert(rows * nsb * dev_qsb <= 2147483647l, "GPU MoE kq stack exceeds the int32 gather-buffer rail")
    wq |> grow_resize(rows * nsb * dev_qsb)
    ws |> grow_resize(rows * nsb * kq_dev_ssb(fmt))
    var slice_site_words <- [for (sl in range64(fmt == KqFmt.nv4 ? rows / slice_rows : 0l)); float_bits_to_uint(site_scale(t.site_scale, fmt, woff + sl * slice_rows * n))]
    unsafe {
        let sb0 = woff / KQ_SUPERBLOCK_ELEMS
        kq_gather_rows_dev(fmt, addr<uint8 const?>(t.kq[int(fmt)].q[sb0 * qsb]), addr<uint8 const?>(t.kq[int(fmt)].s[sb0 * dssb]),
            n, rows, slice_rows, wq, ws, 0l, 0l, slice_site_words)
    }
    delete slice_site_words
}

//! nv4's device unit at `unit_out` and its site-scale word at `site_out`, off a superblock's k4-tiled quants and its gathered
//! scale row (the UE4M3 bytes, then the site-scale word)
[arch(at = "../ARCHITECTURE_ENGINE_FORMATS_NV4.md#nv4-planes")]
def nv4_dev_unit(var unit_out, site_out : uint8?; k4_quants, scale_row : uint8 const?) {
    unsafe {
        for (g in range64(KQ_SB_ELEMS / KQ_B32_ELEMS)) {
            for (j in range64(8l)) {
                let a = uint(k4_quants[g * 16l + j])
                let b = uint(k4_quants[g * 16l + j + 8l])
                unit_out[g * 16l + j] = uint8((a & 15u) | ((b & 15u) << 4u))
                unit_out[g * 16l + 8l + j] = uint8((a >> 4u) | (b & 0xF0u))
            }
        }
        for (i in range64(NV4_SSB)) {
            unit_out[NV4_QSB + i] = scale_row[i]
        }
        for (i in range64(NV4_DEV_SSB)) {
            site_out[i] = scale_row[NV4_SSB + i]
        }
    }
}

//! The kq gather's core over raw planes: `rows` x `n` K-quant rows at `qp` in disk order with their scale rows at `sp` into the
//! device layout at byte `dst_q` of `wq` and
//! `dst_s` of `ws`; `slice_site_words` a slice's site-scale word (nv4's), empty elsewhere. The MoE stack gather and the towers gather through it.
[mint_only(description = "this converts disk-order K-quant rows into the discrete homes' device layout")]
def kq_gather_rows_dev(fmt : KqFmt; qp, sp : uint8 const?; n, rows, slice_rows : int64;
                       var wq : array<uint8>; var ws : array<uint8>; dst_q, dst_s : int64; slice_site_words : array<uint>) {
    let nsb = n / KQ_SUPERBLOCK_ELEMS
    let qsb = kq_qsb(fmt)    // the plane's quant stride a superblock; the device's is dev_qsb
    let dssb = kq_ssb(fmt)   // disk/plane scale stride; device rows decode to kq_dev_ssb(fmt)
    let dev_ssb = kq_dev_ssb(fmt)
    let dev_qsb = kq_dev_qsb(fmt)
    let nv4 = fmt == KqFmt.nv4
    let two_word_row = kq_two_word_row(fmt)
    assert(n % KQ_SUPERBLOCK_ELEMS == 0l, "GPU kq gather: row length must be a superblock multiple")
    let nslices = int(rows / slice_rows)
    let qrow = nsb * qsb
    let srow = nsb * dssb
    unsafe {
        var wqp = addr(wq[dst_q])
        var wsp = addr(ws[dst_s])
        let site_words = long_length(slice_site_words) > 0l ? addr<uint const?>(slice_site_words[0]) : null
        let nrows = nslices * int(slice_rows)
        let njobs = is_job_que_available() ? min(nrows, 4 * (get_total_hw_jobs() + 1)) : 1
        maybe_parallel_for(0, nrows, njobs) $(rowb, rowe) {   //! a row a unit: one slice alone still spreads over the lanes
            unsafe {
                for (row in range(rowb, rowe)) {
                    let rr = int64(row)
                    let ri = rr % slice_rows
                    let site_word = site_words != null ? site_words[(rr - ri) / slice_rows] : 0u
                    let sliceQ = (rr - ri) * qrow
                    let sliceS = (rr - ri) * srow
                    for (sbi in range64(nsb)) {
                        let unit = rr * nsb + sbi
                        var nv4_quants : uint8[int(NV4_QSB)]   // the arms below fill both; `nv4_dev_unit` lays the device unit off them
                        var nv4_scale_row : uint8[int(KQ_DEV_SSB)]
                        var dq = nv4 ? addr(nv4_quants[0]) : wqp + unit * dev_qsb
                        var dsc = nv4 ? addr(nv4_scale_row[0]) : wsp + unit * dev_ssb
                        let rq = qp + sliceQ + ri * qrow + sbi * qsb
                        let rs = sp + sliceS + ri * srow + sbi * dssb
                        if (fmt == KqFmt.q40 || fmt == KqFmt.iq4xs || fmt == KqFmt.iq3s4 || fmt == KqFmt.k3 || fmt == KqFmt.iq3s || fmt == KqFmt.iq3xxs || fmt == KqFmt.iq4nl || fmt == KqFmt.nv4 || fmt == KqFmt.k2 || fmt == KqFmt.tq2 || fmt == KqFmt.tq1 || fmt == KqFmt.iq2s || fmt == KqFmt.iq2xs || fmt == KqFmt.iq2xxs || kq_dev_is_plane(fmt)) {
                            for (m in range64(qsb)) {   // disk bytes already in the device form (k/k+16 pairs; k3's lanes)
                                dq[m] = rq[m]
                            }
                        } else {
                            for (m in range64(128l)) {   // re-pair disk k/k+32 nibbles to k/k+16
                                let k = (m / 16l) * 32l + m % 16l
                                let lo = fmt == KqFmt.k6 ? k6_nib(rq, k) : k45_nib(rq, k)
                                let hi = fmt == KqFmt.k6 ? k6_nib(rq, k + 16l) : k45_nib(rq, k + 16l)
                                dq[m] = uint8(lo | (hi << 4u))
                            }
                        }
                        if (fmt == KqFmt.k5) {
                            for (bj in range64(32l)) {
                                let k = (bj / 4l) * 32l + (bj % 4l) * 4l
                                var hb = 0u
                                for (tt in range64(4l)) {
                                    hb |= k5_hbit(rq + 128l, k + tt) << uint(tt)
                                    hb |= k5_hbit(rq + 128l, k + 16l + tt) << uint(4l + tt)
                                }
                                dq[128l + bj] = uint8(hb)
                            }
                        } elif (fmt == KqFmt.k6) {
                            for (p in range64(64l)) {
                                dq[128l + p] = rq[128l + p]
                            }
                        }
                        if (two_word_row) {   // the plane row (d, then the eight decoded sub-scale bytes at 4) packs to two words
                            pack_iq_dev_row(fmt, dsc, rs, rs + 4l)
                        } elif (kq_dev_is_plane(fmt)) {
                            for (idx in range64(dssb)) {
                                dsc[idx] = rs[idx]
                            }
                        } elif (fmt == KqFmt.tq2 || fmt == KqFmt.tq1) {
                            dsc[0] = rs[0]
                            dsc[1] = rs[1]
                        } elif (fmt == KqFmt.k6 || fmt == KqFmt.q40 || fmt == KqFmt.k3 || fmt == KqFmt.iq4nl || fmt == KqFmt.nv4 || fmt == KqFmt.k2 || fmt == KqFmt.iq2s || fmt == KqFmt.iq2xs) {   // rows already in the decoded device form
                            for (idx in range64(dssb)) {
                                dsc[idx] = rs[idx]
                            }
                            for (idx in range64(dssb, KQ_DEV_SSB)) {
                                dsc[idx] = uint8((site_word >> uint((idx - 16l) * 8l)) & 0xFFu)
                            }
                        } else {
                            for (idx in range64(4l)) {   // f16 d + f16 dmin verbatim
                                dsc[idx] = rs[idx]
                            }
                            for (blk in range64(8l)) {   // decode the 6-bit sc/mn packing
                                let sm = k4_sc_mn(rs + 4l, blk)
                                dsc[4l + blk] = uint8(sm.x)
                                dsc[12l + blk] = uint8(sm.y)
                            }
                        }
                        if (nv4) {
                            nv4_dev_unit(wqp + unit * dev_qsb, wsp + unit * dev_ssb, addr(nv4_quants[0]), addr(nv4_scale_row[0]))
                        }
                    }
                }
            }
        }
    }
}

// ===== the VAD's device weight slab =====

//! The element offsets of the VAD's tensors in its one weight slab, the layout both GPU drivers upload.
struct VadSlabOffs {
    stft : int64
    c1w : int64
    c1b : int64
    c2w : int64
    c2b : int64
    c3w : int64
    c3b : int64
    c4w : int64
    c4b : int64
    ih : int64
    hh : int64
    lb : int64
    fw : int64
    fb : int64
}

//! `src` appended to the slab, answering its element offset
def private sv_slab_put(var slab : array<float>; src : array<float>) : int64 {
    let off = long_length(slab)
    slab |> push_from(src)
    return off
}

//! `src` [rows][cols] appended to the slab transposed, [cols][rows], answering its element offset
def private sv_slab_put_t(var slab : array<float>; src : array<float>; rows, cols : int64) : int64 {
    var t : array<float>
    transpose_ct(src, rows, cols, t)
    return sv_slab_put(slab, t)
}

//! a VAD model's tensors end to end into `m.slab` and the slab's FNV-1a hash: the STFT basis [stft_ch][nfft] and the
//! LSTM's two weight planes [4 hidden][hidden] transposed (k-major, so a kernel's lanes read consecutive output rows),
//! each conv in its load-time [cin][3][cout] layout. `m` is `dasllama_vad`'s `VadModel`, which requires this file.
def vad_build_slab(var m : auto(VadT); stft_ch, nfft, hidden : int64) {
    m.slab |> clear()
    var o : VadSlabOffs   // nolint:STYLE013 — each offset is the slab's length after the put before it: a constructor's argument order is undefined
    o.stft = sv_slab_put_t(m.slab, m.stft, stft_ch, nfft)
    o.c1w = sv_slab_put(m.slab, m.conv1_w)
    o.c1b = sv_slab_put(m.slab, m.conv1_b)
    o.c2w = sv_slab_put(m.slab, m.conv2_w)
    o.c2b = sv_slab_put(m.slab, m.conv2_b)
    o.c3w = sv_slab_put(m.slab, m.conv3_w)
    o.c3b = sv_slab_put(m.slab, m.conv3_b)
    o.c4w = sv_slab_put(m.slab, m.conv4_w)
    o.c4b = sv_slab_put(m.slab, m.conv4_b)
    o.ih = sv_slab_put_t(m.slab, m.lstm_ih, 4l * hidden, hidden)
    o.hh = sv_slab_put_t(m.slab, m.lstm_hh, 4l * hidden, hidden)
    o.lb = sv_slab_put(m.slab, m.lstm_b)
    o.fw = sv_slab_put(m.slab, m.final_w)
    o.fb = long_length(m.slab)
    m.slab |> push(m.final_b)
    m.slab_offs = o
    var h = 0xcbf29ce484222325ul
    for (v in m.slab) {
        h = (h ^ uint64(unsafe(reinterpret<uint>(v)))) * 0x100000001b3ul
    }
    m.slab_key = h
}

// ===== hook registration (the loader in dasllama_common reaches back through these) =====

[init, mint_only(description = "this converts nothing itself: it registers the mint's layout hooks - the streamed region repack and the GPU tier gathers")]
def private register_layout_hooks {
    register_model_layout(@@moe_gpu_gather_stack, @@moe_gpu_gather_stack_kq, @@moe_gpu_gather_b32_stack, @@moe_gpu_gather_stack_mx4)
    register_stream_layout(@@collect_q8_regions, @@collect_kq_regions, @@collect_b32_regions,
        @@stream_repack_one, @@metal_blob_form_why, @@metal_kq_scale_land, @@metal_kq_scale_form_bytes)
}
