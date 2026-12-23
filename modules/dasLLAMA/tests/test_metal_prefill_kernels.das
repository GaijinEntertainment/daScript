options gen2
options stack = 524288   // every dasLLAMA program root takes this budget
options _function_length = 0        // per-kernel gates: hand-bound buffers/uniforms + dispatch + oracle compare, one flat run each
options _cyclomatic_complexity = 0  // same — the arm ladders follow the kernel's own binding/variant axes
options _dasllama_internal = true
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends

require dastest/testing_boost public
require daslib/math_bits           // float<->uint bits — the selection buffer pun
require dasllama/dasllama_math
require dasllama/dasllama_convert  // used only inside the Apple static_if half; off-Apple lint sees the branch compiled out
require dasllama/dasllama_gemm_schema  // kq_qsb — the ONE per-format quant-plane stride source
require dasllama/dasllama_kqformat  // KqFmt: the expert GEMV and per-32 mul_mm cells' format key
require dasllama/dasllama_kv_dtype  // KVDtype: the masked flash's codec legs
require ?das_metal dasllama/dasllama_metal_prefill  // the Phase-6 prefill kernel set (Apple builds)
require ?das_metal dasllama/dasllama_metal_kernels  // the Wave C MoE routing kernel set (Apple builds)
require dasllama/dasllama_gpu_kernels_common  // gk_half_pairs: the bf16 projection cell's stamp pick, the dispatcher's
require ?das_metal dasllama/dasllama_metal_common   // the pipeline globals the generated builders read
require ?das_metal metal/das_metal_boost  // device/pipeline/buffer plumbing + the leak gate
require ?das_metal _metal_kernel_common   // the MetalCell record, check_buf, the device shell, fixtures
require ?das_metal _metal_kq_kernels   // kq_mm_form_kernel / kq_dq_kernel: the dense kq kernel pickers
require ?das_metal _rows8_probe   // rows8_probe_ok: the affine eight-row mixer cell's layout skip
require daslib/f16_cvt  // f32_to_f16: the q51 gates hand-pack f16 d/m scale halfwords
require dasllama/dasllama_tts_blocks
require dasllama/dasllama_gpu_math   // nolint:STYLE030,LINT019 — tts_tanh, tts_hash_normal, sigmoid_f32: the StyleTTS2 gates' CPU forms, inside the Apple half alone
require dasllama/dasllama_tower
require dasllama/dasllama_gemma4a   // gemma4a_attn_scales - the family's attention scales the RPE cells feed
require dasllama/dasllama_moe
require dasllama/dasllama_common
require dasllama/dasllama_rope   // build_rope_tabs - the Pk rope gates' tables
require _attn_oracle
require _compares   // Bar, Shape: the cells' bars; mismatch_rel
require _kernel_oracles   // padded_bases: the MoE route's padded-CSR prefix the GEMM cells read too; rope_tab_ref
require _moe_routing_oracles   // the half router cell's planes, oracle and compares the discrete homes' cells share
require _tts_kernel_oracles   // the StyleTTS2 cells' fixtures and double forms the Vulkan TTS cells share
require _vad_oracle   // the silero VAD cells' fixture and references the Vulkan cells share
require _rnnt_oracle   // the transducer cells' fixture and references the Vulkan cells share
require _ctc_oracle   // the CTC pick cells' fixture, cases and reference the Vulkan cell shares
require _nmt_oracle   // the Bergamot step cells' fixtures and references the Vulkan cells share
require ?das_metal dasllama/dasllama_metal_nmt   // the Bergamot step's three stamps
require daslib/jobque_boost
require math

// The Phase-6 GPU prefill kernels vs their dasLLAMA CPU twins on synthetic data. rmsnorm /
// rope / swiglu / attention compare within the shared fp tolerance (reduction order, hardware
// exp vs the CPU's exp/exp4 — all inside 1e-4 relative); the residual add is bit-exact (one
// fadd both sides); the blob GEMV gets exact-arithmetic data (pow2 scales). Without das_metal in
// the build, or with no Metal device, every check skips; a Metal-4 twin leg also skips without
// the Metal-4 tensor toolchain, and the affine eight-row mixer cell where the rows8 layout probe
// finds the matrix unit's cooperative layout another generation's (the engine keeps the form off); a far cell skips by name
// where the device makes no buffer of its planes' length or cannot hold them all.

// attention shape: GQA with 2 queries per kv head, small enough to hand-oracle; NPOS is
// deliberately NOT a 32-multiple (np32 = 64) so the padded-slab rails are exercised
let NPOS = 48
let NP32 = 64                           // ceil32(NPOS) — the padded slab / buffer row count
let HEAD_SIZE = 32
let N_HEADS = 4
let N_KV_HEADS = 2
let KV_MUL = N_HEADS / N_KV_HEADS
let QD = N_HEADS * HEAD_SIZE            // 128
let KV_DIM = N_KV_HEADS * HEAD_SIZE     // 64

// rmsnorm / swiglu / add shapes
let NROWS = 6
let DIM = 128
let HIDDEN = 64
let EPS = 1.0e-5

let private BAR_FP = Bar(rel = 1e-4, poison_scaled = true)   //! the shared fp bar (fapprox); the poisoned last element moves 0.5 of its magnitude floored at 1

//! GENERIC (untyped dev/queue) so it instantiates only inside the Apple static_if.
let private QKR_V_NONE = 0
let private QKR_V_FK = 1     //! the k heads store V: the raw k row under its own rms (a layer with no v plane)
let private QKR_V_NORM = 2   //! the k heads norm the V panel's rows in place, weightless (gemma-4's v-norm)

//! the window's q/k norm and rope in place over its panels, and under `vmode` the V panel's rows: with no arm the V panel stands
[arch(at="../ARCHITECTURE_GPU_PREFILL.md#prefill-twin-dual-store")]
def private qk_rope_gate(t : T?; var dev, queue; hx, donorm, neox, partial : bool; vmode : int = QKR_V_NONE) {
    let tag = "qk_rope{hx ? " hx" : ""}{donorm ? " norm" : ""}{neox ? " neox" : ""}{partial ? " part" : ""} v={vmode}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kr = kernel_of(@@enc_pf_qkn)
        let krh = kernel_of(@@enc_pf_qkn_hx)
        var pso = hx ? (mc |> keep_stamp(krh, err)) : (mc |> keep_stamp(kr, err))
        return if (!pso_ok(t, tag, pso, err))
        let nreal = 6
        let npad = hx ? 2 : 0
        let nrows = nreal + npad
        let hs = HEAD_SIZE
        let nh = N_HEADS
        let nk = N_KV_HEADS
        let rstride = nh * hs
        let kvd = nk * hs
        let k_panel_lead = 24   //! the K panel's rows sit this many floats into their buffer
        let rot = partial ? hs / 2 : hs
        let halfr = rot / 2
        var inscope xv, kv, vv, wv, tc, ts, want, wantk, wantv : array<float>
        xv |> resize(nrows * rstride)
        kv |> resize(k_panel_lead + nrows * kvd)
        vv |> resize(k_panel_lead + nrows * kvd)
        wv |> resize(2 * hs)
        tc |> resize(nreal * halfr)
        ts |> resize(nreal * halfr)
        for (k in range(nrows * rstride)) {
            xv[k] = 0.19 * float(k % 29) - 1.7
        }
        for (k in range(k_panel_lead + nrows * kvd)) {
            kv[k] = 0.17 * float(k % 23) - 1.5
            vv[k] = 0.13 * float(k % 19) - 1.1
        }
        for (k in range(2 * hs)) {
            wv[k] = 0.8 + 0.05 * float(k % 7) + (k >= hs ? 0.1 : 0.0)
        }
        for (k in range(nreal * halfr)) {
            tc[k] = cos(0.03 * float(k % 83))
            ts[k] = sin(0.03 * float(k % 83))
        }
        want := xv
        wantk := kv
        wantv := vv
        var inscope ones <- [for (_k in range(hs)); 1.0]
        unsafe {
            for (p in range(nreal)) {
                for (h in range(nk)) {
                    let rb = k_panel_lead + p * kvd + h * hs
                    if (vmode == QKR_V_FK) {
                        rmsnorm(addr(wantv[rb]), addr<float const?>(kv[rb]), addr<float const?>(ones[0]), int64(hs), EPS)
                    } elif (vmode == QKR_V_NORM) {
                        rmsnorm(addr(wantv[rb]), addr<float const?>(vv[rb]), addr<float const?>(ones[0]), int64(hs), EPS)
                    }
                }
                if (donorm) {
                    for (h in range(nh)) {
                        let rb = p * rstride + h * hs
                        rmsnorm(addr(want[rb]), addr<float const?>(want[rb]), addr<float const?>(wv[0]), int64(hs), EPS)
                    }
                    for (h in range(nk)) {
                        let rb = k_panel_lead + p * kvd + h * hs
                        rmsnorm(addr(wantk[rb]), addr<float const?>(wantk[rb]), addr<float const?>(wv[hs]), int64(hs), EPS)
                    }
                }
                rope_tab_ref(want, p * rstride, hs, rot, rstride, neox, tc, ts, p * halfr)
                rope_tab_ref(wantk, k_panel_lead + p * kvd, hs, rot, kvd, neox, tc, ts, p * halfr)
            }
        }
        var moved = 0
        for (k in range(nreal * rstride)) {
            moved += fapprox(want[k], xv[k]) ? 0 : 1
        }
        t |> success(moved > 0, "{tag}: oracle is not the identity ({moved} moved)")
        let bx = mc |> io_(xv)
        let bk = mc |> io_(kv)
        let bv = mc |> io_(vv)
        let bw = mc |> in_(wv)
        let btc = mc |> in_(tc)
        let bts = mc |> in_(ts)
        let bxh = hx ? (mc |> out_words(nrows * rstride, float16(-77.0))) : -1
        var ka = GkQknRopeArgs(kvd = uint(kvd), hs = uint(hs), half = uint(halfr), neox = neox || partial ? 1u : 0u, nh = uint(nh),
            kwoff = uint(hs), eps = EPS, win = 1u, kbase = uint(k_panel_lead), kvrow = uint(kvd), qrow = uint(rstride), cosrow = uint(halfr),
            nreal = uint(nreal), skipnorm = donorm ? 0u : 1u, hscale = 1.0, vbase = uint(k_panel_lead), vfk = vmode == QKR_V_FK ? 1u : 0u,
            vnorm = vmode == QKR_V_NORM ? 1u : 0u)
        let nwg = int64(nh + nk)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            if (hx) {
                invoke(krh.enc, enc, pso, mc.buf[bx], mc.buf[bk], mc.buf[bk], 0ul, mc.buf[bv], 0ul, mc.buf[btc], 0ul, mc.buf[bw], mc.buf[bts],
                    mc.buf[btc], mc.buf[bxh], mc.buf[bv], ka, nwg, int64(nrows), int64(hs / 2))
            } else {
                invoke(kr.enc, enc, pso, mc.buf[bx], mc.buf[bk], mc.buf[bk], 0ul, mc.buf[bv], 0ul, mc.buf[btc], 0ul, mc.buf[bw], mc.buf[bts],
                    mc.buf[btc], mc.buf[bv], ka, nwg, int64(nrows), int64(hs / 2))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bx], want, BAR_FP, Shape(row_width = rstride, head_width = hs))
        check_buf(t, "{tag} K panel", mc.buf[bk], wantk, BAR_FP, Shape(row_width = kvd, head_width = hs))
        if (vmode == QKR_V_NONE) {
            check_buf_exact(t, "{tag} V panel untouched", mc.buf[bv], vv)
        } else {
            check_buf(t, "{tag} V panel", mc.buf[bv], wantv, BAR_FP, Shape(row_width = kvd, head_width = hs))
            var inscope got <- buf_download(mc.buf[bv], length(vv), type<float>)
            t |> success(check_count(got, vv, BAR_FP) > 0, "{tag}: the V rows moved off their input")
        }
        if (hx) {
            check_hx_narrow(t, "{tag} f16 twin", mc.buf[bxh], mc.buf[bx], nrows * rstride, nrows * rstride)
        }
    }
}

//! the key range each trio query row attends and its score transforms: `uend` 0 = causal; `uend` > 0 = the queries at
//! [ulo, uend) attend up to uend (a uniform span of media rows, the fused eval_embd_span_ contract) while the rest stay
//! causal - the legacy whole-eval span is ulo 0, uend qoff + npos; `window` > 0 = a sliding layer's floor, query-based
//! even for span rows; `qoff` = the continuation's existing context rows
struct private AttnKeys {
    qoff : int
    window : int
    ulo : int
    uend : int
    softcap : float
    hass : int
}

//! The sgmat attention trio (QK^T -> rowstat -> P.V) vs `attn_row_oracle` over the driver's padded rows: queries to 32, keys (context + chunk) to 64.
//! `far_kv`: the K and V panels' rows a far stride apart; `far_slab`: the score slab and its stats a far row extent a head
def private attn_trio_gate(t : T?; var dev, queue; head_size, n_heads, n_kv_heads, npos : int; mm : bool; keys : AttnKeys = AttnKeys();
                           far_kv : bool = false; far_slab : bool = false) {
    let kv_mul = n_heads / n_kv_heads
    let qd = n_heads * head_size
    let kv_dim = n_kv_heads * head_size
    let nk = keys.qoff + npos
    let nkp = (nk + 63) / 64 * 64           // 64-padded key extent (the driver's nk64)
    let qp = (npos + 31) / 32 * 32          // padded query rows (continuation: != nkp)
    let tag = "attention trio (hs={head_size}, mm={mm}, qoff={keys.qoff}, w={keys.window}, span=[{keys.ulo},{keys.uend}), cap={keys.softcap}, sink={keys.hass}){far_kv ? " far K and V" : ""}{far_slab ? " far slab" : ""}"
    let kv_stride = uint64(FAR_KV_ELEMS) * 4ul
    let slab_stride = uint64(FAR_QROWS) * uint64(nkp) * 2ul
    return if (!attn_far_room(t, dev, tag, far_kv, far_slab, 2, nkp, 4, n_heads, nkp, 8))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let ksc = mm ? kernel_of(@@enc_qk_mm_c) : kernel_of(@@enc_qk)
        let ksm = kernel_of(@@enc_rowstat)
        let kav = mm ? kernel_of(@@enc_av_mm_c) : kernel_of(@@enc_av)
        var pso_sc = mc |> keep_stamp(ksc, err)
        let sc_ok = pso_ok(t, "{tag} qk", pso_sc, err)
        var pso_sm = mc |> keep_stamp(ksm, err)
        let sm_ok = pso_ok(t, "{tag} rowstat", pso_sm, err)
        var pso_av = mc |> keep_stamp(kav, err)
        return if (!pso_ok(t, "{tag} av", pso_av, err) || !sc_ok || !sm_ok)
        let scale = 1.0 / sqrt(float(head_size))
        var inscope aq, ak, av, axb_want : array<float>
        aq |> resize(qp * qd)
        ak |> resize(nkp * kv_dim)
        av |> resize(nkp * kv_dim)
        axb_want |> resize(npos * qd)
        for (k in range(npos * qd)) {
            aq[k] = 0.13 * float(k % 31) - 1.9
        }
        for (k in range(nk * kv_dim)) {
            ak[k] = 0.17 * float(k % 23) - 1.8
            av[k] = 0.09 * float(k % 37) - 1.6
        }
        var inscope sinks : array<float>
        sinks |> resize(n_heads)
        for (h in range(n_heads)) {
            sinks[h] = 0.4 * float(h) - 0.2   // near the score range so the sink genuinely moves sums
        }
        for (h in range(n_heads)) {
            for (qi in range(npos)) {
                let ap = keys.qoff + qi
                let jlo = keys.window > 0 && ap + 1 > keys.window ? ap + 1 - keys.window : 0
                let jhi = keys.uend > 0 && ap >= keys.ulo && ap < keys.uend ? keys.uend : ap + 1
                attn_row_oracle(aq, qi * qd + h * head_size, ak, 0, av, 0, kv_dim, h, head_size, kv_mul, jhi, scale,
                    axb_want, qi * qd + h * head_size, jlo, keys.softcap, keys.hass != 0, sinks[h])
            }
        }
        let baq = mc |> in_(aq)
        let bak = far_kv ? (mc |> in_strided(ak, nkp, kv_stride)) : (mc |> in_(ak))
        let bav = far_kv ? (mc |> in_strided(av, nkp, kv_stride)) : (mc |> in_(av))
        // +1000 poison: production leaves QK-skipped slab positions as pool garbage — a mask hole
        // in rowstat/pf_p_weight EXPLODES through exp() and reds the compare (0 or -1000 would hide)
        let batt = (far_slab ? (mc |> out_strided(n_heads, qp * nkp, float16(1000.0), slab_stride))
            : (mc |> out_words(n_heads * qp * nkp, float16(1000.0))))
        let bstat = far_slab ? (mc |> out_strided(n_heads, qp * 2, NAN_SENTINEL, uint64(FAR_QROWS) * 8ul)) : (mc |> out_(n_heads * qp * 2))
        let bxb = mc |> out_(qp * qd)
        var ka = AttnArgs(qd = uint(qd), kv_dim = uint(far_kv ? FAR_KV_ELEMS : kv_dim), head_size = uint(head_size),
            kv_mul = uint(kv_mul), npos = uint(nk), np32 = uint(nkp), scale = scale,
            qoff = uint(keys.qoff), qrows = uint(far_slab ? FAR_QROWS : qp), window = uint(keys.window), softcap = keys.softcap, hass = uint(keys.hass),
            uend = uint(keys.uend), ulo = uint(keys.ulo))
        let bcap0 = keys.hass != 0 ? (mc |> in_(sinks)) : (mc |> in_plain([0.0]))   // the sink plane (hass = 0: never read)
        let aran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            invoke(ksc.enc, enc, pso_sc, mc.buf[baq], 0ul, mc.buf[bak], mc.buf[batt], ka, int64(qp), int64(nkp), int64(n_heads))
            invoke(ksm.enc, enc, pso_sm, mc.buf[batt], ka, mc.buf[bstat], mc.buf[bcap0], int64(npos), int64(n_heads))   // sink identity (hass = 0)
            invoke(kav.enc, enc, pso_av, mc.buf[batt], mc.buf[bav], mc.buf[bxb], 0ul, ka, mc.buf[bstat], int64(qp), int64(n_heads), int64(head_size))
        }
        return if (!aran)
        // the f16 score slab + half staging — the envelope is the half-precision score shift
        // through softmax, ~1% of the convex-combination output (both variants)
        check_buf(t, "{tag} f16 score slab", mc.buf[bxb], axb_want, Bar(rel = 2e-2, poison_scaled = true), Shape(row_width = qd, head_width = head_size))
    }
}

//! the f16-exact q / k / v rows of `n` elements the tower and conformer attention cells share
def private f16_qkv_rows(n : int) : tuple<q : array<float>; k : array<float>; v : array<float>> {
    var q, k, v : array<float>
    q |> resize(n)
    k |> resize(n)
    v |> resize(n)
    for (i in range(n)) {
        q[i] = float(float16(0.11 * float(i % 37) - 1.9))
        k[i] = float(float16(0.07 * float((i * 13) % 41) - 1.3))
        v[i] = float(float16(0.05 * float((i * 7) % 53) - 1.1))
    }
    return <- (q <- q, k <- k, v <- v)
}

// ===== the tower flash (the dk72 lifted flash + its per-head-contiguous f16 K/V restride) =====
[arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-attn-routes")]
def private tower_flash_kvhc_gate(t : T?; var dev, queue) {
    let tag = "tower_flash"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kf = kernel_of(@@enc_tower_flash)
        var pso = mc |> keep_stamp(kf, err)
        return if (!pso_ok(t, tag, pso, err))
        let kkv = kernel_of(@@enc_tower_kv_hc)
        var pso_hc = mc |> keep_stamp(kkv, err)
        return if (!pso_ok(t, "{tag} kv_hc", pso_hc, err))
        let np = 128
        let heads = 2
        let hs = 72
        let qd = heads * hs
        var inscope(qv, kv, vv) <- f16_qkv_rows(np * qd)
        // the SECOND 64-key block carries every row's running max (x4, a power of two, so the keys
        // stay f16-exact): with a uniform K the max settles in block 0 and the flash's cross-block
        // rescale multiplies by 1, which no compare can witness
        for (i in range(64 * qd, np * qd)) {
            kv[i] = kv[i] * 4.0
        }
        var inscope khc, vhc : array<float16>
        khc |> resize(np * qd)
        vhc |> resize(np * qd + 256)   //! + the flash's V tail slack: its dead PV tiles read past the last V row
        for (p in range(np)) {
            for (c in range(qd)) {
                khc[((c / hs) * np + p) * hs + c % hs] = float16(kv[p * qd + c])
                vhc[((c / hs) * np + p) * hs + c % hs] = float16(vv[p * qd + c])
            }
        }
        var inscope want : array<float>
        want |> resize(np * qd)
        let scale = 1.0 / sqrt(float(hs))
        var inscope hp, att : array<float>
        with_dasllama_jobque_() {
            attention_bidir(want, qv, kv, vv, hp, att, int64(np), int64(qd), int64(heads), scale)
        }
        let bq = mc |> in_(qv)
        let bkc = mc |> in_(kv)
        let bvc = mc |> in_(vv)
        let bkh = mc |> out_words(np * qd, float16(-77.0))
        let bvh = mc |> out_words(np * qd + 256, float16(-77.0))
        let bo = mc |> out_words(np * qd, -1.0e30)
        let bu_hs = mc |> in_plain([uint(hs)])
        let bu_d = mc |> in_plain([uint(qd)])
        let bu_np = mc |> in_plain([uint(np)])
        let bu_tot = mc |> in_plain([uint(np * qd)])
        var ka = AttnArgs(qd = uint(qd), kv_dim = uint(qd), head_size = uint(hs), kv_mul = 1u,
            npos = uint(np), np32 = uint(np), scale = scale,
            qoff = 0u, qrows = uint(np), window = 0u, softcap = 0.0, hass = 0u, uend = uint(np))
        var inscope vslice <- copy_span(vhc, 0, np * qd)
        for (leg in range(2)) {
            if (leg == 1) {
                vv[(np / 2) * qd + hs / 2] += 3.0
                mc |> plane_upload(bvc, vv)
            }
            let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                invoke(kkv.enc, enc, pso_hc, mc.buf[bkc], mc.buf[bkh], mc.buf[bu_hs], mc.buf[bu_d], mc.buf[bu_np], mc.buf[bu_tot], int64(np * qd))
                invoke(kkv.enc, enc, pso_hc, mc.buf[bvc], mc.buf[bvh], mc.buf[bu_hs], mc.buf[bu_d], mc.buf[bu_np], mc.buf[bu_tot], int64(np * qd))
                invoke(kf.enc, enc, pso, mc.buf[bq], mc.buf[bkh], mc.buf[bvh], mc.buf[bo], ka, int64(np), int64(heads))
            }
            return if (!ran)
            if (leg == 0) {
                check_buf_h(t, "{tag} kv_hc K panel", mc.buf[bkh], [for (h in khc); float(h)], BAR_EXACT, FLAT_SHAPE)
                check_buf_h(t, "{tag} kv_hc V panel", mc.buf[bvh], [for (h in vslice); float(h)], BAR_EXACT, FLAT_SHAPE)
                check_buf(t, tag, mc.buf[bo], want, Bar(rel = 1e-3, abs_floor = 1e-4, poison_scaled = true), Shape(row_width = qd, head_width = hs))
            } else {
                var inscope got <- mc |> plane_run(bo)
                t |> success(mismatch_rel("{tag} poison (MUST mismatch)", got, want, 1e-3, 1e-4) > 0,
                    "{tag}: a poisoned V element reds the bars through kv_hc + flash")
            }
        }
    }
}

// ===== the qwen2.5 ViT per-window attention (block-diagonal, ragged last window) =====
[arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-attn-routes")]
def private tower_win_gate(t : T?; var dev, queue) {
    let tag = "tower_win"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kw = kernel_of(@@enc_tower_win_attn)
        var pso = mc |> keep_stamp(kw, err)
        return if (!pso_ok(t, tag, pso, err))
        let np = 160
        let heads = 2
        let hs = 80
        let qd = heads * hs
        let wlo <- [ 0u, 64u, 128u, 160u ]   //! two full windows + a ragged 32-row tail
        let nwin = 3
        var inscope(qv, kv, vv) <- f16_qkv_rows(np * qd)
        var inscope want : array<float>
        want |> resize(np * qd)
        let scale = 1.0 / sqrt(float(hs))
        let win_lo <- [for (w in wlo); int64(w)]
        var inscope hp, att : array<float>
        with_dasllama_jobque_() {
            attention_bidir_windows(want, qv, kv, vv, hp, att, win_lo, int64(qd), int64(heads), scale)
        }
        let bq = mc |> in_(qv)
        let bk = mc |> in_(kv)
        let bw = mc |> in_plain(wlo)
        let bo = mc |> out_words(np * qd, -1.0e30)
        let bv = mc |> in_(vv)
        var ka = GkWinAttnArgs(nheads = uint(heads), hs = uint(hs), scale = scale)
        for (leg in range(2)) {
            if (leg == 1) {
                vv[80 * qd + hs / 2] += 3.0
                mc |> plane_upload(bv, vv)
            }
            let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                invoke(kw.enc, enc, pso, mc.buf[bq], mc.buf[bk], mc.buf[bv], mc.buf[bo], mc.buf[bw], ka, int64(nwin * heads))
            }
            return if (!ran)
            if (leg == 0) {
                check_buf(t, tag, mc.buf[bo], want, Bar(rel = 1e-3, abs_floor = 1e-4, poison_scaled = true), Shape(row_width = qd, head_width = hs))
            } else {
                var inscope got <- mc |> plane_run(bo)
                t |> success(mismatch_rel("{tag} poison (MUST mismatch)", got, want, 1e-3, 1e-4) > 0,
                    "{tag}: a poisoned V element reds the bars")
            }
        }
    }
}

struct private FcFixture {
    np : int = 24
    heads : int = 2
    hs : int = 128
    d : int = 256
    mp : int
    nkp : int
    ww : int
    wwpad : int
}

//! the fixture's pads come from the driver's own derivation, so a lattice change moves both sides
def private fc_fixture(dev; np : int = 24) : FcFixture {
    var f = FcFixture(np = np)
    let ka = fc_attn_args(int64(f.d), int64(f.hs), int64(f.np))
    f.mp = int(ka.mp)
    f.nkp = int(ka.nkp)
    f.ww = int(ka.ww)
    f.wwpad = int(ka.wwpad)
    return f
}

def private fc_args(dev; f : FcFixture) => fc_attn_args(int64(f.d), int64(f.hs), int64(f.np))

//! the mismatches of the first length(want) floats of `buf` - halves widened to float under `half` - against `want` at `bar_ok`'s rel and floor - a poisoned input's rerun must have some
def private buf_mismatches(buf; want : array<float>; rel, abs_floor : float; tag : string; half : bool = false) : int {
    if (half) {
        var inscope halves <- buf_download(buf, length(want), type<float16>)
        var inscope widened <- [for (h in halves); float(h)]
        return mismatch_rel(tag, widened, want, rel, abs_floor)
    }
    var inscope got <- buf_download(buf, length(want), type<float>)
    return mismatch_rel(tag, got, want, rel, abs_floor)
}

//! `buf_mismatches` over plane `p` of `mc`
def private rerun_mismatches(mc; p : int; want : array<float>; rel, abs_floor : float; tag : string; half : bool = false) : int => buf_mismatches(mc.buf[p], want, rel, abs_floor, tag, half)

let private BAR_ZERO = Bar(rel = 0.0)   //! a copy's bar: no difference at all, a NaN off

//! The operand stamps against the host's five panels at no difference at all: the per-head f32 pack (head 1, V transposed)
//! a copy, and under `half` the all-heads half operands the RNE narrow of the same f32 sum or product - one add or one
//! multiply a value, so the device rounds as the host does. One poisoned input per rerun, each panel its own control.
def private fc_operands_gate(t : T?; var dev, queue; half : bool) {
    let tag = half ? "fc_twin" : "fc_pack"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kpack = kernel_of(@@enc_fc_pack)
        let ktwin = kernel_of(@@enc_fc_twin)
        var pso = half ? (mc |> keep_stamp(ktwin, err)) : (mc |> keep_stamp(kpack, err))
        return if (!pso_ok(t, tag, pso, err))
        let f = fc_fixture(dev)
        let h = 1
        let w = half ? f.d : f.hs
        var inscope(qv, kv, vv) <- f16_qkv_rows(f.np * f.d)
        var inscope pl <- [for (i in range(f.ww * f.d)); float(float16(0.03 * float((i * 11) % 29) - 0.4))]
        var inscope bu <- [for (i in range(f.d)); float(float16(0.02 * float(i % 19) - 0.15))]
        var inscope bvv <- [for (i in range(f.d)); float(float16(0.015 * float((i * 3) % 23) - 0.11))]
        var ka = fc_args(dev, f)
        //! the oracle's five panels: the resize's zeros are the expected pad rows
        var inscope want : array<array<float>>
        for (rows in [f.mp, f.mp, f.nkp, f.nkp, f.wwpad]) {
            var inscope panel : array<float>
            panel |> resize(rows * w)
            want |> emplace(panel)
        }
        for (r in range(f.np)) {
            for (j in range(w)) {
                let c = half ? j : h * f.hs + j
                let s = r * f.d + c
                let i = r * w + j
                want[0][i] = half ? float(float16(qv[s] + bu[c])) : qv[s] + bu[c]
                want[1][i] = half ? float(float16(qv[s] + bvv[c])) : qv[s] + bvv[c]
                want[2][i] = half ? float(float16(kv[s] * ka.scale)) : kv[s]
                want[3][half ? i : j * f.nkp + r] = half ? float(float16(vv[s])) : vv[s]
            }
        }
        for (r in range(f.ww)) {
            for (j in range(w)) {
                let s = r * f.d + (half ? j : h * f.hs + j)
                want[4][r * w + j] = half ? float(float16(pl[s] * ka.scale)) : pl[s]
            }
        }
        let names = half ? fixed_array("Q+u", "Q+v", "K", "V", "pos") : fixed_array("Q+u", "Q+v", "K_h", "V_hT", "pos_h")
        let poisons = fixed_array("bias_u", "bias_v", "K", "V", "pos")
        let inputs = fixed_array("content bias", "rel bias", "K element", "V element", "rel-table element")
        let bq = mc |> in_(qv)
        let bk = mc |> in_(kv)
        let bv = mc |> in_(vv)
        let bpl = mc |> in_(pl)
        let bbu = mc |> in_(bu)
        let bbv = mc |> in_(bvv)
        var inscope outs <- [for (p in range(5)); half ? (mc |> out_words(length(want[p]), float16(-77.0))) : (mc |> out_words(length(want[p]), -1.0e30))]
        let bu_h = half ? -1 : (mc |> in_plain([uint(h)]))
        let total = f.wwpad * w
        // one poisoned input per rerun, the previous one's clean plane back first: each compare has its own control
        for (leg in range(6)) {
            if (leg == 1) {
                mc |> plane_upload(bbu, poisoned_copy(bu, h * f.hs + 5, 2.0))
            } elif (leg == 2) {
                mc |> plane_upload(bbu, bu)
                mc |> plane_upload(bbv, poisoned_copy(bvv, h * f.hs + 9, 2.0))
            } elif (leg == 3) {
                mc |> plane_upload(bbv, bvv)
                mc |> plane_upload(bk, poisoned_copy(kv, 3 * f.d + h * f.hs + 1, 2.0))
            } elif (leg == 4) {
                mc |> plane_upload(bk, kv)
                mc |> plane_upload(bv, poisoned_copy(vv, 5 * f.d + h * f.hs + 2, 2.0))
            } elif (leg == 5) {
                mc |> plane_upload(bv, vv)
                mc |> plane_upload(bpl, poisoned_copy(pl, 11 * f.d + h * f.hs + 3, 2.0))
            }
            let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                if (half) {
                    invoke(ktwin.enc, enc, pso, mc.buf[bq], mc.buf[bk], mc.buf[bv], mc.buf[bpl], mc.buf[bbu], 0ul, mc.buf[bbv], 0ul,
                        mc.buf[outs[0]], mc.buf[outs[1]], mc.buf[outs[2]], mc.buf[outs[3]], mc.buf[outs[4]], ka, int64(total))
                } else {
                    invoke(kpack.enc, enc, pso, mc.buf[bq], mc.buf[bk], mc.buf[bv], mc.buf[bpl], mc.buf[bbu], 0ul, mc.buf[bbv], 0ul,
                        mc.buf[outs[0]], mc.buf[outs[1]], mc.buf[outs[2]], mc.buf[outs[3]], mc.buf[outs[4]], ka, mc.buf[bu_h], int64(total))
                }
            }
            if (leg == 0) {
                return if (!ran)
                for (p in range(5)) {
                    if (half) {
                        check_buf_h(t, "{tag} {names[p]}", mc.buf[outs[p]], want[p], BAR_ZERO, Shape(row_width = f.d, head_width = f.hs))
                    } else {
                        check_buf(t, "{tag} {names[p]}", mc.buf[outs[p]], want[p], BAR_ZERO, Shape(row_width = p == 3 ? f.nkp : f.hs))
                    }
                }
            } elif (ran) {
                let p = leg - 1
                t |> success(mc |> rerun_mismatches(outs[p], want[p], 0.0, 0.0, "{tag} {poisons[p]} poison (MUST mismatch)", half) > 0,
                    "{tag}: a poisoned {inputs[p]} reds the {names[p]} panel")
            }
        }
    }
}

//! np = 24 keeps every live key in simdgroup 0; np = 300 fills every simdgroup and strides each lane twice.
//! The per-head softmax's bar: the kernel sums f32 in a lane-then-simdgroup tree (error under 16 ulp of the sum) with the
//! fast-math exp (2 ulp per term), the oracle sums in double - 1e-5 relative is ~10x that budget,
//! 1e-6 absolute covers the probabilities under 0.1 where the relative bar tightens past it.
//! The `pexp` stamp's bars, over two heads: a weight is the half of a fast-math exp (2 ulp of f32), which can land on the
//! neighbouring half - one half step is 1e-3 relative, 1e-7 absolute covers the subnormal weights; a stat is one over an f32
//! lane-then-simdgroup sum against the oracle's double sum, 1e-5 relative as the per-head softmax's.
def private fc_row_gate(t : T?; var dev, queue; np : int; pexp : bool) {
    let tag = pexp ? "fc_pexp np{np}" : "fc_softmax np{np}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let ksoft = kernel_of(@@enc_fc_softmax)
        let kpexp = kernel_of(@@enc_fc_pexp)
        var pso = pexp ? (mc |> keep_stamp(kpexp, err)) : (mc |> keep_stamp(ksoft, err))
        return if (!pso_ok(t, tag, pso, err))
        let f = fc_fixture(dev, np)
        let heads = pexp ? f.heads : 1
        var inscope sc <- [for (i in range(heads * f.mp * f.nkp));
            float(float16(pexp ? 0.25 * float((i * 7) % 31) - 3.5 : 0.9 * float((i * 7) % 31) - 12.0))]
        var inscope sr <- [for (i in range(heads * f.mp * f.wwpad));
            float(float16(pexp ? 0.2 * float((i * 5) % 37) - 3.3 : 0.7 * float((i * 5) % 37) - 11.0))]
        var ka = fc_args(dev, f)
        let scale = pexp ? 1.0 : ka.scale
        //! the per-head stamp's pad rows and pad columns are the resize's zeros; the `pexp` stamp's keep the scores they held,
        //! and a pad row's stat is 0 (the resize's zeros)
        var inscope want : array<float>
        if (pexp) {
            want := sc
        } else {
            want |> resize(f.mp * f.nkp)
        }
        var inscope wstat : array<float>
        wstat |> resize(heads * f.mp)
        for (h in range(heads)) {
            for (r in range(f.np)) {
                let crow = (h * f.mp + r) * f.nkp
                let rrow = (h * f.mp + r) * f.wwpad + f.np - 1 - r
                var mx = -3.0e38
                for (k in range(f.np)) {
                    mx = max(mx, (sc[crow + k] + sr[rrow + k]) * scale)
                }
                var tot = 0.0lf
                for (k in range(f.np)) {
                    let e = exp((sc[crow + k] + sr[rrow + k]) * scale - mx)
                    want[crow + k] = pexp ? float(float16(e)) : e
                    tot += double(e)
                }
                if (pexp) {
                    wstat[h * f.mp + r] = float(1.0lf / tot)
                } else {
                    for (k in range(f.np)) {
                        want[crow + k] = float(double(want[crow + k]) / tot)
                    }
                }
            }
        }
        var inscope sc16 <- [for (v in sc); float16(v)]
        var inscope sr16 <- [for (v in sr); float16(v)]
        let bsc = pexp ? (mc |> in_plain(sc16)) : (mc |> in_(sc))
        let bsr = pexp ? (mc |> in_plain(sr16)) : (mc |> in_(sr))
        let bout = mc |> out_words(pexp ? heads * f.mp : f.mp * f.nkp, -1.0e30)
        for (leg in range(2)) {
            if (leg == 1) {
                let at = ((heads - 1) * f.mp + 3) * f.wwpad + (f.np - 1 - 3) + 7
                if (pexp) {
                    mc |> plane_upload(bsc, sc16)
                    sr16[at] = float16(float(sr16[at]) + 6.0)
                    mc |> plane_upload(bsr, sr16)
                } else {
                    sr[at] += 6.0
                    mc |> plane_upload(bsr, sr)
                }
            }
            let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                if (pexp) {
                    invoke(kpexp.enc, enc, pso, mc.buf[bsc], mc.buf[bsr], mc.buf[bout], ka, int64(f.mp), int64(heads))
                } else {
                    invoke(ksoft.enc, enc, pso, mc.buf[bsc], mc.buf[bsr], mc.buf[bout], ka, int64(f.mp))
                }
            }
            return if (!ran)
            if (leg == 0 && pexp) {
                check_buf_h(t, "{tag} weights", mc.buf[bsc], want, Bar(rel = 1.2e-3, abs_floor = 1e-7, poison_scaled = true), Shape(row_width = f.nkp))
                check_buf(t, "{tag} stat", mc.buf[bout], wstat, Bar(rel = 1e-5, abs_floor = 1e-7, poison_scaled = true), Shape(row_width = f.mp))
            } elif (leg == 0) {
                check_buf(t, tag, mc.buf[bout], want, Bar(rel = 1e-5, abs_floor = 1e-6, poison_scaled = true), Shape(row_width = f.nkp))
            } elif (pexp) {
                t |> success(mc |> rerun_mismatches(bsc, want, 1.2e-3, 1e-7, "{tag} rel-score poison (MUST mismatch)", true) > 0,
                    "{tag}: a poisoned rel score reds the weights")
                t |> success(mc |> rerun_mismatches(bout, wstat, 1e-5, 1e-7, "{tag} rel-score poison (MUST mismatch)") > 0,
                    "{tag}: a poisoned rel score reds the stat")
            } else {
                t |> success(mc |> rerun_mismatches(bout, want, 1e-5, 1e-6, "{tag} rel-score poison (MUST mismatch)") > 0,
                    "{tag}: a poisoned rel score reds the bars")
            }
        }
    }
}

def private fc_unpack_gate(t : T?; var dev, queue) {
    let tag = "fc_unpack"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let ku = kernel_of(@@enc_fc_unpack)
        var pso = mc |> keep_stamp(ku, err)
        return if (!pso_ok(t, tag, pso, err))
        let f = fc_fixture(dev)
        var inscope oh : array<float>
        oh |> resize(f.heads * f.mp * f.hs)
        for (i in range(f.heads * f.mp * f.hs)) {
            oh[i] = float(float16(0.05 * float((i * 3) % 41) - 1.0))
        }
        var inscope want : array<float>
        want |> resize(f.mp * f.d)   //! the resize's zeros are the expected pad rows
        for (r in range(f.np)) {
            for (c in range(f.d)) {
                want[r * f.d + c] = oh[((c / f.hs) * f.mp + r) * f.hs + c % f.hs]
            }
        }
        var ka = fc_args(dev, f)
        let bao = mc |> out_words(f.mp * f.d, -1.0e30)
        let total = f.mp * f.d
        let boh = mc |> in_(oh)
        for (leg in range(2)) {
            if (leg == 1) {
                oh[(1 * f.mp + 9) * f.hs + 17] += 2.0
                mc |> plane_upload(boh, oh)
            }
            let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                invoke(ku.enc, enc, pso, mc.buf[boh], mc.buf[bao], ka, int64(total))
            }
            return if (!ran)
            if (leg == 0) {
                check_buf(t, tag, mc.buf[bao], want, BAR_ZERO, Shape(row_width = f.d, head_width = f.hs))
            } else {
                t |> success(mc |> rerun_mismatches(bao, want, 0.0, 0.0, "{tag} poison (MUST mismatch)") > 0,
                    "{tag}: a poisoned AV element reds the compare")
            }
        }
    }
}

//! Bar: nine f16-exact products summed in f32 (under 9 ulp), the folded BN affine and the
//! fast-math exp of the SiLU (2 ulp) against the oracle's f32 chain in the same order - 1e-5
//! relative is ~50x that budget, 1e-6 absolute covers the outputs near zero.
def private fc_dw_gate(t : T?; var dev, queue; tap_major : bool) {
    let tag = tap_major ? "pk_dw" : "cn_dw"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kd = tap_major ? kernel_of(@@enc_pk_dw) : kernel_of(@@enc_cn_dw)
        var pso = mc |> keep_stamp(kd, err)
        return if (!pso_ok(t, tag, pso, err))
        let np = 13
        let d = 32
        let nk = 9
        let kpad = (nk - 1) / 2
        var inscope xv : array<float>
        xv |> resize(np * d)
        for (i in range(np * d)) {
            xv[i] = float(float16(0.09 * float((i * 5) % 43) - 1.7))
        }
        var inscope wv : array<float>
        wv |> resize(d * nk)
        for (i in range(d * nk)) {
            wv[i] = float(float16(0.06 * float((i * 7) % 31) - 0.8))
        }
        var inscope bnw, bnb : array<float>
        bnw |> resize(d)
        bnb |> resize(d)
        for (i in range(d)) {
            bnw[i] = float(float16(0.8 + 0.03 * float(i % 11)))
            bnb[i] = float(float16(0.01 * float((i * 3) % 17) - 0.07))
        }
        var inscope want : array<float>
        want |> resize(np * d)
        for (tt in range(np)) {
            for (c in range(d)) {
                var acc = 0.0
                for (kk in range(nk)) {
                    let src = tt + kk - kpad
                    if (src >= 0 && src < np) {
                        acc += wv[tap_major ? kk * d + c : c * nk + kk] * xv[src * d + c]
                    }
                }
                let bvv2 = acc * bnw[c] + bnb[c]
                want[tt * d + c] = bvv2 / (1.0 + exp(-bvv2))
            }
        }
        let bx = mc |> in_(xv)
        var inscope wn <- clone_to_move(wv)   // the taps, the folded scale and the folded shift as one weight plane at element offsets
        wn |> push_from(bnw)
        wn |> push_from(bnb)
        let bwn = mc |> in_(wn)
        let by = mc |> out_words(np * d, -1.0e30)
        let total = np * d
        var ka = GkDwConvRowsArgs(c = uint(d), k = uint(nk), t_in = uint(np), woff = 0u, bnwoff = uint(d * nk), bnboff = uint(d * nk + d))
        for (leg in range(2)) {
            if (leg == 1) {
                wn[5 * nk + 3] += 2.0
                mc |> plane_upload(bwn, wn)
                mc |> plane_refill(by)   // the second run's output starts from the sentinel, not the first run's rows
            }
            let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                invoke(kd.enc, enc, pso, mc.buf[bx], mc.buf[by], mc.buf[bwn], ka, int64(total))
            }
            return if (!ran)
            if (leg == 0) {
                check_buf(t, tag, mc.buf[by], want, Bar(rel = 1e-5, abs_floor = 1e-6, poison_scaled = true), Shape(row_width = d))
            } else {
                t |> success(mc |> rerun_mismatches(by, want, 1e-5, 1e-6, "{tag} poison (MUST mismatch)") > 0,
                    "{tag}: a poisoned tap reds the bars")
            }
        }
    }
}

//! gigaam's biased centered depthwise conv (FORM 3, tap-major, no epilogue) vs the CPU loop over 13 rows of 32 at five taps: five f16-exact products and the bias summed in f32 sit well inside 1e-6 relative, and 1e-7 absolute covers the outputs near zero.
def private ga_dw_gate(t : T?; var dev, queue) {
    let tag = "ga_dw"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kd = kernel_of(@@enc_ga_dw)
        var pso = mc |> keep_stamp(kd, err)
        return if (!pso_ok(t, tag, pso, err))
        let np = 13
        let d = 32
        let nk = 5
        let kpad = (nk - 1) / 2
        var inscope xv : array<float>
        xv |> resize(np * d)
        for (i in range(np * d)) {
            xv[i] = float(float16(0.09 * float((i * 5) % 43) - 1.7))
        }
        var inscope wn : array<float>   // the tap-major taps [nk][d], then the bias row
        wn |> resize(nk * d + d)
        for (i in range(nk * d + d)) {
            wn[i] = float(float16(0.06 * float((i * 7) % 31) - 0.8))
        }
        var inscope want : array<float>
        want |> resize(np * d)
        for (tt in range(np)) {
            for (c in range(d)) {
                var acc = wn[nk * d + c]
                for (kk in range(nk)) {
                    let src = tt + kk - kpad
                    if (src >= 0 && src < np) {
                        acc += wn[kk * d + c] * xv[src * d + c]
                    }
                }
                want[tt * d + c] = acc
            }
        }
        let bx = mc |> in_(xv)
        let bwn = mc |> in_(wn)
        let by = mc |> out_words(np * d, -1.0e30)
        let total = np * d
        var ka = GkDwConvRowsArgs(c = uint(d), k = uint(nk), t_in = uint(np), woff = 0u, boff = uint(nk * d))
        for (leg in range(2)) {
            if (leg == 1) {
                wn[nk * d + 7] += 2.0
                mc |> plane_upload(bwn, wn)
                mc |> plane_refill(by)
            }
            let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                invoke(kd.enc, enc, pso, mc.buf[bx], mc.buf[by], mc.buf[bwn], ka, int64(total))
            }
            return if (!ran)
            if (leg == 0) {
                check_buf(t, tag, mc.buf[by], want, Bar(rel = 1e-6, abs_floor = 1e-7, poison_scaled = true), Shape(row_width = d))
            } else {
                t |> success(mc |> rerun_mismatches(by, want, 1e-6, 1e-7, "{tag} poison (MUST mismatch)") > 0,
                    "{tag}: a poisoned bias reds the bars")
            }
        }
    }
}

//! gigaam's depthwise conv over the carrier's f16 taps (`MetalGaDwH`: FORM 3, tap-major, TAP_F16) vs the CPU loop over the same
//! halfwords (`fc_dw_bias_rows_f16`) at 13 rows of 64 and 5 taps, and at 40 rows of 96 and 31 taps (a window past every row);
//! the CPU loop is first held to the f32 loop over the widened taps to the bit - the widen is exact. Five or 31 f16-exact
//! products and the bias summed in f32 in the same order sit inside 1e-6 relative, 1e-7 absolute near zero; the control a
//! poisoned halfword tap.
def private ga_dwh_gate(t : T?; var dev, queue) {
    for (sh in fixed_array(int3(13, 64, 5), int3(40, 96, 31))) {
        let tag = "ga_dwh rows {sh.x} d {sh.y} k {sh.z}"
        var inscope fx <- dw_f16_fix(sh.x, sh.y, sh.z)
        var inscope want <- dw_f16_cpu(fx, false)
        var inscope wide <- dw_f16_cpu(fx, true)
        t |> equal(mismatch_exact(want, wide), 0, "{tag}: the CPU loop over the halfwords is the f32 loop over the widened taps, bit for bit")
        with_metal_cell(dev, queue) $(var mc : MetalCell) {
            var err : string
            let kd = kernel_of(@@enc_ga_dwh)
            var pso = mc |> keep_stamp(kd, err)
            return if (!pso_ok(t, tag, pso, err))
            let bx = mc |> in_(fx.x)
            let bwn = mc |> in_(fx.wn)
            let bwh = mc |> in_plain(fx.taps)
            let total = fx.np * fx.d
            let by = mc |> out_words(total, -1.0e30)
            var ka = GkDwConvRowsArgs(c = uint(fx.d), k = uint(fx.nk), t_in = uint(fx.np), woff = 0u, boff = uint(fx.boff))
            for (leg in range(2)) {
                if (leg == 1) {
                    fx.taps[2 * fx.d + 7] = uint16(f32_to_f16(3.0))
                    mc |> plane_upload(bwh, fx.taps)
                    mc |> plane_refill(by)
                }
                let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                    invoke(kd.enc, enc, pso, mc.buf[bx], mc.buf[by], mc.buf[bwn], mc.buf[bwh], ka, int64(total))
                }
                return if (!ran)
                if (leg == 0) {
                    check_buf(t, tag, mc.buf[by], want, Bar(rel = 1e-6, abs_floor = 1e-7, poison_scaled = true), Shape(row_width = fx.d))
                } else {
                    t |> success(mc |> rerun_mismatches(by, want, 1e-6, 1e-7, "{tag} poison (MUST mismatch)") > 0,
                        "{tag}: a poisoned halfword tap reds the bars")
                }
            }
        }
    }
}

//! the silero VAD's encoder (`GkVadEnc`) over three chunks behind a context against `vad_enc_oracle`, the slab's tensors past a
//! NaN lead: the oracle sums in the kernel's order in f32, so the two part only by the device's fused multiply-adds and its
//! sqrt - a few ulp a stage over five stages (the STFT, three convs, the gate dots), inside 1e-5 relative with 1e-6 absolute for
//! the gates near zero
def private vad_enc_gate(t : T?; var dev, queue) {
    let tag = "vad_enc"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kd = kernel_of(@@enc_vad_enc)
        var pso = mc |> keep_stamp(kd, err)
        return if (!pso_ok(t, tag, pso, err))
        let nch = 3
        var fx <- vad_fixture(nch)
        let x <- vad_signal(nch)
        let want <- vad_enc_oracle(x, fx.slab, fx.pa)
        let bx = mc |> in_(x)
        let bwn = mc |> in_(fx.slab)
        let bgx = mc |> out_(nch * 512)
        var ka = fx.pa
        for (leg in range(2)) {
            if (leg == 1) {
                fx.slab[int(fx.pa.c2w) + 77] += 0.5
                mc |> plane_upload(bwn, fx.slab)
                mc |> plane_refill(bgx)
            }
            let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                invoke(kd.enc, enc, pso, mc.buf[bx], mc.buf[bwn], mc.buf[bgx], ka, int64(nch))
            }
            return if (!ran)
            if (leg == 0) {
                check_buf(t, tag, mc.buf[bgx], want, Bar(rel = 1e-5, abs_floor = 1e-6, poison_scaled = true), Shape(row_width = 512))
            } else {
                t |> success(mc |> rerun_mismatches(bgx, want, 1e-5, 1e-6, "{tag} poison (MUST mismatch)") > 0,
                    "{tag}: a poisoned conv tap reds the bars")
            }
        }
    }
}

//! the VAD's recurrence (`GkVadLstm`) at one chunk and five from a nonzero state against `vad_lstm_oracle`: the kernel's order
//! in f32 but the decoder's subgroup fold (128 terms under 0.4) and the device's exp and tanh, a few ulp a step, inside 1e-5
//! relative with 1e-6 absolute
def private vad_lstm_gate(t : T?; var dev, queue; nch : int) {
    let tag = "vad_lstm/{nch}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kd = kernel_of(@@enc_vad_lstm)
        var pso = mc |> keep_stamp(kd, err)
        return if (!pso_ok(t, tag, pso, err))
        let lanes = metal_pipeline_max_total_threads(pso)
        t |> success(lanes >= 1024u, "{tag}: the pipeline takes the recurrence's 1024 lanes ({lanes}) - the entry declares them")
        var fx <- vad_fixture(nch)
        let x <- vad_signal(nch)
        let gx <- vad_enc_oracle(x, fx.slab, fx.pa)
        var st0 : array<float>
        for (i in range(256)) {
            st0 |> push(0.3 * sin(float(i) * 0.7))
        }
        let r <- vad_lstm_oracle(gx, fx.slab, st0, fx.pa)
        t |> success(r.max_gate < 6.0, "{tag}: the fixture's gates sit off saturation (largest |gate| {r.max_gate})")
        let bgx = mc |> in_(gx)
        let bwn = mc |> in_(fx.slab)
        let bst = mc |> io_(st0)
        let bp = mc |> out_(nch)
        var ka = fx.pa
        for (leg in range(2)) {
            if (leg == 1) {
                fx.slab[int(fx.pa.hh) + 5 * 512 + 3] += 0.5   //! input 5 (h[5] nonzero) into gate row 3
                mc |> plane_upload(bwn, fx.slab)
                mc |> plane_upload(bst, st0)
                mc |> plane_refill(bp)
            }
            let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                invoke(kd.enc, enc, pso, mc.buf[bgx], mc.buf[bwn], mc.buf[bst], mc.buf[bp], ka)
            }
            return if (!ran)
            if (leg == 0) {
                check_buf(t, "{tag} probs", mc.buf[bp], r.probs, Bar(rel = 1e-5, abs_floor = 1e-6, poison_scaled = true), Shape(row_width = 1))
                check_buf(t, "{tag} state", mc.buf[bst], r.st, Bar(rel = 1e-5, abs_floor = 1e-6, poison_scaled = true), Shape(row_width = 128))
                t |> success(moved_off(r.st, st0, 3, Bar(rel = 1e-5, abs_floor = 1e-6)), "{tag}: the state moved off its input")
            } else {
                t |> success(mc |> rerun_mismatches(bst, r.st, 1e-5, 1e-6, "{tag} poison (MUST mismatch)") > 0,
                    "{tag}: a poisoned recurrence weight reds the bars")
            }
        }
    }
}

//! gigaam's frame window (`GkFrameWindow`) bit for bit against the CPU frame loop's one product: 5 frames of 40 taps at hop 16
//! off 110 samples, the window at an offset past a poisoned lead, written as 8 rows of 40 under a sentinel fill - the row pad
//! zero; a poisoned sample the frames reach reds it.
def private ga_frames_gate(t : T?; var dev, queue) {
    let tag = "ga_frames"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kd = kernel_of(@@enc_ga_frames)
        var pso = mc |> keep_stamp(kd, err)
        return if (!pso_ok(t, tag, pso, err))
        let n_fft = 40
        let hop = 16
        let frames = 5
        let rows = 8
        let ld = n_fft   //! the rows sit `n_fft` apart
        let woff = 7
        var inscope samp : array<float>
        samp |> resize(110)
        for (i in range(110)) {
            samp[i] = sin(float(i) * 0.37) * 0.8 + 0.01 * float(i % 7)
        }
        var inscope win : array<float>
        win |> resize(woff + n_fft)
        for (i in range(woff)) {
            win[i] = 1.0e30
        }
        for (j in range(n_fft)) {
            win[woff + j] = 0.5 - 0.5 * cos(6.2831855 * float(j) / float(n_fft))
        }
        var inscope want : array<float>
        want |> resize(rows * ld)
        for (i in range(frames)) {
            for (j in range(n_fft)) {
                want[i * ld + j] = win[woff + j] * samp[i * hop + j]
            }
        }
        let bs = mc |> in_(samp)
        let bw = mc |> in_(win)
        let bxw = mc |> out_words(rows * ld, -1.0e30)
        var ka = GkFrameWindowArgs(n_fft = uint(n_fft), hop = uint(hop), frames = uint(frames), rows = uint(rows), woff = uint(woff))
        for (leg in range(2)) {
            if (leg == 1) {
                samp[2 * hop + 3] += 0.75
                mc |> plane_upload(bs, samp)
                mc |> plane_refill(bxw)
            }
            let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                invoke(kd.enc, enc, pso, mc.buf[bs], mc.buf[bw], mc.buf[bxw], ka, int64(rows * ld))
            }
            return if (!ran)
            if (leg == 0) {
                check_buf(t, tag, mc.buf[bxw], want, BAR_EXACT, Shape(row_width = ld))
            } else {
                t |> success(mc |> rerun_mismatches(bxw, want, 0.0, 0.0, "{tag} poison (MUST mismatch)") > 0,
                    "{tag}: a poisoned sample reds the frames")
            }
        }
    }
}

//! gigaam's clamped-log filterbank (`GkMelLog`'s clamp form) against the CPU form - ln(clamp(sum, lo, hi)) over the float sum in
//! the kernel's order - over 6 frames of 37 power bins and 5 mel rows past a poisoned filter lead: frame 1 all zero reads the
//! floor's log, frame 4 scaled past the ceiling reads the ceiling's, frame 0 neither (the witnesses' negative twin); 1e-6
//! relative with a 1e-6 floor covers the device log; a poisoned filter reds it.
def private ga_mel_gate(t : T?; var dev, queue) {
    let tag = "ga_mel"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kd = kernel_of(@@enc_ga_mel)
        var pso = mc |> keep_stamp(kd, err)
        return if (!pso_ok(t, tag, pso, err))
        let nb = 37
        let ldp = nb   //! a power row is `n_bins` wide
        let nm = 5
        let nf = 6
        let foff = 11
        let lo = 1e-9
        let hi = 1e9
        var inscope pw : array<float>
        pw |> resize(nf * ldp)
        for (f in range(nf)) {
            for (k in range(nb)) {
                let v = 0.3 + 0.2 * sin(float(f * 13 + k) * 0.71)
                pw[f * ldp + k] = f == 1 ? 0.0 : (f == 4 ? v * 1.0e10 : v * float(1 + f * f))
            }
        }
        var inscope fil : array<float>
        fil |> resize(foff + nm * nb)
        for (i in range(foff)) {
            fil[i] = 1.0e30
        }
        for (i in range(nm * nb)) {
            fil[foff + i] = 0.05 * float((i * 7) % 11)
        }
        var inscope want : array<float>
        want |> resize(nf * nm)
        for (f in range(nf)) {
            for (j in range(nm)) {
                var sum = 0.0
                for (k in range(nb)) {
                    sum += pw[f * ldp + k] * fil[foff + j * nb + k]
                }
                want[f * nm + j] = log(clamp(sum, lo, hi))
            }
        }
        t |> success(abs(want[1 * nm + 2] - log(lo)) < 1e-5, "{tag}: the zero frame reads the floor's log")
        t |> success(abs(want[4 * nm + 2] - log(hi)) < 1e-5, "{tag}: the loud frame reads the ceiling's log")
        t |> success(abs(want[0 * nm + 2] - log(lo)) > 1e-5 && abs(want[0 * nm + 2] - log(hi)) > 1e-5,
            "{tag}: the negative twin - a live frame reads neither the floor's log nor the ceiling's ({want[0 * nm + 2]})")
        let bp = mc |> in_(pw)
        let bf = mc |> in_(fil)
        let bm = mc |> out_words(nf * nm, -1.0e30)
        var ka = GkMelLogArgs(n_bins = uint(nb), n_mel = uint(nm), frames = uint(nf), foff = uint(foff), lo = lo, hi = hi,
            scale = 1.0, frame_major = 1u, form = GK_MEL_LOG_CLAMP)
        for (leg in range(2)) {
            if (leg == 1) {
                fil[foff + 2 * nb + 5] += 3.0
                mc |> plane_upload(bf, fil)
                mc |> plane_refill(bm)
            }
            let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                invoke(kd.enc, enc, pso, mc.buf[bp], mc.buf[bf], mc.buf[bm], ka, int64(nf * nm))
            }
            return if (!ran)
            if (leg == 0) {
                check_buf(t, tag, mc.buf[bm], want, Bar(rel = 1e-6, abs_floor = 1e-6, poison_scaled = true), Shape(row_width = nm))
            } else {
                t |> success(mc |> rerun_mismatches(bm, want, 1e-6, 1e-6, "{tag} poison (MUST mismatch)") > 0,
                    "{tag}: a poisoned filter reds the bars")
            }
        }
    }
}

//! gemma4a's causal depthwise conv (the shared template's FORM 1 at five taps) against the CPU loop over 13 rows of 32
//! channels: a row reads the four rows before it and nothing before the start. Bar: five f16-exact products summed in
//! f32 against the same order; a poisoned tap must red it.
def private g4a_dw_gate(t : T?; var dev, queue) {
    let tag = "g4a_dw"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kd = kernel_of(@@enc_g4a_dw)
        var pso = mc |> keep_stamp(kd, err)
        return if (!pso_ok(t, tag, pso, err))
        let np = 13
        let d = 32
        let nk = 5
        var inscope xv <- f16_fill(np * d, 5, 0.09, -1.7)
        var inscope wv <- f16_fill(d * nk, 7, 0.06, -0.8)
        var inscope want : array<float>
        want |> resize(np * d)
        for (tt in range(np)) {
            for (c in range(d)) {
                var acc = 0.0
                for (kk in range(nk)) {
                    let src = tt + kk - (nk - 1)
                    if (src >= 0) {
                        acc += wv[c * nk + kk] * xv[src * d + c]
                    }
                }
                want[tt * d + c] = acc
            }
        }
        let bx = mc |> in_(xv)
        let bwn = mc |> in_(wv)
        let by = mc |> out_words(np * d, -1.0e30)
        let total = np * d
        var ka = GkDwConvRowsArgs(c = uint(d), t_in = uint(np), woff = 0u)
        for (leg in range(2)) {
            if (leg == 1) {
                wv[5 * nk + 3] += 2.0
                mc |> plane_upload(bwn, wv)
                mc |> plane_refill(by)   // the second run's output starts from the sentinel, not the first run's rows
            }
            let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                invoke(kd.enc, enc, pso, mc.buf[bx], mc.buf[by], mc.buf[bwn], ka, int64(total))
            }
            return if (!ran)
            if (leg == 0) {
                check_buf(t, tag, mc.buf[by], want, Bar(rel = 1e-5, abs_floor = 1e-6, poison_scaled = true), Shape(row_width = d))
            } else {
                t |> success(mc |> rerun_mismatches(by, want, 1e-5, 1e-6, "{tag} poison (MUST mismatch)") > 0,
                    "{tag}: a poisoned tap reds the bars")
            }
        }
    }
}

//! The conv module's GLU on the shared gated-rows template, gemma4a's and the FastConformers' stamp: the first half of a
//! 2 d row gated by the sigmoid of its second, against the CPU form at BAR_APPROX (the kernel's f32 exp against the CPU's: a
//! few ulp of the sigmoid, far under the bar), the halves swapped as the control that must miss.
def private g4a_glu_gate(t : T?; var dev, queue) {
    let tag = "g4a_glu"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kd = kernel_of(@@enc_g4a_glu)
        var pso = mc |> keep_stamp(kd, err)
        return if (!pso_ok(t, tag, pso, err))
        let rows = 7
        let d = 70
        let total = rows * d
        var inscope h <- [for (i in range(2 * total)); float((i * 37) % 101 - 50) * 0.043]
        var inscope want, swapped : array<float>
        for (i in range(total)) {
            let a = double(h[(i / d) * 2 * d + i % d])
            let g = double(h[(i / d) * 2 * d + d + i % d])
            want |> push(float(a / (1.0lf + exp(-g))))
            swapped |> push(float(g / (1.0lf + exp(-a))))
        }
        var apart = 0
        for (a, b in want, swapped) {
            apart += abs(a - b) > 1e-3 ? 1 : 0
        }
        t |> success(apart > total / 2, "{tag}: the fixture tells the halves apart ({apart} of {total})")
        var ka = GkGatedRowsArgs(d = uint(d), nelem = uint(total))
        let bh = mc |> in_(h)
        let by = mc |> out_words(total, -1.0e30)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            invoke(kd.enc, enc, pso, mc.buf[bh], mc.buf[by], ka, int64(total))
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, BAR_APPROX, Shape(row_width = d))
    }
}

//! The subsample convs' LayerNorm + ReLU on the shared template, gemma4a's stamp: the padded conv rows in at ldin, compact
//! rows out, against a double-precision form at BAR_APPROX (the f32 mean and variance over cout terms round at cout ulp,
//! under 1e-5 of the row's scale), the weight row scaled as the control that must miss.
def private g4a_lnrelu_gate(t : T?; var dev, queue) {
    let tag = "g4a_lnrelu"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kd = kernel_of(@@enc_g4a_lnrelu)
        var pso = mc |> keep_stamp(kd, err)
        return if (!pso_ok(t, tag, pso, err))
        let rows = 9
        let cout = 70
        let ldin = 128
        let eps = 1e-5
        var inscope x <- [for (i in range(rows * ldin)); float((i * 37) % 101 - 50) * 0.043]
        var inscope w <- [for (i in range(cout)); 0.5 + float((i * 5) % 11) * 0.17]
        var inscope want : array<float>
        want |> resize(rows * cout)
        for (r in range(rows)) {
            var mean = 0.0lf
            for (c in range(cout)) {
                mean += double(x[r * ldin + c])
            }
            mean /= double(cout)
            var vv = 0.0lf
            for (c in range(cout)) {
                let dv = double(x[r * ldin + c]) - mean
                vv += dv * dv
            }
            let inv = 1.0lf / sqrt(vv / double(cout) + double(eps))
            for (c in range(cout)) {
                want[r * cout + c] = float(max((double(x[r * ldin + c]) - mean) * inv * double(w[c]), 0.0lf))
            }
        }
        var ka = GkLnReluRowsArgs(cout = uint(cout), ldin = uint(ldin), ldout = uint(cout), rows = uint(rows), woff = 0u, eps = eps)
        let bx = mc |> in_(x)
        let bw = mc |> in_(w)
        let by = mc |> out_words(rows * cout, -1.0e30)
        for (leg in range(2)) {
            if (leg == 1) {
                for (c in range(cout)) {
                    w[c] *= 1.5
                }
                mc |> plane_upload(bw, w)
                mc |> plane_refill(by)   // the second run's output starts from the sentinel, not the first run's rows
            }
            let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                invoke(kd.enc, enc, pso, mc.buf[bx], mc.buf[by], mc.buf[bw], ka, int64(rows))
            }
            return if (!ran)
            if (leg == 0) {
                check_buf(t, tag, mc.buf[by], want, BAR_APPROX, Shape(row_width = cout))
            } else {
                t |> success(mc |> rerun_mismatches(by, want, 1e-5, 1e-6, "{tag} scaled weight (MUST mismatch)") > 0, "{tag}: a scaled weight row reds the bars")
            }
        }
    }
}

//! The qwen3a feature shuffle on the shared template's f32 stamp: feat[ci x 13 + ow][h + 16 c] off a row-padded, channel-padded
//! conv3 slab against the in-test map, bit for bit; a chunk stride off the compact one is the control the compact form must miss.
def private q3a_shuffle_gate(t : T?; var dev, queue) {
    let tag = "q3a_shuffle"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kd = kernel_of(@@enc_q3a_shuffle)
        var pso = mc |> keep_stamp(kd, err)
        return if (!pso_ok(t, tag, pso, err))
        let nch = 6
        let ncp = 8
        let n_chunks = 2
        let mp3 = 224      // a chunk's rows padded past 16 x 13
        let npos = n_chunks * 13
        let featw = 16 * nch
        var inscope y3 <- [for (i in range(n_chunks * mp3 * ncp)); float(i % 97) * 0.125 - 6.0]
        var inscope want : array<float>
        want |> resize(npos * featw)
        var inscope compact : array<float>
        compact |> resize(npos * featw)
        for (gid in range(npos * featw)) {
            let row = gid / featw
            let j = gid % featw
            let h = j % 16
            let c = j / 16
            let ci = row / 13
            let ow = row % 13
            want[gid] = y3[ci * mp3 * ncp + (h * 13 + ow) * ncp + c]
            compact[gid] = y3[ci * 16 * 13 * ncp + (h * 13 + ow) * ncp + c]
        }
        var apart = 0
        for (a, b in want, compact) {
            apart += a != b ? 1 : 0
        }
        t |> success(apart > npos * featw / 4, "{tag}: the padded chunk stride tells the forms apart ({apart} of {npos * featw})")
        var ka = GkQ3aShuffleArgs(nch = uint(nch), ncp = uint(ncp), chunk_stride = uint(mp3 * ncp), npos = uint(npos))
        let by3 = mc |> in_(y3)
        let bfeat = mc |> out_words(npos * featw, -1.0e30)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            invoke(kd.enc, enc, pso, mc.buf[by3], mc.buf[bfeat], ka, int64(npos * featw))
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bfeat], want, BAR_ZERO, Shape(row_width = featw))
    }
}

//! The FastConformers' rel-position table on the device, on the shared template: the 2 tt - 1 rows against the CPU
//! `rel_pos_table` at an fp32-exact bar, the rows past them zero under a sentinel fill; the table of one frame more as the
//! control that must miss.
def private tw_rel_sincos_gate(t : T?; var dev, queue) {
    let tag = "tw_rel_sincos"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kd = kernel_of(@@enc_tw_rel_sincos)
        var pso = mc |> keep_stamp(kd, err)
        return if (!pso_ok(t, tag, pso, err))
        let d = 64
        let tt = 23
        let ww = 2 * tt - 1
        let rows_pad = 48
        var inscope want : array<float>
        rel_pos_table(want, int64(d), int64(tt), int64(ww))
        want |> resize(rows_pad * d)   // the resize's zeros are the expected pad rows
        var inscope other : array<float>
        rel_pos_table(other, int64(d), int64(tt + 1), int64(ww + 2))
        other |> resize(rows_pad * d)
        var ka = GkRelSinCosArgs(d = uint(d), tt = uint(tt), rows_pad = uint(rows_pad))
        let btab = mc |> out_words(rows_pad * d, -1.0e30)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            invoke(kd.enc, enc, pso, mc.buf[btab], ka, int64(rows_pad * d))
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[btab], want, Bar(rel = 1e-5, abs_floor = 1e-5, poison_scaled = true), Shape(row_width = d))
        t |> success(mc |> rerun_mismatches(btab, other, 1e-5, 1e-5, "{tag} one frame more (MUST mismatch)") > 0, "{tag}: the table of one frame more misses")
    }
}

//! The fronts' first conv off the one-channel mel as the chain the drivers run - the shared im2col at one channel, the f16-staged
//! GEMM over the [ch][32] tap panel, the bias-and-ReLU rows - against the CPU loop on an f16-exact fixture (the fixture's
//! outputs take both signs).
def private pk_conv0_gate(t : T?; var dev, queue) {
    let tag = "pk_conv0"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sim = stamp_of(@@enc_im2col2d)
        let smm = stamp_of(@@enc_f32_mm)
        let sb = stamp_of(@@enc_bias_act)
        var pim = mc |> keep_stamp(sim, err)
        return if (!pso_ok(t, "{tag} im2col", pim, err))
        var pmm = mc |> keep_stamp(smm, err)
        return if (!pso_ok(t, "{tag} gemm", pmm, err))
        var pb = mc |> keep_stamp(sb, err)
        return if (!pso_ok(t, "{tag} bias", pb, err))
        let ih = 11
        let iw = 10
        let ch = 64
        let kdp = 32
        let ka = pk_front_args(int64(iw), int64(ih), int64(ch))
        let oh = int(ka.oh)
        let ow = int(ka.ow)
        t |> equal(oh * 10 + ow, 65, "{tag}: the image halves to 6 x 5, the odd axis rounding up")
        let rows = oh * ow
        let mp = (rows + 31) / 32 * 32
        let lut = fixed_array(0.25, 0.5, 1.0, 2.0, -0.25, -0.5, -1.0, -2.0)   // every product a multiple of 1/16 under 4: nine of them sum exactly in half
        var inscope xv <- [for (i in range(ih * iw)); lut[(i * 5 + 1) % 8]]
        var inscope wv <- [for (i in range(9 * ch)); lut[(i * 7 + 3) % 8]]
        var inscope bv <- [for (i in range(ch)); 0.25 * float(i % 5 - 2)]
        var inscope want <- dw_s2_front_ref(true, true, iw, ch, oh, ow, ih, xv, wv, bv)
        var inscope want_no_relu <- dw_s2_front_ref(true, false, iw, ch, oh, ow, ih, xv, wv, bv)   //! the same sums with no ReLU: how many fall below zero
        var below = 0
        for (v in want_no_relu) {
            below += v < 0.0 ? 1 : 0
        }
        t |> success(below > 8 && below < rows * ch - 8, "{tag}: the fixture's sums take both signs ({below} below zero), so the ReLU shows")
        var inscope panel <- [for (i in range(ch * kdp)); i % kdp < 9 ? wv[(i % kdp) * ch + i / kdp] : 0.0]   // [ch][kdp] off the tap-major taps
        let bx = mc |> in_(xv)
        let bw = mc |> in_(panel)
        let bb = mc |> in_(bv)
        let bcol = mc |> out_words(mp * kdp, -222.0)
        let by = mc |> out_words(mp * ch, -1.0e30)
        let bk = mc |> in_plain([uint(kdp)])
        let bn = mc |> in_plain([uint(ch)])
        var kim = GkIm2col2dArgs(iw = uint(iw), ih = uint(ih), cin = 1u, sstride = 1u, kdp = uint(kdp), rows = uint(rows), soff = 0u)
        var kb = GkBiasActArgs(d = uint(ch), nelem = uint(rows * ch), boff = 0u, act = BIAS_ACT_RELU)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(sim, pim) {
                invoke(sim.enc, enc, mc.buf[bx], mc.buf[bcol], kim, int64(rows * kdp))
            }
            stamp_run(smm, pmm) {
                invoke(smm.enc, enc, mc.buf[bw], 0ul, mc.buf[bcol], mc.buf[by], 0ul, mc.buf[bk], mc.buf[bn], int64(mp), int64(ch))
            }
            stamp_run(sb, pb) {
                invoke(sb.enc, enc, mc.buf[by], mc.buf[bb], kb, int64((rows * ch + 3) / 4))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, Bar(rel = 1e-5, abs_floor = 1e-6, poison_scaled = true), Shape(row_width = ch))
    }
}

//! The subsample depthwise conv on the shared template, both Metal stamps - parakeet's over the tap-major [9][ch] taps and
//! canary's over the file's [ch][9] ones - against the CPU form, then the length mask: the rows past `ih_valid` add nothing.
def private pk_dw2d_gate(t : T?; var dev, queue) {
    let tag = "pk_dw2d"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kd = kernel_of(@@enc_pk_dw2d)
        let kcn = kernel_of(@@enc_cn_dw2d)
        var pso = mc |> keep_stamp(kd, err)
        return if (!pso_ok(t, tag, pso, err))
        var pso_cn = mc |> keep_stamp(kcn, err)
        return if (!pso_ok(t, "cn_dw2d", pso_cn, err))
        let ih = 11
        let iw = 10
        let ch = 8
        let valid = 7
        let oh = int(conv_s2_out(int64(ih)))
        let ow = int(conv_s2_out(int64(iw)))
        t |> equal(oh * 10 + ow, 65, "{tag}: the image halves to 6 x 5, the odd axis rounding up")
        let total = oh * ow * ch
        var inscope xv <- [for (i in range(ih * iw * ch)); float(float16(0.11 * float((i * 5) % 37) - 2.0))]
        var inscope wv <- [for (i in range(9 * ch)); float(float16(0.07 * float((i * 7) % 29) - 1.0))]
        var inscope bv <- [for (i in range(ch)); float(float16(0.3 * float(i % 5) - 0.6))]
        var inscope want <- dw_s2_front_ref(false, false, iw, ch, oh, ow, ih, xv, wv, bv)
        var inscope masked <- dw_s2_front_ref(false, false, iw, ch, oh, ow, valid, xv, wv, bv)
        var inscope wn <- clone_to_move(wv)
        wn |> push_from(bv)
        var inscope wcn : array<float>
        wcn |> resize(9 * ch)
        for (c in range(ch)) {
            for (k9 in range(9)) {
                wcn[c * 9 + k9] = wv[k9 * ch + c]
            }
        }
        wcn |> push_from(bv)
        let bx = mc |> in_(xv)
        let bwn = mc |> in_(wn)
        let bwcn = mc |> in_(wcn)
        let by = mc |> out_words(total, -1.0e30)
        let bycn = mc |> out_words(total, -1.0e30)
        var da = GkDwConv2dArgs(iw = uint(iw), ih = uint(ih), ih_valid = uint(ih), ch = uint(ch), woff = 0u, boff = uint(9 * ch))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            invoke(kd.enc, enc, pso, mc.buf[bx], mc.buf[by], mc.buf[bwn], da, int64(total))
            invoke(kcn.enc, enc, pso_cn, mc.buf[bx], mc.buf[bycn], mc.buf[bwcn], da, int64(total))
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, Bar(rel = 1e-5, abs_floor = 1e-6, poison_scaled = true), Shape(row_width = ch))
        check_buf(t, "cn_dw2d", mc.buf[bycn], want, Bar(rel = 1e-5, abs_floor = 1e-6, poison_scaled = true), Shape(row_width = ch))
        var dm = GkDwConv2dArgs(iw = uint(iw), ih = uint(ih), ih_valid = uint(valid), ch = uint(ch), woff = 0u, boff = uint(9 * ch))
        mc |> plane_refill(by)   // the mask run's output starts from the sentinel, not the unmasked rows
        let ran_m = mc |> cell_record(t, "pk_dw2d_mask") $(enc : MetalComputeEncoder?) {
            invoke(kd.enc, enc, pso, mc.buf[bx], mc.buf[by], mc.buf[bwn], dm, int64(total))
        }
        return if (!ran_m)
        check_buf(t, "pk_dw2d_mask", mc.buf[by], masked, Bar(rel = 1e-5, abs_floor = 1e-6, poison_scaled = true), Shape(row_width = ch))
        t |> success(mc |> rerun_mismatches(by, want, 1e-5, 1e-6, "pk_dw2d_mask vs unmasked (MUST mismatch)") > 0, "pk_dw2d: the mask moves the rows past it")
    }
}

//! The front's feature rows: the last stage's [oh x ow x ch] rows permuted to [fr + ow * c], the rows past oh zero
//! under a sentinel fill - a copy, bit for bit.
def private pk_xf_gate(t : T?; var dev, queue) {
    let tag = "pk_xf"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kd = kernel_of(@@enc_pk_xf)
        var pso = mc |> keep_stamp(kd, err)
        return if (!pso_ok(t, tag, pso, err))
        let oh = 5
        let ow = 3
        let ch = 8
        let mp = 8
        let feat = ow * ch
        var inscope yv <- [for (i in range(oh * ow * ch)); float(i) * 0.25 - 7.0]
        var inscope want : array<float>
        want |> resize(mp * feat)   //! the resize's zeros are the expected pad rows
        for (tt in range(oh)) {
            for (fr in range(ow)) {
                for (c in range(ch)) {
                    want[tt * feat + fr + ow * c] = yv[(tt * ow + fr) * ch + c]
                }
            }
        }
        var ka = GkFeatShuffleArgs(w = uint(ow), ch = uint(ch), t = uint(oh), rows_pad = uint(mp))
        let by = mc |> in_(yv)
        let bxf = mc |> out_words(mp * feat, -1.0e30)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            invoke(kd.enc, enc, pso, mc.buf[by], mc.buf[bxf], ka, int64(mp * feat))
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bxf], want, BAR_ZERO, Shape(row_width = feat))
    }
}

//! Canary's log and per-feature normalization, in place over the mel sums: log(sum + floor), the mean and the Bessel
//! deviation over the valid frames in double, every valid frame normalized and the frames past them zero; rows past
//! the mel keep their sentinel.
def private cn_melnorm_gate(t : T?; var dev, queue) {
    let tag = "cn_melnorm"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kd = kernel_of(@@enc_cn_melnorm)
        var pso = mc |> keep_stamp(kd, err)
        return if (!pso_ok(t, tag, pso, err))
        let nmel = 70      // off the 64-thread group: the last group's guard runs
        let nlen = 11
        let valid = 7
        let rows = 13      // two rows past the mel: untouched
        let mfloor = 5.960464477539063e-08
        var inscope x <- [for (i in range(rows * nmel)); 0.001 + float((i * 37) % 101) * 0.37]
        var inscope want := x
        for (j in range(nmel)) {
            var sum = 0.0lf
            for (i in range(valid)) {
                sum += log(double(x[i * nmel + j]) + double(mfloor))
            }
            let mean = sum / double(valid)
            var sq = 0.0lf
            for (i in range(valid)) {
                let dv = log(double(x[i * nmel + j]) + double(mfloor)) - mean
                sq += dv * dv
            }
            let denom = sqrt(sq / double(valid - 1)) + 1e-5lf
            for (i in range(nlen)) {
                want[i * nmel + j] = i < valid ? float((log(double(x[i * nmel + j]) + double(mfloor)) - mean) / denom) : 0.0
            }
        }
        var ka = GkMelNormArgs(n_mel = uint(nmel), n_frames = uint(nlen), valid = uint(valid), mfloor = mfloor)
        let bx = mc |> io_(x)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            invoke(kd.enc, enc, pso, mc.buf[bx], ka, int64(nmel))
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bx], want, BAR_APPROX, Shape(row_width = nmel))
    }
}

//! The whisper-class projector tails' two row kernels at a width off the 64-thread group: the pair pool against the
//! mean of each row pair, the row-split gate against silu(second half) * first half - the fixture's halves differ, so
//! the gate with its halves swapped misses on most elements (asserted on the host).
def private tw_tail_rows_gate(t : T?; var dev, queue) {
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kp = kernel_of(@@enc_tw_pool2)
        let kg = kernel_of(@@enc_tw_swiglu_rows)
        var pso_p = mc |> keep_stamp(kp, err)
        return if (!pso_ok(t, "tw_pool2", pso_p, err))
        var pso_g = mc |> keep_stamp(kg, err)
        return if (!pso_ok(t, "tw_swiglu_rows", pso_g, err))
        let width = 70
        let rows = 5
        let total = rows * width
        var inscope x <- [for (i in range(2 * total)); float((i * 37) % 101 - 50) * 0.043]
        var inscope pooled <- [for (i in range(total)); 0.5 * (x[(i / width) * 2 * width + i % width] + x[(i / width) * 2 * width + width + i % width])]
        var inscope gated, swapped : array<float>
        for (i in range(total)) {
            let a = double(x[(i / width) * 2 * width + i % width])
            let g = double(x[(i / width) * 2 * width + width + i % width])
            gated |> push(float(g / (1.0lf + exp(-g)) * a))
            swapped |> push(float(a / (1.0lf + exp(-a)) * g))
        }
        var apart = 0
        for (a, b in gated, swapped) {
            apart += abs(a - b) > 1e-3 ? 1 : 0
        }
        t |> success(apart > total / 2, "tw_swiglu_rows: the fixture tells the halves apart ({apart} of {total})")
        var ka = GkPoolRowsArgs(width = uint(width), total = uint(total))
        var kg_args = GkGatedRowsArgs(d = uint(width), nelem = uint(total))
        let bx = mc |> in_(x)
        let bp = mc |> out_(total)
        let bg = mc |> out_(total)
        let ran = mc |> cell_record(t, "tw_tail_rows") $(enc : MetalComputeEncoder?) {
            invoke(kp.enc, enc, pso_p, mc.buf[bx], mc.buf[bp], ka, int64(total))
            invoke(kg.enc, enc, pso_g, mc.buf[bx], mc.buf[bg], kg_args, int64(total))
        }
        return if (!ran)
        check_buf(t, "tw_pool2", mc.buf[bp], pooled, BAR_APPROX, Shape(row_width = width))
        check_buf(t, "tw_swiglu_rows", mc.buf[bg], gated, BAR_APPROX, Shape(row_width = width))
    }
}

//! A vision tail's row standardize, in place, at a width off the 64-thread group: (x * scale - b[c]) * m[c] against the
//! host form, two rows past the run left as they were; the form with no scale misses on most elements (asserted on the host).
def private tw_affine_gate(t : T?; var dev, queue) {
    let tag = "tw_affine_rows"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kd = kernel_of(@@enc_tw_affine_rows)
        var pso = mc |> keep_stamp(kd, err)
        return if (!pso_ok(t, tag, pso, err))
        let width = 70
        let rows = 5
        let total = rows * width
        let scale = 27.712812   // sqrt(768)
        var inscope x <- [for (i in range((rows + 2) * width)); float((i * 37) % 101 - 50) * 0.043]
        var inscope b <- [for (i in range(width)); float((i * 7) % 13 - 6) * 0.31]
        var inscope m <- [for (i in range(width)); 0.5 + float((i * 5) % 11) * 0.17]
        var inscope want := x
        var apart = 0
        for (i in range(total)) {
            want[i] = (x[i] * scale - b[i % width]) * m[i % width]
            apart += abs(want[i] - (x[i] - b[i % width]) * m[i % width]) > 1e-3 ? 1 : 0
        }
        t |> success(apart > total / 2, "{tag}: the fixture tells the scale apart ({apart} of {total})")
        var ka = GkAffineRowsArgs(width = uint(width), total = uint(total), scale = scale, boff = 0u, moff = 0u, std = 1u)
        let bx = mc |> io_(x)
        let bb = mc |> in_(b)
        let bm = mc |> in_(m)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            invoke(kd.enc, enc, pso, mc.buf[bx], mc.buf[bb], mc.buf[bm], ka, int64(total))
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bx], want, BAR_APPROX, Shape(row_width = width))
        t |> success(moved_off(want, x, 0, BAR_APPROX), "{tag}: the rows moved off x")
        var ka0 = ka
        ka0.std = 0u
        var inscope want0 <- [for (i in range(total)); x[i] * scale]
        let bx0 = mc |> io_(x)
        let ran0 = mc |> cell_record(t, "{tag} scale-only") $(enc : MetalComputeEncoder?) {
            invoke(kd.enc, enc, pso, mc.buf[bx0], mc.buf[bb], mc.buf[bm], ka0, int64(total))
        }
        return if (!ran0)
        check_buf(t, "{tag} scale-only", mc.buf[bx0], want0, lead_poisoned(BAR_APPROX, want0), Shape(row_width = width))
        t |> success(moved_off(want0, x, 0, BAR_APPROX), "{tag} scale-only: the rows moved off x")
    }
}

//! the position-based table rope both homes stamp (`GkRopeTab`) over the k span of fused [q | k | v] rows in place from
//! position `pos0`: the rows against `rope_tab_ref`, the q and v spans as they were, the k span moved off the input, a poisoned
//! k element reds the compare
def private rope_tab_gate(t : T?; var dev, queue; rows, d, dh, pos0 : int) {
    let tag = "rope_tab tw rows={rows} d={d} pos0={pos0}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_tw_rope_tab)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let qs = 3 * d
        let half = dh / 2
        var inscope x <- f16_fill(rows * qs, 41, 0.05, -2.1)
        var inscope tcos, tsin : array<float>
        let none : array<float>
        build_rope_tabs(tcos, tsin, 10000.0, 1.0, 1.0, none, false, 0l, int64(pos0 + rows), int64(dh))
        var inscope want := x
        for (r in range(rows)) {
            rope_tab_ref(want, r * qs + d, dh, 0, d, true, tcos, tsin, (pos0 + r) * half)
        }
        let ka = GkRopeTabArgs(rows = uint(rows), qs = uint(qs), col = uint(d), d = uint(d), dh = uint(dh), coff = uint(pos0 * half), soff = uint(pos0 * half))
        let pc = mc |> in_(tcos)
        let ps = mc |> in_(tsin)
        var bc = mc.buf[pc]
        var bs = mc.buf[ps]
        let run <- @(bxx : MetalBuffer?) : bool {
            var kl = ka
            return queue_record(t, queue, tag) $(enc : MetalComputeEncoder?) {
                stamp_run(st, pso) {
                    invoke(st.enc, enc, bxx, bc, bs, kl, int64(rows * d / 2))
                }
            }
        }
        let bar = Bar(rel = 1e-5, abs_floor = 1e-6, poison_scaled = true)
        let px = mc |> io_(x)
        if (invoke(run, mc.buf[px])) {
            check_buf(t, tag, mc.buf[px], want, lead_poisoned(bar, want), Shape(row_width = qs))
            let kz = (pos0 > 0 ? 0 : qs) + d + 2   //! a row at a nonzero position: position 0 turns nothing
            t |> success(moved_off(want, x, kz, bar), "{tag}: a k pair at a nonzero angle turned off its input")
        }
        x[d + 5] += 1.5
        let px2 = mc |> io_(x)
        if (invoke(run, mc.buf[px2])) {
            t |> success(mc |> rerun_mismatches(px2, want, 1e-5, 1e-6, "{tag} poison (MUST mismatch)") > 0, "{tag}: a poisoned k element reds the compare")
        }
    }
}

//! the gated hidden stamp in place over g against silu(g + bg) . (u + bu) in double, the bias rows at offsets in one plane; a
//! poisoned expectation reds the compare, the rows moved off g
def private tw_bias_gate_gate(t : T?; var dev, queue; ff, rows : int) {
    let tag = "tw_bias_gate ff={ff} rows={rows}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_tw_bias_gate)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let total = rows * ff
        var inscope g <- [for (i in range(total)); float((i * 37) % 101 - 50) * 0.043]
        var inscope u <- [for (i in range(total)); float((i * 53) % 89 - 44) * 0.031]
        var inscope wn <- [for (i in range(4 * ff)); float((i * 7) % 13 - 6) * 0.21]   //! the gate bias row at ff, the up bias row at 3 ff
        var inscope want : array<float>
        for (i in range(total)) {
            let gb = double(g[i] + wn[ff + i % ff])
            want |> push(float(gb / (1.0lf + exp(-gb)) * double(u[i] + wn[3 * ff + i % ff])))
        }
        var ka = GkBiasGateArgs(d = uint(ff), nelem = uint(total), goff = uint(ff), uoff = uint(3 * ff))
        let bg = mc |> io_(g)
        let bu = mc |> in_(u)
        let bw = mc |> in_(wn)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bg], mc.buf[bu], mc.buf[bw], ka, int64((total + 3) / 4))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bg], want, lead_poisoned(BAR_APPROX, want), Shape(row_width = ff))
        t |> success(moved_off(want, g, 0, BAR_APPROX), "{tag}: the rows moved off g")
    }
}

enum TwSeamStamp {
    add_ln          //! the biased add + layernorm
    add_rms         //! the biased add + rms
    add_post_rms    //! the gemma post-normed add + rms
    pk_add_ln       //! the pocket seam: the unbiased add + layernorm, the normed rows at a 16-float offset of their buffer
}

//! the residual seam stamps vs the CPU forms past the 256-thread stride; the ln_on-off leg leaves the norm rows at their
//! sentinel, a poisoned branch element reds both compares
def private tw_seam_gate(t : T?; var dev, queue; kind : TwSeamStamp; d, rows : int) {
    let tag = "tw_seam {kind} d={d} rows={rows}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = kind == TwSeamStamp.add_ln ? stamp_of(@@enc_tw_add_ln) : (kind == TwSeamStamp.add_rms ? stamp_of(@@enc_tw_add_rms) : (kind == TwSeamStamp.add_post_rms ? stamp_of(@@enc_tw_add_post_rms) : stamp_of(@@enc_pk_add_ln)))
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let eps = 1e-6
        let total = rows * d
        let ln = kind == TwSeamStamp.add_ln || kind == TwSeamStamp.pk_add_ln
        let biased = kind != TwSeamStamp.pk_add_ln
        let xboff = kind == TwSeamStamp.pk_add_ln ? 16 : 0   //! the pocket stamp lands the normed rows past a lead the sentinel must keep
        var inscope x <- [for (i in range(total)); float((i * 37) % 101 - 50) * 0.043]
        var inscope y <- [for (i in range(total)); float((i * 53) % 89 - 44) * 0.031]
        var inscope wn <- [for (i in range(4 * d)); 0.5 + float((i * 5) % 11) * 0.17 - (i < d ? 0.9 : 0.0)]   //! the bias row, the norm weight, the norm bias, the post-norm weight
        var inscope want_x : array<float>
        want_x |> resize(total)
        for (r in range(rows)) {
            if (kind == TwSeamStamp.add_post_rms) {
                var inscope yn : array<float>
                yn |> resize(d)
                unsafe {
                    rmsnorm(addr(yn[0]), addr<float const?>(y[r * d]), addr<float const?>(wn[3 * d]), int64(d), eps)
                }
                for (i in range(d)) {
                    want_x[r * d + i] = x[r * d + i] + yn[i]
                }
            } else {
                for (i in range(d)) {
                    want_x[r * d + i] = x[r * d + i] + (biased ? y[r * d + i] + wn[i] : y[r * d + i])
                }
            }
        }
        var inscope want_xb <- [for (_i in range(xboff)); -7.0]
        want_xb |> resize(xboff + total)
        for (r in range(rows)) {
            unsafe {
                if (ln) {
                    layernorm(addr(want_xb[xboff + r * d]), addr<float const?>(want_x[r * d]), addr<float const?>(wn[d]), addr<float const?>(wn[2 * d]), int64(d), eps)
                } else {
                    rmsnorm(addr(want_xb[xboff + r * d]), addr<float const?>(want_x[r * d]), addr<float const?>(wn[d]), int64(d), eps)
                }
            }
        }
        var ka = (kind == TwSeamStamp.add_post_rms ? gk_add_post_rms_args(uint(d), uint(rows), eps, uint(3 * d), true, uint(d))
                            : gk_add_ln_args(uint(d), uint(rows), eps, 0u, true, uint(d), uint(2 * d)))
        ka.xboff = uint(xboff)
        let pocket = kind == TwSeamStamp.pk_add_ln   //! the pocket's rows hold the tight bars its own gate held
        let bar_x = pocket ? Bar(rel = 1e-6, abs_floor = 1e-6, poison_scaled = true) : BAR_APPROX
        let bar_xb = pocket ? Bar(rel = 1e-5, abs_floor = 1e-6, poison_scaled = true) : BAR_APPROX
        let pwn = mc |> in_(wn)
        var bwn = mc.buf[pwn]
        let run <- @(bxx, byy, bxbb : MetalBuffer?; pa : GkPostAddLnArgs) : bool {
            var pav = pa
            return queue_record(t, queue, "{tag} dispatch") $(enc : MetalComputeEncoder?) {
                stamp_run(st, pso) {
                    invoke(st.enc, enc, bxx, byy, bxbb, bwn, pav, int64(rows))
                }
            }
        }
        let px = mc |> io_(x)
        let py = mc |> in_(y)
        let pxb = mc |> out_words(xboff + total, -7.0)
        if (invoke(run, mc.buf[px], mc.buf[py], mc.buf[pxb], ka)) {
            check_buf(t, "{tag} x", mc.buf[px], want_x, bar_x, Shape(row_width = d))
            check_buf(t, "{tag} xb", mc.buf[pxb], want_xb, bar_xb, FLAT_SHAPE)
            t |> success(moved_off(want_x, x, 0, bar_x), "{tag}: the joined rows moved off x")
        }
        var ka0 = ka
        ka0.ln_on = 0u
        let px0 = mc |> io_(x)
        let py0 = mc |> in_(y)
        let pxb0 = mc |> out_words(xboff + total, -7.0)
        if (invoke(run, mc.buf[px0], mc.buf[py0], mc.buf[pxb0], ka0)) {
            check_buf(t, "{tag} seam alone x", mc.buf[px0], want_x, bar_x, Shape(row_width = d))
            let untouched <- [for (_i in range(xboff + total)); -7.0]
            check_buf(t, "{tag} seam alone xb", mc.buf[pxb0], untouched, BAR_EXACT, FLAT_SHAPE)
        }
        y[(rows / 2) * d + d / 2] += 0.5
        let px2 = mc |> io_(x)
        let py2 = mc |> in_(y)
        let pxb2 = mc |> out_words(xboff + total, -7.0)
        if (invoke(run, mc.buf[px2], mc.buf[py2], mc.buf[pxb2], ka)) {
            t |> success(mc |> rerun_mismatches(px2, want_x, bar_x.rel, 1e-6, "{tag} x poison (MUST mismatch)") > 0, "{tag}: a poisoned branch element reds the joined rows")
            t |> success(mc |> rerun_mismatches(pxb2, want_xb, bar_xb.rel, 1e-6, "{tag} xb poison (MUST mismatch)") > 0, "{tag}: a poisoned branch element reds the norm rows")
        }
    }
}

//! A vision tail's grid mean pool at a width off the 64-thread group: a 6 x 4 row grid pooled 2 x 2 into 3 x 2 rows
//! against the host mean of each block; the pool along the other axis alone misses on most elements (asserted on the host).
def private tw_pool2d_gate(t : T?; var dev, queue) {
    let tag = "tw_pool2d"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kd = kernel_of(@@enc_tw_pool2d)
        var pso = mc |> keep_stamp(kd, err)
        return if (!pso_ok(t, tag, pso, err))
        let width = 70
        let gw = 6
        let gh = 4
        let k = 2
        let ow = gw / k
        let total = ow * (gh / k) * width
        var inscope x <- [for (i in range(gw * gh * width)); float((i * 37) % 101 - 50) * 0.043]
        var inscope want, row_only : array<float>
        for (i in range(total)) {
            let o = i / width
            let c = i % width
            var sum = 0.0lf
            var row = 0.0lf
            for (dy in range(k)) {
                for (dx in range(k)) {
                    let v = double(x[(((o / ow) * k + dy) * gw + (o % ow) * k + dx) * width + c])
                    sum += v
                    row += dy == 0 ? v : 0.0lf
                }
            }
            want |> push(float(sum / double(k * k)))
            row_only |> push(float(row / double(k)))
        }
        var apart = 0
        for (a, b in want, row_only) {
            apart += abs(a - b) > 1e-3 ? 1 : 0
        }
        t |> success(apart > total / 2, "{tag}: the fixture tells a one-axis pool apart ({apart} of {total})")
        var ka = GkPool2dArgs(width = uint(width), gw = uint(gw), k = uint(k), total = uint(total))
        let bx = mc |> in_(x)
        let by = mc |> out_(total)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            invoke(kd.enc, enc, pso, mc.buf[bx], mc.buf[by], ka, int64(total))
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, BAR_APPROX, Shape(row_width = width))
    }
}

//! A 1x1 conv's bias and ReLU over its rows, in place: max(x + b, 0) against the same f32 form, the fixture on
//! both sides of zero.
def private bias_relu_rows_gate(t : T?; var dev, queue) {
    let tag = "bias_relu_rows"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_bias_act)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let nrows = 7
        let n = 24
        let total = nrows * n
        var inscope x <- [for (i in range(total)); float((i * 5) % 9 - 4) * 0.5]
        var inscope b <- [for (i in range(n)); float((i * 7 + 1) % 9 - 4) * 0.25]
        var inscope want <- [for (i in range(total)); max(x[i] + b[i % n], 0.0)]
        var clamped = 0
        for (i in range(total)) {
            clamped += x[i] + b[i % n] < 0.0 ? 1 : 0
        }
        t |> success(clamped > 8 && clamped < total - 8, "{tag}: the sums take both signs ({clamped} of {total} clamp)")
        let bx = mc |> io_(x)
        let bb = mc |> in_(b)
        var ka = GkBiasActArgs(d = uint(n), nelem = uint(total), boff = 0u, act = BIAS_ACT_RELU)
        mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bx], mc.buf[bb], ka, int64((total + 3) / 4))
            }
        }
        t |> success(mismatch_exact(want, x) > 0, "{tag}: the reference moves off the input")
        check_buf(t, tag, mc.buf[bx], want, BAR_EXACT, Shape(row_width = n))
    }
}

// ===== the gemma4a sliding-window RPE attention (causal window 12, softcap, per-dim scale) =====
def private g4a_attn_gate(t : T?; var dev, queue) {
    let tag = "g4a_attn"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kg = kernel_of(@@enc_g4a_attn)
        var pso = mc |> keep_stamp(kg, err)
        return if (!pso_ok(t, tag, pso, err))
        let np = 40
        let heads = 2
        let hs = 128
        let d = heads * hs
        let past = 12
        let scales = gemma4a_attn_scales(int64(hs))
        let qscale = scales.qscale
        let kscale = scales.kscale
        let cap = 50.0
        var inscope(qv, kv, vv) <- f16_qkv_rows(np * d)
        var inscope rpe : array<float>
        rpe |> resize((past + 1) * d)
        for (i in range((past + 1) * d)) {
            rpe[i] = float(float16(0.03 * float((i * 11) % 29) - 0.4))
        }
        var inscope pds : array<float>
        pds |> resize(hs)
        for (i in range(hs)) {
            pds[i] = float(float16(0.5 + 0.02 * float(i % 17)))
        }
        var inscope want : array<float>
        want |> resize(np * d)
        for (h in range(heads)) {
            for (qi in range(np)) {
                let j0 = max(0, qi - (past - 1))
                var mx = -3.0e38
                var sc : float[16]
                for (j in range(j0, qi + 1)) {
                    var cs = 0.0lf
                    var rs = 0.0lf
                    let rr = (past - (qi - j)) * d
                    for (dd in range(hs)) {
                        let qd0 = double(qv[qi * d + h * hs + dd]) * double(qscale) * double(pds[dd])
                        cs += qd0 * (double(kv[j * d + h * hs + dd]) * double(kscale))
                        rs += qd0 * double(rpe[rr + h * hs + dd])
                    }
                    let raw = float(cs + rs)
                    let s = cap * float(tanh(double(raw) / double(cap)))
                    sc[j - j0] = s
                    mx = max(mx, s)
                }
                var tot = 0.0lf
                var oa : float[128]
                for (dd in range(hs)) {
                    oa[dd] = 0.0
                }
                for (j in range(j0, qi + 1)) {
                    let e = exp(sc[j - j0] - mx)
                    tot += double(e)
                    for (dd in range(hs)) {
                        oa[dd] += e * vv[j * d + h * hs + dd]
                    }
                }
                for (dd in range(hs)) {
                    want[qi * d + h * hs + dd] = oa[dd] / float(tot)
                }
            }
        }
        let bq = mc |> in_(qv)
        let bk = mc |> in_(kv)
        let bv = mc |> in_(vv)
        let brp = mc |> in_(rpe)
        let bpd = mc |> in_(pds)
        let bo = mc |> out_words(np * d, -1.0e30)
        var ka = GkG4aAttnArgs(d = uint(d), npos = uint(np), hs = uint(hs), pdsoff = 0u, cap = cap, qscale = qscale, kscale = kscale)
        for (leg in range(2)) {
            if (leg == 1) {
                vv[18 * d + hs / 2] += 3.0
                mc |> plane_upload(bv, vv)
            }
            let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                invoke(kg.enc, enc, pso, mc.buf[bq], mc.buf[bk], mc.buf[bv], mc.buf[bo], mc.buf[brp], mc.buf[bpd], ka, int64(np * heads))
            }
            return if (!ran)
            if (leg == 0) {
                check_buf(t, tag, mc.buf[bo], want, Bar(rel = 1e-3, abs_floor = 1e-4, poison_scaled = true), Shape(row_width = d, head_width = hs))
            } else {
                t |> success(mc |> rerun_mismatches(bo, want, 1e-3, 1e-4, "{tag} poison (MUST mismatch)") > 0,
                    "{tag}: a poisoned V element reds the bars")
            }
        }
    }
}

// ===== the StyleTTS2 chain's kernels (the tower driver's TTS seats) =====

def private st2_conv_fixture(dev; transposed : bool) : St2ConvArgs {
    //! forward: 40 channels (an 8-run never straddles a tap; the k-run tail lands past the taps -
    //! kdim 280 pads to 288), dilation 3 with pad 9 reaches off both ends of the 45 rows, which pad
    //! to 64 (the pad-rows regime); transposed: stride 6 skips the source rows the taps miss
    if (transposed) {
        return St2ConvArgs(cin = 40u, k = 12u, stride = 6u, pad_l = 3u, dil = 1u, t_in = 8u, r0 = 0u, rows = 48u, xs = 40u)
    }
    return St2ConvArgs(cin = 40u, k = 7u, stride = 1u, pad_l = 9u, dil = 3u, t_in = 45u, r0 = 0u, rows = 45u, xs = 40u)
}

//! the CPU twin of the kernel's gather: the input row output row r's tap reaches, or -1
def private st2_conv_src(dev; ka; transposed : bool; r, tap : int) : int {
    if (transposed) {
        let q = int(ka.r0) + r + int(ka.pad_l) - tap * int(ka.dil)
        return (q >= 0 && q % int(ka.stride) == 0 && q / int(ka.stride) < int(ka.t_in)) ? q / int(ka.stride) : -1
    }
    let st = (int(ka.r0) + r) * int(ka.stride) + tap * int(ka.dil) - int(ka.pad_l)
    return (st >= 0 && st < int(ka.t_in)) ? st : -1
}

//! the conv GEMM on either stamp: the f16-staged one on f16-exact operands (`f16_at`: every product exact,
//! the bar the sum order's), the f32-exact one on operands off the f16 lattice at a
//! bar the f16 stamp must exceed on the same fixture (the stamp's control)
def private st2_conv_gate(t : T?; var dev, queue; transposed : bool; exact : bool) {
    let tag = (exact ? "st2_conv_exact_mm " : "st2_conv_mm ") + (transposed ? "transposed" : "forward")
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sh = transposed ? stamp_of(@@enc_st2_conv_tr_mm) : stamp_of(@@enc_st2_conv_mm)
        let se = transposed ? stamp_of(@@enc_st2_conv_tr_exact_mm) : stamp_of(@@enc_st2_conv_exact_mm)
        let sm = exact ? se : sh
        var pso = mc |> keep_stamp(sm, err)
        return if (!pso_ok(t, tag, pso, err))
        var pso_half : MetalComputePipeline?
        if (exact) {
            pso_half = mc |> keep_stamp(sh, err)
            return if (!pso_ok(t, "{tag} f16-staged control", pso_half, err))
        }
        let off16 = exact ? 1.0 / 3.0 : 1.0   //! a factor that takes the operands off the f16 lattice
        let ka = st2_conv_fixture(dev, transposed)
        let cin = int(ka.cin)
        let k = int(ka.k)
        let kdim = (k * cin + 31) / 32 * 32
        let cout = 64
        let t_in = int(ka.t_in)
        let rows = int(ka.rows)
        let mp = (rows + 31) / 32 * 32
        var inscope x : array<float>
        x |> resize(t_in * cin)
        for (i in range(t_in * cin)) {
            x[i] = f16_at((i * 7) % 41, 0.05, -1.0) * off16
        }
        var inscope w : array<float>
        w |> resize(cout * kdim)   //! the pad columns past k * cin stay zero, as the slab's do
        for (co in range(cout)) {
            for (j in range(k * cin)) {
                w[co * kdim + j] = f16_at(((co + 1) * (j + 3)) % 37, 0.03, -0.5) * off16
            }
        }
        let rel = exact ? 2e-6 : 1e-3
        let abs_floor = exact ? 2e-6 : 1e-3
        var inscope want : array<float>
        want |> resize(mp * cout)   // the resize's zeros are the expected pad rows
        for (r in range(rows)) {
            for (co in range(cout)) {
                var acc = 0.0lf
                for (tap in range(k)) {
                    let src = st2_conv_src(dev, ka, transposed, r, tap)
                    continue if (src < 0)
                    for (ci in range(cin)) {
                        acc += double(x[src * cin + ci]) * double(w[co * kdim + tap * cin + ci])
                    }
                }
                want[r * cout + co] = float(acc)
            }
        }
        let bw = mc |> in_(w)
        let by = mc |> out_words(mp * cout, -1.0e30)
        let bx = mc |> in_(x)
        let bn = mc |> in_plain([uint(cout)])
        var kac = ka
        // leg 0: the stamp; leg 1 (exact only): the f16-staged stamp on the same operands; leg 2: a poisoned input
        for (leg in range(3)) {
            continue if (leg == 1 && !exact)
            if (leg == 2) {
                x[(t_in / 2) * cin + 5] += 2.0   // a mid-row element every output row near it reads
                mc |> plane_upload(bx, x)
            }
            let half = leg == 1
            let sr = half ? sh : sm
            let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                stamp_run(sr, half ? pso_half : pso) {
                    invoke(sr.enc, enc, mc.buf[bw], 0ul, mc.buf[bx], mc.buf[by], 0ul, mc.buf[bn], kac, int64(mp), int64(cout))
                }
            }
            if (leg == 0) {
                return if (!ran)
                check_buf(t, tag, mc.buf[by], want, Bar(rel = rel, abs_floor = abs_floor, poison_scaled = true), Shape(row_width = cout))
            } elif (!ran) {
                continue
            } elif (leg == 1) {
                t |> success(mc |> rerun_mismatches(by, want, rel, abs_floor, "{tag} f16-staged stamp on the same operands (MUST mismatch)") > 0,
                    "{tag}: the f16-staged stamp misses the exact bar on operands off the f16 lattice (the stamp's control)")
            } else {
                t |> success(mc |> rerun_mismatches(by, want, rel, abs_floor, "{tag} x poison (MUST mismatch)") > 0,
                    "{tag}: a poisoned input element reds the bars")
            }
        }
    }
}

//! a rows conv's geometry, field for field the Metal module's `St2ConvArgs`: a record a build with no das_metal can name
struct private StoredConvGeom {
    cin : uint
    k : uint
    stride : uint
    pad_l : uint
    dil : uint
    t_in : uint
    r0 : uint
    rows : uint
    xs : uint
}

//! the geometry `g` as the record of the same fields `REC` names: `StoredConvGeom` off the kernel's arguments, and back
def private conv_geom_as(g; rec : auto(REC)) : REC -const -& =>
    REC(cin = g.cin, k = g.k, stride = g.stride, pad_l = g.pad_l, dil = g.dil, t_in = g.t_in, r0 = g.r0, rows = g.rows, xs = g.xs)

//! a stored conv cell's operands: the geometry, the quant matrix's shape, the inputs, the double reference and its envelope
struct private StoredConvFix {
    ka : StoredConvGeom
    cout : int       //!< the conv's output channels; the tile's N pads them to 64
    qrows : int      //!< the quant matrix's rows: `cout`, or a transposed conv's lift, k * cout
    qk : int         //!< ... and its row width, a whole decode unit
    mp : int
    x : array<float>
    want : array<float>
    env : array<float>
}

//! the fixture's shape for a plane whose decode unit is `unit` (32: Q8_0, 256: a superblock member): forward, 40 channels
//! and 64 outputs (`st2_conv_fixture`'s geometry); transposed, 64 channels - the lift's 32 lattice - and 40 outputs, so 24 pad rows
def private stored_conv_shape(dev; transposed : bool; unit : int) : StoredConvFix {
    var f = StoredConvFix(ka = conv_geom_as(st2_conv_fixture(dev, transposed), type<StoredConvGeom>), cout = transposed ? 40 : 64)
    if (transposed) {
        f.ka.cin = 64u
        f.ka.xs = 64u
    }
    let cin = int(f.ka.cin)
    let k = int(f.ka.k)
    f.qrows = transposed ? k * f.cout : f.cout
    f.qk = ((transposed ? cin : k * cin) + unit - 1) / unit * unit
    f.mp = (int(f.ka.rows) + 31) / 32 * 32
    return <- f
}

//! the inputs (off the f16 lattice under `exact`) and the conv in double over the plane's dequantized quant matrix `wq` [qrows][qk]
def private stored_conv_ref(dev; var f : StoredConvFix; wq : array<float>; transposed, exact : bool) {
    let cin = int(f.ka.cin)
    let k = int(f.ka.k)
    let t_in = int(f.ka.t_in)
    let rows = int(f.ka.rows)
    let off16 = exact ? 1.0 / 3.0 : 1.0
    f.x <- [for (i in range(t_in * cin)); f16_at((i * 7) % 41, 0.05, -1.0) * off16]
    f.want |> resize(f.mp * 64)   // the resize's zeros are the expected pad rows and pad channels
    f.env |> resize(f.mp * 64)
    for (r in range(rows)) {
        for (co in range(f.cout)) {
            var acc = 0.0lf
            var mag = 0.0lf
            for (tap in range(k)) {
                let src = st2_conv_src(dev, f.ka, transposed, r, tap)
                continue if (src < 0)
                for (ci in range(cin)) {
                    let w = double(transposed ? wq[(tap * f.cout + co) * f.qk + ci] : wq[co * f.qk + tap * cin + ci])
                    acc += double(f.x[src * cin + ci]) * w
                    mag += abs(double(f.x[src * cin + ci]) * w)
                }
            }
            f.want[r * 64 + co] = float(acc)
            f.env[r * 64 + co] = float(mag)
        }
    }
}

//! the stamp's bar: the f32 one under `exact`, the half tiles' rounding of both operands else
def private stored_conv_bar(f : StoredConvFix; exact : bool) : Bar =>
    Bar(kind = BarKind.envelope, rel = exact ? 2e-6 : 2e-3, abs_floor = exact ? 1e-5 : 1e-3, poison = f.env[0] * 0.1 + 1.0, poison_at = 0)

//! the planes a stored conv cell binds, by cell index: the weights (a Q8_0 blob in `w`; a K-quant member's scales in `w`,
//! quants in `q`, the d tail at `doff`), the inputs, the output, the N and channel-count uniforms
struct private StoredConvBufs {
    w : int
    q : int
    doff : uint64
    x : int
    y : int
    n : int
    cout : int
}

//! a stored-plane conv stamp `seat` (`seat_of` a builder; forward, or `transposed` over the lift) on a Q8_0 plane (`fmt` 0)
//! or the K-quant member `fmt`, against the conv in double over the plane's own dequant; `run` dispatches the builder
def private st2_stored_conv_gate(t : T?; var dev, queue; seat; tag : string; fmt : int; transposed, exact : bool;
                                 run : block<(enc : MetalComputeEncoder?; mc : MetalCell; b : StoredConvBufs; f : StoredConvFix) : void>) {
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        var pso = mc |> keep_stamp(seat, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope f <- stored_conv_shape(dev, transposed, fmt == 0 || fmt == 16 ? 32 : 256)
        var inscope wq : array<float>
        var b = StoredConvBufs()
        if (fmt == 16) {   // a plane of halves [qrows][qk]
            wq |> push_from(f16_fill(f.qrows * f.qk, 13, 0.01, -0.23))
            var inscope halves <- [for (v in wq); float16(v)]
            b.w = mc |> in_plain(halves)
        } elif (fmt == 0) {
            var inscope blob : array<uint8>
            q8_blob_fill(f.qrows, f.qk / 32, blob, wq, 200)
            b.w = mc |> in_plain(blob)
        } else {
            let nb = f.qk / 256
            let nsb = f.qrows * nb
            var inscope kq, ks : array<uint8>
            kq_fill_planes(fmt, nsb, kq, ks)
            wq |> resize(f.qrows * f.qk)
            var inscope wrow : array<float>
            wrow |> resize(f.qk)
            for (j in range(f.qrows)) {
                kq_row_ref(fmt, j * nb, nb, nsb, kq, ks, wrow)
                for (i in range(f.qk)) {
                    wq[j * f.qk + i] = wrow[i]
                }
            }
            b.w = mc |> in_plain(ks)
            b.q = mc |> in_plain(kq)
            b.doff = kq_split_doff(fmt, nsb)
        }
        stored_conv_ref(dev, f, wq, transposed, exact)
        b.x = mc |> in_(f.x)
        b.y = mc |> out_words(f.mp * 64, -1.0e30)
        b.n = mc |> in_plain([64u])
        b.cout = mc |> in_plain([uint(f.cout)])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(seat, pso) {
                invoke(run, enc, mc, b, f)
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[b.y], f.want, stored_conv_bar(f, exact), Shape(row_width = 64), f.env)
    }
}

//! every conv stamp of the stored-plane tile: forward and transposed over the lift, at half and at float tiles,
//! on Q8_0 blocks, on the engine's three K-quant members and on a plane of halves
def private st2_stored_conv_gates(t : T?; var dev, queue) {
    st2_stored_conv_gate(t, dev, queue, seat_of(stamp_of(@@enc_st2_q8_conv_mm)), "st2 stored q8 conv", 0, false, false) $(enc, mc, b, f) {
        var ka = conv_geom_as(f.ka, type<St2ConvArgs>)
        enc_st2_q8_conv_mm(enc, mc.buf[b.w], 0ul, mc.buf[b.w], mc.buf[b.x], mc.buf[b.y], 0ul, mc.buf[b.n], ka, int64(f.mp), 64l)
    }
    st2_stored_conv_gate(t, dev, queue, seat_of(stamp_of(@@enc_st2_q8_conv_exact_mm)), "st2 stored q8 conv exact", 0, false, true) $(enc, mc, b, f) {
        var ka = conv_geom_as(f.ka, type<St2ConvArgs>)
        enc_st2_q8_conv_exact_mm(enc, mc.buf[b.w], 0ul, mc.buf[b.w], mc.buf[b.x], mc.buf[b.y], 0ul, mc.buf[b.n], ka, int64(f.mp), 64l)
    }
    st2_stored_conv_gate(t, dev, queue, seat_of(stamp_of(@@enc_st2_q8_conv_tr_mm)), "st2 stored q8 conv transposed", 0, true, false) $(enc, mc, b, f) {
        var ka = conv_geom_as(f.ka, type<St2ConvArgs>)
        enc_st2_q8_conv_tr_mm(enc, mc.buf[b.w], 0ul, mc.buf[b.w], mc.buf[b.x], mc.buf[b.y], 0ul, mc.buf[b.n], ka, mc.buf[b.cout], int64(f.mp), 64l)
    }
    st2_stored_conv_gate(t, dev, queue, seat_of(stamp_of(@@enc_kq_st2_k4_conv_mm)), "st2 stored k4 conv", 4, false, false) $(enc, mc, b, f) {
        var ka = conv_geom_as(f.ka, type<St2ConvArgs>)
        enc_kq_st2_k4_conv_mm(enc, mc.buf[b.w], b.doff, mc.buf[b.w], 0ul, mc.buf[b.q], 0ul, mc.buf[b.x], mc.buf[b.y], 0ul, mc.buf[b.n], ka, int64(f.mp), 64l)
    }
    st2_stored_conv_gate(t, dev, queue, seat_of(stamp_of(@@enc_kq_st2_k4_conv_exact_mm)), "st2 stored k4 conv exact", 4, false, true) $(enc, mc, b, f) {
        var ka = conv_geom_as(f.ka, type<St2ConvArgs>)
        enc_kq_st2_k4_conv_exact_mm(enc, mc.buf[b.w], b.doff, mc.buf[b.w], 0ul, mc.buf[b.q], 0ul, mc.buf[b.x], mc.buf[b.y], 0ul, mc.buf[b.n], ka, int64(f.mp), 64l)
    }
    st2_stored_conv_gate(t, dev, queue, seat_of(stamp_of(@@enc_kq_st2_k4_conv_tr_mm)), "st2 stored k4 conv transposed", 4, true, false) $(enc, mc, b, f) {
        var ka = conv_geom_as(f.ka, type<St2ConvArgs>)
        enc_kq_st2_k4_conv_tr_mm(enc, mc.buf[b.w], b.doff, mc.buf[b.w], 0ul, mc.buf[b.q], 0ul, mc.buf[b.x], mc.buf[b.y], 0ul, mc.buf[b.n], ka, mc.buf[b.cout], int64(f.mp), 64l)
    }
    st2_stored_conv_gate(t, dev, queue, seat_of(stamp_of(@@enc_kq_st2_k5_conv_mm)), "st2 stored k5 conv", 5, false, false) $(enc, mc, b, f) {
        var ka = conv_geom_as(f.ka, type<St2ConvArgs>)
        enc_kq_st2_k5_conv_mm(enc, mc.buf[b.w], b.doff, mc.buf[b.w], 0ul, mc.buf[b.q], 0ul, mc.buf[b.x], mc.buf[b.y], 0ul, mc.buf[b.n], ka, int64(f.mp), 64l)
    }
    st2_stored_conv_gate(t, dev, queue, seat_of(stamp_of(@@enc_kq_st2_k5_conv_exact_mm)), "st2 stored k5 conv exact", 5, false, true) $(enc, mc, b, f) {
        var ka = conv_geom_as(f.ka, type<St2ConvArgs>)
        enc_kq_st2_k5_conv_exact_mm(enc, mc.buf[b.w], b.doff, mc.buf[b.w], 0ul, mc.buf[b.q], 0ul, mc.buf[b.x], mc.buf[b.y], 0ul, mc.buf[b.n], ka, int64(f.mp), 64l)
    }
    st2_stored_conv_gate(t, dev, queue, seat_of(stamp_of(@@enc_kq_st2_k5_conv_tr_mm)), "st2 stored k5 conv transposed", 5, true, false) $(enc, mc, b, f) {
        var ka = conv_geom_as(f.ka, type<St2ConvArgs>)
        enc_kq_st2_k5_conv_tr_mm(enc, mc.buf[b.w], b.doff, mc.buf[b.w], 0ul, mc.buf[b.q], 0ul, mc.buf[b.x], mc.buf[b.y], 0ul, mc.buf[b.n], ka, mc.buf[b.cout], int64(f.mp), 64l)
    }
    st2_stored_conv_gate(t, dev, queue, seat_of(stamp_of(@@enc_kq_st2_k6_conv_mm)), "st2 stored k6 conv", 6, false, false) $(enc, mc, b, f) {
        var ka = conv_geom_as(f.ka, type<St2ConvArgs>)
        enc_kq_st2_k6_conv_mm(enc, mc.buf[b.w], b.doff, mc.buf[b.w], 0ul, mc.buf[b.q], 0ul, mc.buf[b.x], mc.buf[b.y], 0ul, mc.buf[b.n], ka, int64(f.mp), 64l)
    }
    st2_stored_conv_gate(t, dev, queue, seat_of(stamp_of(@@enc_kq_st2_k6_conv_exact_mm)), "st2 stored k6 conv exact", 6, false, true) $(enc, mc, b, f) {
        var ka = conv_geom_as(f.ka, type<St2ConvArgs>)
        enc_kq_st2_k6_conv_exact_mm(enc, mc.buf[b.w], b.doff, mc.buf[b.w], 0ul, mc.buf[b.q], 0ul, mc.buf[b.x], mc.buf[b.y], 0ul, mc.buf[b.n], ka, int64(f.mp), 64l)
    }
    st2_stored_conv_gate(t, dev, queue, seat_of(stamp_of(@@enc_kq_st2_k6_conv_tr_mm)), "st2 stored k6 conv transposed", 6, true, false) $(enc, mc, b, f) {
        var ka = conv_geom_as(f.ka, type<St2ConvArgs>)
        enc_kq_st2_k6_conv_tr_mm(enc, mc.buf[b.w], b.doff, mc.buf[b.w], 0ul, mc.buf[b.q], 0ul, mc.buf[b.x], mc.buf[b.y], 0ul, mc.buf[b.n], ka, mc.buf[b.cout], int64(f.mp), 64l)
    }
    st2_stored_conv_gate(t, dev, queue, seat_of(stamp_of(@@enc_st2_q8_conv_tr_exact_mm)), "st2 stored q8 conv transposed exact", 0, true, true) $(enc, mc, b, f) {
        var ka = conv_geom_as(f.ka, type<St2ConvArgs>)
        enc_st2_q8_conv_tr_exact_mm(enc, mc.buf[b.w], 0ul, mc.buf[b.w], mc.buf[b.x], mc.buf[b.y], 0ul, mc.buf[b.n], ka, mc.buf[b.cout], int64(f.mp), 64l)
    }
    st2_stored_conv_gate(t, dev, queue, seat_of(stamp_of(@@enc_kq_st2_k4_conv_tr_exact_mm)), "st2 stored k4 conv transposed exact", 4, true, true) $(enc, mc, b, f) {
        var ka = conv_geom_as(f.ka, type<St2ConvArgs>)
        enc_kq_st2_k4_conv_tr_exact_mm(enc, mc.buf[b.w], b.doff, mc.buf[b.w], 0ul, mc.buf[b.q], 0ul, mc.buf[b.x], mc.buf[b.y], 0ul, mc.buf[b.n], ka, mc.buf[b.cout], int64(f.mp), 64l)
    }
    st2_stored_conv_gate(t, dev, queue, seat_of(stamp_of(@@enc_kq_st2_k5_conv_tr_exact_mm)), "st2 stored k5 conv transposed exact", 5, true, true) $(enc, mc, b, f) {
        var ka = conv_geom_as(f.ka, type<St2ConvArgs>)
        enc_kq_st2_k5_conv_tr_exact_mm(enc, mc.buf[b.w], b.doff, mc.buf[b.w], 0ul, mc.buf[b.q], 0ul, mc.buf[b.x], mc.buf[b.y], 0ul, mc.buf[b.n], ka, mc.buf[b.cout], int64(f.mp), 64l)
    }
    st2_stored_conv_gate(t, dev, queue, seat_of(stamp_of(@@enc_kq_st2_k6_conv_tr_exact_mm)), "st2 stored k6 conv transposed exact", 6, true, true) $(enc, mc, b, f) {
        var ka = conv_geom_as(f.ka, type<St2ConvArgs>)
        enc_kq_st2_k6_conv_tr_exact_mm(enc, mc.buf[b.w], b.doff, mc.buf[b.w], 0ul, mc.buf[b.q], 0ul, mc.buf[b.x], mc.buf[b.y], 0ul, mc.buf[b.n], ka, mc.buf[b.cout], int64(f.mp), 64l)
    }
    st2_stored_conv_gate(t, dev, queue, seat_of(stamp_of(@@enc_st2_f16_conv_mm)), "st2 stored f16 conv mm", 16, false, false) $(enc, mc, b, f) {
        var ka = conv_geom_as(f.ka, type<St2ConvArgs>)
        enc_st2_f16_conv_mm(enc, mc.buf[b.w], 0ul, mc.buf[b.x], mc.buf[b.y], 0ul, mc.buf[b.n], ka, int64(f.mp), 64l)
    }
    st2_stored_conv_gate(t, dev, queue, seat_of(stamp_of(@@enc_st2_f16_conv_exact_mm)), "st2 stored f16 conv exact mm", 16, false, true) $(enc, mc, b, f) {
        var ka = conv_geom_as(f.ka, type<St2ConvArgs>)
        enc_st2_f16_conv_exact_mm(enc, mc.buf[b.w], 0ul, mc.buf[b.x], mc.buf[b.y], 0ul, mc.buf[b.n], ka, int64(f.mp), 64l)
    }
    st2_stored_conv_gate(t, dev, queue, seat_of(stamp_of(@@enc_st2_f16_conv_tr_mm)), "st2 stored f16 conv tr mm", 16, true, false) $(enc, mc, b, f) {
        var ka = conv_geom_as(f.ka, type<St2ConvArgs>)
        enc_st2_f16_conv_tr_mm(enc, mc.buf[b.w], 0ul, mc.buf[b.x], mc.buf[b.y], 0ul, mc.buf[b.n], ka, mc.buf[b.cout], int64(f.mp), 64l)
    }
    st2_stored_conv_gate(t, dev, queue, seat_of(stamp_of(@@enc_st2_f16_conv_tr_exact_mm)), "st2 stored f16 conv tr exact mm", 16, true, true) $(enc, mc, b, f) {
        var ka = conv_geom_as(f.ka, type<St2ConvArgs>)
        enc_st2_f16_conv_tr_exact_mm(enc, mc.buf[b.w], 0ul, mc.buf[b.x], mc.buf[b.y], 0ul, mc.buf[b.n], ka, mc.buf[b.cout], int64(f.mp), 64l)
    }
}

//! the im2col route (a channel count off the 8-run, the noise convs' 22): whole and offset chunks, exact
def private st2_im2col_gate(t : T?; var dev, queue; r0, rows : int; transposed : bool) {
    let tag = (transposed ? "st2_im2col transposed r0 " : "st2_im2col r0 ") + "{r0} rows {rows}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_st2_im2col)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let oracle_args = St2ConvArgs(cin = 22u, k = 12u, stride = 6u, pad_l = 3u, dil = 1u, t_in = 30u, r0 = uint(r0), rows = uint(rows), xs = 22u)   //! the oracle's geometry
        let cin = 22
        let kdim = 288
        var kim = GkIm2col1dArgs(cin = 22u, tin = 30u, tout = uint(rows), k = 12u, stride = 6u, pad_l = 3u, dilation = 1u, transposed = transposed ? 1u : 0u,
            kdim = uint(kdim), xoff = 0u, coloff = 0u, row_major = 1u, r0 = uint(r0), mp = 32u)
        var inscope x : array<float>
        x |> resize(30 * cin)
        for (i in range(30 * cin)) {
            x[i] = f16_at((i * 5) % 43, 0.07, -1.5)
        }
        var inscope want : array<float>
        want |> resize(32 * kdim)   //! zeros past the taps, the pad columns and the pad rows
        for (r in range(rows)) {
            for (tap in range(12)) {
                let src = st2_conv_src(dev, oracle_args, transposed, r, tap)
                continue if (src < 0)
                for (ci in range(cin)) {
                    want[r * kdim + tap * cin + ci] = x[src * cin + ci]
                }
            }
        }
        let bcols = mc |> out_words(32 * kdim, -1.0e30)
        let bx = mc |> in_(x)
        for (leg in range(2)) {
            if (leg == 1) {
                var hit = -1
                for (tap in range(12)) {   //! an input row the first chunk row's taps reach, on either geometry
                    hit = st2_conv_src(dev, oracle_args, transposed, 0, tap)
                    break if (hit >= 0)
                }
                t |> success(hit >= 0, "{tag}: the first row reads some input row")
                x[hit * cin + 3] += 2.0
                mc |> plane_upload(bx, x)
            }
            let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                stamp_run(st, pso) {
                    invoke(st.enc, enc, mc.buf[bx], mc.buf[bcols], kim, int64(32 * kdim))
                }
            }
            return if (!ran)
            if (leg == 0) {
                check_buf(t, tag, mc.buf[bcols], want, BAR_ZERO, Shape(row_width = kdim))
            } else {
                t |> success(mc |> rerun_mismatches(bcols, want, 0.0, 0.0, "{tag} x poison (MUST mismatch)") > 0,
                    "{tag}: a poisoned input element reds the compare")
            }
        }
    }
}

//! the one-pass column statistics over rows [nrows][24]: a column's mean and its squared deviations' sum against a double
//! reference, and a poisoned input element reds the compare
def private st2_colstats_gate(t : T?; var dev, queue; nrows : int) {
    let tag = "st2_colstats t{nrows}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sst = stamp_of(@@enc_st2_colstats)
        var pso_st = mc |> keep_stamp(sst, err)
        return if (!pso_ok(t, tag, pso_st, err))
        let c = 24
        let n = nrows * c
        var inscope x : array<float>
        x |> resize(n)
        for (i in range(n)) {
            x[i] = f16_at((i * 11) % 53, 0.04, -1.1)
        }
        var inscope want_st : array<float>
        want_st |> resize(2 * c)
        for (ci in range(c)) {
            var mean = 0.0lf
            for (r in range(nrows)) {
                mean += double(x[r * c + ci])
            }
            mean /= double(nrows)
            var ssq = 0.0lf
            for (r in range(nrows)) {
                let d = double(x[r * c + ci]) - mean
                ssq += d * d
            }
            want_st[ci] = float(mean)
            want_st[c + ci] = float(ssq)
        }
        let bst = mc |> out_words(2 * c, -1.0e30)
        let bx = mc |> in_(x)
        let bt = mc |> in_plain([uint(nrows)])
        let bc = mc |> in_plain([uint(c)])
        let bar = Bar(rel = 1e-4, abs_floor = 1e-5, poison_scaled = true)
        for (leg in range(2)) {
            if (leg == 1) {
                x[3 * c + 5] += 2.0
                mc |> plane_upload(bx, x)
            }
            let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                stamp_run(sst, pso_st) {
                    invoke(sst.enc, enc, mc.buf[bx], mc.buf[bst], mc.buf[bt], mc.buf[bc], int64(c))
                }
            }
            return if (!ran)
            if (leg == 0) {
                check_buf(t, tag, mc.buf[bst], want_st, bar, Shape(row_width = c))
            } else {
                t |> success(mc |> rerun_mismatches(bst, want_st, 1e-4, 1e-5, "{tag} x poison (MUST mismatch)") > 0,
                    "{tag}: a poisoned input element reds the stats")
            }
        }
    }
}

//! the row gather with its add flags off and on, exact, a poisoned source row as the control
def private st2_gather_gate(t : T?; var dev, queue) {
    let tag = "st2_gather"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_row_gather)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let c = 24
        let nrows = 9
        var inscope a <- f16_fill(16 * c, 7, 0.05, -1.0)
        var inscope b <- f16_fill(nrows * c, 5, 0.03, 0.2)
        var inscope cv <- f16_fill(c, 3, 0.02, -0.1)
        var inscope idx : array<uint>
        idx |> resize(nrows)
        for (r in range(nrows)) {
            idx[r] = uint((r * 5 + 3) % 16)
        }
        let pa = mc |> in_(a)
        let pb = mc |> in_(b)
        let pcv = mc |> in_(cv)
        let pidx = mc |> in_plain(idx)
        let po = mc |> out_words(nrows * c, -1.0e30)
        var bb = mc.buf[pb]
        var bcv = mc.buf[pcv]
        var bidx = mc.buf[pidx]
        var bo = mc.buf[po]
        let run <- @(bax : MetalBuffer?; add_b, add_c : uint) : bool {
            var ka = GkRowGatherArgs(c = uint(c), rows = uint(nrows), aoff = 0u, boff = 0u, coff = 0u, out_off = 0u, add_b = add_b, add_c = add_c, scale = 1.0)
            return queue_record(t, queue, "{tag} add_b {add_b} add_c {add_c}") $(enc : MetalComputeEncoder?) {
                stamp_run(st, pso) {
                    invoke(st.enc, enc, bax, bidx, bb, bcv, bo, ka, int64(nrows * c))
                }
            }
        }
        var inscope want : array<float>
        want |> resize(nrows * c)
        for (r in range(nrows)) {
            for (j in range(c)) {
                want[r * c + j] = a[int(idx[r]) * c + j]
            }
        }
        if (invoke(run, mc.buf[pa], 0u, 0u)) {
            check_buf(t, "{tag} plain", bo, want, BAR_ZERO, Shape(row_width = c))
        }
        for (r in range(nrows)) {
            for (j in range(c)) {
                want[r * c + j] += b[r * c + j] + cv[j]
            }
        }
        if (invoke(run, mc.buf[pa], 1u, 1u)) {
            check_buf(t, "{tag} with the row and column adds", bo, want, BAR_ZERO, Shape(row_width = c))
        }
        for (arm in range(2)) {   //! each add alone
            var inscope want_one <- [for (i in range(nrows * c)); a[int(idx[i / c]) * c + i % c] + (arm == 0 ? b[i] : cv[i % c])]
            if (invoke(run, mc.buf[pa], arm == 0 ? 1u : 0u, arm == 0 ? 0u : 1u)) {
                check_buf(t, "{tag} {arm == 0 ? "add_b" : "add_c"} alone", bo, want_one, BAR_ZERO, Shape(row_width = c))
            }
        }
        a[int(idx[4]) * c + 2] += 2.0
        mc |> plane_upload(pa, a)
        if (invoke(run, mc.buf[pa], 1u, 1u)) {
            t |> success(mc |> rerun_mismatches(po, want, 0.0, 0.0, "{tag} poison (MUST mismatch)") > 0, "{tag}: a poisoned source row reds the compare")
        }
    }
}

//! both LSTM directions on one input-gate set against a CPU recurrence, 13 steps, a padded gate stride: the stored Q8_0
//! blocks' stamp at 32 units (a block a row), the reference over the blocks' own dequant; `st` is `seat_of` the stamp, `run`
//! its dispatch over the weight plane
def private st2_lstm_gate(t : T?; var dev, queue; st;
                          run : block<(enc : MetalComputeEncoder?; bxg, by, bw : MetalBuffer?; ka : St2LstmArgs; lanes : int64) : void>) {
    let tag = "st2_lstm_q8"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let hd = 32
        let steps = 13
        let xgs = 128
        var inscope xg <- f16_fill(steps * xgs, 7, 0.05, -1.15)   // centred, so no gate saturates and the poison stays visible
        var inscope whh <- f16_fill(4 * hd * hd, 5, 0.012, -0.28)
        var inscope blob : array<uint8>
        blob |> resize(4 * hd * 34)   // a block a row: one half scale, 32 quants; the reference reads the blocks' own dequant
        for (r in range(4 * hd)) {
            let dbits = f32_to_f16(0.0005 * float(1 + r % 5))
            blob[r * 34] = uint8(dbits & 0xFFu)
            blob[r * 34 + 1] = uint8(dbits >> 8u)
            for (i in range(32)) {
                let q = (r * 5 + i * 11) % 127 - 63
                blob[r * 34 + 2 + i] = uint8(q & 0xFF)
                whh[r * hd + i] = float(q) * f16_to_f32(dbits)
            }
        }
        var inscope want : array<float>
        want |> resize(steps * 2 * hd)
        for (dir in range(2)) {
            var inscope h, cs : array<float>
            h |> resize(hd)
            cs |> resize(hd)
            for (step in range(steps)) {
                let ti = dir == 1 ? steps - 1 - step : step
                var inscope hn : array<float>
                hn |> resize(hd)
                for (j in range(hd)) {
                    var g : float[4]
                    for (gi in range(4)) {
                        var acc = double(xg[ti * xgs + gi * hd + j])
                        for (i in range(hd)) {
                            acc += double(whh[(gi * hd + j) * hd + i]) * double(h[i])
                        }
                        g[gi] = float(acc)
                    }
                    cs[j] = sigmoid_f32(g[1]) * cs[j] + sigmoid_f32(g[0]) * tts_tanh(g[2])
                    hn[j] = sigmoid_f32(g[3]) * tts_tanh(cs[j])
                    want[ti * 2 * hd + dir * hd + j] = hn[j]
                }
                h := hn
            }
        }
        var peak = 0.0
        for (v in want) {
            peak = max(peak, abs(v))
        }
        t |> success(peak < 0.98, "{tag}: the fixture's outputs stay off tanh's saturation (peak {peak}), so a poison can move them")
        let pw = mc |> in_plain(blob)
        let py = mc |> out_words(steps * 2 * hd, -1.0e30)
        let pxg = mc |> in_(xg)
        for (leg in range(2)) {
            if (leg == 1) {
                xg[6 * xgs + 2 * hd + 3] += 2.0
                mc |> plane_upload(pxg, xg)
            }
            var ran = true
            for (dir in range(2)) {
                continue if (!ran)
                var ka = St2LstmArgs(t = uint(steps), hidden = uint(hd), xgs = uint(xgs), ystride = uint(2 * hd), yoff = uint(dir * hd), reverse = uint(dir))
                ran = mc |> cell_record(t, "{tag} dir {dir}") $(enc : MetalComputeEncoder?) {
                    stamp_run(st, pso) {
                        invoke(run, enc, mc.buf[pxg], mc.buf[py], mc.buf[pw], ka, int64(4 * hd))
                    }
                }
            }
            continue if (!ran)
            if (leg == 0) {
                check_buf(t, tag, mc.buf[py], want, Bar(rel = 1e-4, abs_floor = 1e-5, poison_scaled = true), Shape(row_width = 2 * hd, head_width = hd))
            } else {
                t |> success(mc |> rerun_mismatches(py, want, 1e-4, 1e-5, "{tag} poison (MUST mismatch)") > 0, "{tag}: a poisoned input gate reds the compare")
            }
        }
    }
}

//! rows [7][96] rotated over 64 columns from column 16 (two heads of 32) at positions 5..: the CPU's `rope_rows` on the same columns
def private rope_stride_gate(t : T?; var dev, queue) {
    let tag = "rope stride"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        var pso = mc |> keep_pso(pso_stamp(dev, metal_rope_msl, err))
        return if (!pso_ok(t, tag, pso, err))
        let tt = 7
        let stride = 96
        let col = 16
        let d = 64
        let dh = 32
        let pos0 = 5
        let period = 10000.0
        var inscope x <- f16_fill(tt * stride, 13, 0.4, -0.9)
        var inscope y : array<float>
        y |> resize(tt * d)
        for (r in range(tt)) {
            for (j in range(d)) {
                y[r * d + j] = x[r * stride + col + j]
            }
        }
        rope_rows(y, int64(tt), int64(d), int64(dh), int64(pos0), period)
        var inscope want := x
        for (r in range(tt)) {
            for (j in range(d)) {
                want[r * stride + col + j] = y[r * d + j]
            }
        }
        var inscope none, tcos, tsin : array<float>
        build_rope_tabs(tcos, tsin, period, 1.0, 1.0, none, false, 0l, int64(pos0 + tt), int64(dh))
        let pcos = mc |> in_(tcos)
        let psin = mc |> in_(tsin)
        let pn = mc |> in_plain([uint(d)])
        let phs = mc |> in_plain([uint(dh)])
        let pnp = mc |> in_plain([uint(tt * d / 2)])
        let pneox = mc |> in_plain([0u])
        let pstride = mc |> in_plain([uint(stride)])
        var bcos = mc.buf[pcos]
        var bsin = mc.buf[psin]
        var u_n = mc.buf[pn]
        var u_hs = mc.buf[phs]
        var u_np = mc.buf[pnp]
        var u_neox = mc.buf[pneox]
        var u_stride = mc.buf[pstride]
        let toff = uint64(pos0 * (dh / 2) * 4)
        let run <- @(bxx : MetalBuffer?) : bool {
            return dispatch_64_lanes(t, queue, tag, pso, tt * d / 2) $(enc) {
                // binds by number: the tables bind at the pos0 row, an offset MetalRope's tcos / tsin carry no @off for
                metal_set_buffer(enc, bxx, uint64(col * 4), 0)
                metal_set_buffer(enc, bcos, toff, 1)
                metal_set_buffer(enc, bsin, toff, 2)
                metal_set_buffer(enc, u_n, 0ul, 3)
                metal_set_buffer(enc, u_hs, 0ul, 4)
                metal_set_buffer(enc, u_np, 0ul, 5)
                metal_set_buffer(enc, u_neox, 0ul, 6)
                metal_set_buffer(enc, u_hs, 0ul, 7)
                metal_set_buffer(enc, u_stride, 0ul, 8)
            }
        }
        let px = mc |> io_(x)
        if (invoke(run, mc.buf[px])) {
            check_buf(t, tag, mc.buf[px], want, Bar(rel = 1e-6, abs_floor = 1e-6, poison_scaled = true), Shape(row_width = stride))
            t |> success(want[2 * stride + col + 3] != x[2 * stride + col + 3], "{tag}: a rotated column moved")
            t |> success(want[2 * stride + 3] == x[2 * stride + 3], "{tag}: a column outside the span stayed")
        }
        x[3 * stride + col + 10] += 0.5
        let px2 = mc |> io_(x)
        if (invoke(run, mc.buf[px2])) {
            t |> success(mc |> rerun_mismatches(px2, want, 1e-6, 1e-6, "{tag} poison (MUST mismatch)") > 0, "{tag}: a poisoned element reds the compare")
        }
    }
}

//! one row of q, k, v at position 5 over a 64-wide model of two heads: q and k rotated as
//! `rope_rows` rotates them, the rotated k and the v landing on the caches' row 5
//! the shared rope-and-store template's f32 stamp (`MetalRopeStoreF32`) at the frame loop's binds: neox 0, no bias, the whole head, the tables and the caches at the position's row
def private rope_store_pocket_gate(t : T?; var dev, queue) {
    let tag = "rope_store f32 pocket"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_rpst32_c)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let d = 64
        let dh = 32
        let pos = 5
        let cap = 8
        let period = 10000.0
        var inscope qkv <- f16_fill(3 * d, 13, 0.4, -0.9)
        var inscope q, k : array<float>
        q |> resize(d)
        k |> resize(d)
        for (j in range(d)) {
            q[j] = qkv[j]
            k[j] = qkv[d + j]
        }
        rope_rows(q, 1l, int64(d), int64(dh), int64(pos), period)
        rope_rows(k, 1l, int64(d), int64(dh), int64(pos), period)
        var inscope want_qkv := qkv
        var inscope want_k, want_v : array<float>
        want_k |> resize(cap * d)
        want_v |> resize(cap * d)
        for (i in range(cap * d)) {
            want_k[i] = -7.0
            want_v[i] = -7.0
        }
        for (j in range(d)) {
            want_qkv[j] = q[j]
            want_k[pos * d + j] = k[j]
            want_v[pos * d + j] = qkv[2 * d + j]
        }
        var inscope none, tcos, tsin : array<float>
        build_rope_tabs(tcos, tsin, period, 1.0, 1.0, none, false, 0l, int64(cap), int64(dh))
        let ka = gk_rope_kv_args(int64(d), int64(d), int64(dh), int64(d / 2), int64(d), false, false, int64(dh))
        let pcos = mc |> in_(tcos)
        let psin = mc |> in_(tsin)
        let pbias = mc |> in_(plane_of(3 * d, 0.0))
        var bcos = mc.buf[pcos]
        var bsin = mc.buf[psin]
        var bbias = mc.buf[pbias]
        let toff = uint64(pos * (dh / 2) * 4)
        let roff = uint64(pos * d * 4)
        let run <- @(bxx : MetalBuffer?; bkk : MetalBuffer?; bvv : MetalBuffer?) : bool {
            var kl = ka
            return queue_record(t, queue, tag) $(enc : MetalComputeEncoder?) {
                stamp_run(st, pso) {   // v from the fused row's third, the caches and the tables at the position's row
                    invoke(st.enc, enc, bxx, bxx, bxx, uint64(2 * d * 4), bkk, roff, bvv, roff, bbias, bcos, toff, bsin, kl, int64(d))
                }
            }
        }
        let bar = Bar(rel = 1e-6, abs_floor = 1e-6, poison_scaled = true)
        let px = mc |> io_(qkv)
        let pk = mc |> out_words(cap * d, -7.0)
        let pv = mc |> out_words(cap * d, -7.0)
        if (invoke(run, mc.buf[px], mc.buf[pk], mc.buf[pv])) {
            t |> success(abs(want_qkv[3] - qkv[3]) > 1e-3, "{tag}: the roped q row differs from its input at a rotated index (the in-place compare has teeth)")
            check_buf(t, "{tag} q", mc.buf[px], want_qkv, bar, Shape(row_width = d, head_width = dh))
            check_buf(t, "{tag} k", mc.buf[pk], want_k, bar, Shape(row_width = d, head_width = dh))
            check_buf(t, "{tag} v", mc.buf[pv], want_v, bar, Shape(row_width = d, head_width = dh))
            t |> success(want_k[pos * d + 3] != qkv[d + 3], "{tag}: the stored k is the rotated one")
            t |> success(want_k[(pos - 1) * d + 3] == -7.0, "{tag}: the row before stayed a sentinel")
        }
        qkv[d + 10] += 0.5
        let px2 = mc |> io_(qkv)
        let pk2 = mc |> out_words(cap * d, -7.0)
        let pv2 = mc |> out_words(cap * d, -7.0)
        if (invoke(run, mc.buf[px2], mc.buf[pk2], mc.buf[pv2])) {
            t |> success(mc |> rerun_mismatches(pk2, want_k, 1e-6, 1e-6, "{tag} poison (MUST mismatch)") > 0, "{tag}: a poisoned k element reds the stored row")
        }
        qkv[d + 10] -= 0.5
        qkv[10] += 0.5
        qkv[2 * d + 5] += 0.5
        let px3 = mc |> io_(qkv)
        let pk3 = mc |> out_words(cap * d, -7.0)
        let pv3 = mc |> out_words(cap * d, -7.0)
        if (invoke(run, mc.buf[px3], mc.buf[pk3], mc.buf[pv3])) {
            t |> success(mc |> rerun_mismatches(px3, want_qkv, 1e-6, 1e-6, "{tag} q poison (MUST mismatch)") > 0, "{tag}: a poisoned q element reds the rotated q")
            t |> success(mc |> rerun_mismatches(pv3, want_v, 1e-6, 1e-6, "{tag} v poison (MUST mismatch)") > 0, "{tag}: a poisoned v element reds the stored v")
        }
    }
}

// ===== the tower row gather (the qwen25v stem's window-sort reorder) =====
//! The stem's window-sort reorder: MetalRowGather with both adds off over a full permutation
def private tower_gather_gate(t : T?; var dev, queue) {
    let tag = "tower_gather"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_row_gather)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let nr = 37
        let d = 64
        var inscope xv : array<float>
        xv |> resize(nr * d)
        for (i in range(nr * d)) {
            xv[i] = 0.03 * float((i * 17) % 61) - 0.9
        }
        var inscope src : array<uint>
        src |> resize(nr)
        for (r in range(nr)) {
            src[r] = uint((r * 11) % nr)   //! 11 coprime to 37: a full permutation
        }
        var inscope want : array<float>
        want |> resize(nr * d)
        for (r in range(nr)) {
            for (c in range(d)) {
                want[r * d + c] = xv[int(src[r]) * d + c]
            }
        }
        let px = mc |> in_(xv)
        let ps = mc |> in_plain(src)
        let py = mc |> out_words(nr * d, -1.0e30)
        var ka = GkRowGatherArgs(c = uint(d), rows = uint(nr), aoff = 0u, boff = 0u, coff = 0u, out_off = 0u, add_b = 0u, add_c = 0u, scale = 1.0)
        for (leg in range(2)) {
            if (leg == 1) {
                src[nr / 2] = src[nr / 2] == 0u ? 1u : 0u
                mc |> plane_upload(ps, src)
            }
            let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                stamp_run(st, pso) {   // both adds off: x stands in for the unread b and c
                    invoke(st.enc, enc, mc.buf[px], mc.buf[ps], mc.buf[px], mc.buf[px], mc.buf[py], ka, int64(nr * d))
                }
            }
            continue if (!ran)
            if (leg == 0) {
                check_buf(t, tag, mc.buf[py], want, BAR_EXACT, Shape(row_width = d))
            } else {
                var inscope got <- mc |> plane_run(py)
                t |> success(mismatch_exact(got, want) > 0,
                    "{tag}: a swapped gather index reds the exact compare")
            }
        }
    }
}

//! one arm of the table-driven rope at the q width: the input pattern, the table rows' step and period, the pairing
//! and the rotated width (rot < HEAD_SIZE = partial NEOX)
struct private RopeArm {
    tag : string
    neox : bool
    rot : int
    xscale : float
    xmod : int
    xbias : float
    tstep : float
    tmod : int
}

//! MetalRope over NPOS rows of QD against `rope_scaled_tab` / `_neox_tab` / `_neox_tab_part` - the arm's pairing and width
def private rope_arm_gate(t : T?; var dev, queue; pso; arm : RopeArm) {
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        let half = arm.rot / 2
        var inscope rv, rcos, rsin : array<float>
        rv |> resize(NPOS * QD)
        rcos |> resize(NPOS * half)
        rsin |> resize(NPOS * half)
        for (k in range(NPOS * QD)) {
            rv[k] = arm.xscale * float(k % arm.xmod) + arm.xbias
        }
        for (k in range(NPOS * half)) {
            rcos[k] = cos(arm.tstep * float(k % arm.tmod))
            rsin[k] = sin(arm.tstep * float(k % arm.tmod))
        }
        var inscope rvwant := rv
        for (p in range(NPOS)) {
            rope_tab_ref(rvwant, p * QD, HEAD_SIZE, arm.rot, QD, arm.neox, rcos, rsin, p * half)
        }
        let brv = mc |> io_(rv)
        let brc = mc |> in_(rcos)
        let brs = mc |> in_(rsin)
        let brn = mc |> in_plain([uint(QD)])
        let brhs = mc |> in_plain([uint(HEAD_SIZE)])
        let brnp = mc |> in_plain([uint(NPOS * QD / 2)])
        let brnx = mc |> in_plain([arm.neox ? 1u : 0u])
        let brot = mc |> in_plain([uint(arm.rot)])
        mc |> cell_record(t, arm.tag) $(enc : MetalComputeEncoder?) {   // brn again: the row stride (contiguous rows)
            enc_rope_pso(enc, pso, mc.buf[brv], 0ul, mc.buf[brc], mc.buf[brs], mc.buf[brn], mc.buf[brhs], mc.buf[brnp], mc.buf[brnx], mc.buf[brot], mc.buf[brn], int64(NPOS * QD / 2))
        }
        check_buf(t, arm.tag, mc.buf[brv], rvwant, BAR_FP, Shape(row_width = QD, head_width = HEAD_SIZE))
    }
}

//! One `_metal_ew2_msl` stamp `st`, y's op into x in place, against its CPU op: `approx` bars, or bit-exact where the op is
//! one rounding on both sides. `bind(enc, x, y, total plane, ascale plane, total)` calls the stamp's builder - the ascale
//! plane holds 1.0, the identity, for a builder that takes it.
def private ew2_gate(t : T?; var dev, queue; tag : string; st; x, y, want : array<float>; exact : bool; bind) : array<float> {
    var got : array<float>
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let total = length(x)
        let bx = mc |> io_(x)
        let by = mc |> in_(y)
        let btot = mc |> in_plain([uint(total)])
        let bone = mc |> in_plain([1.0])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(bind, enc, mc.buf[bx], mc.buf[by], mc.buf[btot], mc.buf[bone], int64(total))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bx], want, exact ? BAR_EXACT : BAR_FP, FLAT_SHAPE)
        got <- mc |> plane_run(bx) // nolint:PERF030 - fresh; cell runs once
    }
    return <- got
}

[test(description = "Every Metal prefill kernel stamp (norms, rope, attention, mul_mm, quantized dense and expert GEMVs, MoE routing, deltanet, tower ops) matches its CPU twin, bit for bit on exact-arithmetic data, else within its cell bar (1e-4 relative for plain fp)")]
def test_metal_prefill_kernels(t : T?) {
    t |> run("phase-6 prefill kernels == dasLLAMA CPU twins") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            with_metal_gate(t) $(var dev : MetalDevice?; var queue : MetalCommandQueue?) {
                // ===== rmsnorm =====
                with_metal_cell(dev, queue) $(var mc : MetalCell) {
                    var err : string
                    let srms = stamp_of(@@pf_enc_rms)
                    var pso_rms = mc |> keep_stamp(srms, err)
                    return if (!pso_ok(t, "rmsnorm", pso_rms, err))
                    var inscope rx : array<float>
                    var inscope rw : array<float>
                    var inscope rwant : array<float>
                    rx |> resize(NROWS * DIM)
                    rw |> resize(DIM)
                    rwant |> resize(NROWS * DIM)
                    for (k in range(NROWS * DIM)) {
                        rx[k] = 0.25 * float(k % 29) - 3.4
                    }
                    for (k in range(DIM)) {
                        rw[k] = 0.5 + 0.05 * float(k % 13)
                    }
                    unsafe {
                        for (r in range(NROWS)) {
                            rmsnorm(addr(rwant[r * DIM]), addr<float const?>(rx[r * DIM]),
                                addr<float const?>(rw[0]), int64(DIM), EPS)
                        }
                    }
                    let brx = mc |> in_(rx)
                    let brw = mc |> in_(rw)
                    let bry = mc |> out_(NROWS * DIM)
                    let brdim = mc |> in_plain([uint(DIM)])
                    let breps = mc |> in_plain([EPS])
                    let rran = mc |> cell_record(t, "rmsnorm") $(enc : MetalComputeEncoder?) {
                        stamp_run(srms, pso_rms) {
                            invoke(srms.enc, enc, mc.buf[brx], 0ul, mc.buf[brw], mc.buf[bry], mc.buf[brdim], mc.buf[breps], int64(NROWS))
                        }
                    }
                    return if (!rran)
                    check_buf(t, "rmsnorm", mc.buf[bry], rwant, BAR_FP, Shape(row_width = DIM))
                }

                with_metal_cell(dev, queue) $(var mc : MetalCell) {
                    var err : string
                    var pso_rope = mc |> keep_stamp(kernel_of(@@enc_rope), err)
                    return if (!pso_ok(t, "rope", pso_rope, err))
                    let rope_arms <- [
                        RopeArm(tag = "rope", neox = false, rot = HEAD_SIZE, xscale = 0.11, xmod = 41, xbias = -2.2, tstep = 0.01, tmod = 97),
                        RopeArm(tag = "rope NEOX", neox = true, rot = HEAD_SIZE, xscale = 0.13, xmod = 37, xbias = -1.9, tstep = 0.01, tmod = 97),
                        RopeArm(tag = "rope partial-NEOX", neox = true, rot = HEAD_SIZE / 2, xscale = 0.17, xmod = 33, xbias = -2.4, tstep = 0.02, tmod = 89)
                    ]
                    for (arm in rope_arms) {
                        rope_arm_gate(t, dev, queue, pso_rope, arm)
                    }
                }

                // ===== the fused qk_norm+rope kernel: every (hx, donorm, pairing) production arm =====
                qk_rope_gate(t, dev, queue, false, true, true, false)    //! K rows, qwen3 class
                qk_rope_gate(t, dev, queue, true, true, true, false)     //! q panel + twin, qwen3 class
                qk_rope_gate(t, dev, queue, false, true, false, false)   //! classic pairing with norm
                qk_rope_gate(t, dev, queue, true, false, false, false)   //! rope-only + twin, llama class
                qk_rope_gate(t, dev, queue, false, false, true, true)    //! partial rot, Wave D class
                qk_rope_gate(t, dev, queue, false, true, true, false, QKR_V_FK)    //! gemma-4's global layers: V off the pre-norm k rows
                qk_rope_gate(t, dev, queue, true, true, true, false, QKR_V_NORM)   //! ... its v-norm in place, the twin beside

                tower_flash_kvhc_gate(t, dev, queue)
                tower_win_gate(t, dev, queue)
                g4a_attn_gate(t, dev, queue)
                fc_operands_gate(t, dev, queue, false)
                fc_row_gate(t, dev, queue, 24, false)
                fc_row_gate(t, dev, queue, 300, false)
                fc_unpack_gate(t, dev, queue)
                fc_operands_gate(t, dev, queue, true)
                fc_row_gate(t, dev, queue, 24, true)
                fc_row_gate(t, dev, queue, 300, true)
                fc_dw_gate(t, dev, queue, false)
                fc_dw_gate(t, dev, queue, true)
                ga_dw_gate(t, dev, queue)
                ga_dwh_gate(t, dev, queue)
                vad_enc_gate(t, dev, queue)
                vad_lstm_gate(t, dev, queue, 1)
                vad_lstm_gate(t, dev, queue, 5)
                ga_frames_gate(t, dev, queue)
                ga_mel_gate(t, dev, queue)
                g4a_dw_gate(t, dev, queue)
                g4a_glu_gate(t, dev, queue)
                g4a_lnrelu_gate(t, dev, queue)
                tw_rel_sincos_gate(t, dev, queue)
                q3a_shuffle_gate(t, dev, queue)
                pk_conv0_gate(t, dev, queue)
                pk_dw2d_gate(t, dev, queue)
                pk_xf_gate(t, dev, queue)
                cn_melnorm_gate(t, dev, queue)
                tw_tail_rows_gate(t, dev, queue)
                tw_pool2d_gate(t, dev, queue)
                tw_affine_gate(t, dev, queue)
                rope_tab_gate(t, dev, queue, 5, 96, 32, 0)
                tw_bias_gate_gate(t, dev, queue, 70, 3)
                tw_bias_gate_gate(t, dev, queue, 209, 1)   //! a row count off the 4-lane stride: the last lane's guard
                for (kind in [TwSeamStamp.add_ln, TwSeamStamp.add_rms, TwSeamStamp.add_post_rms, TwSeamStamp.pk_add_ln]) {
                    tw_seam_gate(t, dev, queue, kind, 300, 3)   //! the row past the 256-thread stride
                    tw_seam_gate(t, dev, queue, kind, 512, 2)   //! two whole trips of the stride, no tail
                }
                tw_seam_gate(t, dev, queue, TwSeamStamp.pk_add_ln, 100, 1)   //! under the stride, the pocket's one row
                bias_relu_rows_gate(t, dev, queue)
                st2_conv_gate(t, dev, queue, false, false)
                st2_conv_gate(t, dev, queue, true, false)
                st2_conv_gate(t, dev, queue, false, true)
                st2_conv_gate(t, dev, queue, true, true)
                st2_stored_conv_gates(t, dev, queue)
                st2_im2col_gate(t, dev, queue, 0, 5, false)
                st2_im2col_gate(t, dev, queue, 3, 2, false)
                st2_im2col_gate(t, dev, queue, 0, 5, true)
                st2_im2col_gate(t, dev, queue, 2, 3, true)
                st2_colstats_gate(t, dev, queue, 37)
                st2_colstats_gate(t, dev, queue, 520)
                st2_gather_gate(t, dev, queue)
                st2_lstm_gate(t, dev, queue, seat_of(stamp_of(@@enc_st2_lstm_q8))) $(enc, bxg, by, bw, ka, lanes) {
                    var kc = ka
                    enc_st2_lstm_q8(enc, bxg, by, bw, 0ul, kc, bw, lanes)
                }
                rope_stride_gate(t, dev, queue)
                rope_store_pocket_gate(t, dev, queue)
                tower_gather_gate(t, dev, queue)

                // ===== attention: the tiled sgmat trio vs the direct causal-GQA oracle, at the
                // classic small shape (hs 32 — one QK k-slab) AND the llama-3B head shape
                // (hs 128 — the QK kernel's two-k-slab path; 2 heads keep the oracle cheap)
                attn_trio_gate(t, dev, queue, HEAD_SIZE, N_HEADS, N_KV_HEADS, NPOS, false)
                attn_trio_gate(t, dev, queue, 128, 2, 1, NPOS, false)
                // the tiled QK/AV pair (hs % 64 shapes: llama-1B/3B classes + GQA)
                attn_trio_gate(t, dev, queue, 64, 4, 2, NPOS, true)
                attn_trio_gate(t, dev, queue, 128, 6, 2, 40, true)
                // softcap + sink arms: rowstat and pf_p_weight carry MIRRORED window/softcap
                // math — these are the only cells where a drift between the two can red
                attn_trio_gate(t, dev, queue, 64, 4, 2, NPOS, false, AttnKeys(softcap = 30.0))
                attn_trio_gate(t, dev, queue, 64, 4, 2, NPOS, true, AttnKeys(softcap = 30.0))
                attn_trio_gate(t, dev, queue, 64, 4, 2, NPOS, false, AttnKeys(hass = 1))
                attn_trio_gate(t, dev, queue, 64, 4, 2, NPOS, true, AttnKeys(hass = 1))

                // ===== the uniform span (media rows): fresh, continuation, continuation+window =====
                attn_trio_gate(t, dev, queue, HEAD_SIZE, N_HEADS, N_KV_HEADS, NPOS, false, AttnKeys(uend = NPOS))
                attn_trio_gate(t, dev, queue, HEAD_SIZE, N_HEADS, N_KV_HEADS, NPOS, false, AttnKeys(qoff = 32, uend = 32 + NPOS))
                attn_trio_gate(t, dev, queue, HEAD_SIZE, N_HEADS, N_KV_HEADS, NPOS, false, AttnKeys(qoff = 32, window = 40, uend = 32 + NPOS))
                attn_trio_gate(t, dev, queue, 64, 4, 2, NPOS, true, AttnKeys(uend = NPOS))
                attn_trio_gate(t, dev, queue, 64, 4, 2, NPOS, true, AttnKeys(qoff = 32, uend = 32 + NPOS))
                attn_trio_gate(t, dev, queue, 64, 4, 2, NPOS, true, AttnKeys(qoff = 32, window = 40, uend = 32 + NPOS))
                // the fused MIXED shape (AttnArgs.ulo): causal head + span rows [5, NPOS - 11) + causal tail
                attn_trio_gate(t, dev, queue, HEAD_SIZE, N_HEADS, N_KV_HEADS, NPOS, false, AttnKeys(ulo = 5, uend = NPOS - 11))
                attn_trio_gate(t, dev, queue, HEAD_SIZE, N_HEADS, N_KV_HEADS, NPOS, false, AttnKeys(qoff = 32, window = 40, ulo = 32 + 5, uend = 32 + NPOS - 11))
                attn_trio_gate(t, dev, queue, 64, 4, 2, NPOS, true, AttnKeys(ulo = 5, uend = NPOS - 11))
                attn_trio_gate(t, dev, queue, 64, 4, 2, NPOS, true, AttnKeys(qoff = 32, ulo = 32 + 5, uend = 32 + NPOS - 11))
                for (mm in fixed_array(false, true)) {
                    attn_trio_gate(t, dev, queue, 64, 2, 1, 40, mm, AttnKeys(qoff = 24), far_kv = true)
                    attn_trio_gate(t, dev, queue, 64, 2, 1, 40, mm, AttnKeys(qoff = 24), far_slab = true)
                }

                // ===== swiglu + residual add =====
                {
                    let total = NROWS * HIDDEN
                    var inscope sg, su : array<float>
                    sg |> resize(total)
                    su |> resize(total)
                    for (k in range(total)) {
                        sg[k] = 0.21 * float(k % 43) - 4.3
                        su[k] = 0.31 * float(k % 17) - 2.5
                    }
                    var inscope sg_want := sg
                    swiglu(sg_want, su, int64(total))
                    var inscope sg_gpu <- ew2_gate(t, dev, queue, "swiglu", stamp_of(@@enc_swiglu), sg, su, sg_want, false) $(enc : MetalComputeEncoder?; bx, by, btot, bone : MetalBuffer?; n : int64) {
                        enc_swiglu(enc, bx, 0ul, by, 0ul, btot, n)
                    }
                    // add: x += y, bit-exact (one fadd on both sides) — seeded from the GPU gate
                    // output, not the CPU one: the exp-envelope difference upstream would otherwise
                    // masquerade as an add mismatch
                    var inscope add_want : array<float>
                    add_want |> resize(total)
                    for (k in range(total)) {
                        add_want[k] = sg_gpu[k] + su[k]
                    }
                    var inscope added <- ew2_gate(t, dev, queue, "add", stamp_of(@@enc_add_c), sg_gpu, su, add_want, true) $(enc : MetalComputeEncoder?; bx, by, btot, bone : MetalBuffer?; n : int64) {
                        enc_add_c(enc, bx, 0ul, by, 0ul, btot, bone, n)
                    }
                }

                // ===== the production mul_mm — the resident path's default GEMM =====
                mulmm_gate(t, dev, queue, 96, 128, 64)      // 3 k-blocks, 2 output tiles, 2 token tiles
                mulmm_gate(t, dev, queue, 64, 192, 32)      // 2 k-blocks, 3 output tiles, 1 token tile

                // ===== the classifier GEMV (logits-on-GPU) =====
                // exact-arithmetic data (quants in [-8, 7], pow2 scales, int x): every per-byte4
                // dot, scale product, and simd_sum partial is exactly representable — BIT-exact
                // vs the CPU reference. d = 21 exercises the row < ddim tail guard (grid pads to 22).
                gemv_gate(t, dev, queue, 96, 21)            // 3 blocks per row, guarded tail
                gemv_gate(t, dev, queue, 160, 64)           // 5 blocks per row, exact grid
                gemv_gate(t, dev, queue, 1120, 8)           // 35 blocks: exercises the 4-chunk main loop, not only the tail

                // ===== MoE routing kernels (Wave C) =====
                // select: exact-tie + odd-ne shapes vs moe_select_core; router /
                // expert-indexed q8 GEMV / combine: exact-arithmetic data, BIT-exact. The kq
                // expert twins share the q8 twin's slot/index math verbatim (dequant bodies are
                // the proven site GEMVs') — their numeric coverage rides the fam-qwen3moe row.
                moe_select_gate(t, dev, queue, 128, 8, 1, true)    // the qwen3moe shape + exact ties
                moe_select_gate(t, dev, queue, 60, 4, 1, false)    // ne not a lane multiple — pad lanes
                moe_select_gate(t, dev, queue, 256, 16, 1, false)  // the 8-deep stamp's cap
                moe_select_gate(t, dev, queue, 512, 10, 1, false)  // the 16-deep stamp: the Coder-Next shape and the serve gate's cap
                moe_select_gate(t, dev, queue, 300, 8, 2, true)    // past 256 with pad lanes and exact ties, two stream rows
                moe_select_gate(t, dev, queue, 128, 8, 3, false)   // batch: one stream row per tg
                moe_select_gate(t, dev, queue, 32, 4, 1, false, 1)  // gpt-oss softmax_weight mode
                moe_select_gate(t, dev, queue, 128, 8, 3, false, 0, 2.5)   // a global expert_weights_scale in the select
                moe_select_gate(t, dev, queue, 128, 8, 3, false, 0, 1.0, true)   // gemma-4: the per-expert down scales in the select
                moe_select_gate(t, dev, queue, 128, 8, 2, false, 0, 2.5, true)  // ... after the global scale, the CPU order
                moe_select_gate(t, dev, queue, 32, 4, 2, false, 1, 2.5)          // the global scale on the softmax_weight picks
                moe_select_gate(t, dev, queue, 300, 8, 2, true, 0, 1.0, true)    // the 16-deep down-scale stamp, past 256 with exact ties
                f32_rows_gate(t, dev, queue, 64, 128, 1, 0, false)   //! the decode router's float4 stamp
                moe_gemv_gate(t, dev, queue, KqFmt.q8, 96, 24, 5, 3, 1, false)   // shared x (the gate/up sites)
                moe_gemv_gate(t, dev, queue, KqFmt.q8, 64, 32, 7, 4, 1, true)    // per-slot x rows (the down site)
                moe_gemv_gate(t, dev, queue, KqFmt.q8, 64, 24, 5, 3, 3, false)   // batch streams, shared-x form
                moe_gemv_gate(t, dev, queue, KqFmt.q8, 64, 24, 5, 3, 3, true)    // batch streams, down form
                moe_combine_gate(t, dev, queue, 200, 4)

                // ===== q51 expert kernels (the 26B-A4B Q4_K_M down stacks) =====
                // exact-arithmetic q51 planes (pow2 d, quarter m, int x) — BIT-exact both kernels;
                // n = 96 covers 3 blocks/row, the mulmm shapes cover padded CSR tails (ce % 32)
                moe_gemv_gate(t, dev, queue, KqFmt.q51, 96, 24, 5, 3, 1, false)   // gate/up site (shared x)
                moe_gemv_gate(t, dev, queue, KqFmt.q51, 64, 32, 7, 4, 1, true)    // down site (per-slot x)
                moe_gemv_gate(t, dev, queue, KqFmt.q51, 64, 24, 5, 3, 3, true)    // batch streams, down form
                b32_gemv_gate(t, dev, queue, KqFmt.q51, 96, 24)   // the dense site: 3 blocks a row
                b32_gemv_gate(t, dev, queue, KqFmt.q51, 160, 7)   // 5 blocks - one lane group past the 4-block stride; a row-pair tail
                for (fw in [KqFmt.q51, KqFmt.iq4nl32, KqFmt.q4032, KqFmt.q5032, KqFmt.mlx4, KqFmt.mlx8, KqFmt.mlx4b, KqFmt.mlx8b, KqFmt.mlx6b]) {   //! the wide one-row form
                    b32_gemv_wide_gate(t, dev, queue, fw, 192, 7)    //! six blocks, under one 32-block stride; the odd row's partner clamped
                    b32_gemv_wide_gate(t, dev, queue, fw, 1024, 12)  //! one whole stride
                    b32_gemv_wide_gate(t, dev, queue, fw, 2176, 5)   //! two strides and a two-block tail
                    b32_glu_gate(t, dev, queue, fw, 192, 7, 0u)      //! the fused gate|up form: silu, the odd row clamped
                    b32_glu_gate(t, dev, queue, fw, 2176, 6, 1u)     //! ... the tanh GELU past two strides
                }
                for (fb in [KqFmt.q51, KqFmt.iq4nl32, KqFmt.q4032, KqFmt.q5032]) {   //! the small-batch stamps bit for bit the GEMV, a row at a time
                    for (ks in [false, true]) {   //! the two-row stamps and the K-split narrow-plane ones
                        b32_mvb_gate(t, dev, queue, fb, 96, 24, 2, 2, 24, ks)
                        b32_mvb_gate(t, dev, queue, fb, 160, 7, 3, 4, 9, ks)    // a row-pair tail, y rows past d, one pad column
                        b32_mvb_gate(t, dev, queue, fb, 160, 7, 4, 4, 9, ks)
                        b32_mvb_gate(t, dev, queue, fb, 96, 24, 3, 8, 24, ks)   // five pad columns restage the last live row
                        b32_mvb_gate(t, dev, queue, fb, 96, 24, 5, 8, 26, ks)
                        b32_mvb_gate(t, dev, queue, fb, 160, 7, 8, 8, 9, ks)
                        b32_mvb_gate(t, dev, queue, fb, 96, 24, 9, 8, 24, ks)   // two column groups, the second one live column
                        b32_mvb_gate(t, dev, queue, fb, 64, 32, 16, 8, 32, ks)
                        b32_mvb_gate(t, dev, queue, fb, 2048, 12, 2, 2, 12, ks)   // 64 blocks: every K-split simdgroup walks four strides
                    }
                }
                for (fr in [KqFmt.q51, KqFmt.iq4nl32, KqFmt.q4032, KqFmt.q5032, KqFmt.mx4]) {   //! a batched step's routed rows are the one-row step's
                    moe_b32_rows_gate(t, dev, queue, fr, 96, 24, 5, 3, 4)
                    moe_b32_rows_gate(t, dev, queue, fr, 160, 12, 6, 2, 3)
                }
                b32_mm_gate(t, dev, queue, KqFmt.q51, 96, 128, 64)   // 3 blocks a row, 2 col tiles, 2 row tiles
                b32_dense_twins(t, dev, queue, KqFmt.q51)
                moe_mulmm_b32_gate(t, dev, queue, KqFmt.q51, 64, 64, [32, 40, 64])    // padded tail on expert 1
                moe_mulmm_b32_gate(t, dev, queue, KqFmt.q51, 96, 128, [8, 96])        // 2 col tiles, tiny run + multi-tile
                moe_mulmm_b32_gate(t, dev, queue, KqFmt.q51, 64, 64, [12, 45])        // the adaptive op's 16-row walk, twice
                moe_mulmm_b32_gate(t, dev, queue, KqFmt.q51, 64, 64, [136, 32])       // counts crossing 128 — both tall-pair stamps live

                // ===== iq4nl32 expert kernels (the Qwen3.8-Flash-Next 640-wide down stacks) =====
                // exact-arithmetic planes (pow2 d, the int8 codebook, int x) — BIT-exact both kernels, the same shapes as q51
                moe_gemv_gate(t, dev, queue, KqFmt.iq4nl32, 96, 24, 5, 3, 1, false)   // gate/up site (shared x)
                moe_gemv_gate(t, dev, queue, KqFmt.iq4nl32, 64, 32, 7, 4, 1, true)    // down site (per-slot x)
                moe_gemv_gate(t, dev, queue, KqFmt.iq4nl32, 64, 24, 5, 3, 3, true)    // batch streams, down form
                b32_gemv_gate(t, dev, queue, KqFmt.iq4nl32, 96, 24)
                b32_gemv_gate(t, dev, queue, KqFmt.iq4nl32, 160, 7)
                b32_mm_gate(t, dev, queue, KqFmt.iq4nl32, 96, 128, 64)
                b32_dense_twins(t, dev, queue, KqFmt.iq4nl32)
                moe_mulmm_b32_gate(t, dev, queue, KqFmt.iq4nl32, 64, 64, [32, 40, 64])
                moe_mulmm_b32_gate(t, dev, queue, KqFmt.iq4nl32, 96, 128, [8, 96])
                moe_mulmm_b32_gate(t, dev, queue, KqFmt.iq4nl32, 64, 64, [136, 32])
                moe_gemv_gate(t, dev, queue, KqFmt.q4032, 96, 24, 5, 3, 1, false)
                moe_gemv_gate(t, dev, queue, KqFmt.q4032, 64, 32, 7, 4, 1, true)
                moe_gemv_gate(t, dev, queue, KqFmt.q4032, 64, 24, 5, 3, 3, true)
                b32_gemv_gate(t, dev, queue, KqFmt.q4032, 96, 24)
                b32_gemv_gate(t, dev, queue, KqFmt.q4032, 160, 7)
                b32_mm_gate(t, dev, queue, KqFmt.q4032, 96, 128, 64)
                b32_dense_twins(t, dev, queue, KqFmt.q4032)
                moe_mulmm_b32_gate(t, dev, queue, KqFmt.q4032, 64, 64, [32, 40, 64])
                moe_mulmm_b32_gate(t, dev, queue, KqFmt.q4032, 96, 128, [8, 96])
                moe_mulmm_b32_gate(t, dev, queue, KqFmt.q4032, 64, 64, [136, 32])
                moe_gemv_gate(t, dev, queue, KqFmt.q5032, 96, 24, 5, 3, 1, false)
                moe_gemv_gate(t, dev, queue, KqFmt.q5032, 64, 32, 7, 4, 1, true)
                moe_gemv_gate(t, dev, queue, KqFmt.q5032, 64, 24, 5, 3, 3, true)
                b32_gemv_gate(t, dev, queue, KqFmt.q5032, 96, 24)
                b32_gemv_gate(t, dev, queue, KqFmt.q5032, 160, 7)
                b32_mm_gate(t, dev, queue, KqFmt.q5032, 96, 128, 64)
                b32_dense_twins(t, dev, queue, KqFmt.q5032)
                moe_mulmm_b32_gate(t, dev, queue, KqFmt.q5032, 64, 64, [32, 40, 64])
                moe_mulmm_b32_gate(t, dev, queue, KqFmt.q5032, 96, 128, [8, 96])
                moe_mulmm_b32_gate(t, dev, queue, KqFmt.q5032, 64, 64, [136, 32])

                // ===== the affine members (the mlx-community snapshots' planes): the per-32 gates at whole 64-groups a row =====
                for (fa in [KqFmt.mlx4, KqFmt.mlx8, KqFmt.mlx4b, KqFmt.mlx8b]) {
                    mlx_fixture_gate(t, fa, 24, 192)
                    moe_gemv_gate(t, dev, queue, fa, 128, 24, 5, 3, 1, false)   //! the expert-indexed twin: a routed gate/up site (shared x)
                    moe_gemv_gate(t, dev, queue, fa, 128, 32, 7, 4, 1, true)    //! ... the down site (per-slot x)
                    moe_gemv_gate(t, dev, queue, fa, 64, 48, 1, 1, 6, false)    //! ... as the deltanet β/α window binds it: one expert, every row a stream
                    moe_b32_rows_gate(t, dev, queue, fa, 128, 24, 5, 3, 4)
                    moe_b32_rows_gate(t, dev, queue, fa, 192, 12, 6, 2, 3)
                    moe_mulmm_b32_gate(t, dev, queue, fa, 128, 64, [32, 40, 64])   //! the routed base and twins: a padded tail on expert 1
                    moe_mulmm_b32_gate(t, dev, queue, fa, 192, 128, [8, 96])       //! 2 col tiles, a tiny run and a multi-tile one
                    moe_mulmm_b32_gate(t, dev, queue, fa, 128, 64, [136, 32])      //! counts crossing 128 - both tall-pair stamps live
                    b32_gemv_gate(t, dev, queue, fa, 128, 24)
                    b32_gemv_gate(t, dev, queue, fa, 192, 7)   // 6 blocks - one lane group past the 4-block stride; a row-pair tail
                    for (ks in [false, true]) {
                        b32_mvb_gate(t, dev, queue, fa, 128, 24, 2, 2, 24, ks)
                        b32_mvb_gate(t, dev, queue, fa, 192, 7, 3, 4, 9, ks)
                        b32_mvb_gate(t, dev, queue, fa, 192, 7, 4, 4, 9, ks)
                        b32_mvb_gate(t, dev, queue, fa, 128, 24, 5, 8, 26, ks)
                        b32_mvb_gate(t, dev, queue, fa, 192, 7, 8, 8, 9, ks)
                        b32_mvb_gate(t, dev, queue, fa, 128, 24, 9, 8, 24, ks)
                        b32_mvb_gate(t, dev, queue, fa, 2048, 12, 2, 2, 12, ks)
                    }
                    b32_mm_gate(t, dev, queue, fa, 128, 128, 64)
                    b32_mm_gate(t, dev, queue, fa, 192, 64, 32)
                    b32_dense_twins(t, dev, queue, fa)
                }

                // ===== the low-bit members (q20, q10): the per-32 gates at whole scale groups a row - 64 weights, 128 on q10 =====
                for (fl in [KqFmt.q20, KqFmt.q10]) {
                    mlx_fixture_gate(t, fl, 24, 256)
                    moe_gemv_gate(t, dev, queue, fl, 128, 24, 5, 3, 1, false)   //! the expert-indexed twin: a routed gate/up site (shared x)
                    moe_gemv_gate(t, dev, queue, fl, 128, 32, 7, 4, 1, true)    //! ... the down site (per-slot x)
                    moe_gemv_gate(t, dev, queue, fl, 128, 24, 5, 3, 3, true)    //! ... batch streams
                    moe_gemv_gate(t, dev, queue, fl, 128, 24, 5, 3, 1, false, false, true)   //! the wide stamp: a gate/up site
                    moe_gemv_gate(t, dev, queue, fl, 128, 33, 7, 4, 1, true, false, true)    //! ... the down site, an odd row past the last pair
                    moe_gemv_gate(t, dev, queue, fl, 1152, 12, 5, 3, 3, true, false, true)   //! ... one 32-block stride and a four-block tail
                    moe_b32_rows_gate(t, dev, queue, fl, 128, 24, 5, 3, 4)
                    moe_b32_rows_gate(t, dev, queue, fl, 256, 12, 6, 2, 3)
                    moe_mulmm_b32_gate(t, dev, queue, fl, 128, 64, [32, 40, 64])   //! the routed base and twins: a padded tail on expert 1
                    moe_mulmm_b32_gate(t, dev, queue, fl, 256, 128, [8, 96])       //! 2 col tiles, a tiny run and a multi-tile one
                    moe_mulmm_b32_gate(t, dev, queue, fl, 128, 64, [136, 32])      //! counts crossing 128 - both tall-pair stamps live
                    b32_gemv_gate(t, dev, queue, fl, 128, 24)
                    b32_gemv_gate(t, dev, queue, fl, 640, 7)   //! 20 blocks - five lane strides; a row-pair tail
                    b32_gemv_wide_gate(t, dev, queue, fl, 256, 7)     //! eight blocks, under one 32-block stride; the odd row's partner clamped
                    b32_gemv_wide_gate(t, dev, queue, fl, 1024, 12)   //! one whole stride
                    b32_gemv_wide_gate(t, dev, queue, fl, 2176, 5)    //! two strides and a four-block tail
                    b32_glu_gate(t, dev, queue, fl, 256, 7, 0u)       //! the fused gate|up form: silu, the odd row clamped
                    b32_glu_gate(t, dev, queue, fl, 2176, 6, 1u)      //! ... the tanh GELU past two strides
                    for (ks in [false, true]) {
                        b32_mvb_gate(t, dev, queue, fl, 128, 24, 2, 2, 24, ks)
                        b32_mvb_gate(t, dev, queue, fl, 640, 7, 3, 4, 9, ks)
                        b32_mvb_gate(t, dev, queue, fl, 640, 7, 4, 4, 9, ks)
                        b32_mvb_gate(t, dev, queue, fl, 128, 24, 5, 8, 26, ks)
                        b32_mvb_gate(t, dev, queue, fl, 640, 7, 8, 8, 9, ks)
                        b32_mvb_gate(t, dev, queue, fl, 128, 24, 9, 8, 24, ks)
                        b32_mvb_gate(t, dev, queue, fl, 2048, 12, 2, 2, 12, ks)
                    }
                    b32_mm_gate(t, dev, queue, fl, 128, 128, 64)
                    b32_mm_gate(t, dev, queue, fl, 256, 64, 32)
                    b32_dense_twins(t, dev, queue, fl)
                }

                // ===== the 6-bit affine member: its dense forms (no routed form is stamped; the member declines a routed stack) =====
                mlx_fixture_gate(t, KqFmt.mlx6b, 24, 192)
                b32_gemv_gate(t, dev, queue, KqFmt.mlx6b, 128, 24)
                b32_gemv_gate(t, dev, queue, KqFmt.mlx6b, 192, 7)
                for (ks in [false, true]) {
                    b32_mvb_gate(t, dev, queue, KqFmt.mlx6b, 128, 24, 2, 2, 24, ks)
                    b32_mvb_gate(t, dev, queue, KqFmt.mlx6b, 192, 7, 3, 4, 9, ks)
                    b32_mvb_gate(t, dev, queue, KqFmt.mlx6b, 192, 7, 4, 4, 9, ks)
                    b32_mvb_gate(t, dev, queue, KqFmt.mlx6b, 128, 24, 5, 8, 26, ks)
                    b32_mvb_gate(t, dev, queue, KqFmt.mlx6b, 192, 7, 8, 8, 9, ks)
                    b32_mvb_gate(t, dev, queue, KqFmt.mlx6b, 2048, 12, 2, 2, 12, ks)
                }
                b32_mm_gate(t, dev, queue, KqFmt.mlx6b, 128, 128, 64)
                b32_mm_gate(t, dev, queue, KqFmt.mlx6b, 192, 64, 32)
                b32_dense_twins(t, dev, queue, KqFmt.mlx6b)

                // ===== the hyper-connection mixers and the n-gram projections over affine planes (Flash-Next's 6- and 8-bit sites) =====
                for (nr in [1, 4, 8, 5]) {   //! the single row's GEMVs, the small-batch stamps, the eight-row form full and with pad tokens
                    hc_mix_aff_gate(t, dev, queue, KqFmt.mlx6b, KqFmt.mlx6b, nr)   //! the trunk mixers
                    hc_mix_aff_gate(t, dev, queue, KqFmt.mlx8b, KqFmt.mlx8b, nr)   //! the head mixers' planes
                }
                ple_proj_aff_gate(t, dev, queue, KqFmt.mlx8b, 4096, 1)    //! a key-class plane's one row (the key's 10240 rows past the fixture's array cap)
                ple_proj_aff_gate(t, dev, queue, KqFmt.mlx8b, 2560, 1)    //! the value's
                ple_proj_aff_gate(t, dev, queue, KqFmt.mlx8b, 4096, 4)
                ple_proj_aff_gate(t, dev, queue, KqFmt.mlx8b, 2560, 8)
                b32_mm_gate(t, dev, queue, KqFmt.mlx6b, 10240, 320, 32)   //! the window mixer's down tile
                b32_mm_gate(t, dev, queue, KqFmt.mlx6b, 320, 10240, 32)   //! ... its up tile
                b32_mm_gate(t, dev, queue, KqFmt.mlx8b, 2560, 2560, 32)   //! the window's value projection

                // ===== the expert-indexed wide stamps (`B32_MOE_WIDE_FMTS`): a whole block a lane, one expert row a simdgroup =====
                for (fw in [KqFmt.q51, KqFmt.q5032, KqFmt.mlx4, KqFmt.mlx8, KqFmt.mlx4b, KqFmt.mlx8b]) {
                    moe_gemv_gate(t, dev, queue, fw, 128, 24, 5, 3, 1, false, false, true)   //! a gate/up site (shared x)
                    moe_gemv_gate(t, dev, queue, fw, 128, 33, 7, 4, 1, true, false, true)    //! the down site, an odd row past the last pair
                    moe_gemv_gate(t, dev, queue, fw, 1152, 12, 5, 3, 3, true, false, true)   //! one 32-block stride and a four-block tail, batch streams
                }

                // ===== mx4 expert GEMV (reworked to the q51 shape — gpt-oss's decode kernel) =====
                moe_gemv_gate(t, dev, queue, KqFmt.mx4, 96, 24, 5, 3, 1, false)          // gate/up (shared x)
                moe_gemv_gate(t, dev, queue, KqFmt.mx4, 64, 32, 7, 4, 1, true, true)     // down site + bias rows
                moe_gemv_gate(t, dev, queue, KqFmt.mx4, 64, 24, 5, 3, 3, true, true)     // batch streams, biased down

                // ===== deltanet kernels (Wave D) =====
                // the chain gates compare each stage at its seam vs a sequential CPU mirror;
                // shapes: decode (npos 1), a batch window, npos < taps (history straddle),
                // and nkh == nvh (the 0.8B class; the rest exercise the h % nkh fan-out)
                dn_chain_gate(t, dev, queue, 2, 4, 4, 1)
                dn_chain_gate(t, dev, queue, 2, 4, 4, 5)
                dn_chain_gate(t, dev, queue, 2, 4, 4, 2)
                dn_chain_gate(t, dev, queue, 4, 4, 4, 3)
                //! the fused conv + L2 stamps the short rows take (`enc_dn_front`): one row a group, and four rows a workgroup over
                //! a partial last block, the ring's leading slots weighing zero at two taps and none at seven
                dn_chain_gate(t, dev, queue, 2, 4, 4, 1, 1)
                dn_chain_gate(t, dev, queue, 2, 4, 2, 5, 4)
                dn_chain_gate(t, dev, queue, 2, 4, 7, 9, 4)
                dn_chain_gate(t, dev, queue, 4, 4, 4, 3, 4)
                dn_groups_gate(t, dev, queue)
                dn_scan_half_gate(t, dev, queue, 2, 4, 5)
                hc_twin_router_gate(t, dev, queue, 40, 256, 4, 128)   //! the window off the 32-row tile, two expert tiles
                hc_twin_router_gate(t, dev, queue, 37, 96, 2, 64)     //! a row count whose elements end off the 64-thread group
                qsa_proj_tile_gate(t, dev, queue, 96, 256, 40)   //! three 32-row tiles, two segments
                qsa_proj_tile_gate(t, dev, queue, 37, 160, 21)   //! a window off the 32-row tile, a second segment of 16 rows
                qsa_mask_flash_gate(t, dev, queue, 2, 12, 60, 40, 7, 5)   //! Flash-Next's heads; rows under and past the line, tiles off 32, the last step off 16
                qsa_mask_flash_gate(t, dev, queue, 2, 8, 120, 70, 0, 9)   //! every row masked, seen blocks across a mask word's edge
                qsa_mask_flash_gate(t, dev, queue, 1, 4, 129, 35, 33, 3)  //! one masked row past a whole tile of every-key rows
                qsa_mask_flash_gate(t, dev, queue, 2, 12, 60, 40, 7, 5, far = true)
                for (kdt in [KVDtype.q8_0, KVDtype.tq4, KVDtype.nvfp4, KVDtype.f32]) {   //! each codec's masked stamp over the region's bytes
                    qsa_mask_flash_gate(t, dev, queue, 2, 12, 60, 40, 7, 5, kdt = kdt)
                }
                dn_scan_half_gate(t, dev, queue, 4, 4, 1)
                dn_scan_half_gate(t, dev, queue, 2, 2, 37)   // npos x nvh off the prepare pass's 64-wide groups
                // the fused deltanet step: two kv heads under four value heads, silu gate; one under three, sigmoid gate, state in plane two
                dn_chain_gate(t, dev, queue, 1, 3, 4, 1, 1)   //! the staged chain at the fused gate's shapes: its reference there
                dn_chain_gate(t, dev, queue, 2, 4, 4, 2, 4)
                dn_chain_gate(t, dev, queue, 1, 3, 4, 3, 4)
                dn_chain_gate(t, dev, queue, 2, 4, 4, 5, 4)
                dn_fused_gate(t, dev, queue, 2, 4, 1, false, false, false)
                dn_fused_gate(t, dev, queue, 1, 3, 1, true, false, true)
                dn_fused_gate(t, dev, queue, 2, 4, 2, true, true, false)    //! the two-row verify: the shadow one row short
                dn_fused_gate(t, dev, queue, 1, 3, 3, false, false, true)   //! three rows, the state landing in the second plane
                dn_fused_gate(t, dev, queue, 2, 4, 5, true, true, false)    //! five rows: every tap off the group's own rows
                //! the fold gate's reference shapes: the rows stamp held to the staged chain, the chain to the oracle
                dn_chain_gate(t, dev, queue, 2, 4, 4, 3, 4)
                dn_chain_gate(t, dev, queue, 2, 4, 4, 4, 4)
                dn_chain_gate(t, dev, queue, 1, 3, 4, 1, 4)
                dn_chain_gate(t, dev, queue, 1, 3, 4, 2, 4)
                dn_chain_gate(t, dev, queue, 1, 3, 4, 6, 4)
                dn_fused_gate(t, dev, queue, 2, 4, 3, false, false, false)
                dn_fused_gate(t, dev, queue, 2, 4, 4, false, false, false)
                dn_fused_gate(t, dev, queue, 2, 4, 5, false, false, false)
                dn_fused_gate(t, dev, queue, 1, 3, 1, true, false, false, true)
                dn_fused_gate(t, dev, queue, 1, 3, 2, true, false, false)
                dn_fused_gate(t, dev, queue, 1, 3, 6, true, false, false)
                //! the half state's stamps beside their float twins, at shapes the float stamps hold against the oracle above: the
                //! single row, the single row landing in the second plane, a two-row verify with its shadow, six rows split
                dn_scan_half_gate(t, dev, queue, 2, 4, 2)
                dn_scan_half_gate(t, dev, queue, 1, 3, 6)
                dn_state_half_gate(t, dev, queue, 2, 4, 1, false, false, false)
                dn_state_half_gate(t, dev, queue, 1, 3, 1, true, false, true)
                dn_state_half_gate(t, dev, queue, 2, 4, 2, true, true, false)
                dn_state_half_gate(t, dev, queue, 1, 3, 6, false, false, true)
                //! ... and at the fold gate's shapes, the half rows stamp its half arm takes as the reference
                dn_state_half_gate(t, dev, queue, 2, 4, 3, false, false, false)
                dn_state_half_gate(t, dev, queue, 2, 4, 4, false, false, false)
                dn_state_half_gate(t, dev, queue, 2, 4, 5, false, false, false)
                dn_state_half_gate(t, dev, queue, 1, 3, 1, true, false, false, true)
                dn_state_half_gate(t, dev, queue, 1, 3, 2, true, false, false)
                dn_fold_gate(t, dev, queue, 2, 4, 5, 3, 4, false)   //! three of five rows kept, folded under a four-row verify
                dn_fold_gate(t, dev, queue, 1, 3, 6, 1, 2, true)    //! one row kept: the window keeps two taps of the old history
                dn_fold_gate(t, dev, queue, 2, 4, 4, 4, 5, false)   //! every row kept
                dn_fold_gate(t, dev, queue, 2, 4, 5, 3, 4, false, true)   //! the half state's fold: three of five rows kept
                dn_fold_gate(t, dev, queue, 1, 3, 6, 1, 2, true, true)    //! ... one row kept, the sigmoid gate
                dn_deint_sigmul_gate(t, dev, queue, 3, 64, 2)
                combine_sh_gate(t, dev, queue, 1, 96, 8, 257, 256)   // the decode shape: the gate logit the router's row ne
                combine_sh_gate(t, dev, queue, 5, 64, 4, 1, 0)       // ... and the window's: a gate logit a position
                moe_comb_g4_gate(t, dev, queue, 3, 96, 8)            // the gemma-4 step: a row under the threadgroup's lanes
                moe_comb_g4_gate(t, dev, queue, 2, 2816, 8)          // ... the 26B's row, three columns a lane

                // ===== MoE plumbing (router batch GEMV, CSR pair, wscale, reduce, swiglu-oai) =====
                swiglu_oai_gate(t, dev, queue, 256)
                swiglu_oai_pf_gate(t, dev, queue, 16, [32, 40, 8], 32)   // 32 ghost rows stay untouched
                g4_router_norm_gate(t, dev, queue, 5, 96)
                f32_rows_gate(t, dev, queue, 64, 7, 13, 0, true, true)   //! the bias row; ne=7: row guard; np=13: stream clamp
                moe_csr_gate(t, dev, queue, 13, 5, 2)
                moe_csr_gate(t, dev, queue, 40, 3, 4)                    // an expert crosses one 32-pad tile
                moe_gather_x_gate(t, dev, queue, 7, 3, 2, 64)            // stale tail words: in-range copies, >= total zeroes
                moe_reduce_gate(t, dev, queue, 96, 9, 2)

                // ===== prefill misc (PLE pre-step, bias epilogue, MTP cat, deltanet ba) =====
                // the side rows gather on the token-table family (`enc_embed_table`), whose cells are the misc file's embed gates
                ple_proj_bf16_gate(t, dev, queue, 96, 70, 1, 3)
                ple_proj_bf16_gate(t, dev, queue, 96, 70, 11, 3)   // two eight-column groups, the second clamped
                ple_proj_bf16_gate(t, dev, queue, 1536, 70, 1, 3, true)   // the decode column, every lane past the row's first 512
                ple_proj_bf16_gate(t, dev, queue, 97, 70, 11, 3)          //! an odd dim: the halfword walk
                ple_proj_bf16_gate(t, dev, queue, 97, 70, 1, 3, true)
                ple_proj_bf16_gate(t, dev, queue, 96, 70, 11, 3, false, 1)   //! an even dim off an odd base: every row mid-word
                ple_proj_bf16_gate(t, dev, queue, 1537, 70, 1, 2, true, 1)   //! the decode column past 256 lanes, an odd dim off an odd base
                ple_proj_bf16_gate(t, dev, queue, 1536, 70, 1, 3, true, 1)   //! the decode column's halfword walk over whole strides
                f32_rows_gate(t, dev, queue, 64, 7, 1, 0, false)    //! the float4 lattice: the router's words
                f32_rows_gate(t, dev, queue, 64, 7, 13, 0, true)
                f32_rows_gate(t, dev, queue, 66, 7, 1, 0, false)    //! a dim off the lattice: the element walk
                f32_rows_gate(t, dev, queue, 66, 7, 13, 0, true)
                f32_rows_gate(t, dev, queue, 64, 7, 3, 2, false)    //! a base off the lattice
                f32_rows_gate(t, dev, queue, 515, 5, 9, 1, true)    //! past the blocked stamp's lanes, an odd dim off an odd base
                f32_rows_gate(t, dev, queue, 515, 5, 1, 1, false)   //! the one-column walk past whole strides of its 256 lanes
                router_half_gate(t, dev, queue, MR_NE, "one")
                router_half_gate(t, dev, queue, MR_NER, "one")          //! the shared expert's gate row past the experts
                router_half_gate(t, dev, queue, MR_NER, "one", true)    //! weights under the half's normal range
                router_half_gate(t, dev, queue, MR_NER, "blocked")
                router_half_gate(t, dev, queue, MR_NER, "blocked", true)
                router_half_gate(t, dev, queue, MR_NER, "stream")       //! the residual-stream stamp, its norm off
                router_half_norm_gate(t, dev, queue, MR_NER)
                geglu_side_gate(t, dev, queue, 64, 3, 2, 5)
                ple_finish_gate(t, dev, queue, 3, 64, 5)
                ple_finish_gate(t, dev, queue, 35, 256, 2)   //! the E2B's slices
                ple_finish_gate(t, dev, queue, 2, 2048, 3)   //! a slice past 1024: eight passes of the 256 lanes
                ple_finish_gate(t, dev, queue, 3, 48, 2)     //! a slice off the 32-lane step: one pass, its last lanes idle
                ple_finish_gate(t, dev, queue, 2, 300, 2)    //! past one pass by a part of one
                add_bias_rows_gate(t, dev, queue, 7, 96)
                cat2_gate(t, dev, queue, 5, 48, 1, 0, 0, 0, 0)
                cat2_gate(t, dev, queue, 3, 40, 4, 0, 0, 0, 0)       // the hc draft and warm: the a row repeats per stream
                cat2_gate(t, dev, queue, 3, 40, 4, 1, 1, 0, 4)       // Vulkan's stream-major warm past the carried row
                cat2_gate(t, dev, queue, 1, 40, 4, 0, 0, 80, 0)      // the a row read out of the cat itself at stride 2d
                dn_ba_gate(t, dev, queue, 768, 11, 3)   // fast stripe + strided tail + row guard
            }
        } else {
            t |> skip("das_metal is not built on this platform; nothing to compare")
        }
    }
}

// ===== MoE plumbing gates (Wave C: swiglu-oai, g4 router norm, wscale, router, CSR, reduce) =====

// the decode form (MetalSwigluOai): in-place clamped swiglu over a flat span, the enc_ew2 shape
def private swiglu_oai_gate(t : T?; var dev, queue; total : int) {
    let tag = "swiglu_oai total={total}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_swiglu_oai)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope g, u : array<float>
        g |> resize(total)
        u |> resize(total)
        for (i in range(total)) {
            g[i] = float((i * 7) % 23 - 11)   // past the +-7 clamps on both sides
            u[i] = float((i * 5 + 3) % 23 - 11)
        }
        var inscope want := g
        swiglu_oai(want, u, int64(total))
        let bg = mc |> io_(g)
        let bu = mc |> in_(u)
        let btot = mc |> in_plain([uint(total)])
        mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bg], 0ul, mc.buf[bu], 0ul, mc.buf[btot], int64(total))
            }
        }
        check_buf(t, tag, mc.buf[bg], want, BAR_FP, FLAT_SHAPE)
    }
}

// the prefill twin (MetalSwigluOaiPf): same math over the padded bucket panel, plus the
// liveness bound — ghost rows past the last bucket's padded end must stay UNTOUCHED
def private swiglu_oai_pf_gate(t : T?; var dev, queue; nfe : int; counts : array<int>; extra_rows : int) {
    let tag = "swiglu_oai_pf nfe={nfe}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        var pso = mc |> keep_stamp(kernel_of(@@pf_enc_swiglu_oai), err)
        return if (!pso_ok(t, tag, pso, err))
        let ne = length(counts)
        var inscope(cnt, basep, pad) <- padded_bases(counts)
        let live = pad * nfe
        let total = (pad + extra_rows) * nfe
        var inscope g, u : array<float>
        g |> resize(total)
        u |> resize(total)
        for (i in range(total)) {
            g[i] = float((i * 7) % 23 - 11)
            u[i] = float((i * 5 + 3) % 23 - 11)
        }
        var inscope want := g
        swiglu_oai(want, u, int64(live))
        let bg = mc |> io_(g)
        let bu = mc |> in_(u)
        let btot = mc |> in_plain([uint(total)])
        let bcnt = mc |> in_plain(cnt)
        let bbase = mc |> in_plain(basep)
        let bne = mc |> in_plain([uint(ne)])
        let bnfe = mc |> in_plain([uint(nfe)])
        mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {   //! four elements a thread
            pf_enc_swiglu_oai_pso(enc, pso, mc.buf[bg], 0ul, mc.buf[bu], 0ul, mc.buf[btot], mc.buf[bcnt], mc.buf[bbase], mc.buf[bne], mc.buf[bnfe], int64(total))
        }
        check_buf(t, tag, mc.buf[bg], want, BAR_FP, Shape(row_width = nfe))
    }
}

// gemma4 router-input norm (MetalG4RouterNorm): y = x * (1/sqrt(mean(x^2)+eps)) * invd * rs
def private g4_router_norm_gate(t : T?; var dev, queue; rows, dim : int) {
    let tag = "g4_router_norm rows={rows} dim={dim}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_g4_router_norm)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let eps = 1.0e-5
        let invd = 1.0 / sqrt(float(dim))
        var inscope x, rs : array<float>
        x |> resize(rows * dim)
        rs |> resize(dim)
        for (i in range(rows * dim)) {
            x[i] = 0.13 * float(i % 29) - 1.7
        }
        for (i in range(dim)) {
            rs[i] = 0.07 * float(i % 17) - 0.5
        }
        var inscope want : array<float>
        want |> resize(rows * dim)
        for (r in range(rows)) {
            unsafe {
                rmsnorm(addr(want[r * dim]), addr<float const?>(x[r * dim]), addr<float const?>(rs[0]), int64(dim), eps)
            }
            for (c in range(dim)) {
                want[r * dim + c] *= invd
            }
        }
        let bx = mc |> in_(x)
        let brs = mc |> in_(rs)
        let by = mc |> out_words(rows * dim, -1000.0)
        let bdim = mc |> in_plain([uint(dim)])
        let beps = mc |> in_plain([eps])
        let binvd = mc |> in_plain([invd])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bx], mc.buf[brs], mc.buf[by], mc.buf[bdim], mc.buf[beps], mc.buf[binvd], int64(rows))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, BAR_FP, Shape(row_width = dim))
    }
}

//! The CPU twin of the count -> bucket CSR pair: counts, padded bases (the total past the last expert), bucket rows (pad tails at 0xFFFFFFFF), each slot's row.
def private csr_ref(sel : array<uint>; npos, ne, nk : int) : tuple<cnt : array<uint>; base : array<uint>; bkt : array<uint>; inv : array<uint>; pad : int> {
    let total = npos * nk
    var counts : array<int>
    counts |> resize(ne)
    for (tt in range(total)) {
        counts[int(sel[(tt / nk) * 2 * nk + tt % nk])]++
    }
    var (cnt, base, pad) <- padded_bases(counts)
    base |> push(uint(pad))
    var bkt, inv : array<uint>
    bkt |> resize(pad)
    inv |> resize(total)
    for (i in range(pad)) {
        bkt[i] = 0xFFFFFFFF
    }
    for (e in range(ne)) {
        var b = int(base[e])
        for (tt in range(total)) {
            if (int(sel[(tt / nk) * 2 * nk + tt % nk]) == e) {
                bkt[b] = uint(tt)
                inv[tt] = uint(b)
                b++
            }
        }
    }
    delete counts
    return <- (cnt <- cnt, base <- base, bkt <- bkt, inv <- inv, pad = pad)
}

//! `MetalMoeBucket` as production dispatches it, all four outputs exact; bkt seeded off the 0xFFFFFFFF pad sentinel it must stamp
def private moe_csr_gate(t : T?; var dev, queue; npos, ne, nk : int) {
    let tag = "moe_csr np={npos} ne={ne} nk={nk}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        var psoB = mc |> keep_stamp(kernel_of(@@pf_enc_moe_bucket), err)
        return if (!pso_ok(t, "{tag} bucket", psoB, err))
        let total = npos * nk
        var inscope sel : array<uint>
        sel |> resize(npos * 2 * nk)
        for (r in range(npos)) {
            for (j in range(nk)) {
                sel[r * 2 * nk + j] = uint((r * 3 + j * 5 + 1) % ne)
                sel[r * 2 * nk + nk + j] = float_bits_to_uint(1.0)   // weight half — unread here
            }
        }
        var inscope(cntw, basew, bktw, invw, pad) <- csr_ref(sel, npos, ne, nk)    // basew[ne] = the padded total the extra threadgroup publishes
        let bsel = mc |> in_plain(sel)
        let bcnt = mc |> out_words(ne, 0xFFFFFFFF)
        let bbase = mc |> out_words(ne + 1, 0xFFFFFFFF)
        let bbkt = mc |> out_words(pad, 0xEEEEEEEE)
        let binv = mc |> out_words(total, 0xFFFFFFFF)
        let btot = mc |> in_plain([uint(total)])
        let bnk = mc |> in_plain([uint(nk)])
        let bne = mc |> in_plain([uint(ne)])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            pf_enc_moe_bucket_pso(enc, psoB, mc.buf[bsel], mc.buf[bbase], mc.buf[bbkt], mc.buf[binv], mc.buf[btot], mc.buf[bnk], mc.buf[bcnt], mc.buf[bne], int64(ne + 1))   // + the total's threadgroup
        }
        return if (!ran)
        check_buf_exact(t, "{tag} counts", mc.buf[bcnt], cntw)
        check_buf_exact(t, "{tag} bases", mc.buf[bbase], basew)
        check_buf_exact(t, "{tag} buckets", mc.buf[bbkt], bktw)
        check_buf_exact(t, "{tag} slot rows", mc.buf[binv], invw)
    }
}

// the gather-X panel (MetalMoeGatherX): real bkt rows copy their token's xf row into the f16
// panel; the sentinel, an expert's stamped pad tail, and STALE words past the last expert's
// tail all resolve through the ONE range test — a stale word >= total zeroes (the old
// sentinel-equality form sent its token index out past the activation rows), a stale word
// below total copies a live row into a slot no mm tile reads. All compares f16-exact.
def private moe_gather_x_gate(t : T?; var dev, queue; npos, ne, nk, dim : int) {
    let tag = "moe_gather_x np={npos} ne={ne} nk={nk} dim={dim}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        var pso = mc |> keep_stamp(kernel_of(@@enc_moe_gather_x), err)
        return if (!pso_ok(t, tag, pso, err))
        let total = npos * nk
        var inscope sel : array<uint>
        sel |> resize(npos * 2 * nk)
        for (r in range(npos)) {
            for (j in range(nk)) {
                sel[r * 2 * nk + j] = uint((r * 3 + j * 5 + 1) % ne)
            }
        }
        var inscope(cntw, basew, bktw, invw, pad) <- csr_ref(sel, npos, ne, nk)
        let mpad = pad + 32   // a trailing gap past the last expert's stamped tail
        bktw |> resize(mpad)
        // the gap: recycled-pool flavors — total (>= total boundary: MUST zero; the old equality
        // test read the one-past-the-end activation row here), a live selection (harmless copy),
        // and arbitrary garbage (>= total: zero)
        for (i in range(16)) {
            bktw[pad + i] = uint(total)
        }
        for (i in range(16, 24)) {
            bktw[pad + i] = 5u
        }
        for (i in range(24, 32)) {
            bktw[pad + i] = 0xEEEEEEEE
        }
        var inscope xfw : array<float>
        xfw |> resize((npos + 1) * dim)
        for (r in range(npos)) {
            for (i in range(dim)) {
                xfw[r * dim + i] = float(r * 10 + 1)
            }
        }
        for (i in range(dim)) {
            xfw[npos * dim + i] = 777.0   // one past the real rows: reachable ONLY by a broken validity test
        }
        var inscope want : array<float>
        want |> resize(mpad * dim)
        for (r in range(mpad)) {
            let v = bktw[r]
            let live = v < uint(total)
            for (i in range(dim)) {
                want[r * dim + i] = float(live ? float16(xfw[int(v / uint(nk)) * dim + i]) : float16(0.0))
            }
        }
        let bbkt = mc |> in_plain(bktw)
        let bxf = mc |> in_(xfw)
        let bxg = mc |> out_words(mpad * dim, float16(555.0))
        var gka = MoeGxArgs(dim = uint(dim), nk = uint(nk), ne = uint(ne), total = uint(total))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            enc_moe_gather_x_pso(enc, pso, mc.buf[bbkt], mc.buf[bxf], mc.buf[bxg], gka, int64(mpad))
        }
        return if (!ran)
        check_buf_h(t, tag, mc.buf[bxg], want, BAR_EXACT, Shape(row_width = dim))
    }
}

// the ordered weighted reduce (MetalMoeReduce): y[r] = sum_j selw[r][j] * dn[inv[r*k+j]] in
// slot order — BIT-exact on the pow2 fixture
def private moe_reduce_gate(t : T?; var dev, queue; dim, npos, nk : int) {
    let tag = "moe_reduce dim={dim} np={npos} nk={nk}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        var pso = mc |> keep_stamp(kernel_of(@@pf_enc_moe_reduce), err)
        return if (!pso_ok(t, tag, pso, err))
        let nrows_dn = npos * nk + 7
        var inscope dn : array<float>
        dn |> resize(nrows_dn * dim)
        for (i in range(nrows_dn * dim)) {
            dn[i] = float((i * 5) % 9 - 4) * 0.5
        }
        var inscope sel : array<uint>
        sel |> resize(npos * 2 * nk)
        var inscope inv : array<uint>
        inv |> resize(npos * nk)
        for (r in range(npos)) {
            for (j in range(nk)) {
                sel[r * 2 * nk + j] = 0u
                sel[r * 2 * nk + nk + j] = float_bits_to_uint(float((r + j * 3) % 9 - 4) * 0.25)
                inv[r * nk + j] = uint(((r * nk + j) * 3 + 1) % nrows_dn)
            }
        }
        var inscope want : array<float>
        want |> resize(npos * dim)
        for (r in range(npos)) {
            for (g in range(dim)) {
                var acc = 0.0
                for (j in range(nk)) {
                    acc += uint_bits_to_float(sel[r * 2 * nk + nk + j]) * dn[int(inv[r * nk + j]) * dim + g]
                }
                want[r * dim + g] = acc
            }
        }
        let bdn = mc |> in_(dn)
        let bsel = mc |> in_plain(sel)
        let binv = mc |> in_plain(inv)
        let by = mc |> out_words(npos * dim, -1000.0)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            pf_enc_moe_reduce_pso(enc, pso, mc.buf[by], mc.buf[binv], mc.buf[bsel], mc.buf[bdn], moe_comb_args(int64(dim), int64(nk)), int64(dim), int64(npos))   // bsel: the float w view
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, BAR_EXACT, Shape(row_width = dim))
    }
}

// ===== prefill misc gates (PLE pre-step, bias epilogue, MTP cat, deltanet ba GEMV) =====

//! the router GEMV's weight plane as words: ne rows of dim values `wf`, as f32 rows past `woff` NaN floats with a NaN after the
//! last row, or under `bf16` as halves past `woff` NaN halves with a NaN word after the rows
def private router_plane(wf : array<float>; woff : int; bf16 : bool) : array<uint> {
    let nan_word = bf16 ? 0x7FC07FC0u : 0x7FC00000u
    let n = length(wf)
    var w : array<uint>
    w |> resize(bf16 ? (woff + n + 1) / 2 + 1 : woff + n + 1)
    for (v in w) {
        v = nan_word
    }
    for (i in range(n)) {
        if (bf16) {
            let h = woff + i
            let sh16 = uint(16 * (h % 2))
            w[h / 2] = (w[h / 2] & ~(0xFFFFu << sh16)) | ((float_bits_to_uint(wf[i]) >> 16u) << sh16)
        } else {
            w[woff + i] = float_bits_to_uint(wf[i])
        }
    }
    return <- w
}

//! The router GEMV gate (`GkRouterGemv`'s stamps) through a pick: ne rows of dim weights past `woff` (`router_plane`), dyadic and
//! bf16-exact, over npos columns, against the dot in double plus the bias row under `hasb`, so the compare is exact; the lead
//! element poisoned is the control. `st` is the stamp the pick dispatches, seated with the cell's pipeline around `run`
def private router_gemv_gate(t : T?; var dev, queue; tag : string; dim, ne, npos, woff : int; bf16, hasb : bool; st : auto(ST);
                             run : block<(enc : MetalComputeEncoder?; bw, bx, by, brb : MetalBuffer?; var ka : GkRouterArgs) : void>) {
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope wf <- [for (i in range(ne * dim)); float((i * 5) % 9 - 4) * 0.5]
        var inscope x <- [for (i in range(npos * dim)); float((i * 7 + 2) % 9 - 4) * 0.25]
        var inscope rb <- [for (e in range(ne)); float((e * 11) % 9 - 4) * 0.125]
        var inscope ref <- dense_ref_rows(wf, x, npos, dim, ne)
        if (hasb) {
            for (i in range(npos * ne)) {
                ref.want[i] = float(double(ref.want[i]) + double(rb[i % ne]))
            }
        }
        let bw = mc |> in_plain(router_plane(wf, woff, bf16))
        let bx = mc |> in_(x)
        let by = mc |> out_words(npos * ne, -1000.0)
        let brb = mc |> in_(rb)
        var ka = moe_router_args(int64(ne), int64(dim), int64(npos), 0l, hasb)
        ka.woff = uint(woff)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(run, enc, mc.buf[bw], mc.buf[bx], mc.buf[by], mc.buf[brb], ka)
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], ref.want, lead_poisoned(BAR_EXACT, ref.want), Shape(row_width = ne))
    }
}

//! the per-layer-embedding projection off its bf16 rows through its pick (`enc_ple_proj_bf16_rows`): the word pairs
//! (`MetalPleProjBf16` / `One`, `GkRouterGemv` at VW 2) where the dim and the base step whole words, else the halfword walk
//! (`MetalPleProjBf16Hw` / `HwOne`, VW 1); `one` the decode column's stamps, a threadgroup a row; the rows past `lead` words
//! and `skew` halves of NaN (a read off the rows' base, or past their end into the NaN word after them, is a NaN)
def private ple_proj_bf16_gate(t : T?; var dev, queue; dim, ne, npos, lead : int; one : bool = false; skew : int = 0) {
    let tag = "ple_proj_bf16{one ? " one" : ""} dim={dim} ne={ne} np={npos} lead={lead} skew={skew}"
    let base = lead * 2 + skew
    let pairs = gk_half_pairs(int64(dim), int64(base))
    let st = (pairs ? (one ? stamp_of(@@enc_ple_proj_bf16_one) : stamp_of(@@enc_ple_proj_bf16))
        : (one ? stamp_of(@@enc_ple_proj_bf16_hw_one) : stamp_of(@@enc_ple_proj_bf16_hw)))
    router_gemv_gate(t, dev, queue, tag, dim, ne, npos, base, true, false, st) $(enc, bw, bx, by, _brb; var ka) {
        enc_ple_proj_bf16_rows(enc, bw, bx, by, ka, int64(ne), int64(npos), !one)
    }
}

//! the f32 rows' GEMV through its word pick (`enc_f32_rows_gemv`): the float4 router stamps (`MetalMoeRouter` / `B`, the bias row
//! under `hasb`) where dim, base and column stride step whole float4s, else the element walk (`MetalF32RowsOne` / `B`); the
//! rows past `woff` NaN elements, a NaN after the last row
def private f32_rows_gate(t : T?; var dev, queue; dim, ne, npos, woff : int; blocked : bool; hasb : bool = false) {
    let tag = "f32_rows{blocked ? " b" : " one"} dim={dim} ne={ne} np={npos} woff={woff}{hasb ? " bias" : ""}"
    let lattice = dim % 4 == 0 && woff % 4 == 0
    let st = (lattice ? (blocked ? seat_of(stamp_of(@@enc_moe_router_b)) : seat_of(stamp_of(@@enc_moe_router)))
        : (blocked ? seat_of(stamp_of(@@enc_f32_rows_b)) : seat_of(stamp_of(@@enc_f32_rows_one))))
    router_gemv_gate(t, dev, queue, tag, dim, ne, npos, woff, false, hasb, st) $(enc, bw, bx, by, brb; var ka) {
        enc_f32_rows_gemv(enc, bw, bx, by, brb, ka, int64(ne), int64(npos), blocked)
    }
}

//! One of the routed layers' f16 router stamps over the cell the discrete homes' half stamps run (`_moe_routing_oracles.das`):
//! the second layer's rows as halves, x off the half grid with one row past the half's range; `gain` and `eps` the norm row and
//! its epsilon a stream stamp reads. Returns the logits, empty where the cell did not run
def private router_half_run(t : T?; var dev, queue; tag : string; ner : int; wh, xh, gain : array<float>; st : auto(ST);
                            run : block<(enc : MetalComputeEncoder?; bw, bx, by, bwn, brb : MetalBuffer?; var ka : GkRouterArgs) : void>) : array<float> {
    var got : array<float>
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope wh16 <- cvt_f32_to_f16_sat_array(wh)
        var inscope rb <- [for (e in range(ner)); float(e)]
        let bw = mc |> in_plain(wh16)
        let bx = mc |> in_(xh)
        let by = mc |> out_words(MR_NPOS * ner, -1000.0)
        let bwn = mc |> in_(gain)
        let brb = mc |> in_(rb)
        var ka = moe_router_args(int64(ner), int64(MR_DIM), int64(MR_NPOS))
        ka.woff = uint(ner * MR_DIM)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(run, enc, mc.buf[bw], mc.buf[bx], mc.buf[by], mc.buf[bwn], mc.buf[brb], ka)
            }
        }
        return if (!ran)
        delete got
        got <- mc |> plane_run(by)
    }
    return <- got
}

//! the f16 router stamps against the dot over both operands as halves (`router_gemm_check`: a poisoned element and the dot
//! that rounds neither operand are the controls): `form` "one" the decode column's stamp over the cell's columns as streams,
//! "blocked" the window's, "stream" the residual-stream stamp with its norm off
def private router_half_gate(t : T?; var dev, queue; ner : int; form : string; subnormal_w : bool = false) {
    let tag = "router_half {form} ner={ner}{subnormal_w ? " subnormal" : ""}"
    var inscope wh, xh : array<float>
    router_gemm_planes(ner, wh, xh, true, subnormal_w)
    var inscope got <- router_half_form(t, dev, queue, tag, ner, form, wh, xh)
    return if (empty(got))
    router_gemm_check(t, ner, got, wh, xh, true)
}

//! `form`'s stamp over the cell's planes, the norm row all ones: the logits, empty where the cell did not run
def private router_half_form(t : T?; var dev, queue; tag : string; ner : int; form : string; wh, xh : array<float>) : array<float> {
    var inscope gain <- [for (_ in range(MR_DIM)); 1.0]
    if (form == "one") {
        return <- router_half_run(t, dev, queue, tag, ner, wh, xh, gain, stamp_of(@@enc_moe_router_half)) $(enc, bw, bx, by, _bwn, brb; var ka) {
            enc_moe_router_half(enc, bw, bx, by, brb, ka, int64(ner), int64(MR_NPOS))
        }
    }
    if (form == "blocked") {
        return <- router_half_run(t, dev, queue, tag, ner, wh, xh, gain, stamp_of(@@enc_moe_router_half_b)) $(enc, bw, bx, by, _bwn, brb; var ka) {
            enc_moe_router_half_b(enc, bw, bx, by, brb, ka, int64(ner), int64(MR_NPOS))
        }
    }
    return <- router_half_run(t, dev, queue, tag, ner, wh, xh, gain, stamp_of(@@enc_moe_router_half_n)) $(enc, bw, bx, by, bwn, brb; var ka) {
        enc_moe_router_half_n(enc, bw, bx, by, bwn, brb, ka, int64(ner), int64(MR_NPOS))
    }
}

//! the residual-stream stamp under its norm (`MetalMoeRouterHalfN`, `XHALF_RMS`): each column under the gain row and its rms,
//! rounded to a half, dotted with the rows as halves; a poisoned element and the dot over the unnormed columns are the controls
def private router_half_norm_gate(t : T?; var dev, queue; ner : int) {
    let tag = "router_half stream norm ner={ner}"
    let eps = 1.0e-6
    var inscope wh, xh : array<float>
    router_gemm_planes(ner, wh, xh, true)
    var inscope gain <- [for (i in range(MR_DIM)); 0.75 + 0.5 * hash_unit(uint(i) + 31_337u)]
    var inscope got <- router_half_run(t, dev, queue, tag, ner, wh, xh, gain, stamp_of(@@enc_moe_router_half_n)) $(enc, bw, bx, by, bwn, brb; var ka) {
        ka.norm_on = 1u
        ka.eps = eps
        enc_moe_router_half_n(enc, bw, bx, by, bwn, brb, ka, int64(ner), int64(MR_NPOS))
    }
    return if (empty(got))
    var inscope xn : array<float>
    xn |> resize(MR_NPOS * MR_DIM)
    for (p in range(MR_NPOS)) {
        var ss = 0.0lf
        for (c in range(MR_DIM)) {
            ss += double(xh[p * MR_DIM + c]) * double(xh[p * MR_DIM + c])
        }
        let inv = float(1.0lf / sqrt(ss / double(MR_DIM) + double(eps)))
        for (c in range(MR_DIM)) {
            xn[p * MR_DIM + c] = gain[c] * (xh[p * MR_DIM + c] * inv)
        }
    }
    var inscope want <- router_gemm_oracle(wh, xn, ner, true)
    check_rows(t, "{tag}: against the dot over the normed columns as halves", got, want, Bar(rel = 1e-4), ner)
    want[5 * ner + 3] += 0.5
    check_exceeds(t, "{tag} control: one poisoned element", got, want, Bar(rel = 1e-4))
    var inscope flat <- router_gemm_oracle(wh, xh, ner, true)
    check_exceeds(t, "{tag} control: the columns read with no norm", got, flat, Bar(rel = 1e-4))
}

//! the geglu over a position-major side input (`MetalGegluSide`, a `GkPleAct` stamp): npos rows' gate slices g [npos x ple] against
//! the side rows' layer-l slice, rows `stride` apart past `l * ple` - gelu_tanh(g) x side against the CPU form at the approx bar; the rows read
//! contiguously (as the stride were ple) land elsewhere, the control
def private geglu_side_gate(t : T?; var dev, queue; ple, nlayers, l, npos : int) {
    let tag = "geglu_side ple={ple} nl={nlayers} l={l} np={npos}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_geglu_side)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let all = nlayers * ple
        var inscope g <- [for (i in range(npos * ple)); 0.21 * float(i % 43) - 4.3]
        var inscope side <- [for (i in range(npos * all)); 0.17 * float(i % 23) - 1.9]
        var inscope want, flat : array<float>
        want |> resize(npos * ple)
        flat |> resize(npos * ple)
        for (p in range(npos)) {
            for (i in range(ple)) {
                want[p * ple + i] = act_mul_ref(g[p * ple + i], side[p * all + l * ple + i], true)
                flat[p * ple + i] = act_mul_ref(g[p * ple + i], side[l * ple + p * ple + i], true)
            }
        }
        t |> success(mismatch_exact(want, flat) > 0, "{tag}: the strided rows differ from the contiguous read (the control)")
        let bg = mc |> io_(g)
        let bs = mc |> in_(side)
        var ka = GkPleActArgs(nelem = uint(npos * ple), sbase = uint(l * ple), sstride = uint(all), slen = uint(ple))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bg], mc.buf[bs], ka, int64(npos * ple))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bg], want, lead_poisoned(BAR_APPROX, want), Shape(row_width = ple))
    }
}

// PLE stage 3 (MetalPleFinish, a `GkPleFinish` stamp): per (layer, position) slice, in place on the position-major side rows —
// side = (side + pnorm * (v * rsqrt(mean(v^2) + eps))) / sqrt(2), v = proj/sqrt(dim)
def private ple_finish_gate(t : T?; var dev, queue; nlayers, ple, npos : int) {
    let tag = "ple_finish nl={nlayers} ple={ple} np={npos}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sf = stamp_of(@@enc_ple_finish)
        var pso = mc |> keep_stamp(sf, err)
        return if (!pso_ok(t, tag, pso, err))
        let rowlen = nlayers * ple
        let eps = 1.0e-5
        let inv_sd = 0.125
        let inv_s2 = 1.0 / sqrt(2.0)
        let dim = 64   //! inv_sd's 1 / sqrt(dim)
        var inscope proj, pnorm, side : array<float>
        proj |> resize(npos * rowlen)
        pnorm |> resize(ple)
        side |> resize(nlayers * npos * ple)
        for (i in range(npos * rowlen)) {
            proj[i] = 0.11 * float(i % 31) - 1.6
        }
        for (i in range(ple)) {
            pnorm[i] = 0.09 * float(i % 13) - 0.5
        }
        for (i in range(nlayers * npos * ple)) {
            side[i] = 0.07 * float(i % 19) - 0.6
        }
        var inscope want, unscaled, v, u : array<float>
        want |> resize(nlayers * npos * ple)
        unscaled |> resize(nlayers * npos * ple)
        v |> resize(ple)
        u |> resize(ple)
        for (l in range(nlayers)) {
            for (p in range(npos)) {
                for (i in range(ple)) {
                    u[i] = proj[p * rowlen + l * ple + i]
                    v[i] = u[i] * inv_sd
                }
                rmsnorm(v, v, pnorm, int64(ple), eps)
                rmsnorm(u, u, pnorm, int64(ple), eps)
                for (i in range(ple)) {
                    let yi = p * rowlen + l * ple + i
                    want[yi] = (side[yi] + v[i]) * inv_s2
                    unscaled[yi] = (side[yi] + u[i]) * inv_s2
                }
            }
        }
        t |> success(moved_off(want, side, 0, BAR_FP), "{tag}: the finished rows moved off the gathered side rows")
        var ka = ple_fin_args(int64(ple), int64(dim), eps)
        let bproj = mc |> in_(proj)
        let bpn = mc |> in_(pnorm)
        let by = mc |> io_(side)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(sf, pso) {
                invoke(sf.enc, enc, mc.buf[bproj], mc.buf[bpn], mc.buf[by], ka, int64(nlayers * npos))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, BAR_FP, Shape(row_width = ple))
        var inscope got <- buf_download(mc.buf[by], nlayers * npos * ple, type<float>)
        t |> success(check_count(got, unscaled, BAR_FP) > 0, "{tag}: the rows read off the finish without the prescale")
    }
}

//! the QKV bias epilogue (the shared bias-rows stamp at act NONE): x[r*n + i] += b[i] in place, BIT-exact
def private add_bias_rows_gate(t : T?; var dev, queue; nrows, n : int) {
    let tag = "add_bias_rows rows={nrows} n={n}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_bias_act)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let total = nrows * n
        var inscope x, b : array<float>
        x |> resize(total)
        b |> resize(n)
        for (i in range(total)) {
            x[i] = float((i * 5) % 9 - 4) * 0.5
        }
        for (i in range(n)) {
            b[i] = float((i * 7 + 1) % 9 - 4) * 0.25
        }
        var inscope want : array<float>
        want |> resize(total)
        for (i in range(total)) {
            want[i] = x[i] + b[i % n]
        }
        let bx = mc |> io_(x)
        let bb = mc |> in_(b)
        var ka = GkBiasActArgs(d = uint(n), nelem = uint(total), boff = 0u, act = BIAS_ACT_NONE)
        mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bx], mc.buf[bb], ka, int64((total + 3) / 4))
            }
        }
        t |> success(mismatch_exact(want, x) > 0, "{tag}: the reference moves off the input")
        check_buf(t, tag, mc.buf[bx], want, BAR_EXACT, Shape(row_width = n))
    }
}

//! the MTP eh_proj cat (MetalCat2, `GkCat2`): cat row r = [a row ; b row], position- or stream-major over rep streams, a's
//! rows at a0 and stride as_, b's at b0 - pure copy, BIT-exact
def private cat2_gate(t : T?; var dev, queue; npos, d, rep, smaj, a0, as_, b0 : int) {
    let tag = "cat2 np={npos} d={d} rep={rep} smaj={smaj} a0={a0} as={as_} b0={b0}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_cat2)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let rows = npos * rep
        let ast = as_ == 0 ? d : as_
        var inscope a, b : array<float>
        a |> resize((a0 + npos) * ast)
        b |> resize((b0 + rows) * d)
        for (i in range(length(a))) {
            a[i] = float(i * 3 % 17) * 0.5
        }
        for (i in range(length(b))) {
            b[i] = float(i * 5 % 19) * 0.25 - 2.0
        }
        var inscope want : array<float>
        want |> resize(rows * 2 * d)
        for (r in range(rows)) {
            let p = smaj != 0 ? r % npos : r / rep
            let c = smaj != 0 ? r / npos : r % rep
            for (i in range(d)) {
                want[r * 2 * d + i] = a[(a0 + p) * ast + i]
                want[r * 2 * d + d + i] = b[(b0 + p * rep + c) * d + i]
            }
        }
        let ba = mc |> in_(a)
        let bb = mc |> in_(b)
        let by = mc |> out_words(rows * 2 * d, -1000.0)
        var ka = GkCat2Args(d = uint(d), rows = uint(rows), rep = uint(rep), smaj = uint(smaj), np = uint(npos), a0 = uint(a0),
            as_ = uint(as_), b0 = uint(b0))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[by], mc.buf[ba], mc.buf[bb], ka, int64(rows * d))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, BAR_EXACT, Shape(row_width = 2 * d))
    }
}

// the deltanet beta/alpha projection GEMV (MetalDnBa): narrow q8 blob rows per position —
// ndim large enough to walk both the 4-chunk fast stripe AND the strided tail, BIT-exact
def private dn_ba_gate(t : T?; var dev, queue; ndim, ddim, npos : int) {
    let tag = "dn_ba n={ndim} d={ddim} np={npos}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@pf_enc_dn_ba)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope blob : array<uint8>
        var inscope wdeq : array<float>
        q8_blob_fill(1, ddim * ndim / 32, blob, wdeq)
        var inscope x : array<float>
        x |> resize(npos * ndim)
        for (i in range(npos * ndim)) {
            x[i] = float((i * 5 + i / 17) % 9 - 4) * 0.5
        }
        var inscope want : array<float>
        want |> resize(npos * ddim)
        for (p in range(npos)) {
            for (r in range(ddim)) {
                var acc = 0.0lf
                for (c in range(ndim)) {
                    acc += double(wdeq[r * ndim + c]) * double(x[p * ndim + c])
                }
                want[p * ddim + r] = float(acc)
            }
        }
        let bw = mc |> in_plain(blob)
        let bx = mc |> in_(x)
        let by = mc |> out_words(npos * ddim, -1000.0)
        let bn = mc |> in_plain([uint(ndim)])
        let bd = mc |> in_plain([uint(ddim)])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {   // the blob twice: its half-scale and byte views
                invoke(st.enc, enc, mc.buf[bw], 0ul, mc.buf[bw], mc.buf[bx], mc.buf[by], 0ul, mc.buf[bn], mc.buf[bd], int64(ddim), int64(npos))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, BAR_EXACT, Shape(row_width = ddim))
    }
}

// The classifier GEMV kernel on exact-arithmetic data: [d x n] Q8 rows (the 34B blob form —
// half scale + 32 int8, mulmm_gate's layout) dot one f32 vector vs a direct CPU dot,
// BIT-exact (see the call site for why exactness holds; pow2 scales are exact in f16).
def private gemv_gate(t : T?; var dev, queue; n, d : int) {
    let tag = "gemv n={n} d={d}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_gemv_c)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, "gemv", pso, err))
        var inscope blob : array<uint8>
        var inscope wdeq : array<float>
        q8_blob_fill(d, n / 32, blob, wdeq)
        var inscope xv, want : array<float>
        xv |> resize(n)
        want |> resize(d)
        for (i in range(n)) {
            xv[i] = float((i * 3) % 9 - 4)
        }
        for (r in range(d)) {
            var acc = 0.0
            for (k in range(n)) {
                acc += wdeq[r * n + k] * xv[k]
            }
            want[r] = acc
        }
        let bw = mc |> in_plain(blob)   // bound TWICE — half + byte views
        // one sentinel float past the output: the odd-d tail guard's only witness - an unguarded
        // pair row writes element d, which a d-wide compare never reads
        want |> push(-1000.0)
        let bx = mc |> in_(xv)
        let by = mc |> out_words(d + 1, -1000.0)
        let bn = mc |> in_plain([uint(n)])
        let bd = mc |> in_plain([uint(d)])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bw], 0ul, mc.buf[bw], mc.buf[bx], 0ul, mc.buf[by], 0ul, mc.buf[bn], mc.buf[bd], int64(d), 1l)
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, BAR_EXACT, FLAT_SHAPE)
    }
}

// The production mul_mm kernel on exact-arithmetic data: 34B q8-block W blobs (GGUF q8_0's
// own layout: f16 scale + 32 int8) x raw f32 X rows vs a CPU reference, BIT-exact (quants in
// [-8, 7], pow2 scales: every staged half, every product, and every f32 partial sum is exactly
// representable, so any deviation is a real bug). The blob is built here independently of the
// driver — it doubles as the layout oracle for upload_blob_region.
def private mulmm_gate(t : T?; var dev, queue; k, d, m : int) {
    let tag = "mul_mm {k}x{d}x{m}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_gemm_mm_c)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, "mul_mm", pso, err))
        var inscope blob : array<uint8>
        var inscope wdeq : array<float>
        q8_blob_fill(d, k / 32, blob, wdeq)
        let bw = mc |> in_plain(blob)
        // X: raw f32 rows, integer-times-pow2 values (exact in half)
        var inscope xf : array<float>
        q8_x_fill(m * k, xf)
        let bx = mc |> in_(xf)
        let by = mc |> out_(m * d)
        let bk = mc |> in_plain([uint(k)])
        let bd = mc |> in_plain([uint(d)])
        var inscope want : array<float>
        want |> resize(m * d)
        for (r in range(m)) {
            for (j in range(d)) {
                var acc = 0.0lf
                for (c in range(k)) {
                    acc += double(wdeq[j * k + c]) * double(xf[r * k + c])
                }
                want[r * d + j] = float(acc)
            }
        }
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bw], 0ul, mc.buf[bw], mc.buf[bx], mc.buf[by], 0ul, mc.buf[bk], mc.buf[bd], int64(m), int64(d))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, BAR_EXACT, Shape(row_width = d))
    }
}

// ===== MoE routing kernel gates (Wave C) =====

//! the select buffer against one expectation pair - winner ids exact, weights within `approx`;
//! the gate runs it twice, once on the reference and once on the poisoned control expectation
def private moe_select_bad(bsel; widx : array<uint>; ww : array<float>; nst, k : int) : tuple<idx : int; w : int; first_idx : int; wmax : float; wmax_at : int> {
    var bidx = 0
    var bw = 0
    var first_idx = -1
    var wmax = 0.0
    var wmax_at = -1
    unsafe {
        var pi = reinterpret<uint?>(metal_buffer_contents(bsel))
        var pw = reinterpret<float?>(metal_buffer_contents(bsel))
        for (s in range(nst)) {
            for (j in range(k)) {
                if (pi[s * 2 * k + j] != widx[s * k + j]) {
                    bidx++
                    first_idx = first_idx < 0 ? s * k + j : first_idx
                }
                let dw = abs(pw[s * 2 * k + k + j] - ww[s * k + j])
                if (wmax_at < 0 || dw > wmax) {
                    wmax = dw
                    wmax_at = s * k + j
                }
                bw += fapprox(pw[s * 2 * k + k + j], ww[s * k + j]) ? 0 : 1
            }
        }
    }
    return (idx = bidx, w = bw, first_idx = first_idx, wmax = wmax, wmax_at = wmax_at)
}

//! the select buffer's picks as two runs, stream after stream: the expert ids and their weights
def private moe_select_rows(bsel; nst, k : int) : tuple<idx : array<uint>; w : array<float>> {
    var inscope words <- buf_download(bsel, nst * 2 * k, type<uint>)
    var inscope fw <- buf_download(bsel, nst * 2 * k, type<float>)
    var idx <- [for (i in range(nst * k)); words[(i / k) * 2 * k + i % k]]
    var w <- [for (i in range(nst * k)); fw[(i / k) * 2 * k + k + i % k]]
    return <- (idx <- idx, w <- w)
}

// The select kernel vs the host select `moe_select_core` (softmax + top-k + norm_topk renorm),
// one stream row per threadgroup ([k idx u32][k w f32] per row). idx must match EXACTLY — ties
// are exact-equal logits, so both sides agree by the lowest-index rule; w compares within the
// shared fp tolerance (hardware exp vs the CPU's exp).
//! `wscale` other than 1 is the model's global `expert_weights_scale` in the select's args, against the host select at the same
//! scale; `dscale` binds a per-expert down-scale row (gemma-4) the select folds into each pick after it
def private moe_select_gate(t : T?; var dev, queue; ne, k, nst : int; ties : bool; gmode : int = 0; wscale : float = 1.0; dscale : bool = false) {
    let tag = "moe select ne={ne} k={k} nst={nst} wscale={wscale} dscale={dscale}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sd = ne > 256 ? stamp_of(@@enc_moe_select_512_ds) : stamp_of(@@enc_moe_select_ds)
        let sp = ne > 256 ? stamp_of(@@enc_moe_select_512) : stamp_of(@@enc_moe_select)
        var pso = dscale ? (mc |> keep_stamp(sd, err)) : (mc |> keep_stamp(sp, err))
        return if (!pso_ok(t, "moe select", pso, err))
        var pso_pl : MetalComputePipeline?   //! the down-scale arms' plain twin: the weights the fold starts from
        if (dscale) {
            pso_pl = mc |> keep_stamp(sp, err)
            return if (!pso_ok(t, "moe select plain twin", pso_pl, err))
        }
        var inscope lg : array<float>
        lg |> resize(nst * ne)
        for (i in range(nst * ne)) {
            lg[i] = 0.37 * float((i * 13 + 5) % ne) - 1.9
        }
        if (ties) {   // three exact-equal maxima — the lowest indices must win, in order
            lg[7] = 9.5
            lg[19] = 9.5
            lg[33] = 9.5
        }
        // gmode 0: softmax over all ne, top-k, the norm_topk renorm; gmode 1 (gpt-oss softmax_weight): top-k on the raw logits, softmax over the k, no renorm
        var inscope lgc := lg
        var inscope sidx : array<int64>
        var inscope ww : array<float>
        sidx |> resize(nst * k)
        ww |> resize(nst * k)
        for (s in range(nst)) {
            unsafe {
                moe_select_core(gmode == 0 ? MoeGate.softmax : MoeGate.softmax_weight, int64(ne), int64(k), gmode == 0, wscale,
                    addr(lgc[s * ne]), addr(sidx[0]), addr(ww[0]), int64(s * k))
            }
        }
        var inscope widx <- [for (i in sidx); uint(i)]
        var inscope ds <- [for (e in range(ne)); float(1 + (e * 3) % 7) * 0.3]   //! off the dyadic grid, so the two fold orders round apart
        var inscope wunds := ww
        if (dscale) {
            for (i in range(nst * k)) {
                ww[i] *= ds[sidx[i]]
            }
        }
        let blg = mc |> in_(lg)
        let bsel = mc |> out_words(nst * 2 * k, NAN_SENTINEL_BITS)
        let bds = mc |> in_(ds)
        var ka = GkTopKArgs(ne = uint(ne), k = uint(k), norm = gmode == 0 ? 1u : 0u, wscale = wscale, lstride = uint(ne), raw = gmode == 1 ? 1u : 0u)
        var ka1 = ka
        ka1.wscale = 1.0
        let bpl = dscale ? (mc |> out_words(nst * 2 * k, NAN_SENTINEL_BITS)) : -1
        let bun = dscale ? (mc |> out_words(nst * 2 * k, NAN_SENTINEL_BITS)) : -1
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            if (dscale) {
                stamp_run(sd, pso) {   // sel twice: the idx view and the float w view - row layout is in-kernel
                    invoke(sd.enc, enc, mc.buf[blg], mc.buf[bsel], mc.buf[bsel], mc.buf[bds], ka, int64(nst))
                }
                stamp_run(sp, pso_pl) {   //! the plain twin at the arm's global scale, then at none
                    invoke(sp.enc, enc, mc.buf[blg], mc.buf[bpl], mc.buf[bpl], ka, int64(nst))
                    invoke(sp.enc, enc, mc.buf[blg], mc.buf[bun], mc.buf[bun], ka1, int64(nst))
                }
            } else {
                stamp_run(sp, pso) {
                    invoke(sp.enc, enc, mc.buf[blg], mc.buf[bsel], mc.buf[bsel], ka, int64(nst))
                }
            }
        }
        return if (!ran)
        let bad = moe_select_bad(mc.buf[bsel], widx, ww, nst, k)
        t |> equal(bad.idx, 0, "moe_select: every winner id the host select's ({bad.idx} differ, the first at {bad.first_idx})")
        t |> equal(bad.w, 0, "moe_select: every weight within the shared tolerance ({bad.w} off, the largest difference {bad.wmax} at {bad.wmax_at})")
        // the control: the same compares must RED on a poisoned expectation - the first winner moved
        // to its neighbour id (no id can satisfy both) and its weight off by an added 1.0 + a tenth of
        // itself, past any band `approx` admits on a renormalized weight
        var inscope pidx := widx
        var inscope pww := ww
        pidx[0] = (pidx[0] + 1u) % uint(ne)
        pww[0] += abs(ww[0]) * 0.1 + 1.0
        let badp = moe_select_bad(mc.buf[bsel], pidx, pww, nst, k)
        t |> success(badp.idx + badp.w > 0, "moe select ne={ne} k={k}: poison control reds")
        if (wscale != 1.0) {
            var inscope wun <- [for (v in ww); v / wscale]
            t |> success(moe_select_bad(mc.buf[bsel], widx, wun, nst, k).w > 0, "{tag}: the unscaled weights miss the device's")
        }
        if (dscale) {
            t |> success(moe_select_bad(mc.buf[bsel], widx, wunds, nst, k).w > 0, "{tag}: the weights without the down scales miss the device's")
            moe_select_fold_exact(t, tag, mc.buf[bsel], mc.buf[bpl], mc.buf[bun], widx, ds, nst, k, wscale)
        }
    }
}

//! The down-scale fold bit for bit in the kernel's order (`GkTopKRow.scale_weight`): the plain twin's renormalized weight under
//! the global scale, then the expert's down scale - each device weight that product exactly. The plain twin's picks are the
//! host's, its scaled weights its unscaled ones times the scale exactly; under a global scale the swapped order (the down scale,
//! then the global scale) parts from the kernel's order on the fixture and misses the device's weights, the control
def private moe_select_fold_exact(t : T?; tag : string; bsel, bpl, bun; widx : array<uint>; ds : array<float>; nst, k : int; wscale : float) {
    var inscope dv <- moe_select_rows(bsel, nst, k)
    var inscope pl <- moe_select_rows(bpl, nst, k)
    var inscope un <- moe_select_rows(bun, nst, k)
    check_exact(t, "{tag}: the plain twin's picks", pl.idx, widx)
    var inscope scaled <- [for (i in range(nst * k)); un.w[i] * wscale]
    check(t, "{tag}: the plain twin's weights under the global scale, bit for bit", pl.w, scaled, BAR_EXACT, Shape(row_width = k))
    var inscope want <- [for (i in range(nst * k)); pl.w[i] * ds[widx[i]]]
    check(t, "{tag}: the down scale folded after the global scale, bit for bit", dv.w, want, BAR_EXACT, Shape(row_width = k))
    return if (wscale == 1.0)
    var inscope swapped <- [for (i in range(nst * k)); (un.w[i] * ds[widx[i]]) * wscale]
    let parted = check_count(want, swapped, BAR_EXACT)
    to_log(LOG_INFO, "{tag}: the swapped fold order parts {parted} of {nst * k} weights\n")
    t |> success(parted > 0, "{tag}: the swapped fold order parts from the kernel's on the fixture")
    t |> success(check_count(dv.w, swapped, BAR_EXACT) > 0, "{tag}: the swapped fold order misses the device's weights")
}

//! the mx4 nibble values: the signed doubled-e2m1 table
let private MX4_VT = fixed_array(0.0, 1.0, 2.0, 3.0, 4.0, 6.0, 8.0, 12.0,
                                 0.0, -1.0, -2.0, -3.0, -4.0, -6.0, -8.0, -12.0)

//! An expert stack's planes in `fmt` (q8: plane 1 empty, one blob serves both views) and their exact dequant, BIT-exact under any GPU reduction order.
def private moe_gemv_planes(fmt : KqFmt; rows, n) : tuple<p0 : array<uint8>; p1 : array<uint8>; wref : array<float>> {   //! `rows`, `n` untyped: q8_blob_fill sits behind the optional das_metal require
    var p0, p1 : array<uint8>
    var wref : array<float>
    if (fmt == KqFmt.q8) {
        q8_blob_fill(rows, n / 32, p0, wref)
    } elif (fmt == KqFmt.q51) {
        q51_test_planes(rows, n, p0, p1, wref)
    } elif (fmt == KqFmt.iq4nl32) {
        iq4nl32_test_planes(rows, n, p0, p1, wref, iq4nl_lut())
    } elif (fmt == KqFmt.q4032) {
        iq4nl32_test_planes(rows, n, p0, p1, wref, q40_lut())
    } elif (fmt == KqFmt.q5032) {
        q5032_test_planes(rows, n, p0, p1, wref)
    } elif (kq_mlx_affine(fmt)) {
        mlx_test_planes(fmt, rows, n, p0, p1, wref)
    } elif (fmt == KqFmt.q20 || fmt == KqFmt.q10) {
        lowbit_test_planes(fmt, rows, n, p0, p1, wref)
    } else {
        let nb = n / 32
        p0 |> resize(rows * nb * 16)
        p1 |> resize(rows * nb)
        wref |> resize(rows * n)
        for (b in range(rows * nb)) {
            let sc = 120 + (b * 3) % 12   // pow2 E8M0 scales 2^-8 .. 2^3 — every product dyadic
            let scale = e8m0_half(uint(sc))
            p1[b] = uint8(sc)
            for (i in range(16)) {
                let nl = (b * 7 + i * 5 + 1) % 16
                let nh = (b * 11 + i * 3 + 2) % 16
                p0[b * 16 + i] = uint8(nl | (nh << 4))
                wref[b * 32 + i] = MX4_VT[nl] * scale
                wref[b * 32 + 16 + i] = MX4_VT[nh] * scale
            }
        }
    }
    return <- (p0 <- p0, p1 <- p1, wref <- wref)
}

//! The expert-indexed GEMV BIT-exact over a net-expert stack in `fmt`, sel picking k planes a stream; `perslot` the down site's x stride, nst > 1 the batch strides;
//! `wide` the expert-indexed wide stamp (`B32_MOE_WIDE_FMTS`)
def private moe_gemv_gate(t : T?; var dev, queue; fmt : KqFmt; n, d, net, k, nst : int; perslot : bool; bias : bool = false; wide : bool = false) {
    let tag = "moe gemv{wide ? " wide" : ""} {fmt} n={n} d={d} net={net} k={k} nst={nst}{bias ? " bias" : ""}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sq8 = stamp_of(@@enc_moe_gemv_q8_c)
        let sq51 = stamp_of(@@enc_moe_gemv_q51_c)
        let siq = wide ? b32_moe_gemv_w_stamp(fmt) : b32_moe_gemv_stamp(fmt)
        let smx = stamp_of(@@enc_moe_gemv_mx4_c)
        let nl = wide || fmt == KqFmt.iq4nl32 || fmt == KqFmt.q4032 || fmt == KqFmt.q5032 || kq_mlx_affine(fmt) || fmt == KqFmt.q20 || fmt == KqFmt.q10
        let q51n = fmt == KqFmt.q51 && !wide
        var pso = (fmt == KqFmt.q8 ? mc |> keep_stamp(sq8, err) : (q51n ? mc |> keep_stamp(sq51, err)
            : (nl ? mc |> keep_stamp(siq, err) : mc |> keep_stamp(smx, err))))
        return if (!pso_ok(t, tag, pso, err))
        let nb = n / 32
        var inscope(p0, p1, wref) <- moe_gemv_planes(fmt, net * d, n)
        // selection rows: [k idx u32][k w f32] per stream — only the idx section is read here
        var inscope sel : array<uint>
        sel |> resize(nst * 2 * k)
        for (s in range(nst)) {
            for (j in range(k)) {
                sel[s * 2 * k + j] = uint((s + j * 3 + net - 1) % net)
            }
        }
        let xrows = perslot ? nst * k : nst
        var inscope xv : array<float>
        xv |> resize(xrows * n)
        for (i in range(xrows * n)) {
            xv[i] = float((i * 3) % 9 - 4)
        }
        var inscope wb : array<float>
        wb |> resize(net * d)
        for (i in range(net * d)) {
            wb[i] = bias ? float(i % 7 - 3) * 0.25 : 0.0
        }
        var inscope want : array<float>
        want |> resize(nst * k * d)
        for (s in range(nst)) {
            for (j in range(k)) {
                let e = int(sel[s * 2 * k + j])
                let x0 = (perslot ? s * k + j : s) * n
                for (r in range(d)) {
                    var acc = 0.0
                    for (c in range(n)) {
                        acc += wref[(e * d + r) * n + c] * xv[x0 + c]
                    }
                    want[(s * k + j) * d + r] = acc + wb[e * d + r]
                }
            }
        }
        let bw = mc |> in_plain(p0)
        let bs = fmt == KqFmt.q8 ? bw : (mc |> in_plain(p1))
        let bx = mc |> in_(xv)
        let by = mc |> out_words(nst * k * d, -1000.0)
        let bsel = mc |> in_plain(sel)
        let bwb = mc |> in_(wb)
        let bvt = mc |> in_([for (v in MX4_VT); v])
        var ka = MoeGemvArgs(ndim = uint(n), ddim = uint(d), eplane = uint(d * nb),
            xs = perslot ? uint(n) : 0u, ss = uint(2 * k),
            bxs = uint((perslot ? k : 1) * n), bys = uint(k * d), hasb = bias ? 1u : 0u)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            let (dr, kk, ns) = (int64(d), int64(k), int64(nst))
            if (fmt == KqFmt.q8) {   // one blob, its half-scale and byte views
                stamp_run(sq8, pso) {
                    invoke(sq8.enc, enc, mc.buf[bw], 0ul, mc.buf[bw], mc.buf[bx], mc.buf[by], 0ul, ka, mc.buf[bsel], dr, kk, ns)
                }
            } elif (q51n) {
                stamp_run(sq51, pso) {
                    invoke(sq51.enc, enc, mc.buf[bw], 0ul, mc.buf[bs], 0ul, mc.buf[bx], mc.buf[by], 0ul, ka, mc.buf[bsel], dr, kk, ns)
                }
            } elif (nl) {
                stamp_run(siq, pso) {
                    invoke(siq.enc, enc, mc.buf[bw], 0ul, mc.buf[bs], 0ul, mc.buf[bx], mc.buf[by], 0ul, ka, mc.buf[bsel], dr, kk, ns)
                }
            } else {
                stamp_run(smx, pso) {
                    invoke(smx.enc, enc, mc.buf[bw], 0ul, mc.buf[bs], 0ul, mc.buf[bx], mc.buf[by], 0ul, ka, mc.buf[bsel], mc.buf[bwb], mc.buf[bvt], dr, kk, ns)
                }
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, BAR_EXACT, Shape(row_width = d))
    }
}

//! The dense per-32 GEMV (MetalKqGemvQ51 / MetalKqGemvIq4nl32) BIT-exact over `d` rows of the exact-arithmetic planes,
//! x bound at an offset row so the @off view is exercised
def private b32_gemv_gate(t : T?; var dev, queue; fmt : KqFmt; n, d : int) {
    let tag = "dense gemv {fmt} n={n} d={d}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sq = stamp_of(@@enc_kq_q51_c)
        let si = b32_gemv_stamp(fmt, false)
        var pso = fmt == KqFmt.q51 ? mc |> keep_stamp(sq, err) : mc |> keep_stamp(si, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope(p0, p1, wref) <- moe_gemv_planes(fmt, d, n)
        var inscope xv : array<float>
        xv |> resize(2 * n)
        for (i in range(2 * n)) {
            xv[i] = float((i * 5) % 9 - 4)
        }
        var inscope want : array<float>
        want |> resize(d)
        for (r in range(d)) {
            var acc = 0.0
            for (c in range(n)) {
                acc += wref[r * n + c] * xv[n + c]
            }
            want[r] = acc
        }
        let bw = mc |> in_plain(p0)
        let bs = mc |> in_plain(p1)
        let bx = mc |> in_(xv)
        let by = mc |> out_words(d, -1000.0)
        let bn = mc |> in_plain([uint(n)])
        let bd = mc |> in_plain([uint(d)])
        let xoff = uint64(n * 4)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            if (fmt == KqFmt.q51) {
                stamp_run(sq, pso) {
                    invoke(sq.enc, enc, mc.buf[bw], 0ul, mc.buf[bs], 0ul, mc.buf[bx], xoff, mc.buf[by], 0ul, mc.buf[bn], mc.buf[bd], int64(d), int64(n))
                }
            } else {
                stamp_run(si, pso) {
                    invoke(si.enc, enc, mc.buf[bw], 0ul, mc.buf[bs], 0ul, mc.buf[bx], xoff, mc.buf[by], 0ul, mc.buf[bn], mc.buf[bd], int64(d), int64(n))
                }
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, BAR_EXACT, Shape(row_width = d))
    }
}

//! the per-32 wide one-row GEMV stamp of a format
def private b32_gemv_w_stamp(f) => kq_form_ladder(f, "stamp_of", "enc_kq_%_w_c", "b32")   //! generic, as the gates are: the Apple half alone instantiates it

//! The per-32 wide one-row GEMV (`MetalB32GemvWideT`) BIT-exact over `d` rows of the exact-arithmetic planes - the affine
//! members' in-place masked codes against x scaled by powers of two keep every product exact - x bound at an offset row, the
//! odd row count's last threadgroup reading its partner row off the plane's last; then the same dispatch over x with one
//! element moved by 7 (the poisoned input), which must leave the oracle's rows
def private b32_gemv_wide_gate(t : T?; var dev, queue; fmt : KqFmt; n, d : int) {
    let tag = "dense wide gemv {fmt} n={n} d={d}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sw = b32_gemv_w_stamp(fmt)
        var pso = mc |> keep_stamp(sw, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope(p0, p1, wref) <- moe_gemv_planes(fmt, d, n)
        var inscope xv : array<float>
        xv |> resize(2 * n)
        for (i in range(2 * n)) {
            xv[i] = float((i * 5) % 9 - 4)
        }
        var inscope xp := xv
        xp[n + 1] += 7.0
        var inscope want : array<float>
        want |> resize(d + 1)
        for (r in range(d)) {
            var acc = 0.0
            for (c in range(n)) {
                acc += wref[r * n + c] * xv[n + c]
            }
            want[r] = acc
        }
        want[d] = -1000.0
        let bw = mc |> in_plain(p0)
        let bs = mc |> in_plain(p1)
        let bx = mc |> in_(xv)
        let bxp = mc |> in_(xp)
        let by = mc |> out_words(d + 1, -1000.0)
        let byp = mc |> out_words(d + 1, -1000.0)
        let bn = mc |> in_plain([uint(n)])
        let bd = mc |> in_plain([uint(d)])
        let xoff = uint64(n * 4)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(sw, pso) {
                invoke(sw.enc, enc, mc.buf[bw], 0ul, mc.buf[bs], 0ul, mc.buf[bx], xoff, mc.buf[by], 0ul, mc.buf[bn], mc.buf[bd], int64(d), int64(n))
                invoke(sw.enc, enc, mc.buf[bw], 0ul, mc.buf[bs], 0ul, mc.buf[bxp], xoff, mc.buf[byp], 0ul, mc.buf[bn], mc.buf[bd], int64(d), int64(n))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, BAR_EXACT, Shape(row_width = d + 1))
        var inscope gotp <- buf_download(mc.buf[byp], d + 1, type<float>)
        check_exceeds(t, "{tag}: the poisoned x row leaves the oracle", gotp, want, BAR_EXACT)
    }
}

//! the per-32 fused gate|up stamp of a format
def private b32_glu_stamp(f) => kq_form_ladder(f, "stamp_of", "enc_kq_%_glu_c", "b32")   //! generic, as the gates are: the Apple half alone instantiates it

//! The per-32 fused gate|up GEMV (`MetalB32GemvGluT`): one plane of `2d` rows bound once, its last `d` rows the gate (`e1`)
//! and its first `d` the up plane (`e3`) - the up plane bound below the gate, as `enc_b32_glu` binds a pair whose up plane sits
//! first -, `act(gate) * up` against the activation over the exact gate and up dots in double (silu at `act` 0, the tanh GELU at
//! 1) within 1e-5 of each value's magnitude: the dots are exact by the planes' construction, so the bar holds the activation's
//! f32 evaluation alone; the row past `d` under its sentinel; then x with one element moved by 7 (the poisoned input)
def private b32_glu_gate(t : T?; var dev, queue; fmt : KqFmt; n, d : int; act : uint) {
    let tag = "dense fused gate|up {fmt} n={n} d={d} act={act}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sg = b32_glu_stamp(fmt)
        var pso = mc |> keep_stamp(sg, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope(p0, p1, wref) <- moe_gemv_planes(fmt, 2 * d, n)
        var inscope xv : array<float>
        xv |> resize(n)
        for (i in range(n)) {
            xv[i] = float((i * 5) % 9 - 4) * 0.125
        }
        var inscope xp := xv
        xp[1] += 7.0
        var inscope want : array<double>
        want |> resize(d + 1)
        for (r in range(d)) {
            var g, u : double
            for (c in range(n)) {
                g += double(wref[(d + r) * n + c]) * double(xv[c])
                u += double(wref[r * n + c]) * double(xv[c])
            }
            want[r] = (act == 1u ? double(tts_gelu_tanh(float(g))) : silu_d(g)) * u
        }
        want[d] = -1000.0lf
        let bw = mc |> in_plain(p0)
        let bs = mc |> in_plain(p1)
        let bx = mc |> in_(xv)
        let bxp = mc |> in_(xp)
        let by = mc |> out_words(d + 1, -1000.0)
        let byp = mc |> out_words(d + 1, -1000.0)
        let bn = mc |> in_plain([uint(n)])
        let bd = mc |> in_plain([uint(d)])
        var gu = B32GluArgs(e1 = uint(d * n / 32), e3 = 0u, act = act)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(sg, pso) {
                invoke(sg.enc, enc, mc.buf[bw], 0ul, mc.buf[bs], 0ul, mc.buf[bx], 0ul, mc.buf[by], 0ul, mc.buf[bn], mc.buf[bd], gu, int64(d), int64(n))
                invoke(sg.enc, enc, mc.buf[bw], 0ul, mc.buf[bs], 0ul, mc.buf[bxp], 0ul, mc.buf[byp], 0ul, mc.buf[bn], mc.buf[bd], gu, int64(d), int64(n))
            }
        }
        return if (!ran)
        let bar = Bar(rel = 1e-5, abs_floor = 1e-4)
        check_buf(t, tag, mc.buf[by], want, bar, Shape(row_width = d + 1))
        var inscope gotp <- buf_download(mc.buf[byp], d + 1, type<float>)
        check_exceeds(t, "{tag}: the poisoned x row leaves the oracle", gotp, want, bar)
    }
}

//! the per-32 small-batch stamp of a format at a column width
def private b32_mvb_stamp(f; w : int; ks : bool) {   //! generic, as the gates are: the Apple half alone instantiates it
    if (w == 2) return ks ? kq_form_ladder(f, "stamp_of", "enc_b32_mvb2_%_ks_c", "b32") : kq_form_ladder(f, "stamp_of", "enc_b32_mvb2_%_c", "b32")
    if (w == 4) return ks ? kq_form_ladder(f, "stamp_of", "enc_b32_mvb4_%_ks_c", "b32") : kq_form_ladder(f, "stamp_of", "enc_b32_mvb4_%_c", "b32")
    return ks ? kq_form_ladder(f, "stamp_of", "enc_b32_mvb8_%_ks_c", "b32") : kq_form_ladder(f, "stamp_of", "enc_b32_mvb8_%_c", "b32")
}

//! the per-32 one-row GEMV stamp of a format, the two-row form or the K-split narrow-plane one
def private b32_gemv_stamp(f; ks : bool) => ks ? kq_form_ladder(f, "stamp_of", "enc_kq_%_ks_c", "b32") : kq_form_ladder(f, "stamp_of", "enc_kq_%_c", "b32")

//! the expert-indexed GEMV stamp of a per-32 format on the plain pair bind (iq4nl32, q4032, q5032, the affine members)
def private b32_moe_gemv_stamp(f) => kq_form_ladder(f, "stamp_of", "enc_moe_gemv_%_c", "b32")   //! generic, as the gates are: the Apple half alone instantiates it

//! the expert-indexed wide stamp of a `B32_MOE_WIDE_FMTS` member
def private b32_moe_gemv_w_stamp(f) {   //! generic, as the gates are: the Apple half alone instantiates it
    if (find_index(B32_MOE_WIDE_FMTS, f) < 0) {
        panic("b32_moe_gemv_w_stamp: {f} takes no expert-indexed wide stamp")
    }
    return kq_form_ladder(f, "stamp_of", "enc_moe_gemv_%_w_c", "b32")
}

//! x rows off the dyadic lattice: a reordered sum rounds apart, so a bit-for-bit compare sees it
def private b32_off_lattice_x(nelem : int) : array<float> => <- [for (i in range(nelem)); 0.09 * float(i % 43) - 1.8 + 0.0137 * float(i % 7)]

//! The per-32 small-batch form (MetalB32MvB2/4/8) at its `w`-column stamp over `nr` x rows: every y row bit for bit the
//! one-row GEMV's over the same x row - the two forms sum one lane dot in one order - and the one-row rows within a double
//! dot's envelope; x off the dyadic lattice, the y rows `ys` apart and one row past `nr` under a sentinel the stores keep off
def private b32_mvb_gate(t : T?; var dev, queue; fmt : KqFmt; n, d, nr, w, ys : int; ks : bool = false) {
    let tag = "dense small-batch {fmt}{ks ? " k-split" : ""} w={w} n={n} d={d} nr={nr} ys={ys}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let (s1, sm) = (b32_gemv_stamp(fmt, ks), b32_mvb_stamp(fmt, w, ks))
        var pso1 = mc |> keep_stamp(s1, err)
        return if (!pso_ok(t, tag, pso1, err))
        var psom = mc |> keep_stamp(sm, err)
        return if (!pso_ok(t, tag, psom, err))
        var inscope(p0, p1, wref) <- moe_gemv_planes(fmt, d, n)
        var inscope xv <- b32_off_lattice_x(nr * n)
        var inscope dense <- dense_ref_env(nr, n, d, xv) $(r; var wrow) {
            for (c in range(n)) {
                wrow[c] = wref[r * n + c]
            }
        }
        var inscope ref <- strided_ref(dense, d, ys, nr + 1, -1000.0)
        let bw = mc |> in_plain(p0)
        let bs = mc |> in_plain(p1)
        let bx = mc |> in_(xv)
        let b1 = mc |> out_words((nr + 1) * ys, -1000.0)
        let bm = mc |> out_words((nr + 1) * ys, -1000.0)
        let bn = mc |> in_plain([uint(n)])
        let bd = mc |> in_plain([uint(d)])
        var mv = KqMvArgs(ndim = uint(n), ddim = uint(d), ys = uint(ys), nr = uint(nr))
        let gcols = int64((nr + w - 1) / w)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            let (pw, ps, px, py1, pym, pn, pd) = (mc.buf[bw], mc.buf[bs], mc.buf[bx], mc.buf[b1], mc.buf[bm], mc.buf[bn], mc.buf[bd])
            for (b in range(nr)) {
                let (xo, yo) = (uint64(b * n * 4), uint64(b * ys * 4))
                stamp_run(s1, pso1) {
                    invoke(s1.enc, enc, pw, 0ul, ps, 0ul, px, xo, py1, yo, pn, pd, int64(d), int64(n))
                }
            }
            stamp_run(sm, psom) {
                invoke(sm.enc, enc, pw, 0ul, ps, 0ul, px, 0ul, pym, 0ul, pn, pd, mv, int64(d), gcols)
            }
        }
        return if (!ran)
        var inscope one <- buf_download(mc.buf[b1], (nr + 1) * ys, type<float>)
        check_buf(t, "{tag}: the batched rows are the one-row GEMV's", mc.buf[bm], one, BAR_EXACT, Shape(row_width = ys))
        check_buf(t, "{tag}: the one-row GEMV against the double dot", mc.buf[b1], ref.want, env_bar(2e-4, ref.env), Shape(row_width = ys), ref.env)
    }
}

//! The routed per-32 GEMV (q51, iq4nl32, mx4 - its E8M0 scale and value table) over `nst` streams in one dispatch against the
//! same kernel at one stream a dispatch, bit for bit: a batched step's routed rows are the one-row step's; x off the dyadic
//! lattice so a reordered sum shows
def private moe_b32_rows_gate(t : T?; var dev, queue; fmt : KqFmt; n, d, net, k, nst : int) {
    let tag = "moe gemv rows {fmt} n={n} d={d} net={net} k={k} nst={nst}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sq51 = stamp_of(@@enc_moe_gemv_q51_c)
        let siq = b32_moe_gemv_stamp(fmt)
        let smx = stamp_of(@@enc_moe_gemv_mx4_c)
        let nl = fmt == KqFmt.iq4nl32 || fmt == KqFmt.q4032 || fmt == KqFmt.q5032 || kq_mlx_affine(fmt) || fmt == KqFmt.q20 || fmt == KqFmt.q10
        var pso = fmt == KqFmt.q51 ? mc |> keep_stamp(sq51, err) : (nl ? mc |> keep_stamp(siq, err) : mc |> keep_stamp(smx, err))
        return if (!pso_ok(t, tag, pso, err))
        let nb = n / 32
        var inscope(p0, p1, wref) <- moe_gemv_planes(fmt, net * d, n)
        var inscope sel : array<uint>
        sel |> resize(nst * 2 * k)
        for (s in range(nst)) {
            for (j in range(k)) {
                sel[s * 2 * k + j] = uint((s * 2 + j * 3 + net - 1) % net)
            }
        }
        var inscope xv <- b32_off_lattice_x(nst * k * n)
        let bw = mc |> in_plain(p0)
        let bs = mc |> in_plain(p1)
        let bwb = mc |> in_(plane_of(net * d, 0.0))
        let bvt = mc |> in_([for (v in MX4_VT); v])
        let ball = mc |> out_words(nst * k * d, -1000.0)
        let ball_x = mc |> in_(xv)
        let ball_sel = mc |> in_plain(sel)
        var bone_x, bone_sel, bone_y : array<int>
        for (s in range(nst)) {
            var inscope xs <- [for (i in range(k * n)); xv[s * k * n + i]]
            var inscope ss <- [for (i in range(2 * k)); sel[s * 2 * k + i]]
            bone_x |> push(mc |> in_(xs))
            bone_sel |> push(mc |> in_plain(ss))
            bone_y |> push(mc |> out_words(k * d, -1000.0))
        }
        var ka = MoeGemvArgs(ndim = uint(n), ddim = uint(d), eplane = uint(d * nb), xs = uint(n), ss = uint(2 * k),
            bxs = uint(k * n), bys = uint(k * d), hasb = 0u)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            let (dr, kk) = (int64(d), int64(k))
            for (s in range(-1, nst)) {
                let (bx, bsl, by, ns) = s < 0 ? (ball_x, ball_sel, ball, int64(nst)) : (bone_x[s], bone_sel[s], bone_y[s], 1l)
                if (fmt == KqFmt.q51) {
                    stamp_run(sq51, pso) {
                        invoke(sq51.enc, enc, mc.buf[bw], 0ul, mc.buf[bs], 0ul, mc.buf[bx], mc.buf[by], 0ul, ka, mc.buf[bsl], dr, kk, ns)
                    }
                } elif (nl) {
                    stamp_run(siq, pso) {
                        invoke(siq.enc, enc, mc.buf[bw], 0ul, mc.buf[bs], 0ul, mc.buf[bx], mc.buf[by], 0ul, ka, mc.buf[bsl], dr, kk, ns)
                    }
                } else {
                    stamp_run(smx, pso) {
                        invoke(smx.enc, enc, mc.buf[bw], 0ul, mc.buf[bs], 0ul, mc.buf[bx], mc.buf[by], 0ul, ka, mc.buf[bsl], mc.buf[bwb], mc.buf[bvt], dr, kk, ns)
                    }
                }
            }
        }
        return if (!ran)
        var inscope one : array<float>
        for (s in range(nst)) {
            var inscope ys <- buf_download(mc.buf[bone_y[s]], k * d, type<float>)
            one |> push_from(ys)
        }
        check_buf(t, "{tag}: the batched streams are the one-stream dispatches'", mc.buf[ball], one, BAR_EXACT, Shape(row_width = d))
    }
}

//! the per-32 fixture's x rows (small ints) and the exact dense product every arm must reproduce bit for bit
def private b32_mm_want(wref : array<float>; kdim, ndim, mp : int) : tuple<xv : array<float>; want : array<float>> {
    var xv : array<float>
    xv |> resize(mp * kdim)
    for (i in range(mp * kdim)) {
        xv[i] = float((i * 5) % 9 - 4)
    }
    var ref <- dense_ref_env(mp, kdim, ndim, xv) $(j; var w) {
        for (c in range(kdim)) {
            w[c] = wref[j * kdim + c]
        }
    }
    delete ref.env
    return <- (xv <- xv, want <- ref.want)
}

//! a per-32 dense tensor twin on the exact fixture, BIT-exact against the CPU product: `form` t / th / th128 / thdb / thdb128;
//! kdim is a multiple of 64 (the twins' chunk), mp of 128 on the tall forms
def private b32_mm_twin_gate(t : T?; var dev, queue; fmt : KqFmt; form : string; kdim, ndim, mp : int) {
    let tag = "dense mul_mm twin {fmt} {form} k={kdim} n={ndim} mp={mp}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kt = kq_mm_form_kernel(fmt, form)
        var pso = mc |> keep_stamp(kt, err)
        return if (!tensor_pso_or_skip(t, tag, pso, dev, err))
        var inscope(p0, p1, wref) <- moe_gemv_planes(fmt, ndim, kdim)
        var inscope w <- b32_mm_want(wref, kdim, ndim, mp)
        var inscope xh <- [for (x in w.xv); float16(x)]
        let bw = mc |> in_plain(p0)
        let bs = mc |> in_plain(p1)
        let bx = form == "t" ? (mc |> in_(w.xv)) : (mc |> in_plain(xh))
        let by = mc |> out_words(mp * ndim, -1000.0)
        let bk = mc |> in_plain([uint(kdim)])
        let bn = mc |> in_plain([uint(ndim)])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            invoke(kt.enc, enc, pso, mc.buf[bs], 0ul, mc.buf[bs], 0ul, mc.buf[bw], 0ul, mc.buf[bx], 0ul, mc.buf[by], 0ul, mc.buf[bk], mc.buf[bn], int64(mp), int64(ndim))
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], w.want, BAR_EXACT, Shape(row_width = ndim))
    }
}

//! a per-32 format's split-K stamp on the exact fixture, BIT-exact against the CPU product: `half` picks thsk over tsk; one
//! split writes y itself, several go through the reduce - the fixture's integer partial sums are exact in any order
[arch(at="../ARCHITECTURE_GPU_PREFILL_GEMM.md#prefill-split-k")]
def private b32_mm_split_gate(t : T?; var dev, queue; fmt : KqFmt; half : bool; kdim, ndim, mp, nsk : int) {
    let tag = "dense mul_mm split {fmt} {half ? "thsk" : "tsk"} k={kdim} n={ndim} mp={mp} nsk={nsk}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kt = mp == 16 ? kq_mm_split16_kernel(fmt, half) : kq_mm_split_kernel(fmt, half)   //! mp = 16: the short window's 16-row stamps
        var pso = mc |> keep_stamp(kt, err)
        return if (!tensor_pso_or_skip(t, tag, pso, dev, err))
        var inscope(p0, p1, wref) <- moe_gemv_planes(fmt, ndim, kdim)
        var inscope w <- b32_mm_want(wref, kdim, ndim, mp)
        var inscope xh <- [for (x in w.xv); float16(x)]
        let bw = mc |> in_plain(p0)
        let bs = mc |> in_plain(p1)
        let bx = half ? (mc |> in_plain(xh)) : (mc |> in_(w.xv))
        var inscope noenv : array<float>
        split_cell(t, mc, tag, mp, kdim, ndim, nsk, false, w.want, noenv, BAR_EXACT) $(enc; bo, bk, bn) {
            invoke(kt.enc, enc, pso, mc.buf[bs], 0ul, mc.buf[bs], 0ul, mc.buf[bw], 0ul, mc.buf[bx], 0ul, bo, 0ul, bk, bn, int64(mp), int64(ndim), int64(nsk))
        }
    }
}

//! a per-32 format's simdgroup base split-K stamp on the exact fixture, BIT-exact against the CPU product through the reduce
[arch(at="../ARCHITECTURE_GPU_PREFILL_GEMM.md#prefill-split-k")]
def private b32_mm_base_split_gate(t : T?; var dev, queue; fmt : KqFmt; kdim, ndim, mp, nsk : int) {
    let tag = "dense base mul_mm split {fmt} k={kdim} n={ndim} mp={mp} nsk={nsk}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = kq_mm_b32_split_stamp(fmt)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope(p0, p1, wref) <- moe_gemv_planes(fmt, ndim, kdim)
        var inscope w <- b32_mm_want(wref, kdim, ndim, mp)
        let bw = mc |> in_plain(p0)
        let bs = mc |> in_plain(p1)
        let bx = mc |> in_(w.xv)
        var inscope noenv : array<float>
        split_cell(t, mc, tag, mp, kdim, ndim, nsk, true, w.want, noenv, BAR_EXACT) $(enc; bo, bk, bn) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bs], 0ul, mc.buf[bw], 0ul, mc.buf[bx], bo, 0ul, bk, bn, int64(mp), int64(ndim), int64(nsk))
            }
        }
    }
}

//! a per-32 dev-W chain: the format's dequant pass into a poison-filled f16 panel, then the shared all-device half GEMM,
//! BIT-exact against the CPU product (the fixture's values are f16-exact)
def private b32_devw_gate(t : T?; var dev, queue; fmt : KqFmt; kdim, ndim, mp : int) {
    let tag = "dense dev-W {fmt} k={kdim} n={ndim} mp={mp}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kd = kq_dq_kernel(fmt)
        let km = kernel_of(@@enc_gemm_hmm_th)
        var dq_pso = mc |> keep_stamp(kd, err)
        var mm_pso = mc |> keep_stamp(km, err)
        return if (!tensor_pso_or_skip(t, tag, mm_pso, dev, err) || !pso_ok(t, tag, dq_pso, err))
        var inscope(p0, p1, wref) <- moe_gemv_planes(fmt, ndim, kdim)
        var inscope w <- b32_mm_want(wref, kdim, ndim, mp)
        var inscope xh <- [for (x in w.xv); float16(x)]
        let bw = mc |> in_plain(p0)
        let bs = mc |> in_plain(p1)
        let bx = mc |> in_plain(xh)
        let bwh = mc |> out_words(ndim * kdim, float16(-100.0))
        let by = mc |> out_words(mp * ndim, -1000.0)
        let bk = mc |> in_plain([uint(kdim)])
        let bn = mc |> in_plain([uint(ndim)])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            invoke(kd.enc, enc, dq_pso, mc.buf[bs], 0ul, mc.buf[bs], 0ul, mc.buf[bw], 0ul, mc.buf[bwh], 0ul, mc.buf[bwh], 0ul, mc.buf[bk], mc.buf[bn], mc.buf[bwh], int64(kdim), int64(ndim))
            invoke(km.enc, enc, mm_pso, mc.buf[bwh], 0ul, mc.buf[bx], 0ul, mc.buf[by], 0ul, mc.buf[bk], mc.buf[bn], int64(mp), int64(ndim))
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], w.want, BAR_EXACT, Shape(row_width = ndim))
    }
}

//! every dense form of one per-32 format: the five twins at a 32-row and a 128-row panel, the split-K pair at one and four
//! splits, the dev-W chain whole and tiled
def private b32_dense_twins(t : T?; var dev, queue; fmt : KqFmt) {
    let k3 = kq_group_elems(fmt) > 64l ? 384 : 192   //! three 64-chunks a row - the odd chunk count - or the three scale groups of a 128-group member
    for (form in ["t", "th", "thdb"]) {
        b32_mm_twin_gate(t, dev, queue, fmt, form, 128, 128, 64)
        b32_mm_twin_gate(t, dev, queue, fmt, form, k3, 64, 32)
    }
    for (form in ["th128", "thdb128"]) {
        b32_mm_twin_gate(t, dev, queue, fmt, form, 128, 128, 128)
        b32_mm_twin_gate(t, dev, queue, fmt, form, k3, 64, 256)
    }
    for (half in [false, true]) {
        b32_mm_split_gate(t, dev, queue, fmt, half, 256, 128, 32, 1)
        b32_mm_split_gate(t, dev, queue, fmt, half, 256, 128, 64, 4)   //! four 64-wide shares, two M tiles
        b32_mm_split_gate(t, dev, queue, fmt, half, 256, 128, 16, 2)   //! the 16-row stamp
    }
    b32_mm_base_split_gate(t, dev, queue, fmt, 256, 128, 64, 4)   //! the simdgroup base tile split four ways
    b32_devw_gate(t, dev, queue, fmt, 128, 128, 64)
    b32_devw_gate(t, dev, queue, fmt, k3, 64, 32)
}

//! The dense per-32 mul_mm (MetalKqMulMmQ51 / MetalKqMulMmIq4nl32) BIT-exact over `mp` x rows of the exact-arithmetic planes
//! (the A tile's f16 values are dyadic and f16-exact, the x rows small ints)
def private b32_mm_gate(t : T?; var dev, queue; fmt : KqFmt; kdim, ndim, mp : int) {
    let tag = "dense mul_mm {fmt} k={kdim} n={ndim} mp={mp}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let s = b32_mm_stamp(fmt)
        var pso = mc |> keep_stamp(s, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope(p0, p1, wref) <- moe_gemv_planes(fmt, ndim, kdim)
        var inscope w <- b32_mm_want(wref, kdim, ndim, mp)
        let bw = mc |> in_plain(p0)
        let bs = mc |> in_plain(p1)
        let bx = mc |> in_(w.xv)
        let by = mc |> out_words(mp * ndim, -1000.0)
        let bk = mc |> in_plain([uint(kdim)])
        let bn = mc |> in_plain([uint(ndim)])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(s, pso) {
                invoke(s.enc, enc, mc.buf[bs], 0ul, mc.buf[bw], 0ul, mc.buf[bx], mc.buf[by], 0ul, mc.buf[bk], mc.buf[bn], int64(mp), int64(ndim))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], w.want, BAR_EXACT, Shape(row_width = ndim))
    }
}

//! the per-32 dense mul_mm base tile of a format
def private b32_mm_stamp(f) => kq_form_ladder(f, "stamp_of", "enc_kq_mm_%_c", "b32")   //! generic, as the gates are: the Apple half alone instantiates it

// Build q51 plane pairs for `rows` rows of n elements: patterned 5-bit quants (position-
// dependent), pow2 f16 d + quarter-value f16 m — every product/sum dyadic, so the CPU float
// reference is BIT-exact under any GPU reduction order.
def private q51_test_planes(rows, n : int; var qp : array<uint8>; var sp : array<uint8>; var wref : array<float>) {
    let nb = n / 32
    let dlut = fixed_array(0.25, 0.5, 1.0, 2.0)
    let mlut = fixed_array(-1.0, 0.5, 1.25, -0.25)
    qp |> resize(rows * nb * 20)
    sp |> resize(rows * nb * 4)
    wref |> resize(rows * n)
    for (b in range(rows * nb)) {
        let d = dlut[(b / 3) % 4]
        let m = mlut[(b * 5 + 1) % 4]
        let dbits = f32_to_f16(d)
        let mbits = f32_to_f16(m)
        sp[b * 4] = uint8(dbits & 0xFF)
        sp[b * 4 + 1] = uint8(dbits >> 8u)
        sp[b * 4 + 2] = uint8(mbits & 0xFF)
        sp[b * 4 + 3] = uint8(mbits >> 8u)
        var qh = 0u
        for (i in range(32)) {
            let q = (b * 11 + i * 7 + i / 3) % 32
            wref[b * 32 + i] = d * float(q) + m
            if ((q & 16) != 0) {
                qh |= 1u << uint(i)
            }
            if (i < 16) {
                qp[b * 20 + i] = uint8(q & 15)
            } else {
                qp[b * 20 + i - 16] = uint8(uint(qp[b * 20 + i - 16]) | (uint(q & 15) << 4u))
            }
        }
        for (i in range(4)) {
            qp[b * 20 + 16 + i] = uint8(qh >> uint(i * 8))
        }
    }
}

//! Build q5032 plane pairs for `rows` rows of n elements: q51's quant form (patterned 5-bit codes, every one of the 32 reached)
//! under a pow2 f16 d - d * (q - 16) is f16-exact, so the CPU float reference is BIT-exact under any GPU reduction order.
def private q5032_test_planes(rows, n : int; var qp : array<uint8>; var sp : array<uint8>; var wref : array<float>) {
    let nb = n / 32
    let qb = int(Q5032_QB)
    let sb = int(Q5032_SB)
    let dlut = fixed_array(0.25, 0.5, 1.0, 2.0)
    qp |> resize(rows * nb * qb)
    sp |> resize(rows * nb * sb)
    wref |> resize(rows * n)
    for (b in range(rows * nb)) {
        let d = dlut[(b / 3) % 4]
        let dbits = f32_to_f16(d)
        sp[b * sb] = uint8(dbits & 0xFF)
        sp[b * sb + 1] = uint8(dbits >> 8u)
        var qh = 0u
        for (i in range(32)) {
            let q = (b * 11 + i * 7 + i / 3) % 32
            wref[b * 32 + i] = d * float(q - 16)
            if ((q & 16) != 0) {
                qh |= 1u << uint(i)
            }
            if (i < 16) {
                qp[b * qb + i] = uint8(q & 15)
            } else {
                qp[b * qb + i - 16] = uint8(uint(qp[b * qb + i - 16]) | (uint(q & 15) << 4u))
            }
        }
        for (i in range(4)) {
            qp[b * qb + 16 + i] = uint8(qh >> uint(i * 8))
        }
    }
}

//! the affine fixture's weights are the format's: every row of `mlx_test_planes` bit for bit the engine's own block dequant;
//! `rows`, `n` untyped: the planes helpers sit behind the optional das_metal require
def private mlx_fixture_gate(t : T?; fmt : KqFmt; rows, n) {
    var inscope(qp, sp, wref) <- moe_gemv_planes(fmt, rows, n)
    var inscope got : array<float>
    got |> resize(rows * n)
    for (b in range(rows * n / 32)) {
        dequant_b32_plane_block(fmt, qp, sp, int64(b), got, int64(b * 32))
    }
    var miss = 0
    for (a, w in got, wref) {
        miss += a == w ? 0 : 1
    }
    t |> equal(miss, 0, "{fmt} fixture: every weight the engine's dequant of the planes")
}

//! The hyper-connection mixer's staged chain over affine planes - the grouped norm, the inject router, the down site, silu(lo / hc),
//! the up site, the gated stream mean - at Flash-Next's shape (4 streams of 2560, low rank 320), its two sites the stamps the staged
//! chain picks (`hc_mix_rows`; one row of an affine pair takes the fused pair, `gemv_hcn_aff_gate`): one row the down's K-split
//! GEMV and the up's wide one, two to four rows the small-batch
//! stamps (the down's K split). Against a double reference over the planes' own weights at the shared 1e-4 bar of the row's
//! magnitude; the planes' pow2 rescale keeps the gates off the sigmoid's saturation, which the cell checks before it compares
def private hc_mix_aff_gate(t : T?; var dev, queue; fdown, fup : KqFmt; nrows : int) {
    let dim = 2560
    let hc = 4
    let lr = 320
    let hcd = dim * hc
    let tag = "hc mixer staged {fdown}/{fup} nrows={nrows}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let w = nrows <= 2 ? 2 : 4
        let sgd = b32_gemv_stamp(fdown, true)
        let sgu = b32_gemv_w_stamp(fup)
        let smd = b32_mvb_stamp(fdown, w, true)
        let smu = b32_mvb_stamp(fup, w, false)
        let snorm = stamp_of(@@enc_hc_norm)
        let srt = stamp_of(@@enc_moe_router)
        let slo = stamp_of(@@enc_hc_lo)
        let smix = stamp_of(@@enc_hc_mix)
        var pgd = mc |> keep_stamp(sgd, err)
        var pgu = mc |> keep_stamp(sgu, err)
        var pmd = mc |> keep_stamp(smd, err)
        var pmu = mc |> keep_stamp(smu, err)
        var pnorm = mc |> keep_stamp(snorm, err)
        var prt = mc |> keep_stamp(srt, err)
        var plo = mc |> keep_stamp(slo, err)
        var pmix = mc |> keep_stamp(smix, err)
        return if ((!pso_ok(t, tag, pgd, err) || !pso_ok(t, tag, pgu, err) || !pso_ok(t, tag, pmd, err) || !pso_ok(t, tag, pmu, err))
            || (!pso_ok(t, tag, pnorm, err) || !pso_ok(t, tag, prt, err) || !pso_ok(t, tag, plo, err) || !pso_ok(t, tag, pmix, err)))
        let mix8 = nrows >= 5   //! five to eight rows: the eight-row mixer's four dispatches, the engine's pick on a scatter site
        let kpr = kernel_of(@@enc_hc_prep8_c)
        let kfn = kernel_of(@@enc_hc_fin8_c)
        let kd6 = kernel_of(@@enc_rows8_mlx6b_hc_c)
        let kd8 = kernel_of(@@enc_rows8_mlx8b_hc_c)
        let ku6 = kernel_of(@@enc_rows8_mlx6b_hcmix_c)
        let ku8 = kernel_of(@@enc_rows8_mlx8b_hcmix_c)
        var ppr = mc |> keep_stamp(kpr, err)
        var pfn = mc |> keep_stamp(kfn, err)
        var pd6 = mc |> keep_stamp(kd6, err)
        var pd8 = mc |> keep_stamp(kd8, err)
        var pu6 = mc |> keep_stamp(ku6, err)
        var pu8 = mc |> keep_stamp(ku8, err)
        if (mix8) {
            return if (!tensor_pso_or_skip(t, tag, pd6, dev, err))
            if (!rows8_probe_ok(t, mc, err)) {
                t |> skip("{tag}: the matrix unit's cooperative layout is not the rows8 kernels' on this box - the engine keeps the form off")
                return
            }
            return if (!pso_ok(t, tag, ppr, err) || !pso_ok(t, tag, pfn, err) || !pso_ok(t, tag, pd8, err) || !pso_ok(t, tag, pu6, err) || !pso_ok(t, tag, pu8, err))
        }
        var inscope res <- [for (i in range(nrows * hcd)); 0.23 * float((i * 7 + i / 97) % 41) - 4.1 + 0.3 * float(i / hcd)]
        var inscope wn <- [for (i in range(hcd)); 0.6 + 0.03 * float(i % 13) + 0.1 * float(i / dim)]
        var inscope wi <- [for (i in range(hc * hcd)); 0.004 * float((i * 3) % 19 - 9)]
        var inscope dq, ds, uq, us : array<uint8>
        var inscope dref, uref : array<float>
        mlx_test_planes(fdown, lr, hcd, dq, ds, dref)
        mlx_test_planes(fup, hcd, lr, uq, us, uref)
        // the double reference: the grouped norm (the engine's float rmsnorm), then the two sites and the landing in double
        var inscope xn, want, wantj : array<float>
        xn |> resize(nrows * hcd)
        want |> resize(nrows * dim)
        wantj |> resize(nrows * hc)
        for (r in range(nrows)) {
            unsafe {
                for (c in range(hc)) {
                    let o = r * hcd + c * dim
                    rmsnorm(addr(xn[o]), addr<float const?>(res[o]), addr<float const?>(wn[c * dim]), int64(dim), EPS)
                }
            }
        }
        // the planes' pow2 rescale off row 0: the down's largest lo / hc near 2, then the up's largest gate near 2
        var lmax = 0.0lf
        var los0 : array<double>
        los0 |> resize(lr)
        for (j in range(lr)) {
            var s = 0.0lf
            for (k in range(hcd)) {
                s += double(dref[j * hcd + k]) * double(xn[k])
            }
            los0[j] = s / double(hc)
            lmax = max(lmax, abs(los0[j]))
        }
        let fd = exp2(floor(log2(2.0 / float(lmax))))
        var gmax = 0.0lf
        for (i in range(hcd)) {
            var s = 0.0lf
            for (j in range(lr)) {
                s += double(uref[i * lr + j]) * silu_d(los0[j] * double(fd))
            }
            gmax = max(gmax, abs(s))
        }
        let fu = exp2(floor(log2(2.0 / float(gmax))))
        delete los0
        mlx_bf16_scale_planes(ds, dref, fd)
        mlx_bf16_scale_planes(us, uref, fu)
        var live = 0
        for (r in range(nrows)) {
            var los : array<double>
            los |> resize(lr)
            for (j in range(lr)) {
                var s = 0.0lf
                for (k in range(hcd)) {
                    s += double(dref[j * hcd + k]) * double(xn[r * hcd + k])
                }
                los[j] = silu_d(s / double(hc))
            }
            for (c in range(hc)) {
                var s = 0.0lf
                for (k in range(hcd)) {
                    s += double(wi[c * hcd + k]) * double(xn[r * hcd + k])
                }
                wantj[r * hc + c] = float(s)
            }
            var gate : array<double>
            gate |> resize(hcd)
            for (i in range(hcd)) {
                var s = 0.0lf
                for (j in range(lr)) {
                    s += double(uref[i * lr + j]) * los[j]
                }
                gate[i] = s
                live += abs(s) < 4.0lf ? 1 : 0
            }
            for (i in range(dim)) {
                var s = 0.0lf
                for (c in range(hc)) {
                    s += double(xn[r * hcd + c * dim + i]) * sigmoid_d(gate[c * dim + i])
                }
                want[r * dim + i] = float(s / double(hc))
            }
            delete los
            delete gate
        }
        t |> success(live * 2 > nrows * hcd, "{tag}: {live} of {nrows * hcd} gates under |4| - the planes' scales keep the sigmoid off saturation")
        let bres = mc |> in_(res)
        let bwn = mc |> in_(wn)
        let bwi = mc |> in_(wi)
        let bdq = mc |> in_plain(dq)
        let bds = mc |> in_plain(ds)
        let buq = mc |> in_plain(uq)
        let bus = mc |> in_plain(us)
        let bu_hcd = mc |> in_plain([uint(hcd)])
        let bu_lr = mc |> in_plain([uint(lr)])
        let bu_hc = mc |> in_plain([uint(hc)])
        let bu_tot = mc |> in_plain([uint(nrows * lr)])
        let brb = mc |> in_([0.0])
        let bxn = mc |> out_words(nrows * hcd, -1000.0)
        let binj = mc |> out_words(nrows * hc, -1000.0)
        let blo = mc |> out_words(nrows * lr, -1000.0)
        let bgate = mc |> out_words(nrows * hcd, -1000.0)
        let by = mc |> out_words(nrows * dim, -1000.0)
        var nka = GkHcNormArgs(dim = uint(dim), hc = uint(hc), woff = 0u, row0 = 0u, eps = EPS)
        var rka = moe_router_args(int64(hc), int64(hcd), int64(nrows))
        var mka = GkHcMixArgs(dim = uint(dim), hc = uint(hc), rows = uint(nrows))
        var mvd = KqMvArgs(ndim = uint(hcd), ddim = uint(lr), ys = uint(lr), nr = uint(nrows))
        var mvu = KqMvArgs(ndim = uint(lr), ddim = uint(hcd), ys = uint(hcd), nr = uint(nrows))
        let gcols = int64((nrows + w - 1) / w)
        let nan = uint_bits_to_float(0x7FC00000u)
        let fxt = mc |> out_words(8 * hcd, float16(nan))
        let fxs = mc |> out_words(hcd / 32 * 8, nan)
        let finv = mc |> out_words(8 * hc, nan)
        let fip = mc |> out_words(hc * 8 * hc, nan)
        let fpart = mc |> out_words(hc * 8 * lr, nan)
        let fxt2 = mc |> out_words(8 * lr, float16(nan))
        let fxs2 = mc |> out_words(lr / 32 * 8, nan)
        let bu_kseg = mc |> in_plain([uint(dim / 64)])
        let bu_t1 = mc |> in_plain([1u])
        var ka = Rows8HcMix(dim = uint(dim), hc = uint(hc), lr = uint(lr), rows = uint(nrows), eps = EPS)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            if (mix8) {
                invoke(kpr.enc, enc, ppr, mc.buf[bres], mc.buf[bwn], mc.buf[bwi], mc.buf[fxt], mc.buf[fxs], mc.buf[finv], mc.buf[fip], ka, int64(hc), int64(nrows))
                if (fdown == KqFmt.mlx6b) {
                    invoke(kd6.enc, enc, pd6, mc.buf[bds], 0ul, mc.buf[bdq], 0ul, mc.buf[fxt], mc.buf[fpart], 0ul, mc.buf[fxs], mc.buf[bu_hcd], mc.buf[bu_lr], mc.buf[bu_kseg], mc.buf[bu_t1],
                        int64(lr), int64(hc * 8 * lr), int64(hc))
                } else {
                    invoke(kd8.enc, enc, pd8, mc.buf[bds], 0ul, mc.buf[bdq], 0ul, mc.buf[fxt], mc.buf[fpart], 0ul, mc.buf[fxs], mc.buf[bu_hcd], mc.buf[bu_lr], mc.buf[bu_kseg], mc.buf[bu_t1],
                        int64(lr), int64(hc * 8 * lr), int64(hc))
                }
                invoke(kfn.enc, enc, pfn, mc.buf[fpart], mc.buf[fip], mc.buf[binj], mc.buf[fxt2], mc.buf[fxs2], ka, int64(lr / 32))
                if (fup == KqFmt.mlx6b) {
                    invoke(ku6.enc, enc, pu6, mc.buf[bus], 0ul, mc.buf[buq], 0ul, mc.buf[fxt2], mc.buf[by], 0ul, mc.buf[fxs2], mc.buf[bu_lr], mc.buf[bu_lr],
                        mc.buf[bres], mc.buf[bwn], mc.buf[finv], ka, mc.buf[bu_t1], int64(dim), int64(nrows * dim))
                } else {
                    invoke(ku8.enc, enc, pu8, mc.buf[bus], 0ul, mc.buf[buq], 0ul, mc.buf[fxt2], mc.buf[by], 0ul, mc.buf[fxs2], mc.buf[bu_lr], mc.buf[bu_lr],
                        mc.buf[bres], mc.buf[bwn], mc.buf[finv], ka, mc.buf[bu_t1], int64(dim), int64(nrows * dim))
                }
                return
            }
            stamp_run(snorm, pnorm) {
                invoke(snorm.enc, enc, mc.buf[bres], mc.buf[bxn], mc.buf[bwn], nka, int64(nrows * hc))
            }
            stamp_run(srt, prt) {
                invoke(srt.enc, enc, mc.buf[bwi], mc.buf[bxn], mc.buf[binj], mc.buf[brb], rka, int64(hc), int64(nrows))
            }
            if (nrows == 1) {
                stamp_run(sgd, pgd) {
                    invoke(sgd.enc, enc, mc.buf[bdq], 0ul, mc.buf[bds], 0ul, mc.buf[bxn], 0ul, mc.buf[blo], 0ul, mc.buf[bu_hcd], mc.buf[bu_lr], int64(lr), int64(hcd))
                }
            } else {
                stamp_run(smd, pmd) {
                    invoke(smd.enc, enc, mc.buf[bdq], 0ul, mc.buf[bds], 0ul, mc.buf[bxn], 0ul, mc.buf[blo], 0ul, mc.buf[bu_hcd], mc.buf[bu_lr], mvd, int64(lr), gcols)
                }
            }
            stamp_run(slo, plo) {
                invoke(slo.enc, enc, mc.buf[blo], 0ul, mc.buf[bu_tot], mc.buf[bu_hc], int64(nrows * lr))
            }
            if (nrows == 1) {
                stamp_run(sgu, pgu) {
                    invoke(sgu.enc, enc, mc.buf[buq], 0ul, mc.buf[bus], 0ul, mc.buf[blo], 0ul, mc.buf[bgate], 0ul, mc.buf[bu_lr], mc.buf[bu_hcd], int64(hcd), int64(lr))
                }
            } else {
                stamp_run(smu, pmu) {
                    invoke(smu.enc, enc, mc.buf[buq], 0ul, mc.buf[bus], 0ul, mc.buf[blo], 0ul, mc.buf[bgate], 0ul, mc.buf[bu_lr], mc.buf[bu_hcd], mvu, int64(hcd), gcols)
                }
            }
            stamp_run(smix, pmix) {
                invoke(smix.enc, enc, mc.buf[bxn], mc.buf[bgate], mc.buf[by], mka, int64(nrows * dim))
            }
        }
        return if (!ran)
        var m = 0.0
        for (v in want) {
            m = max(m, abs(v))
        }
        var mj = 0.0
        for (v in wantj) {
            mj = max(mj, abs(v))
        }
        var inscope got <- buf_download(mc.buf[by], nrows * dim, type<float>)
        var dmax = 0.0
        for (a, b in got, want) {
            dmax = max(dmax, nan_wide_diff(a, b))
        }
        to_log(LOG_INFO, "{tag}: max |device - reference| {dmax} against the row magnitude {m} ({dmax / m}), {live} of {nrows * hcd} gates under |4|\n")
        check_buf(t, "{tag} xb", mc.buf[by], want, Bar(rel = 1e-4, abs_floor = 1e-4 * m), Shape(row_width = dim))
        check_buf(t, "{tag} inj", mc.buf[binj], wantj, Bar(rel = 1e-4, abs_floor = 1e-4 * mj), FLAT_SHAPE)
    }
}

//! The n-gram side input's projection over an affine plane at Flash-Next's shapes (K 2560; the key's 10240 rows, the value's
//! 2560): the engine's one-row pick (`b32_gemv_form` - the wide stamp past 512 rows) and its small-batch stamp against a double
//! dot over the planes' own weights at the 2e-4 envelope bar
def private ple_proj_aff_gate(t : T?; var dev, queue; fmt : KqFmt; rows, nrows : int) {
    let n = 2560
    let tag = "n-gram projection {fmt} n={n} rows={rows} nrows={nrows}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let w = nrows <= 2 ? 2 : (nrows <= 4 ? 4 : 8)
        let sg = b32_gemv_w_stamp(fmt)
        let sm = b32_mvb_stamp(fmt, w, false)
        var pg = mc |> keep_stamp(sg, err)
        var pm = mc |> keep_stamp(sm, err)
        return if (!pso_ok(t, tag, pg, err) || !pso_ok(t, tag, pm, err))
        var inscope(p0, p1, wref) <- moe_gemv_planes(fmt, rows, n)
        var inscope xv <- b32_off_lattice_x(nrows * n)
        var inscope ref <- dense_ref_env(nrows, n, rows, xv) $(r; var wrow) {
            for (c in range(n)) {
                wrow[c] = wref[r * n + c]
            }
        }
        let bw = mc |> in_plain(p0)
        let bs = mc |> in_plain(p1)
        let bx = mc |> in_(xv)
        let by = mc |> out_words(nrows * rows, -1000.0)
        let bn = mc |> in_plain([uint(n)])
        let bd = mc |> in_plain([uint(rows)])
        var mv = KqMvArgs(ndim = uint(n), ddim = uint(rows), ys = uint(rows), nr = uint(nrows))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            if (nrows == 1) {
                stamp_run(sg, pg) {
                    invoke(sg.enc, enc, mc.buf[bw], 0ul, mc.buf[bs], 0ul, mc.buf[bx], 0ul, mc.buf[by], 0ul, mc.buf[bn], mc.buf[bd], int64(rows), int64(n))
                }
            } else {
                stamp_run(sm, pm) {
                    invoke(sm.enc, enc, mc.buf[bw], 0ul, mc.buf[bs], 0ul, mc.buf[bx], 0ul, mc.buf[by], 0ul, mc.buf[bn], mc.buf[bd], mv, int64(rows), int64((nrows + w - 1) / w))
                }
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], ref.want, env_bar(2e-4, ref.env), Shape(row_width = rows), ref.env)
    }
}

//! one per-32 format's expert mul_mm kernels: the simdgroup base and the four tensor twins
def private b32_mm_kernels(f) {   //! generic, as the gates are: the Apple half alone instantiates it
    if (!kq_dense_b32(f) || f == KqFmt.mlx6b) {
        panic("b32_mm_kernels: {f} is not a per-32 expert mul_mm format")
    }
    return (base = kq_form_ladder(f, "kernel_of", "pf_enc_moe_mm_%_c", "b32"), t = kq_form_ladder(f, "kernel_of", "pf_enc_moe_mm_%_t_c", "b32"),
        th = kq_form_ladder(f, "kernel_of", "pf_enc_moe_mm_%_th_c", "b32"), th128 = kq_form_ladder(f, "kernel_of", "pf_enc_moe_mm_%_th128_c", "b32"),
        thr = kq_form_ladder(f, "kernel_of", "pf_enc_moe_mm_%_thr_c", "b32"))
}

// The gathered per-32 mul_mm (q51, iq4nl32): ne experts with padded-CSR row runs (gather = 0
// bucket-rows mode); exact-arithmetic planes (the A tile's f16 values are dyadic and f16-exact:
// d*q + m <= 63.25 on q51, d*LUT[q] <= 254 on iq4nl32), int x rows — every simdgroup accumulate
// is exact, so the whole padded y compares BIT-exact.
//! device-free: the dev-W knee arithmetic (the pick the board's deep-dense cells ride).
//! Expectations hold at the DEVW_SMALL_PANEL default (32 MiB) - no sidecar loads here
[test(description = "At the default small-panel knee devw_tile_pick returns the pinned dev-W tile count (whole, 16, 10, or decline) per panel shape, row floor and slow-fallback class, and devw_scratch_floor returns 64, 384 or 2048 rows")]
def test_devw_tile_pick(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let cap = 16ul * 1024ul * 1024ul * 1024ul
        // small panel (16 MiB, narrow N) serves whole
        t |> equal(devw_tile_pick(256l, 4096l, 2048l, false, cap), 1l)
        // deep-dense up/gate (320 MiB, d/64 = 512): first divisor tile under the small knee is
        // 16 - unreachable under a 2..8 cap
        t |> equal(devw_tile_pick(2048l, 32768l, 5120l, false, cap), 16l)
        // deep-dense down (long-K, d/64 = 80): tc = 10, and rows below the long-K floor decline
        t |> equal(devw_tile_pick(2048l, 5120l, 32768l, false, cap), 10l)
        t |> equal(devw_tile_pick(512l, 5120l, 32768l, false, cap), 0l)
        // over-knee under the tiled-rows floor: no form serves - unless the slow-fallback class
        // lowers the floor to the wide-N one
        t |> equal(devw_tile_pick(512l, 32768l, 5120l, false, cap), 0l)
        t |> equal(devw_tile_pick(512l, 32768l, 5120l, true, cap), 16l)
        // mid panel (40 MiB) needs the big-rows floor
        t |> equal(devw_tile_pick(2048l, 4096l, 5120l, false, cap), 1l)
        t |> equal(devw_tile_pick(1024l, 4096l, 5120l, false, cap), 0l)
        // a wide small panel (32 MiB, N 8192) serves whole from the wide-N floor (64 rows), not under it
        t |> equal(devw_tile_pick(128l, 8192l, 2048l, false, cap), 1l)
        t |> equal(devw_tile_pick(32l, 8192l, 2048l, false, cap), 0l)
        // the scratch floors: 64 rows where no tensor form is crowned, else the crowned twin's band's top
        t |> equal(devw_scratch_floor(false, false), 64l)
        t |> equal(devw_scratch_floor(true, false), 64l)
        t |> equal(devw_scratch_floor(false, true), 384l)
        t |> equal(devw_scratch_floor(true, true), 2048l)
    } else {
        t |> skip("das_metal is not built on this platform; the knee predicate is not compiled")
    }
}

//! device-free: the dense tall-kq pick - the byte knee, the 128-row floor, and the
//! set_metal_prefill_tall A/B seat (the seat clause is what the override contract pins)
[test(description = "tallkq_pick takes the tall kq form only for an over-knee panel of at least 128 rows with the set_metal_prefill_tall seat on, declining under the byte knee, under the row floor, or with the seat off")]
def test_tallkq_pick(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        t |> success(tallkq_pick(512l, 16384l, 4096l, true), "over-knee tall panel takes")
        t |> success(!tallkq_pick(512l, 16384l, 4096l, false), "set_metal_prefill_tall(false) pins the tall form off")
        t |> success(!tallkq_pick(96l, 16384l, 4096l, true), "under the 128-row floor declines")
        t |> success(!tallkq_pick(512l, 4096l, 4096l, true), "under the byte knee declines")
    } else {
        t |> skip("das_metal is not built on this platform; the knee predicate is not compiled")
    }
}

//! device-free: the window's pre-step projection pick - the bf16 tile at a dim of whole 32-element chunks and layers x ple of
//! whole 64-row tiles, the position-blocked GEMV off either grid, the f32 rows on their own form (`pf_ple_proj_form`)
[test(description = "The PLE window projection takes the bf16 tile only at a dim of whole 32-element chunks and layers x ple of whole 64-row tiles, else the bf16 GEMV, while f32 PLE rows ride their own form (pf_bf16_tile_ok, pf_ple_proj_form)")]
def test_pf_bf16_tile_pick(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        t |> success(pf_bf16_tile_ok(1536l, 35l * 256l), "the E2B's projection takes the tile")
        t |> success(!pf_bf16_tile_ok(1537l, 35l * 256l), "an odd dim rides the GEMV")
        t |> success(!pf_bf16_tile_ok(1552l, 35l * 256l), "... and an even one off the 32-element chunk")
        t |> success(!pf_bf16_tile_ok(1536l, 35l * 48l), "layers x ple off the 64-row tile rides the GEMV")
        var m = Model()
        m.config.n_layers = 35l
        m.config.n_embd_per_layer = 256l
        m.config.dim = 1536l
        m.ple_model_bf16 = true
        t |> equal(pf_ple_proj_form(m), PfPleProjForm.bf16_tile, "the window projects the E2B's bf16 rows on the tile")
        m.config.dim = 1537l
        t |> equal(pf_ple_proj_form(m), PfPleProjForm.bf16_gemv, "an odd dim's window projects on the bf16 GEMV")
        m.config.dim = 1536l
        m.config.n_embd_per_layer = 48l
        t |> equal(pf_ple_proj_form(m), PfPleProjForm.bf16_gemv, "... and layers x ple off the tile's rows")
        m.ple_model_bf16 = false
        t |> equal(pf_ple_proj_form(m), PfPleProjForm.f32_rows, "the f32 rows ride their own form")
    } else {
        t |> skip("das_metal is not built on this platform; the tile predicate is not compiled")
    }
}


def private moe_mulmm_b32_gate(t : T?; var dev, queue; fmt : KqFmt; kdim, ndim : int; counts : array<int>) {
    let tag = "moe {fmt} mulmm"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let ks = b32_mm_kernels(fmt)
        var pso = mc |> keep_stamp(ks.base, err)
        return if (!pso_ok(t, tag, pso, err))
        let ne = length(counts)
        let nb = kdim / 32
        var inscope planes <- moe_gemv_planes(fmt, ne * ndim, kdim)
        var inscope csr <- padded_bases(counts)
        let pad = csr.pad
        var inscope xv : array<float>
        xv |> resize(pad * kdim)
        for (i in range(pad * kdim)) {
            xv[i] = float((i * 5) % 9 - 4)
        }
        // padded tail rows are computed from their (defined) x rows too — want covers the WHOLE buffer
        var inscope want : array<float>
        want |> resize(pad * ndim)
        for (e in range(ne)) {
            let rows = (counts[e] + 31) / 32 * 32
            for (r in range(rows)) {
                let row = int(csr.base[e]) + r
                for (col in range(ndim)) {
                    var acc = 0.0
                    for (c in range(kdim)) {
                        acc += planes.wref[(e * ndim + col) * kdim + c] * xv[row * kdim + c]
                    }
                    want[row * ndim + col] = acc
                }
            }
        }
        let bw = mc |> in_plain(planes.p0)
        let bs = mc |> in_plain(planes.p1)
        let bx = mc |> in_(xv)
        let by = mc |> out_words(pad * ndim, -1000.0)
        let bcnt = mc |> in_plain(csr.cnt)
        let bbase = mc |> in_plain(csr.base)
        let bbkt = mc |> in_plain([0u])   // gather = 0: bkt unread — a 4B stand-in satisfies the binding
        var ka = MoeMmArgs(kdim = uint(kdim), ndim = uint(ndim), eplane = uint(ndim * nb),
            nk = 1u, gather = 0u, hasb = 0u)
        let ran = mc |> cell_record(t, "{tag} kdim={kdim} ndim={ndim} ne={ne} pad={pad}") $(enc : MetalComputeEncoder?) {
            invoke(ks.base.enc, enc, pso, mc.buf[bs], 0ul, mc.buf[bw], 0ul, mc.buf[bx], mc.buf[by], ka, mc.buf[bcnt], mc.buf[bbase], mc.buf[bbkt], int64(ndim), int64(pad), int64(ne))
        }
        if (ran) {
            check_buf(t, tag, mc.buf[by], want, BAR_EXACT, Shape(row_width = ndim))
        }
        // the contiguous tensor twin (TH stamp over an f16 X): same exact-arithmetic oracle —
        // pow2 d / quarter m / int x all stage to f16 losslessly, so the twin is BIT-exact too.
        // The leg keys on the ENGINE's own pick predicate: weakening b32_twin_fits dispatches
        // the twin on the kdim=96 fixture, whose 64-deep K walk reads off the plane and mismatches.
        return if (!b32_twin_fits(uint(kdim)))
        var terr : string
        var tw_pso = mc |> keep_stamp(ks.th, terr)
        return if (!tensor_pso_or_skip(t, "{tag} twin", tw_pso, dev, terr))
        //! the tensor twins run the adaptive op: the rows past its height in a short tile keep each leg's sentinel
        var inscope none_env : array<float>
        var inscope want_t := want
        adapt_pad_rows(csr.cnt, csr.base, ndim, -500.0, want_t, none_env)
        var inscope want_f := want
        adapt_pad_rows(csr.cnt, csr.base, ndim, -600.0, want_f, none_env)
        var inscope want_p := want
        adapt_pad_rows(csr.cnt, csr.base, ndim, -700.0, want_p, none_env)
        let bxh = mc |> in_plain([for (v in xv); float16(v)])
        let by_t = mc |> out_words(pad * ndim, -500.0)
        //! the split twins bind the dense split layout: the plane pair at slots 0..2, the dim uniforms, the bucket counts and
        //! bases, their grid the whole-tile count of the fullest expert
        let bk = mc |> in_plain([uint(kdim)])
        let bn = mc |> in_plain([uint(ndim)])
        let bg0 = mc |> in_plain([0u])   //! the gated store off: its gate and half planes bound unread (the y plane, the X halves)
        var maxce = 0
        for (c in csr.cnt) {
            maxce = max(maxce, int(c))
        }
        let tiles = int64((maxce + 31) / 32)
        let rant = mc |> cell_record(t, "{tag} twin") $(enc : MetalComputeEncoder?) {
            invoke(ks.th.enc, enc, tw_pso, mc.buf[bs], 0ul, mc.buf[bs], 0ul, mc.buf[bw], 0ul, mc.buf[bxh], 0ul, mc.buf[by_t], 0ul, mc.buf[bk], mc.buf[bn], mc.buf[bcnt], mc.buf[bbase],
                mc.buf[by_t], mc.buf[bxh], mc.buf[bg0], int64(pad), int64(ndim), int64(ne), tiles)
        }
        if (rant) {
            check_buf(t, "{tag} twin", mc.buf[by_t], want_t, BAR_EXACT, Shape(row_width = ndim))
        }
        // the float-X T stamp (the bxh == null pick arm): stages raw f32 rows to the same
        // f16 tiles, so the int-valued fixtures stay bit-exact through it too
        var tf_pso = mc |> keep_stamp(ks.t, terr)
        if (pso_ok(t, "{tag} T stamp", tf_pso, terr)) {
            let by_f = mc |> out_words(pad * ndim, -600.0)
            let ranf = mc |> cell_record(t, "{tag} T stamp") $(enc : MetalComputeEncoder?) {
                invoke(ks.t.enc, enc, tf_pso, mc.buf[bs], 0ul, mc.buf[bs], 0ul, mc.buf[bw], 0ul, mc.buf[bx], 0ul, mc.buf[by_f], 0ul, mc.buf[bk], mc.buf[bn], mc.buf[bcnt], mc.buf[bbase],
                    mc.buf[by_f], mc.buf[bxh], mc.buf[bg0], int64(pad), int64(ndim), int64(ne), tiles)
            }
            if (ranf) {
                check_buf(t, "{tag} T stamp", mc.buf[by_f], want_f, BAR_EXACT, Shape(row_width = ndim))
            }
        }
        // the tall pair: 128-floor stamp + remainder stamp over the same fixtures — the
        // toolchain is proven (tw_pso compiled), so a pair PSO that fails to compile is a RED
        var tl_pso = mc |> keep_stamp(ks.th128, terr)
        var rm_pso = mc |> keep_stamp(ks.thr, terr)
        t |> success(tl_pso != null && rm_pso != null, "{tag} tall pair: pipeline: {terr}")
        return if (tl_pso == null || rm_pso == null || maxce < 128)   //! the tall pair serves an expert of whole 128-row tiles; a shorter run takes the 32-row twin
        let by_p = mc |> out_words(pad * ndim, -700.0)
        let ranp = mc |> cell_record(t, "{tag} tall pair") $(enc : MetalComputeEncoder?) {
            invoke(ks.th128.enc, enc, tl_pso, mc.buf[bs], 0ul, mc.buf[bs], 0ul, mc.buf[bw], 0ul, mc.buf[bxh], 0ul, mc.buf[by_p], 0ul, mc.buf[bk], mc.buf[bn], mc.buf[bcnt], mc.buf[bbase],
                mc.buf[by_p], mc.buf[bxh], mc.buf[bg0], int64(pad), int64(ndim), int64(ne), int64(maxce / 128))
            invoke(ks.thr.enc, enc, rm_pso, mc.buf[bs], 0ul, mc.buf[bs], 0ul, mc.buf[bw], 0ul, mc.buf[bxh], 0ul, mc.buf[by_p], 0ul, mc.buf[bk], mc.buf[bn], mc.buf[bcnt], mc.buf[bbase],
                mc.buf[by_p], mc.buf[bxh], mc.buf[bg0], int64(pad), int64(ndim), int64(ne), 4l)
        }
        if (ranp) {
            check_buf(t, "{tag} tall pair", mc.buf[by_p], want_p, BAR_EXACT, Shape(row_width = ndim))
        }
    }
}

//! the tall pair's three stamps of a split-format expert twin: the 128-row stamp, the THR remainder, the wide one
def private moe_rem_stamps(f) {   //! generic, as the gates are: the Apple half alone instantiates it
    return (th128 = kq_form_ladder(f, "kernel_of", "pf_enc_moe_mm_%_th128_c", "moe_split"), thr = kq_form_ladder(f, "kernel_of", "pf_enc_moe_mm_%_thr_c", "moe_split"),
        thw = kq_form_ladder(f, "kernel_of", "pf_enc_moe_mm_%_thw_c", "moe_split"))
}

//! a split twin's expert planes over `rows` weight rows `kdim` wide: the quants, the scales, and the d tail's byte offset
def private rem_planes(fmt : KqFmt; rows, kdim) : tuple<q : array<uint8>; s : array<uint8>; doff : uint64> {   //! `rows`, `kdim` untyped: moe_gemv_planes sits behind the optional das_metal require
    if (kq_dense_b32(fmt)) {
        var inscope pl <- moe_gemv_planes(fmt, rows, kdim)
        return <- (q <- pl.p0, s <- pl.p1, doff = 0ul)
    }
    let id = kq_schema_id(fmt)
    let nsb = rows * (kdim / 256)
    var q, s : array<uint8>
    kq_fill_planes(id, nsb, q, s)
    return <- (q <- q, s <- s, doff = kq_split_doff(id, nsb))
}

//! the rows of expert `e` whose bits differ between two runs' f32 planes `a` and `b`, row `r` of `a` against row `r + shift`
//! of `b`, over the live rows `r0` to `r1` (each row `ndim` words)
def private rem_rows_apart(a, b : array<uint>; base, r0, r1, shift, ndim : int) : int {
    var apart = 0
    for (r in range(r0, r1)) {
        var same = true
        for (c in range(ndim)) {
            same = same && a[(base + r) * ndim + c] == b[(base + r + shift) * ndim + c]
        }
        apart += same ? 0 : 1
    }
    return apart
}

//! The routed remainder's wide stamp (THW) against the THR stamp it replaces, each behind the same 128-row stamp, over a
//! split-format expert stack: the f32 rows (the down site's plain store) and the gated store's halves (the up site's)
//! bit for bit on every live row; the control is the wide run's remainder rows against THR's one row on, which differ on every expert holding two
[arch(at="../ARCHITECTURE_GPU_PREFILL_MOE.md#prefill-moe-rem-wide")]
def private moe_rem_wide_gate(t : T?; var dev, queue; fmt : KqFmt; kdim, ndim : int; counts : array<int>) {
    let tag = "moe {fmt} rem wide k={kdim} n={ndim}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = moe_rem_stamps(fmt)
        var tl_pso = mc |> keep_stamp(st.th128, err)
        return if (!tensor_pso_or_skip(t, tag, tl_pso, dev, err))
        var rm_pso = mc |> keep_stamp(st.thr, err)
        var wd_pso = mc |> keep_stamp(st.thw, err)
        t |> success(rm_pso != null && wd_pso != null, "{tag}: pipeline: {err}")
        return if (rm_pso == null || wd_pso == null)
        let ne = length(counts)
        var inscope csr <- padded_bases(counts)
        let pad = csr.pad
        var inscope pl <- rem_planes(fmt, ne * ndim, kdim)
        var maxce = 0
        for (c in counts) {
            maxce = max(maxce, c)
        }
        let bq = mc |> in_plain(pl.q)
        let bs = mc |> in_plain(pl.s)
        let doff = pl.doff
        let bxh = mc |> in_plain([for (i in range(pad * kdim)); float16(float((i * 7 + i / kdim * 5) % 13 - 6) * 0.125)])
        let bgate = mc |> in_plain([for (i in range(pad * ndim)); float((i * 7 + 3) % 8) * 0.02 - 0.08])
        let bk = mc |> in_plain([uint(kdim)])
        let bn = mc |> in_plain([uint(ndim)])
        let bcnt = mc |> in_plain(csr.cnt)
        let bbase = mc |> in_plain(csr.base)
        let bg0 = mc |> in_plain([0u])
        let bg1 = mc |> in_plain([1u])
        var inscope ys, hs : array<int>
        for (arm in range(2)) {   //! 0: THR, 1: the wide stamp
            let by = mc |> out_words(pad * ndim, -700.0)
            let byg = mc |> out_words(pad * ndim, -700.0)
            let bh = mc |> out_words(pad * ndim, float16(-1000.0))
            let ran = mc |> cell_record(t, "{tag} arm {arm}") $(enc : MetalComputeEncoder?) {
                for (gated in [false, true]) {
                    let y = gated ? byg : by
                    let ga = gated ? bgate : y
                    let ho = gated ? bh : bxh
                    let gu = gated ? bg1 : bg0
                    invoke(st.th128.enc, enc, tl_pso, mc.buf[bs], doff, mc.buf[bs], 0ul, mc.buf[bq], 0ul, mc.buf[bxh], 0ul, mc.buf[y], 0ul, mc.buf[bk], mc.buf[bn],
                        mc.buf[bcnt], mc.buf[bbase], mc.buf[ga], mc.buf[ho], mc.buf[gu], int64(pad), int64(ndim), int64(ne), int64((maxce + 127) / 128))
                    if (arm == 0) {
                        invoke(st.thr.enc, enc, rm_pso, mc.buf[bs], doff, mc.buf[bs], 0ul, mc.buf[bq], 0ul, mc.buf[bxh], 0ul, mc.buf[y], 0ul, mc.buf[bk], mc.buf[bn],
                            mc.buf[bcnt], mc.buf[bbase], mc.buf[ga], mc.buf[ho], mc.buf[gu], int64(pad), int64(ndim), int64(ne), 4l)
                    } else {
                        invoke(st.thw.enc, enc, wd_pso, mc.buf[bs], doff, mc.buf[bs], 0ul, mc.buf[bq], 0ul, mc.buf[bxh], 0ul, mc.buf[y], 0ul, mc.buf[bk], mc.buf[bn],
                            mc.buf[bcnt], mc.buf[bbase], mc.buf[ga], mc.buf[ho], mc.buf[gu], int64(pad), int64(ndim), int64(ne), 1l)
                    }
                }
            }
            return if (!ran)
            ys |> push(by)
            ys |> push(byg)
            hs |> push(bh)
        }
        var inscope yr <- plane_as(mc, ys[0], type<uint>, pad * ndim)
        var inscope yw <- plane_as(mc, ys[2], type<uint>, pad * ndim)
        var inscope ygr <- plane_as(mc, ys[1], type<uint>, pad * ndim)
        var inscope ygw <- plane_as(mc, ys[3], type<uint>, pad * ndim)
        var inscope hr16 <- plane_as(mc, hs[0], type<uint16>, pad * ndim)
        var inscope hw16 <- plane_as(mc, hs[1], type<uint16>, pad * ndim)
        var inscope hr <- [for (h in hr16); uint(h)]
        var inscope hw <- [for (h in hw16); uint(h)]
        let unwritten = float_bits_to_uint(-700.0)
        var apart, apart_g, apart_h, unwritten_rows, controls, controls_apart : int
        for (e in range(ne)) {
            let b = int(csr.base[e])
            let ce = counts[e]
            apart += rem_rows_apart(yr, yw, b, 0, ce, 0, ndim)
            apart_g += rem_rows_apart(ygr, ygw, b, 0, ce, 0, ndim)
            apart_h += rem_rows_apart(hr, hw, b, 0, ce, 0, ndim)
            for (r in range(ce)) {
                unwritten_rows += yw[(b + r) * ndim] == unwritten ? 1 : 0
            }
            let m0 = ce / 128 * 128
            if (ce - m0 >= 2) {   //! the control: the wide run's remainder rows read one row off
                controls++
                controls_apart += rem_rows_apart(yw, yr, b, m0, ce - 1, 1, ndim) > 0 ? 1 : 0
            }
        }
        t |> equal(apart, 0, "{tag}: live f32 rows whose bits differ from THR's (plain store)")
        t |> equal(apart_g, 0, "{tag}: live f32 rows whose bits differ from THR's (gated store)")
        t |> equal(apart_h, 0, "{tag}: live gated-half rows whose bits differ from THR's")
        t |> equal(unwritten_rows, 0, "{tag}: live rows the pair left at the sentinel")
        t |> success(controls > 0 && controls_apart == controls, "{tag}: control - the first remainder row one row off reads apart on {controls_apart} of {controls} experts")
    }
}

// The weighted top-k reduce on exact data (integer dn, pow2 weights), BIT-exact.
def private moe_combine_gate(t : T?; var dev, queue; dim, k : int) {
    let tag = "moe combine dim={dim} k={k}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_moe_combine)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, "moe combine", pso, err))
        let lut = fixed_array(0.25, 0.5, 1.0, 2.0)
        var inscope dn : array<float>
        dn |> resize(k * dim)
        for (i in range(k * dim)) {
            dn[i] = float((i * 11 + 2) % 17 - 8)
        }
        var inscope selw : array<float>
        selw |> reserve(k)
        for (j in range(k)) {
            selw |> push(lut[j % 4])
        }
        var inscope want : array<float>
        want |> resize(dim)
        for (i in range(dim)) {
            var acc = 0.0
            for (j in range(k)) {
                acc += selw[j] * dn[j * dim + i]
            }
            want[i] = acc
        }
        // the sel buffer's layout: [k idx u32][k w f32] — the combine binds the float half at byte k*4
        var inscope sel : array<float>
        sel |> resize(2 * k)
        for (j in range(k)) {
            sel[k + j] = selw[j]
        }
        let bsel = mc |> in_(sel)
        let bdn = mc |> in_(dn)
        let by = mc |> out_words(dim, -1000.0)
        var ka = moe_comb_args(int64(dim), int64(k))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {   // sel as the float w view - stream row layout in-kernel
                invoke(st.enc, enc, mc.buf[by], mc.buf[bsel], mc.buf[bdn], ka, int64(dim), 1l)
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, BAR_EXACT, FLAT_SHAPE)
    }
}

// ===== deltanet kernel gates (Wave D) =====

//! the sequential delta rule per v-head over the conv rows `cv` from state `st0` (k-heads fan via h % nkh): the beta and decay gates, the output rows, the last state and the state after row npos - 2 (the dual store's)
def private dn_rule_oracle(cv, braw, graw, aa, dtb, st0 : array<float>; nkh, nvh, npos, ds : int) : tuple<beta : array<float>; decay : array<float>; o : array<float>; st : array<float>; stmid : array<float>> {
    let kd = nkh * ds
    let di = nvh * ds
    let cd = 2 * kd + di
    var beta <- [for (v in braw); 1.0 / (1.0 + exp(-v))]
    var decay : array<float>
    decay |> resize(npos * nvh)
    for (p in range(npos)) {
        for (h in range(nvh)) {
            let gr = graw[p * nvh + h] + dtb[h]
            decay[p * nvh + h] = exp(aa[h] * (gr > 20.0 ? gr : log(1.0 + exp(gr))))
        }
    }
    var o, st, stmid : array<float>
    var inscope skd : array<float>
    o |> resize(npos * di)
    st := st0
    stmid |> resize(nvh * ds * ds)
    skd |> resize(ds)
    for (h in range(nvh)) {
        let kh = h % nkh
        let sb = h * ds * ds
        for (p in range(npos)) {
            let dec = decay[p * nvh + h]
            let qb = p * cd + kh * ds
            let kb = p * cd + kd + kh * ds
            let vb = p * cd + 2 * kd + h * ds
            for (j in range(ds)) {
                skd[j] = 0.0
            }
            for (i in range(ds)) {
                let ki = cv[kb + i]
                for (j in range(ds)) {
                    let sv = st[sb + i * ds + j] * dec
                    st[sb + i * ds + j] = sv
                    skd[j] += ki * sv
                }
            }
            for (j in range(ds)) {
                skd[j] = (cv[vb + j] - skd[j]) * beta[p * nvh + h]
                o[p * di + h * ds + j] = 0.0
            }
            for (i in range(ds)) {
                let ki = cv[kb + i]
                let qi = cv[qb + i]
                for (j in range(ds)) {
                    let sv = st[sb + i * ds + j] + ki * skd[j]
                    st[sb + i * ds + j] = sv
                    o[p * di + h * ds + j] += qi * sv
                }
            }
            if (p + 2 == npos) {
                for (k in range(ds * ds)) {
                    stmid[sb + k] = st[sb + k]
                }
            }
        }
    }
    return <- (beta <- beta, decay <- decay, o <- o, st <- st, stmid <- stmid)
}

//! the fused deltanet gates' fixture at head 128 over `npos` rows: the projected rows, the conv's history and taps, the gate
//! rows, the out-norm row, the raw beta and alpha rows, `a` (every head's negative), the dt bias, and the state on the half
//! grid with its halves - a state the float and the half-state stamps read alike
struct private DnFusedFix {
    xr, hist, wtaps, zr, wn, braw, graw, aa, dtb, st0 : array<float>
    st0h : array<uint16>
}

def private dn_fused_fix(nkh, nvh, npos, dconv : int) : DnFusedFix {
    let ds = 128
    let di = nvh * ds
    let cd = 2 * nkh * ds + di
    var st0 <- [for (k in range(nvh * ds * ds)); 0.01 * float(k % 37) - 0.18]
    var st0h <- onto_half_grid(st0)
    return <- DnFusedFix(
        xr <- [for (k in range(npos * cd)); float((k * 7 + 3 + 11 * (k / cd)) % 29 - 14) / 64.0],
        hist <- [for (k in range(cd * (dconv - 1))); float((k * 5 + 1) % 23 - 11) / 64.0],
        wtaps <- [for (k in range(cd * dconv)); 0.05 * float(k % 9) - 0.2],
        zr <- [for (k in range(npos * di)); 0.3 * float((k + 5 * (k / di)) % 17) - 2.4],
        wn <- [for (k in range(ds)); 0.5 + 0.03 * float(k % 13)],
        braw <- [for (k in range(npos * nvh)); 0.3 * float((k + 3 * (k / nvh)) % 11) - 1.5],
        graw <- [for (k in range(npos * nvh)); 0.2 * float((k + 2 * (k / nvh)) % 13) - 1.0],
        aa <- [for (k in range(nvh)); -(0.4 + 0.15 * float(k))],
        dtb <- [for (k in range(nvh)); 0.1 * float(k) - 0.2],
        st0 <- st0, st0h <- st0h)
}

//! MetalDnPrep + MetalDnScanH vs the sequential rule on f16-lattice rows (so the f32 bar); gates compared alone; a rerun on the left state must miss
//! a group's rows through the fused deltanet step (`MetalDnStepT`: conv + SiLU + L2, the delta rule, the gated out-norm, one
//! dispatch a head; the single row's stamp at one row, the rows stamp past it) against the three dispatches it fuses over the
//! same planes, bit for bit: every o row and the state under either gate activation, and on the rows stamp the conv rows and,
//! under `mid`, the shadow plane's state one row short; `split` lands the state in the second plane and leaves the first as it was;
//! `rows1` runs the rows stamp at one row
def private dn_fused_gate(t : T?; var dev, queue; nkh, nvh, npos : int; zsig, mid, split : bool; rows1 : bool = false) {
    let ds = 128
    let kd = nkh * ds
    let di = nvh * ds
    let cd = 2 * kd + di
    let dconv = 4
    let rows = npos > 1 || rows1
    let tag = "dn fused nkh={nkh} nvh={nvh} rows={npos}{zsig ? " sigmoid" : ""}{mid ? " mid" : ""}{split ? " split" : ""}{rows1 ? " rows stamp" : ""}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sconv = rows ? stamp_of(@@enc_dn_conv_n4) : stamp_of(@@enc_dn_conv_n)
        let sscan = stamp_of(@@enc_dn_scan)
        let sgate = zsig ? stamp_of(@@enc_dn_gate_sig) : stamp_of(@@enc_dn_gate)
        let sone = stamp_of(@@enc_dn_step_fused_c)
        let sfused = stamp_of(@@enc_dn_rows_fused_c)
        var pone = mc |> keep_stamp(sone, err)
        return if (!pso_ok(t, "{tag} fused, the single row's", pone, err))
        var pconv = mc |> keep_stamp(sconv, err)
        return if (!pso_ok(t, "{tag} conv", pconv, err))
        var pscan = mc |> keep_stamp(sscan, err)
        return if (!pso_ok(t, "{tag} scan", pscan, err))
        var pgate = mc |> keep_stamp(sgate, err)
        return if (!pso_ok(t, "{tag} gate", pgate, err))
        var pfused = mc |> keep_stamp(sfused, err)
        return if (!pso_ok(t, "{tag} fused", pfused, err))
        var inscope fx <- dn_fused_fix(nkh, nvh, npos, dconv)
        var ka = DnArgs(cd = uint(cd), dconv = uint(dconv), npos = uint(npos), kd = uint(kd), ds = uint(ds),
            nvh = uint(nvh), nkh = uint(nkh), di = uint(di), eps = EPS, qscale = 0.5, bstr = uint(nvh), mid = mid ? 1u : 0u,
            split = split ? 1u : 0u, zsig = zsig ? 1u : 0u)
        var gka = GkDnGateArgs(nvh = uint(nvh), di = uint(di), ds = uint(ds), eps = EPS)
        var inscope grp0 <- [0u, uint(npos), 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u]
        let bgrp = mc |> in_plain(grp0)
        let bx = mc |> in_(fx.xr)
        let bhist = mc |> in_(fx.hist)
        let bw = mc |> in_(fx.wtaps)
        let bz = mc |> in_(fx.zr)
        let bwn = mc |> in_(fx.wn)
        let bbr = mc |> in_(fx.braw)
        let bgr = mc |> in_(fx.graw)
        let baa = mc |> in_(fx.aa)
        let bdt = mc |> in_(fx.dtb)
        let bcv = mc |> out_(npos * cd)
        let bst = mc |> io_(fx.st0)
        let bstm = mc |> out_(nvh * ds * ds)
        let bo = mc |> out_(npos * di)
        let bcv2 = mc |> out_(npos * cd)
        let bst2 = mc |> io_(fx.st0)
        let bstm2 = mc |> out_(nvh * ds * ds)
        let bo2 = mc |> out_(npos * di)
        let ran = mc |> cell_record(t, "{tag} reference") $(enc : MetalComputeEncoder?) {
            stamp_run(sconv, pconv) {
                invoke(sconv.enc, enc, mc.buf[bx], mc.buf[bcv], mc.buf[bhist], mc.buf[bw], mc.buf[bgrp], dn_conv_args(ka), rows ? dn_conv_n_wgs(int64(cd), int64(npos), 4l) : dn_conv_n_wgs(int64(cd), 1l), 1l)
            }
            stamp_run(sscan, pscan) {
                invoke(sscan.enc, enc, mc.buf[bcv], 0ul, mc.buf[bst], mc.buf[bbr], 0ul, mc.buf[bgr], 0ul, mc.buf[baa], mc.buf[bdt], mc.buf[bo], mc.buf[bstm], mc.buf[bgrp], ka, mc.buf[bst], int64(ds), int64(nvh), 1l)
            }
            stamp_run(sgate, pgate) {
                invoke(sgate.enc, enc, mc.buf[bz], mc.buf[bo], mc.buf[bwn], gka, int64(nvh), int64(npos))
            }
        }
        return if (!ran)
        let ran2 = mc |> cell_record(t, "{tag} fused") $(enc : MetalComputeEncoder?) {
            if (rows) {
                stamp_run(sfused, pfused) {
                    invoke(sfused.enc, enc, mc.buf[bx], mc.buf[bhist], mc.buf[bw], mc.buf[bst2], mc.buf[bbr], mc.buf[bgr], mc.buf[baa], mc.buf[bdt], mc.buf[bo2], mc.buf[bstm2], mc.buf[bgrp], ka,
                        mc.buf[bst2], mc.buf[bz], mc.buf[bwn], mc.buf[bcv2], int64(ds), int64(nvh), 1l)
                }
            } else {
                stamp_run(sone, pone) {
                    invoke(sone.enc, enc, mc.buf[bx], mc.buf[bhist], mc.buf[bw], mc.buf[bst2], mc.buf[bbr], mc.buf[bgr], mc.buf[baa], mc.buf[bdt], mc.buf[bo2], mc.buf[bstm2], mc.buf[bgrp], ka,
                        mc.buf[bst2], mc.buf[bz], mc.buf[bwn], int64(ds), int64(nvh), 1l)
                }
            }
        }
        return if (!ran2)
        check_buf_exact(t, "{tag} o rows", mc.buf[bo2], mc |> plane_run(bo))
        if (rows) {
            check_buf_exact(t, "{tag} conv rows", mc.buf[bcv2], mc |> plane_run(bcv))
            var inscope o_ref <- mc |> plane_run(bo)
            var differ = 0
            for (k in range(di)) {
                differ += o_ref[k] != o_ref[(npos - 1) * di + k] ? 1 : 0
            }
            t |> success(npos == 1 || differ * 2 > di, "{tag}: the first and last rows' o differ on most elements ({differ} of {di}) - a row read as another shows")
        }
        if (split) {
            check_buf_exact(t, "{tag} state in the second plane", mc.buf[bstm2], mc |> plane_run(bstm))
            check_buf_exact(t, "{tag} the first plane as it was", mc.buf[bst2], fx.st0)
        } else {
            check_buf_exact(t, "{tag} state", mc.buf[bst2], mc |> plane_run(bst))
            t |> success(moved_off(mc |> plane_run(bst2), fx.st0, 0, BAR_EXACT), "{tag}: the state moved off its input")
            if (mid) {
                check_buf_exact(t, "{tag} shadow state one row short", mc.buf[bstm2], mc |> plane_run(bstm))
            }
        }
    }
}

let private DN_STATE_LEAD = 128           //! the state elements ahead of a twin cell's state: a group's state base off zero

//! a state plane the stamps read and write in place: `st` behind `DN_STATE_LEAD` sentinel elements as floats, or its halves `sth`
def private dn_state_plane(var mc; st : array<float>; sth : array<uint16>; half : bool) : int {   // nolint:LINT012,LINT019 - the Apple half's helper
    return mc |> io_(st, DN_STATE_LEAD) if (!half)
    var inscope whole <- [for (k in range(DN_STATE_LEAD + length(sth))); k < DN_STATE_LEAD ? HALF_NAN : sth[k - DN_STATE_LEAD]]
    return mc |> in_plain(whole)
}

//! a state plane a stamp writes: `n` elements behind the lead, every element its type's sentinel
def private dn_state_blank(var mc; n : int; half : bool) : int   // nolint:LINT012,LINT019 - the Apple half's helper
    => half ? mc |> out_words(DN_STATE_LEAD + n, HALF_NAN) : mc |> out_(n, DN_STATE_LEAD)

//! the index of the first element of `a` that is not finite, -1 where every one is: a slot no run wrote reads the NaN sentinel
def private first_not_finite(a : array<float>) : int {
    for (v, i in a, count()) {
        return i if (!is_finite(v))
    }
    return -1
}

//! The half plane `ph` holds the float plane `pf`'s `n` state elements narrowed, bit for bit, behind a lead still at its
//! sentinel. Returns how many of the float plane's elements sit off the half grid - the elements a half store rounds
def private dn_state_narrowed(t : T?; tag : string; mc; ph, pf, n : int) : int {   // nolint:LINT012,LINT019 - the Apple half's helper
    var inscope got <- mc |> plane_as(ph, HALF_NAN, n, DN_STATE_LEAD)
    var inscope stf <- mc |> plane_as(pf, 0.0, n, DN_STATE_LEAD)
    let unwritten = first_not_finite(stf)
    t |> equal(unwritten, -1, "{tag}: the float stamp wrote every state element (the first not finite at {unwritten})")
    check_halves(t, "{tag}: the half state the float state narrowed", got, stf)
    var inscope lead <- mc |> plane_as(ph, HALF_NAN, DN_STATE_LEAD)
    var inscope lead_kept <- [for (_i in range(DN_STATE_LEAD)); HALF_NAN]
    check_exact(t, "{tag}: the elements ahead of the half state keep their sentinel", lead, lead_kept)
    var rounded = 0
    for (h, f in got, stf) {
        rounded += f16_to_f32(uint(h)) != f ? 1 : 0
    }
    return rounded
}

//! Every recurrent stamp over a half state (`_st16`) beside its float twin on one fixture whose state sits on the half grid,
//! a group's state base off zero: the fused step at one row, the fused rows past it, and over the rows' conv rows the scan
//! and the prepared half-row scan, each carrying a capture. A twin's rows, conv rows and capture are the float stamp's bit
//! for bit - both walk float registers off the same state - and its stored state, and under `mid` the state a row short, the
//! float stamp's narrowed; under `split` the state lands in the second plane and the first stays as it was. The float
//! stamp's state off the half grid is the control that a store rounded; `rows1` runs the rows stamp at one row
def private dn_state_half_gate(t : T?; var dev, queue; nkh, nvh, npos : int; zsig, mid, split : bool; rows1 : bool = false) {
    let ds = 128
    let kd = nkh * ds
    let di = nvh * ds
    let cd = 2 * kd + di
    let dconv = 4
    let ssz = nvh * ds * ds
    let rows = npos > 1 || rows1
    let tag = "dn half state nkh={nkh} nvh={nvh} rows={npos}{zsig ? " sigmoid" : ""}{mid ? " mid" : ""}{split ? " split" : ""}{rows1 ? " rows stamp" : ""}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sprep = stamp_of(@@enc_dn_prep)
        var pprep = mc |> keep_stamp(sprep, err)
        return if (!pso_ok(t, "{tag} prep", pprep, err))
        var inscope fx <- dn_fused_fix(nkh, nvh, npos, dconv)
        var ka = DnArgs(cd = uint(cd), dconv = uint(dconv), npos = uint(npos), kd = uint(kd), ds = uint(ds),
            nvh = uint(nvh), nkh = uint(nkh), di = uint(di), eps = EPS, qscale = 0.5, bstr = uint(nvh), mid = mid ? 1u : 0u,
            split = split ? 1u : 0u, zsig = zsig ? 1u : 0u)
        //! the group's state at `DN_STATE_LEAD` elements in both element types; the scans' capture after the group's first row,
        //! its state four floats into the arena
        var inscope grp0 <- [0u, uint(npos), uint(DN_STATE_LEAD), uint(DN_STATE_LEAD), 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u]
        var inscope grpc <- [0u, uint(npos), uint(DN_STATE_LEAD), uint(DN_STATE_LEAD), 0u, 0u, 1u, 12u, 0u, 0u, 0u, 0u, 1u, 4u, 0u]
        let bgrp = mc |> in_plain(grp0)
        let bgrpc = mc |> in_plain(grpc)
        let bx = mc |> in_(fx.xr)
        let bhist = mc |> in_(fx.hist)
        let bw = mc |> in_(fx.wtaps)
        let bz = mc |> in_(fx.zr)
        let bwn = mc |> in_(fx.wn)
        let bbr = mc |> in_(fx.braw)
        let bgr = mc |> in_(fx.graw)
        let baa = mc |> in_(fx.aa)
        let bdt = mc |> in_(fx.dtb)
        var bst, bstm, bo, bcv : int[2]
        for (i in range(2)) {
            let half = i == 1
            bst[i] = mc |> dn_state_plane(fx.st0, fx.st0h, half)
            bstm[i] = mc |> dn_state_blank(ssz, half)
            bo[i] = mc |> out_(npos * di)
            bcv[i] = mc |> out_(npos * cd)
            let sone = half ? stamp_of(@@enc_dn_step_fused_st16_c) : stamp_of(@@enc_dn_step_fused_c)
            let srows = half ? stamp_of(@@enc_dn_rows_fused_st16_c) : stamp_of(@@enc_dn_rows_fused_c)
            var pone = mc |> keep_stamp(sone, err)
            return if (!pso_ok(t, "{tag} fused, the single row's{half ? " over the half state" : ""}", pone, err))
            var prows = mc |> keep_stamp(srows, err)
            return if (!pso_ok(t, "{tag} fused rows{half ? " over the half state" : ""}", prows, err))
            let ran = mc |> cell_record(t, "{tag} fused{half ? " over the half state" : ""}") $(enc : MetalComputeEncoder?) {
                if (rows) {
                    stamp_run(srows, prows) {
                        invoke(srows.enc, enc, mc.buf[bx], mc.buf[bhist], mc.buf[bw], mc.buf[bst[i]], mc.buf[bbr], mc.buf[bgr], mc.buf[baa], mc.buf[bdt], mc.buf[bo[i]], mc.buf[bstm[i]], mc.buf[bgrp], ka,
                            mc.buf[bhist], mc.buf[bz], mc.buf[bwn], mc.buf[bcv[i]], int64(ds), int64(nvh), 1l)
                    }
                } else {
                    stamp_run(sone, pone) {
                        invoke(sone.enc, enc, mc.buf[bx], mc.buf[bhist], mc.buf[bw], mc.buf[bst[i]], mc.buf[bbr], mc.buf[bgr], mc.buf[baa], mc.buf[bdt], mc.buf[bo[i]], mc.buf[bstm[i]], mc.buf[bgrp], ka,
                            mc.buf[bhist], mc.buf[bz], mc.buf[bwn], int64(ds), int64(nvh), 1l)
                    }
                }
            }
            return if (!ran)
        }
        check_buf_exact(t, "{tag} fused: the o rows the float stamp's", mc.buf[bo[1]], mc |> plane_run(bo[0]))
        let landed = split ? bstm : bst   //! the plane each run's last state lands in
        var inscope st_f <- mc |> plane_run(landed[0])
        t |> success(moved_off(st_f, fx.st0, 0, BAR_EXACT), "{tag} fused: the float state moved off its input")
        let rounded = dn_state_narrowed(t, "{tag} fused", mc, landed[1], landed[0], ssz)
        t |> success(rounded * 2 > ssz, "{tag} fused control: the float stamp's state sits off the half grid on most elements ({rounded} of {ssz}) - the half store rounded them")
        if (split) {
            check_exact(t, "{tag} fused: the half stamp's first plane as it was", mc |> plane_as(bst[1], HALF_NAN, ssz, DN_STATE_LEAD), fx.st0h)
        }
        return if (!rows)
        check_buf_exact(t, "{tag} fused: the conv rows the float stamp's", mc.buf[bcv[1]], mc |> plane_run(bcv[0]))
        if (mid && !split) {
            dn_state_narrowed(t, "{tag} fused, the state a row short", mc, bstm[1], bstm[0], ssz)
        }
        return if (npos == 1)   //! one row: the scans' capture after the first row is the last state, nothing a scan adds
        //! the scans over the rows' conv rows: the f32 rows, then their halves over prepared gates
        var inscope cvr <- mc |> plane_run(bcv[0])
        var inscope cvh <- [for (v in cvr); float16(v)]
        let bcvr = mc |> in_(cvr)
        let bcvh = mc |> in_plain(cvh)
        let bbrp = mc |> io_(fx.braw)
        let bgrp_ = mc |> io_(fx.graw)
        let ran_p = mc |> cell_record(t, "{tag} prep") $(enc : MetalComputeEncoder?) {
            stamp_run(sprep, pprep) {
                invoke(sprep.enc, enc, mc.buf[bbrp], mc.buf[bgrp_], mc.buf[baa], mc.buf[bdt], ka, int64((npos * nvh + 63) / 64 * 64))
            }
        }
        return if (!ran_p)
        for (form in range(2)) {
            let name = form == 0 ? "scan" : "half-row scan"
            var so, ss, sm, sc : int[2]
            for (i in range(2)) {
                let half = i == 1
                ss[i] = mc |> dn_state_plane(fx.st0, fx.st0h, half)
                sm[i] = mc |> dn_state_blank(ssz, half)
                so[i] = mc |> out_(npos * di)
                sc[i] = mc |> out_(4 + ssz)
                let sscan = half ? stamp_of(@@enc_dn_scan_st16) : stamp_of(@@enc_dn_scan)
                let sscanh = half ? stamp_of(@@enc_dn_scan_h_st16) : stamp_of(@@enc_dn_scan_h)
                var pscan = mc |> keep_stamp(sscan, err)
                return if (!pso_ok(t, "{tag} scan{half ? " over the half state" : ""}", pscan, err))
                var pscanh = mc |> keep_stamp(sscanh, err)
                return if (!pso_ok(t, "{tag} half-row scan{half ? " over the half state" : ""}", pscanh, err))
                let ran = mc |> cell_record(t, "{tag} {name}{half ? " over the half state" : ""}") $(enc : MetalComputeEncoder?) {
                    if (form == 0) {
                        stamp_run(sscan, pscan) {
                            invoke(sscan.enc, enc, mc.buf[bcvr], 0ul, mc.buf[ss[i]], mc.buf[bbr], 0ul, mc.buf[bgr], 0ul, mc.buf[baa], mc.buf[bdt], mc.buf[so[i]], mc.buf[sm[i]], mc.buf[bgrpc], ka,
                                mc.buf[sc[i]], int64(ds), int64(nvh), 1l)
                        }
                    } else {
                        stamp_run(sscanh, pscanh) {
                            invoke(sscanh.enc, enc, mc.buf[bcvh], 0ul, mc.buf[ss[i]], mc.buf[bbrp], 0ul, mc.buf[bgrp_], 0ul, mc.buf[baa], mc.buf[bdt], mc.buf[so[i]], mc.buf[sm[i]], mc.buf[bgrpc], ka,
                                mc.buf[sc[i]], int64(ds), int64(nvh), 1l)
                        }
                    }
                }
                return if (!ran)
            }
            check_buf_exact(t, "{tag} {name}: the raw o rows the float stamp's", mc.buf[so[1]], mc |> plane_run(so[0]))
            let scan_landed = split ? sm : ss
            let scan_rounded = dn_state_narrowed(t, "{tag} {name}", mc, scan_landed[1], scan_landed[0], ssz)
            t |> success(scan_rounded * 2 > ssz, "{tag} {name} control: the float stamp's state sits off the half grid on most elements ({scan_rounded} of {ssz})")
            if (split) {
                check_exact(t, "{tag} {name}: the half stamp's first plane as it was", mc |> plane_as(ss[1], HALF_NAN, ssz, DN_STATE_LEAD), fx.st0h)
            } elif (mid) {
                dn_state_narrowed(t, "{tag} {name}, the state a row short", mc, sm[1], sm[0], ssz)
            }
            //! the capture arena is floats under either state: the registers after the group's first row, unrounded
            var inscope cap_h <- mc |> plane_as(sc[1], 0.0, ssz, 4)
            var inscope cap_f <- mc |> plane_as(sc[0], 0.0, ssz, 4)
            check_exact(t, "{tag} {name}: the capture after the first row the float stamp's", cap_h, cap_f)
            let cap_unwritten = first_not_finite(cap_f)
            t |> equal(cap_unwritten, -1, "{tag} {name}: every captured element was written (the first not finite at {cap_unwritten})")
            var inscope end_f <- mc |> plane_as(scan_landed[0], 0.0, ssz, DN_STATE_LEAD)
            t |> success(moved_off(cap_f, end_f, 0, BAR_EXACT), "{tag} {name} control: the captured state is not the state after every row")
        }
    }
}

//! floats [at, at + n) of `a`
def private span_of(a : array<float>; at, n : int) : array<float> => <- [for (i in range(n)); a[at + i]]

//! `n` state elements of plane `p` from element `at` as floats: read as they lie, or widened where the plane holds halves
def private dn_state_floats(mc; p, at, n : int; half : bool) : array<float> {   // nolint:LINT012,LINT019 - the Apple half's helper
    return <- mc |> plane_as(p, 0.0, n, at) if (!half)
    var inscope h <- mc |> plane_as(p, HALF_NAN, n, at)
    return <- halves_widened(h)
}

//! the fold gate's pool over a half state, as halfwords: [state A | state B] as halves - B at its sentinel - then
//! [history A | history B] as floats, B at the float sentinel
def private fold_pool_halves(sth : array<uint16>; hist : array<float>) : array<uint16> {
    let sf = length(sth)
    let hf = length(hist)
    var pool : array<uint16>
    pool |> resize(2 * sf + 4 * hf)
    for (k in range(2 * sf)) {
        pool[k] = k < sf ? sth[k] : HALF_NAN
    }
    for (k in range(2 * hf)) {
        let bits = k < hf ? float_bits_to_uint(hist[k]) : NAN_SENTINEL_BITS
        pool[2 * sf + 2 * k] = uint16(bits & 0xffffu)
        pool[2 * sf + 2 * k + 1] = uint16(bits >> 16u)
    }
    return <- pool
}

//! the fold stamp of the fused deltanet step (`MetalDnRowsFold`) against the rows stamp over the rows a walk keeps, bit for
//! bit. The reference steps `keep` rows from the start, advances the history past them and runs a second verify's rows, and
//! apart steps all `n` rows. The fold runs the first verify's `n` rows with nothing owed (every o row the reference's, the
//! pool as it was), then the second verify with the kept rows owed (the folded state and history in the second region the
//! reference's, its o rows the reference's second verify's, the first region as it was), then the fold alone in place (the
//! first region the reference's). Each verify's tape sits at a layer's slot past a lead (`tprev` / `tnew`, as serving lays
//! a layer's slot), the leads at their sentinel. Under `half` the stamps are the half state's and the state planes hold
//! halves, the state on the half grid for either: the fold's rows walk on from the state it stored, so every compare holds
//! bit for bit there too
def private dn_fold_gate(t : T?; var dev, queue; nkh, nvh, n, keep, n2 : int; zsig : bool; half : bool = false) {
    let ds = 128
    let kd = nkh * ds
    let di = nvh * ds
    let cd = 2 * kd + di
    let dconv = 4
    let sf = nvh * ds * ds
    let hf = cd * (dconv - 1)
    let tag = "dn fold nkh={nkh} nvh={nvh} rows={n} keep={keep} then {n2}{zsig ? " sigmoid" : ""}{half ? " over a half state" : ""}"
    let ha = half ? sf : 2 * sf   //! history A's base in the pool, in floats: past two states of the plane's element
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let srows = half ? stamp_of(@@enc_dn_rows_fused_st16_c) : stamp_of(@@enc_dn_rows_fused_c)
        let shist = stamp_of(@@enc_dn_conv_hist)
        let sfold = half ? stamp_of(@@enc_dn_rows_fold_st16_c) : stamp_of(@@enc_dn_rows_fold_c)
        var prows = mc |> keep_stamp(srows, err)
        return if (!pso_ok(t, "{tag} rows", prows, err))
        var phist = mc |> keep_stamp(shist, err)
        return if (!pso_ok(t, "{tag} history", phist, err))
        var pfold = mc |> keep_stamp(sfold, err)
        return if (!pso_ok(t, "{tag} fold", pfold, err))
        var inscope fx <- dn_fused_fix(nkh, nvh, max(n, n2), dconv)   //! the first verify's rows are the fixture's first `n`
        var inscope x1 <- span_of(fx.xr, 0, n * cd)
        var inscope x2 <- [for (k in range(n2 * cd)); float((k * 5 + 9 + 13 * (k / cd)) % 31 - 15) / 64.0]
        //! the fold's pool as the engine lays a state slot: [state A | state B | history A | history B], B unwritten
        var inscope pool0 <- [for (k in range(2 * (sf + hf))); k < sf ? fx.st0[k] : (k >= 2 * sf && k < 2 * sf + hf ? fx.hist[k - 2 * sf] : NAN_SENTINEL)]
        var ka = DnArgs(cd = uint(cd), dconv = uint(dconv), kd = uint(kd), ds = uint(ds), nvh = uint(nvh), nkh = uint(nkh), di = uint(di),
            eps = EPS, qscale = 0.5, bstr = uint(nvh), zsig = zsig ? 1u : 0u)
        var inscope gk <- [0u, uint(keep), 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u]
        var inscope g2 <- [0u, uint(n2), 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u]
        var inscope gp1 <- [0u, uint(n), 0u, uint(sf), uint(ha), uint(ha + hf), 0u, 0u, 0u, 0u, 0u, 0u]
        var inscope gp2 <- [0u, uint(n2), 0u, uint(sf), uint(ha), uint(ha + hf), 0u, 0u, 0u, 0u, 0u, 0u]
        var inscope gp0 <- [0u, 0u, 0u, uint(sf), uint(ha), uint(ha + hf), 0u, 0u, 0u, 0u, 0u, 0u]
        var inscope owed0 <- [0u, 0u, uint(n), 0u]
        var inscope owed <- [uint(keep), 0u, uint(n), 0u]
        let bgk = mc |> in_plain(gk)
        let bg2 = mc |> in_plain(g2)
        let bgp1 = mc |> in_plain(gp1)
        let bgp2 = mc |> in_plain(gp2)
        let bgp0 = mc |> in_plain(gp0)
        let bowed0 = mc |> in_plain(owed0)
        let bowed = mc |> in_plain(owed)
        let bx1 = mc |> in_(x1)
        let bx2 = mc |> in_(x2)
        let bw = mc |> in_(fx.wtaps)
        let bz = mc |> in_(fx.zr)
        let bwn = mc |> in_(fx.wn)
        let bbr = mc |> in_(fx.braw)
        let bgr = mc |> in_(fx.graw)
        let baa = mc |> in_(fx.aa)
        let bdt = mc |> in_(fx.dtb)
        let bst = half ? mc |> in_plain(fx.st0h) : mc |> io_(fx.st0)
        let bhist = mc |> io_(fx.hist)
        let bcv = mc |> out_(max(n, n2) * cd)
        let bo = mc |> out_(keep * di)
        let bo2 = mc |> out_(n2 * di)
        let bpool = half ? mc |> in_plain(fold_pool_halves(fx.st0h, fx.hist)) : mc |> io_(pool0)
        let slot = cd + kd + di + nvh
        let lead1 = 2 * n * slot   //! the third layer's slot of a verify of `n` rows
        let lead2 = n2 * slot
        let lead3 = 3 * slot
        let btape1 = mc |> out_(n * slot, lead1)
        let btape2 = mc |> out_(n2 * slot, lead2)
        let btape3 = mc |> out_(slot, lead3)
        let bfo = mc |> out_(n * di)
        let bfo2 = mc |> out_(n2 * di)
        let bst_all = half ? mc |> in_plain(fx.st0h) : mc |> io_(fx.st0)
        let bhist_all = mc |> io_(fx.hist)
        let bo_all = mc |> out_(n * di)
        var inscope gn <- [0u, uint(n), 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u]
        let bgn = mc |> in_plain(gn)
        let ran = mc |> cell_record(t, "{tag} reference: the kept rows") $(enc : MetalComputeEncoder?) {
            stamp_run(srows, prows) {
                invoke(srows.enc, enc, mc.buf[bx1], mc.buf[bhist], mc.buf[bw], mc.buf[bst], mc.buf[bbr], mc.buf[bgr], mc.buf[baa], mc.buf[bdt], mc.buf[bo], mc.buf[bst], mc.buf[bgk], ka,
                    mc.buf[bst], mc.buf[bz], mc.buf[bwn], mc.buf[bcv], int64(ds), int64(nvh), 1l)
            }
        }
        return if (!ran)
        let ran_h = mc |> cell_record(t, "{tag} reference: the history past the kept rows") $(enc : MetalComputeEncoder?) {
            stamp_run(shist, phist) {
                invoke(shist.enc, enc, mc.buf[bx1], 0ul, mc.buf[bhist], mc.buf[bhist], mc.buf[bgk], ka, mc.buf[bhist], int64(cd), 1l)
            }
        }
        return if (!ran_h)
        var inscope s_ref <- mc |> dn_state_floats(bst, 0, sf, half)
        var inscope h_ref <- mc |> plane_run(bhist)
        t |> success(moved_off(s_ref, fx.st0, 0, BAR_EXACT), "{tag}: the reference state moved off its input")
        let ran_2 = mc |> cell_record(t, "{tag} reference: the second verify") $(enc : MetalComputeEncoder?) {
            stamp_run(srows, prows) {
                invoke(srows.enc, enc, mc.buf[bx2], mc.buf[bhist], mc.buf[bw], mc.buf[bst], mc.buf[bbr], mc.buf[bgr], mc.buf[baa], mc.buf[bdt], mc.buf[bo2], mc.buf[bst], mc.buf[bg2], ka,
                    mc.buf[bst], mc.buf[bz], mc.buf[bwn], mc.buf[bcv], int64(ds), int64(nvh), 1l)
            }
        }
        return if (!ran_2)
        let ran_all = mc |> cell_record(t, "{tag} reference: every row of the first verify") $(enc : MetalComputeEncoder?) {
            stamp_run(srows, prows) {
                invoke(srows.enc, enc, mc.buf[bx1], mc.buf[bhist_all], mc.buf[bw], mc.buf[bst_all], mc.buf[bbr], mc.buf[bgr], mc.buf[baa], mc.buf[bdt], mc.buf[bo_all], mc.buf[bst_all], mc.buf[bgn], ka,
                    mc.buf[bst_all], mc.buf[bz], mc.buf[bwn], mc.buf[bcv], int64(ds), int64(nvh), 1l)
            }
        }
        return if (!ran_all)
        var kf = ka
        kf.split = 1u
        kf.tprev = uint(lead3)   //! nothing owed: no tape row read
        kf.tnew = uint(lead1)
        let ran_f1 = mc |> cell_record(t, "{tag} fold: the first verify, nothing owed") $(enc : MetalComputeEncoder?) {
            stamp_run(sfold, pfold) {
                invoke(sfold.enc, enc, mc.buf[bx1], mc.buf[bpool], mc.buf[bw], mc.buf[bpool], mc.buf[bbr], mc.buf[bgr], mc.buf[baa], mc.buf[bdt], mc.buf[bfo], mc.buf[bpool], mc.buf[bgp1], kf,
                    mc.buf[bpool], mc.buf[bz], mc.buf[bwn], mc.buf[bcv], mc.buf[bx1], mc.buf[btape1], mc.buf[bowed0], int64(ds), int64(nvh), 1l)
            }
        }
        return if (!ran_f1)
        kf.tprev = uint(lead1)
        kf.tnew = uint(lead2)
        var inscope fo1 <- mc |> plane_run(bfo)
        check_exact(t, "{tag} every o row", fo1, mc |> plane_run(bo_all))
        check_exact(t, "{tag} the reference's kept rows' o", span_of(mc |> plane_run(bo_all), 0, keep * di), mc |> plane_run(bo))
        check_exact(t, "{tag} nothing owed: the state as it was", mc |> dn_state_floats(bpool, 0, sf, half), fx.st0)
        check_exact(t, "{tag} nothing owed: the history as it was", mc |> plane_as(bpool, 0.0, hf, ha), fx.hist)
        let ran_f2 = mc |> cell_record(t, "{tag} fold: the second verify, the kept rows owed") $(enc : MetalComputeEncoder?) {
            stamp_run(sfold, pfold) {
                invoke(sfold.enc, enc, mc.buf[bx2], mc.buf[bpool], mc.buf[bw], mc.buf[bpool], mc.buf[bbr], mc.buf[bgr], mc.buf[baa], mc.buf[bdt], mc.buf[bfo2], mc.buf[bpool], mc.buf[bgp2], kf,
                    mc.buf[bpool], mc.buf[bz], mc.buf[bwn], mc.buf[bcv], mc.buf[btape1], mc.buf[btape2], mc.buf[bowed], int64(ds), int64(nvh), 1l)
            }
        }
        return if (!ran_f2)
        check_exact(t, "{tag} the folded state in the second region", mc |> dn_state_floats(bpool, sf, sf, half), s_ref)
        check_exact(t, "{tag} the folded history in the second region", mc |> plane_as(bpool, 0.0, hf, ha + hf), h_ref)
        check_exact(t, "{tag} the first region's state as it was", mc |> dn_state_floats(bpool, 0, sf, half), fx.st0)
        check_buf_exact(t, "{tag} the second verify's o rows", mc.buf[bfo2], mc |> plane_run(bo2))
        kf.split = 0u
        kf.tnew = uint(lead3)
        let ran_f3 = mc |> cell_record(t, "{tag} fold: the kept rows alone, in place") $(enc : MetalComputeEncoder?) {
            stamp_run(sfold, pfold) {
                invoke(sfold.enc, enc, mc.buf[bpool], mc.buf[bpool], mc.buf[bpool], mc.buf[bpool], mc.buf[bpool], mc.buf[bpool], mc.buf[bpool], mc.buf[bpool], mc.buf[bpool], mc.buf[bpool], mc.buf[bgp0], kf,
                    mc.buf[bpool], mc.buf[bpool], mc.buf[bpool], mc.buf[bcv], mc.buf[btape1], mc.buf[btape3], mc.buf[bowed], int64(ds), int64(nvh), 1l)
            }
        }
        return if (!ran_f3)
        check_exact(t, "{tag} the fold alone: the state in place", mc |> dn_state_floats(bpool, 0, sf, half), s_ref)
        check_exact(t, "{tag} the fold alone: the history in place", mc |> plane_as(bpool, 0.0, hf, ha), h_ref)
        for (lt in [(p = btape1, lead = lead1), (p = btape2, lead = lead2), (p = btape3, lead = lead3)]) {
            var inscope whole <- mc |> plane_whole(lt.p)
            var inscope at_lead <- span_of(whole, 0, lt.lead)
            let off = sentinel_off(at_lead)
            to_log(LOG_INFO, "{tag}: {off} of the tape's lead of {lt.lead} off the sentinel, the first at {first_sentinel_off(at_lead)}\n")
            t |> equal(off, 0, "{tag}: the tape's lead of {lt.lead} keeps its sentinel")
        }
    }
}

//! the `k` ids of the largest of row `r`'s `n` logits at `base`, the largest first
def private top_ids(y : array<float>; base, n, k : int) : array<int> {
    var ids : array<int>
    ids |> reserve(k)
    for (_j in range(k)) {
        var best = -1
        for (e in range(n)) {
            continue if (find_index(ids, e) >= 0)
            if (best < 0 || y[base + e] > y[base + best]) {
                best = e
            }
        }
        ids |> push(best)
    }
    return <- ids
}

//! A hyper-connection window's ffn site into its router: the mixer's twin stamp (`MetalHcMixH`) over `rows` rows of `hc` streams
//! - its rows bit for bit the plain mixer's and within 1e-5 of the double mean, its halves the RNE narrow of those rows with the
//! pad rows at their sentinel - then the half router tile (`MetalHalfMulMmTH`) over the twin and the window's half GEMV
//! (`MetalMoeRouterHalfB`) over the rows, the router rows past a lead of NaN halves: both within the half operands' envelope of
//! the double dot and every live row's top-10 picks the same, each row's against the next row's picks the control
def private hc_twin_router_gate(t : T?; var dev, queue; rows, dim, hc, ne : int) {
    let tag = "hc twin router rows={rows} dim={dim} hc={hc} ne={ne}"
    let mp = (rows + 31) / 32 * 32
    let lead = 3   //! NaN router rows ahead of the layer's
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let smix = stamp_of(@@enc_hc_mix)
        let smh = stamp_of(@@enc_hc_mix_h)
        let sgv = stamp_of(@@enc_moe_router_half_b)
        let km = kernel_of(@@enc_gemm_hmm_th)
        var pmix = mc |> keep_stamp(smix, err)
        var pmh = mc |> keep_stamp(smh, err)
        var pgv = mc |> keep_stamp(sgv, err)
        return if (!pso_ok(t, tag, pmix, err) || !pso_ok(t, tag, pmh, err) || !pso_ok(t, tag, pgv, err))
        var pmm = mc |> keep_stamp(km, err)
        return if (!tensor_pso_or_skip(t, tag, pmm, dev, err))
        var inscope xn <- [for (i in range(rows * hc * dim)); 0.8 * hash_unit(uint(i) * 3u + 7u) + 1.3e-3 * float(i % 7)]
        var inscope g <- [for (i in range(rows * hc * dim)); 1.5 * hash_unit(uint(i) * 5u + 11u)]
        var inscope xwant : array<float>
        xwant |> resize(rows * dim)
        for (r in range(rows)) {
            for (i in range(dim)) {
                var acc = 0.0lf
                for (c in range(hc)) {
                    let x = (r * hc + c) * dim + i
                    acc += double(xn[x]) * sigmoid_d(double(g[x]))
                }
                xwant[r * dim + i] = float(acc / double(hc))
            }
        }
        var inscope wh <- [for (i in range((lead + ne) * dim)); i < lead * dim ? float16(uint_bits_to_float(0x7FC00000u)) : float16(0.25 * hash_unit(uint(i) * 13u + 1u))]
        var inscope rb <- [for (_e in range(ne)); 0.0]
        let bxn = mc |> in_(xn)
        let bg = mc |> in_(g)
        let bxb0 = mc |> out_words(mp * dim, -1000.0)
        let bxb1 = mc |> out_words(mp * dim, -1000.0)
        let bxh = mc |> out_words(mp * dim, float16(-1000.0))
        let bw = mc |> in_plain(wh)
        let brb = mc |> in_(rb)
        let byt = mc |> out_words(mp * ne, -1000.0)
        let byg = mc |> out_words(mp * ne, -1000.0)
        let bk = mc |> in_plain([uint(dim)])
        let bn = mc |> in_plain([uint(ne)])
        var pa = GkHcMixArgs(dim = uint(dim), hc = uint(hc), rows = uint(rows))
        var ka = moe_router_args(int64(ne), int64(dim), int64(rows))
        ka.woff = uint(lead * dim)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(smix, pmix) {
                invoke(smix.enc, enc, mc.buf[bxn], mc.buf[bg], mc.buf[bxb0], pa, int64(rows * dim))
            }
            stamp_run(smh, pmh) {
                invoke(smh.enc, enc, mc.buf[bxn], mc.buf[bg], mc.buf[bxb1], mc.buf[bxh], pa, int64(rows * dim))
            }
            invoke(km.enc, enc, pmm, mc.buf[bw], uint64(lead * dim) * 2ul, mc.buf[bxh], 0ul, mc.buf[byt], 0ul, mc.buf[bk], mc.buf[bn], int64(mp), int64(ne))
            stamp_run(sgv, pgv) {
                invoke(sgv.enc, enc, mc.buf[bw], mc.buf[bxb1], mc.buf[byg], mc.buf[brb], ka, int64(ne), int64(rows))
            }
        }
        return if (!ran)
        check_buf(t, "{tag}: the twin stamp's rows against the double mean", mc.buf[bxb1], xwant, Bar(rel = 1e-5, abs_floor = 1e-6), Shape(row_width = dim))
        var inscope xb0 <- buf_download(mc.buf[bxb0], mp * dim, type<float>)
        check_buf_exact(t, "{tag}: the twin stamp's rows are the plain mixer's, the pad rows at the sentinel", mc.buf[bxb1], xb0)
        check_hx_narrow(t, "{tag}: the twin", mc.buf[bxh], mc.buf[bxb1], mp * dim, rows * dim)
        var inscope xh <- [for (v in buf_download(mc.buf[bxb1], rows * dim, type<float>)); float(float16(v))]
        var inscope wr <- [for (i in range(ne * dim)); float(wh[lead * dim + i])]
        var inscope ref <- dense_ref_rows(wr, xh, rows, dim, ne)
        let bar = env_bar(float(dim) * 5.9604645e-8 + 1e-6, ref.env)
        var inscope yt <- buf_download(mc.buf[byt], mp * ne, type<float>)
        var inscope yg <- buf_download(mc.buf[byg], mp * ne, type<float>)
        var inscope ytl <- [for (i in range(rows * ne)); yt[i]]
        var inscope ygl <- [for (i in range(rows * ne)); yg[i]]
        check(t, "{tag}: the half tile over the twin", ytl, ref.want, bar, Shape(row_width = ne), ref.env)
        check(t, "{tag}: the half GEMV over the rows", ygl, ref.want, bar, Shape(row_width = ne), ref.env)
        var unwritten = 0
        for (i in range(rows * ne, mp * ne)) {
            unwritten += yg[i] == -1000.0 ? 0 : 1
        }
        t |> equal(unwritten, 0, "{tag}: the GEMV writes no row past the window's")
        var differ = 0
        var differ_next = 0
        for (r in range(rows)) {
            var inscope pt <- top_ids(yt, r * ne, ne, 10)
            var inscope pg <- top_ids(yg, r * ne, ne, 10)
            var inscope pn <- top_ids(yg, ((r + 1) % rows) * ne, ne, 10)
            for (a, b, c in pt, pg, pn) {
                differ += a != b ? 1 : 0
                differ_next += a != c ? 1 : 0
            }
        }
        t |> equal(differ, 0, "{tag}: the tile's top-10 picks are the GEMV's on every row")
        t |> success(differ_next > rows, "{tag}: control - a row's picks against the next row's differ ({differ_next} picks)")
    }
}

let private MASK_FLASH_BAR = Bar(rel = 2e-3, poison_scaled = true)   //! a weight a half, the products accumulated in float

//! The window's masked one-pass attention (`MetalAttnFlashMask`) at a head of 256: `rows` rows from position `qoff` of `kvh x
//! kvmul` query heads over `kvh` K/V heads, one dispatch; the rows from window row `mrow` on keep `nsel` hashed blocks of
//! those they see (their mask bits, the words past a row's seen blocks zero) and their unfinished block's cells, the rows
//! ahead of it every key. Against the attention in double over exactly those cells, and the masked rows against the gather
//! over the same picks as lists (`enc_attn_gather16_c`, the combine) on the same halves; the flash over every key misses the
//! bar (the control). Q, K and V bound past NaN rows, the keys past the deepest NaN, the mask plane past a lead of all-ones
//! words, the output rows past sentinel rows and before more: the sentinels left as they were. Skips where the matrix unit's
//! lane layout is another generation's (`rows8_probe_ok`). A `kdt` codec runs the codec's masked stamp over the region's bytes
//! (`kv_codec_plane`, the rows past the keys poisoned), its values on the codec's grid (`kv_val`)
def private qsa_mask_flash_gate(t : T?; var dev, queue; kvh, kvmul, qoff, rows, mrow, nsel : int; far : bool = false;
                                kdt : KVDtype = KVDtype.f16) {
    let hs = 256
    let heads = kvh * kvmul
    let qd = heads * hs
    let kvd = kvh * hs
    let ratio = 4
    let nk = qoff + rows
    let lead = 3
    let mw = (nk / ratio + 32) / 32
    let mlead = 5   //! all-ones words ahead of the mask plane
    let mrows = rows - mrow
    let pieces = 1   //! the gather's split of a row's cells: these lists are short, the engine's a piece a 64-cell run at least
    let nanf = uint_bits_to_float(0x7FC00000u)
    let codec = kdt != KVDtype.f16
    assert(!(codec && far), "a codec leg binds its planes near")
    let codec_word = codec ? " {kdt}" : ""
    let tag = "qsa_mask_flash kvh={kvh} kv_mul={kvmul} qoff={qoff} rows={rows} masked from row {mrow} keep {nsel}{far ? " far" : ""}{codec_word}"
    return if (far && !far_room(t, dev, tag, [FAR_BIND_ROOM, FAR_BIND_ROOM]))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        if (!rows8_probe_ok(t, mc, err)) {
            t |> skip("{tag}: the matrix unit's lane layout is not the one the stamp assumes ({err})")
            return
        }
        let kf = kernel_of(@@enc_attn_flash_mask_c)
        let kc = (kdt == KVDtype.tq4 ? kernel_of(@@enc_attn_flash_mask_tq4_c) : kdt == KVDtype.nvfp4 ? kernel_of(@@enc_attn_flash_mask_nv4_c)
            : kdt == KVDtype.f32 ? kernel_of(@@enc_attn_flash_mask_f32_c) : kernel_of(@@enc_attn_flash_mask_q8_c))
        var pso = codec ? (mc |> keep_stamp(kc, err)) : (mc |> keep_stamp(kf, err))
        return if (!tensor_pso_or_skip(t, tag, pso, dev, err))
        let kp = kernel_of(@@enc_attn_flash_c)
        var pso_p = mc |> keep_stamp(kp, err)
        return if (!tensor_pso_or_skip(t, "{tag} (every key)", pso_p, dev, err))
        let sg = stamp_of(@@enc_attn_gather16_c)
        let sgq = stamp_of(@@enc_attn_gather_q_c)
        let sc = stamp_of(@@enc_attncombd_c)
        var pso_g = mc |> keep_stamp(sg, err)
        return if (!pso_ok(t, "{tag} gather", pso_g, err))
        var pso_q = mc |> keep_stamp(sgq, err)
        return if (!pso_ok(t, "{tag} gather q", pso_q, err))
        var pso_c = mc |> keep_stamp(sc, err)
        return if (!pso_ok(t, "{tag} combine", pso_c, err))
        var inscope qh, kh, vh : array<float16>
        qh |> resize((lead + rows) * qd)
        kh |> resize((lead + nk + 16) * kvd)
        vh |> resize((lead + nk + 16) * kvd)
        for (i in range(length(qh))) {
            qh[i] = float16(i < lead * qd ? nanf : float((i * 7 + 3) % 29 - 14) / 256.0)   //! the softmax scale folded: scores of a few units
        }
        for (i in range(length(kh))) {
            let row = i / kvd - lead
            let live = row >= 0 && row < nk
            kh[i] = float16(live ? kv_val(kdt, i, false) : nanf)
            vh[i] = float16(live ? kv_val(kdt, i, true) : nanf)
        }
        var inscope kvals <- [for (i in range(codec ? length(kh) : 0)); i / kvd >= lead && i / kvd < lead + nk ? float(kh[i]) : 1.0e30]
        var inscope vvals <- [for (i in range(codec ? length(vh) : 0)); i / kvd >= lead && i / kvd < lead + nk ? float(vh[i]) : 1.0e30]
        var inscope kb <- codec ? kv_codec_plane(kdt, kvals, kvd, false) : array<uint8>()
        var inscope vb <- codec ? kv_codec_plane(kdt, vvals, kvd, true) : array<uint8>()
        var inscope qf <- [for (i in range(rows * qd)); float(qh[lead * qd + i])]
        var inscope kf32 <- [for (i in range(nk * kvd)); float(kh[lead * kvd + i])]
        var inscope vf32 <- [for (i in range(nk * kvd)); float(vh[lead * kvd + i])]
        var inscope mask <- [for (_ in range(mlead + mrows * mw + mlead)); 0xFFFFFFFFu]
        let lw = nsel + 3
        var inscope lst <- [for (_ in range(mrows * lw)); 0xDEADBEEFu]
        var inscope want <- [for (_ in range((lead + rows + lead) * qd)); -1000.0]
        for (r in range(rows)) {
            let keys = qoff + r + 1
            let seen = keys / ratio
            var inscope kept <- r < mrow ? [for (b in range(seen)); b] : hashed_blocks(0, seen, nsel, 300 + r)
            if (r >= mrow) {
                let m = r - mrow
                for (w in range(mw)) {
                    mask[mlead + m * mw + w] = 0u
                }
                for (b in kept) {
                    mask[mlead + m * mw + b / 32] |= 1u << uint(b % 32)
                }
                var inscope bl <- qsa_kept_list(kept, keys, ratio)
                lst[m * lw] = uint(length(bl))
                for (i, b in count(), bl) {
                    lst[m * lw + 1 + i] = uint(b)
                }
            }
            var inscope cells <- qsa_list_cells(qsa_kept_list(kept, keys, ratio), keys, ratio)
            let n = length(cells)
            var inscope kk <- [for (k in range(n * kvd)); kf32[cells[k / kvd] * kvd + k % kvd]]
            var inscope vv <- [for (k in range(n * kvd)); vf32[cells[k / kvd] * kvd + k % kvd]]
            for (h in range(heads)) {
                attn_row_oracle(qf, r * qd + h * hs, kk, 0, vv, 0, kvd, h, hs, kvmul, n, 1.0, want, (lead + r) * qd + h * hs)
            }
        }
        let ka = AttnArgs(qd = uint(qd), kv_dim = uint(kvd), head_size = uint(hs), kv_mul = uint(kvmul), npos = uint(nk),
            np32 = uint((nk + 15) / 16 * 16), scale = 1.0, qoff = uint(qoff), qrows = uint(rows))
        var ma = attn_flash_mask_args(ka, uint(mw), uint(qoff + mrow), 2u)
        let bq = mc |> in_plain(qh)
        let bk = mc |> row_in(kh, bind_at(far))
        let bv = mc |> row_in(vh, bind_at(far))
        let kvat = bind_at(far) + uint64(lead * kvd * 2)
        let bkc = codec ? (mc |> in_plain(kb)) : bk
        let bvc = codec ? (mc |> in_plain(vb)) : bv
        let kvat_c = codec ? uint64(lead * (length(kb) / (lead + nk + 16))) : kvat   //! the region's rows past the lead, in the codec's row bytes
        let bm = mc |> in_plain(mask)
        let bx = mc |> out_words((lead + rows + lead) * qd, -1000.0)
        let bxp = mc |> out_words((lead + rows + lead) * qd, -1000.0)
        //! the gather over the masked rows' lists: f32 queries, the same halves' values
        let bqf = mc |> in_(qf)
        let bl = mc |> in_plain(lst)
        let bqt = mc |> out_words(int(attn_gather_q_halves(int64(mrows), int64(kvh), int64(hs))), float16(nanf))
        let bpart = mc |> out_words(int(attn_d_part_floats(int64(mrows), int64(heads), int64(hs), int64(pieces))), -1000.0)
        let byg = mc |> out_words(mrows * qd, -1000.0)
        let halves = int(attn_d_halves(int64(hs)))
        var inscope rows_at <- [for (r in range(mrows)); RouteAt(koff = kvat, voff = kvat, cnt = int64(qoff + mrow + r + 1))]
        var inscope routes <- route_table(rows_at)
        let brt = mc |> in_plain(routes)
        let bsink = mc |> in_(plane_of(heads * halves, 0.0))
        var ga = SqAttnTileArgs(lay = 0u, layr = 0ul, kstride = uint(kvd), nheads = uint(heads), kv_mul = uint(kvmul), hs = uint(hs),
            scale = 1.0, qstride = uint(qd), qhs = 0u, gated = 0u, np = uint(pieces), lw = uint(lw), ratio = uint(ratio))
        var kac = SqAttnCombDArgs(nchmax = uint(pieces), nheads = uint(heads * halves), hs = uint(hs / halves), hass = 0u, hdiv = uint(halves))
        let tiles = int64((rows + 31) / 32)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            let (qb, k, v) = (mc.buf[bq], mc.buf[bk], mc.buf[bv])
            if (codec) {
                let (kcb, vcb) = (mc.buf[bkc], mc.buf[bvc])
                invoke(kc.enc, enc, pso, qb, uint64(lead * qd * 2), kcb, kvat_c, vcb, kvat_c, mc.buf[bx], uint64(lead * qd * 4),
                    ma, mc.buf[bm], uint64(mlead * 4), kcb, kvat_c, vcb, kvat_c, tiles, int64(heads))
            } else {
                invoke(kf.enc, enc, pso, qb, uint64(lead * qd * 2), k, kvat, v, kvat, mc.buf[bx], uint64(lead * qd * 4),
                    ma, mc.buf[bm], uint64(mlead * 4), tiles, int64(heads))
            }
            invoke(kp.enc, enc, pso_p, qb, uint64(lead * qd * 2), k, kvat, v, kvat, mc.buf[bxp], uint64(lead * qd * 4),
                attn_flash_whole_args(ka), tiles, int64(heads))
            stamp_run(sgq, pso_q) {
                invoke(sgq.enc, enc, mc.buf[bqf], uint64(mrow * qd * 4), mc.buf[bqt], ga, int64(heads), int64(mrows))
            }
            stamp_run(sg, pso_g) {
                invoke(sg.enc, enc, k, v, mc.buf[bqf], mc.buf[bpart], mc.buf[brt], 0ul, ga, mc.buf[bqt], mc.buf[bl], int64(pieces), int64(kvh), int64(mrows))
            }
            stamp_run(sc, pso_c) {
                invoke(sc.enc, enc, mc.buf[bpart], mc.buf[byg], 0ul, mc.buf[brt], 0ul, kac, mc.buf[bsink], int64(heads * halves), int64(mrows))
            }
        }
        return if (!ran)
        check_buf(t, "{tag}: against the attention in double over the picked cells, the sentinel rows untouched", mc.buf[bx], want, MASK_FLASH_BAR,
            Shape(row_width = qd, head_width = hs))
        var inscope got <- buf_download(mc.buf[bx], (lead + rows + lead) * qd, type<float>)
        var inscope got_m <- [for (i in range(mrows * qd)); got[(lead + mrow) * qd + i]]
        check_buf(t, "{tag}: the masked rows against the gather over the same picks", mc.buf[byg], got_m, MASK_FLASH_BAR, Shape(row_width = qd, head_width = hs))
        var inscope every <- buf_download(mc.buf[bxp], (lead + rows + lead) * qd, type<float>)
        check_exceeds(t, "{tag}: the flash over every key (the mask's control)", every, want, MASK_FLASH_BAR)
    }
}

//! `ref`'s live rows behind `yl` sentinel rows of `nout`, then `tail` sentinel rows: the window's projected rows as the engine
//! lays them past a lead, with a zero envelope on the sentinels
def private qsa_rows_ref(ref : DenseRef; rows, nout, yl, tail : int; sentinel : float) : DenseRef {
    var out : DenseRef
    let n = (yl + rows + tail) * nout
    out.want <- [for (i in range(n)); i >= yl * nout && i < (yl + rows) * nout ? ref.want[i - yl * nout] : sentinel]
    out.env <- [for (i in range(n)); i >= yl * nout && i < (yl + rows) * nout ? ref.env[i - yl * nout] : 0.0]
    return <- out
}

//! `staged_bar` with its poison on the first live element past `at`, scaled by that element's envelope
def private live_poisoned(staged, kdim; env : array<float>; at : int) : Bar {   //! `staged`, `kdim` untyped: the Apple half alone instantiates it
    var b = staged_bar(staged, kdim, env)
    b.poison = env[at] * 0.1 + 1.0
    b.poison_at = at
    return b
}

//! A window's QSA indexer projection both ways into the rows the key, query and score kernels read - window row r at `r nout`
//! past `yl` sentinel rows: the per-segment GEMV (`MetalQsaProj`) over the f32 rows as two segments, the second at `col0 = r1`,
//! and the half conversion (`MetalHalfRows`) then the half tile (`MetalHalfMulMmTH`) over every row of the window padded to 32.
//! The slot's half rows sit past a lead of NaN halves with NaN rows after them, the f32 rows' pad rows are NaN and the twin's at
//! their sentinel; the GEMV within the f32 sum's envelope of the double dot over the f32 rows, its pad rows unwritten; the tile within
//! it over the twin's halves; the tile within the half-input bound of the GEMV; the sentinels ahead and past untouched
def private qsa_proj_tile_gate(t : T?; var dev, queue; rows, dim, r1 : int) {
    let nout = 128 + 4 * 128   //! Flash-Next's key and four query heads
    let mp = (rows + 31) / 32 * 32
    let lead = 5   //! NaN weight rows ahead of the slot's
    let yl = 3     //! sentinel rows ahead of the window's
    let tail = 2
    let tag = "qsa proj tile rows={rows}/{mp} dim={dim} segments 0..{r1}..{rows}"
    let nanf = uint_bits_to_float(0x7FC00000u)
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sgv = stamp_of(@@enc_qsa_rows_gemv)
        let kh = kernel_of(@@enc_half_rows)
        let km = kernel_of(@@enc_gemm_hmm_th)
        var pgv = mc |> keep_stamp(sgv, err)
        return if (!pso_ok(t, tag, pgv, err))
        var ph = mc |> keep_stamp(kh, err)
        return if (!pso_ok(t, tag, ph, err))
        var pmm = mc |> keep_stamp(km, err)
        return if (!tensor_pso_or_skip(t, tag, pmm, dev, err))
        var inscope wh <- [for (i in range((lead + nout + 2) * dim)); i < lead * dim || i >= (lead + nout) * dim ? float16(nanf) : float16(0.06 * hash_unit(uint(i) * 13u + 5u))]
        var inscope x <- [for (i in range(mp * dim)); i < rows * dim ? 1.7 * hash_unit(uint(i) * 7u + 3u) + 3.1e-4 * float(i % 11) : nanf]
        let bw = mc |> in_plain(wh)
        let bx = mc |> in_(x)
        let bxh = mc |> out_words(mp * dim, float16(-1000.0))
        let ylen = (yl + mp + tail) * nout
        let byg = mc |> out_words(ylen, -1000.0)
        let byt = mc |> out_words(ylen, -1000.0)
        let bk = mc |> in_plain([uint(dim)])
        let bn = mc |> in_plain([uint(nout)])
        var ka0 = moe_router_args(int64(nout), int64(dim), int64(r1))
        ka0.woff = uint(lead * dim)
        ka0.obase = uint(yl * nout)
        var ka1 = ka0
        ka1.ncols = uint(rows - r1)
        ka1.col0 = uint(r1)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(sgv, pgv) {
                invoke(sgv.enc, enc, mc.buf[bw], mc.buf[bx], mc.buf[byg], ka0, int64(nout), int64(r1))
                invoke(sgv.enc, enc, mc.buf[bw], mc.buf[bx], mc.buf[byg], ka1, int64(nout), int64(rows - r1))
            }
            invoke(kh.enc, enc, ph, mc.buf[bx], mc.buf[bxh], 0ul, gk_f16_rows_args(uint(rows * dim)), int64((rows * dim + 3) / 4))
            invoke(km.enc, enc, pmm, mc.buf[bw], uint64(lead * dim) * 2ul, mc.buf[bxh], 0ul, mc.buf[byt], uint64(yl * nout) * 4ul,
                mc.buf[bk], mc.buf[bn], int64(mp), int64(nout))
        }
        return if (!ran)
        var inscope wr <- [for (i in range(nout * dim)); float(wh[lead * dim + i])]
        var inscope xl <- [for (i in range(rows * dim)); x[i]]
        var inscope xhl <- [for (v in xl); float(float16(v))]
        var inscope refg <- qsa_rows_ref(dense_ref_rows(wr, xl, rows, dim, nout), rows, nout, yl, mp - rows + tail, -1000.0)
        var inscope reft <- qsa_rows_ref(dense_ref_rows(wr, xhl, rows, dim, nout), rows, nout, yl, 0, -1000.0)
        let at = yl * nout
        check_buf(t, "{tag}: the GEMV's rows against the double dot, its pad rows and the sentinels untouched", mc.buf[byg], refg.want,
            live_poisoned(0, dim, refg.env, at), Shape(row_width = nout), refg.env)
        check_hx_narrow(t, "{tag}: the twin", mc.buf[bxh], mc.buf[bx], mp * dim, rows * dim)
        check_buf(t, "{tag}: the tile's rows against the double dot over the twin, the lead untouched", mc.buf[byt], reft.want,
            live_poisoned(0, dim, reft.env, at), Shape(row_width = nout), reft.env)
        var inscope yt <- buf_download(mc.buf[byt], ylen, type<float>)
        var inscope yg <- buf_download(mc.buf[byg], ylen, type<float>)
        var tail_moved = 0
        for (i in range((yl + mp) * nout, ylen)) {
            tail_moved += yt[i] == -1000.0 ? 0 : 1
        }
        t |> equal(tail_moved, 0, "{tag}: the tile writes no row past the window's padded rows")
        var inscope ytl <- [for (i in range(rows * nout)); yt[at + i]]
        var inscope ygl <- [for (i in range(rows * nout)); yg[at + i]]
        var inscope envl <- [for (i in range(rows * nout)); refg.env[at + i]]
        check(t, "{tag}: the tile within the half-input bound of the GEMV", ytl, ygl, live_poisoned(1, dim, envl, 0), Shape(row_width = nout), envl)
    }
}

def private dn_scan_half_gate(t : T?; var dev, queue; nkh, nvh, npos : int) {
    let ds = 128
    let kd = nkh * ds
    let di = nvh * ds
    let cd = 2 * kd + di
    let tag = "dn prep+scan half npos={npos} nkh={nkh} nvh={nvh}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sprep = stamp_of(@@enc_dn_prep)
        let sscan = stamp_of(@@enc_dn_scan_h)
        var pso_prep = mc |> keep_stamp(sprep, err)
        return if (!pso_ok(t, "dn prep", pso_prep, err))
        var pso_scan = mc |> keep_stamp(sscan, err)
        return if (!pso_ok(t, "dn scan half", pso_scan, err))
        var inscope cv <- [for (k in range(npos * cd)); float((k * 7 + 3) % 29 - 14) / 128.0]   // f16-exact
        var inscope braw <- [for (k in range(npos * nvh)); 0.3 * float(k % 11) - 1.5]
        var inscope graw <- [for (k in range(npos * nvh)); 0.2 * float(k % 13) - 1.0]
        var inscope aa <- [for (k in range(nvh)); -(0.4 + 0.15 * float(k))]
        var inscope dtb <- [for (k in range(nvh)); 0.1 * float(k) - 0.2]
        var inscope st0 <- [for (k in range(nvh * ds * ds)); 0.01 * float(k % 37) - 0.18]
        var inscope(bwant, gwant, owant, stw, stmid) <- dn_rule_oracle(cv, braw, graw, aa, dtb, st0, nkh, nvh, npos, ds)
        var inscope cvh <- [for (v in cv); float16(v)]
        var ka = DnArgs(cd = uint(cd), dconv = 4u, npos = uint(npos), kd = uint(kd), ds = uint(ds),
            nvh = uint(nvh), nkh = uint(nkh), di = uint(di), eps = EPS, qscale = 1.0, bstr = uint(nvh))
        var inscope grp0 <- [0u, uint(npos), 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u]
        var inscope grp1 <- [1u, uint(npos), 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u]
        let bgrp = mc |> in_plain(grp0)
        let bgrp1 = mc |> in_plain(grp1)
        let bcv = mc |> in_plain(cvh)
        let bst = mc |> io_(st0)
        let bbr = mc |> io_(braw)
        let bgr = mc |> io_(graw)
        let baa = mc |> in_(aa)
        let bdt = mc |> in_(dtb)
        let bo = mc |> out_(npos * di)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(sprep, pso_prep) {
                invoke(sprep.enc, enc, mc.buf[bbr], mc.buf[bgr], mc.buf[baa], mc.buf[bdt], ka, int64((npos * nvh + 63) / 64 * 64))
            }
            stamp_run(sscan, pso_scan) {
                invoke(sscan.enc, enc, mc.buf[bcv], 0ul, mc.buf[bst], mc.buf[bbr], 0ul, mc.buf[bgr], 0ul, mc.buf[baa], mc.buf[bdt], mc.buf[bo], mc.buf[bst], mc.buf[bgrp], ka, mc.buf[bst], int64(ds), int64(nvh), 1l)
            }
        }
        return if (!ran)
        check_buf(t, "{tag} beta", mc.buf[bbr], bwant, BAR_FP, Shape(row_width = nvh))
        check_buf(t, "{tag} decay", mc.buf[bgr], gwant, BAR_FP, Shape(row_width = nvh))
        check_buf(t, "{tag} out", mc.buf[bo], owant, BAR_FP, Shape(row_width = di, head_width = ds))
        check_buf(t, "{tag} state", mc.buf[bst], stw, BAR_FP, Shape(row_width = ds))
        //! the template's other forms on this stamp: the state a row back kept in a second plane, the last state landing in
        //! that plane alone, and the rows read from a row offset
        let prep_total = int64((npos * nvh + 63) / 64 * 64)
        let bstm = mc |> out_(nvh * ds * ds)
        if (npos >= 2) {
            mc |> plane_upload(bst, st0)
            mc |> plane_upload(bbr, braw)
            mc |> plane_upload(bgr, graw)
            mc |> plane_refill(bo)
            var kmid = ka
            kmid.mid = 1u
            mc |> cell_record(t, "{tag} mid") $(enc : MetalComputeEncoder?) {
                stamp_run(sprep, pso_prep) {
                    invoke(sprep.enc, enc, mc.buf[bbr], mc.buf[bgr], mc.buf[baa], mc.buf[bdt], kmid, prep_total)
                }
                stamp_run(sscan, pso_scan) {
                    invoke(sscan.enc, enc, mc.buf[bcv], 0ul, mc.buf[bst], mc.buf[bbr], 0ul, mc.buf[bgr], 0ul, mc.buf[baa], mc.buf[bdt], mc.buf[bo], mc.buf[bstm], mc.buf[bgrp], kmid, mc.buf[bst], int64(ds), int64(nvh), 1l)
                }
            }
            check_buf(t, "{tag} mid out", mc.buf[bo], owant, BAR_FP, Shape(row_width = di, head_width = ds))
            check_buf(t, "{tag} mid: the last state", mc.buf[bst], stw, BAR_FP, Shape(row_width = ds))
            check_buf(t, "{tag} mid: the state a row back", mc.buf[bstm], stmid, BAR_FP, Shape(row_width = ds))
        }
        mc |> plane_upload(bst, st0)
        mc |> plane_upload(bbr, braw)
        mc |> plane_upload(bgr, graw)
        mc |> plane_refill(bo)
        mc |> plane_refill(bstm)
        var ksplit = ka
        ksplit.split = 1u
        mc |> cell_record(t, "{tag} split") $(enc : MetalComputeEncoder?) {
            stamp_run(sprep, pso_prep) {
                invoke(sprep.enc, enc, mc.buf[bbr], mc.buf[bgr], mc.buf[baa], mc.buf[bdt], ksplit, prep_total)
            }
            stamp_run(sscan, pso_scan) {
                invoke(sscan.enc, enc, mc.buf[bcv], 0ul, mc.buf[bst], mc.buf[bbr], 0ul, mc.buf[bgr], 0ul, mc.buf[baa], mc.buf[bdt], mc.buf[bo], mc.buf[bstm], mc.buf[bgrp], ksplit, mc.buf[bst], int64(ds), int64(nvh), 1l)
            }
        }
        check_buf(t, "{tag} split out", mc.buf[bo], owant, BAR_FP, Shape(row_width = di, head_width = ds))
        check_buf(t, "{tag} split: the last state lands in the second plane", mc.buf[bstm], stw, BAR_FP, Shape(row_width = ds))
        check_buf_exact(t, "{tag} split: the first plane is left as it was", mc.buf[bst], st0)
        // the one-site [beta | alpha] rows (DnStages.ba_rows): one plane at stride 2 nvh, the decay at goff = nvh, bound at both slots
        let nvh2 = 2 * nvh
        var inscope baw <- [for (k in range(npos * nvh2)); k % nvh2 < nvh ? braw[k / nvh2 * nvh + k % nvh2] : graw[k / nvh2 * nvh + k % nvh2 - nvh]]
        var inscope bawant <- [for (k in range(npos * nvh2)); k % nvh2 < nvh ? bwant[k / nvh2 * nvh + k % nvh2] : gwant[k / nvh2 * nvh + k % nvh2 - nvh]]
        let bba = mc |> io_(baw)
        mc |> plane_upload(bst, st0)
        mc |> plane_refill(bo)
        var kwide = ka
        kwide.bstr = uint(nvh2)
        kwide.goff = uint(nvh)
        mc |> cell_record(t, "{tag} ba rows") $(enc : MetalComputeEncoder?) {
            stamp_run(sprep, pso_prep) {
                invoke(sprep.enc, enc, mc.buf[bba], mc.buf[bba], mc.buf[baa], mc.buf[bdt], kwide, prep_total)
            }
            stamp_run(sscan, pso_scan) {
                invoke(sscan.enc, enc, mc.buf[bcv], 0ul, mc.buf[bst], mc.buf[bba], 0ul, mc.buf[bba], 0ul, mc.buf[baa], mc.buf[bdt], mc.buf[bo], mc.buf[bst], mc.buf[bgrp], kwide, mc.buf[bst], int64(ds), int64(nvh), 1l)
            }
        }
        check_buf(t, "{tag} ba rows: the gates", mc.buf[bba], bawant, BAR_FP, Shape(row_width = nvh2))
        check_buf(t, "{tag} ba rows out", mc.buf[bo], owant, BAR_FP, Shape(row_width = di, head_width = ds))
        check_buf(t, "{tag} ba rows state", mc.buf[bst], stw, BAR_FP, Shape(row_width = ds))
        mc |> plane_upload(bst, st0)   // the row arm below walks from the initial state
        var inscope cvh1 <- [for (k in range((npos + 1) * cd)); k < cd ? float16(100.0) : cvh[k - cd]]
        var inscope braw1 <- [for (k in range((npos + 1) * nvh)); k < nvh ? 50.0 : braw[k - nvh]]
        var inscope graw1 <- [for (k in range((npos + 1) * nvh)); k < nvh ? 50.0 : graw[k - nvh]]
        var inscope bwant1 <- [for (k in range((npos + 1) * nvh)); k < nvh ? 50.0 : bwant[k - nvh]]
        var inscope gwant1 <- [for (k in range((npos + 1) * nvh)); k < nvh ? 50.0 : gwant[k - nvh]]
        let bcv1 = mc |> in_plain(cvh1)
        let bbr1 = mc |> io_(braw1)
        let bgr1 = mc |> io_(graw1)
        let bo1 = mc |> out_(npos * di, di)
        var krow = ka
        krow.row = 1u
        mc |> cell_record(t, "{tag} row") $(enc : MetalComputeEncoder?) {
            stamp_run(sprep, pso_prep) {
                invoke(sprep.enc, enc, mc.buf[bbr1], mc.buf[bgr1], mc.buf[baa], mc.buf[bdt], krow, prep_total)
            }
            stamp_run(sscan, pso_scan) {
                invoke(sscan.enc, enc, mc.buf[bcv1], 0ul, mc.buf[bst], mc.buf[bbr1], 0ul, mc.buf[bgr1], 0ul, mc.buf[baa], mc.buf[bdt], mc.buf[bo1], mc.buf[bst], mc.buf[bgrp1], krow, mc.buf[bst], int64(ds), int64(nvh), 1l)
            }
        }
        check_buf(t, "{tag} row: beta, the row before the offset as it was", mc.buf[bbr1], bwant1, BAR_FP, Shape(row_width = nvh))
        check_buf(t, "{tag} row: decay, the row before the offset as it was", mc.buf[bgr1], gwant1, BAR_FP, Shape(row_width = nvh))
        var inscope orow <- mc |> plane_run(bo1)
        check(t, "{tag} row out", orow, owant, BAR_FP, Shape(row_width = di, head_width = ds))
        var inscope ohead <- mc |> plane_as(bo1, 0.0, di)
        var unwritten = 0
        for (v in ohead) {
            unwritten += v != v ? 1 : 0
        }
        t |> equal(unwritten, di, "{tag} row: the output row before the offset keeps its sentinel")
        check_buf(t, "{tag} row state", mc.buf[bst], stw, BAR_FP, Shape(row_width = ds))
        //! the control: the walk again over the gates it just consumed, the state it left - both moved
        mc |> cell_record(t, "{tag} control") $(enc : MetalComputeEncoder?) {
            stamp_run(sprep, pso_prep) {
                invoke(sprep.enc, enc, mc.buf[bbr], mc.buf[bgr], mc.buf[baa], mc.buf[bdt], ka, int64((npos * nvh + 63) / 64 * 64))
            }
            stamp_run(sscan, pso_scan) {
                invoke(sscan.enc, enc, mc.buf[bcv], 0ul, mc.buf[bst], mc.buf[bbr], 0ul, mc.buf[bgr], 0ul, mc.buf[baa], mc.buf[bdt], mc.buf[bo], mc.buf[bst], mc.buf[bgrp], ka, mc.buf[bst], int64(ds), int64(nvh), 1l)
            }
        }
        t |> success(mc |> rerun_mismatches(bo, owant, 1e-4, 0.0, "{tag} CONTROL(expected-red)") > 0, "{tag} control: gates prepared twice over a moved state must miss")
    }
}

//! the conv rows and history of one group against its own history taps, then the q/k L2 and q pre-scale
def private dn_group_conv_oracle(xq, hist, cw : array<float>; row0, npos, cd, kd, nkh, ds, dconv : int; qscale : float) : tuple<cv : array<float>; h : array<float>> {
    let taps = dconv - 1
    var cv, hw : array<float>
    cv |> resize(npos * cd)
    hw |> resize(cd * taps)
    for (p in range(npos)) {
        for (ch in range(cd)) {
            var acc = 0.0
            for (k in range(dconv)) {
                let sp = p + k - taps
                let xv = sp >= 0 ? xq[(row0 + sp) * cd + ch] : hist[ch * taps + p + k]
                acc += xv * cw[ch * dconv + k]
            }
            cv[p * cd + ch] = acc / (1.0 + exp(-acc))
        }
        l2_norm_rows(unsafe(addr(cv[p * cd])), int64(2 * nkh), int64(ds), EPS)
        for (j in range(kd)) {
            cv[p * cd + j] *= qscale
        }
    }
    for (ch in range(cd)) {
        for (k in range(taps)) {
            let src = npos - taps + k
            hw[ch * taps + k] = src >= 0 ? xq[(row0 + src) * cd + ch] : hist[ch * taps + src + taps]
        }
    }
    return <- (cv <- cv, h <- hw)
}

//! Two groups of rows (two and three) against two states at their own bases in ONE pool buffer, each stage one dispatch
//! over both groups (`ARCHITECTURE_GPU_MTP.md#dn-group-stages`), beta and alpha as one [beta; alpha] plane a row: each group's
//! conv rows, history, scan output and state against its own sequential oracle; the second group's output against the oracle
//! run from the first group's state is the control that must miss
def private dn_groups_gate(t : T?; var dev, queue) {
    let nkh = 2
    let nvh = 4
    let ds = 128
    let dconv = 4
    let kd = nkh * ds
    let di = nvh * ds
    let cd = 2 * kd + di
    let taps = dconv - 1
    let qscale = 1.0 / sqrt(float(ds))
    let rows = 5
    let ssz = nvh * ds * ds
    let hsz = cd * taps
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sconv = stamp_of(@@enc_dn_conv_n)
        let shist = stamp_of(@@enc_dn_conv_hist)
        let sscan = stamp_of(@@enc_dn_scan)
        var pso_conv = mc |> keep_stamp(sconv, err)
        let conv_ok = pso_ok(t, "dn groups conv", pso_conv, err)
        var pso_hist = mc |> keep_stamp(shist, err)
        let hist_ok = pso_ok(t, "dn groups hist", pso_hist, err)
        var pso_scan = mc |> keep_stamp(sscan, err)
        return if (!pso_ok(t, "dn groups scan", pso_scan, err) || !conv_ok || !hist_ok)
        var inscope xq <- [for (k in range(rows * cd)); 0.03 * float(k % 53) - 0.8]
        var inscope cw <- [for (k in range(cd * dconv)); 0.04 * float(k % 23) - 0.4]
        var inscope ba <- [for (k in range(rows * 2 * nvh)); (k / nvh) % 2 == 0 ? 0.3 * float(k % 11) - 1.5 : 0.2 * float(k % 13) - 1.0]
        var inscope aa <- [for (k in range(nvh)); -(0.4 + 0.15 * float(k))]
        var inscope dtb <- [for (k in range(nvh)); 0.1 * float(k) - 0.2]
        //! the pool: [state A | history A | state B | history B]
        var inscope pool <- [for (k in range(2 * (ssz + hsz))); k < ssz + hsz ? 0.01 * float(k % 37) - 0.18 : 0.02 * float(k % 29) - 0.25]
        let sa = 0
        let ha = ssz
        let sb = ssz + hsz
        let hb = 2 * ssz + hsz
        //! group B carries one capture (its record at word 24): after row 2, its state at arena word 0 and its taps rows at ssz
        var inscope grp <- [0u, 2u, uint(sa), uint(sa), uint(ha), uint(ha), 0u, 0u, 0u, 0u, 0u, 0u,
                            2u, 3u, uint(sb), uint(sb), uint(hb), uint(hb), 1u, 24u, 0u, 0u, 0u, 0u,
                            2u, 0u, uint(ssz)]
        var ka = DnArgs(cd = uint(cd), dconv = uint(dconv), npos = uint(rows), kd = uint(kd), ds = uint(ds), nvh = uint(nvh),
            nkh = uint(nkh), di = uint(di), eps = EPS, qscale = qscale, bstr = uint(2 * nvh), goff = uint(nvh))
        let bx = mc |> in_(xq)
        let bw = mc |> in_(cw)
        let bpool = mc |> io_(pool)
        let bgrp = mc |> in_plain(grp)
        let bba = mc |> in_(ba)
        let baa = mc |> in_(aa)
        let bdt = mc |> in_(dtb)
        let by = mc |> out_(rows * cd)
        let bo = mc |> out_(rows * di)
        let bcap = mc |> out_(ssz + hsz)
        let ran = mc |> cell_record(t, "dn groups") $(enc : MetalComputeEncoder?) {
            stamp_run(sconv, pso_conv) {
                invoke(sconv.enc, enc, mc.buf[bx], mc.buf[by], mc.buf[bpool], mc.buf[bw], mc.buf[bgrp], dn_conv_args(ka), dn_conv_n_wgs(int64(cd), 3l), 2l)
            }
            stamp_run(shist, pso_hist) {
                invoke(shist.enc, enc, mc.buf[bx], 0ul, mc.buf[bpool], mc.buf[bpool], mc.buf[bgrp], ka, mc.buf[bcap], int64(cd), 2l)
            }
            stamp_run(sscan, pso_scan) {
                invoke(sscan.enc, enc, mc.buf[by], 0ul, mc.buf[bpool], mc.buf[bba], 0ul, mc.buf[bba], 0ul, mc.buf[baa], mc.buf[bdt], mc.buf[bo], mc.buf[bpool], mc.buf[bgrp], ka, mc.buf[bcap], int64(ds), int64(nvh), 2l)
            }
        }
        return if (!ran)
        var inscope cvw, ow, poolw : array<float>
        poolw := pool
        var inscope wrong : array<float>
        for (gi in range(2)) {
            let row0 = gi == 0 ? 0 : 2
            let np = gi == 0 ? 2 : 3
            let so = gi == 0 ? sa : sb
            let ho = gi == 0 ? ha : hb
            var inscope hist0 <- [for (k in range(hsz)); pool[ho + k]]
            var inscope st0 <- [for (k in range(ssz)); pool[so + k]]
            var inscope(cv, hw) <- dn_group_conv_oracle(xq, hist0, cw, row0, np, cd, kd, nkh, ds, dconv, qscale)
            var inscope braw <- [for (k in range(np * nvh)); ba[(row0 + k / nvh) * 2 * nvh + k % nvh]]
            var inscope graw <- [for (k in range(np * nvh)); ba[(row0 + k / nvh) * 2 * nvh + nvh + k % nvh]]
            var inscope(_, _, o, st, _) <- dn_rule_oracle(cv, braw, graw, aa, dtb, st0, nkh, nvh, np, ds)
            cvw |> push_from(cv)
            ow |> push_from(o)
            for (k in range(ssz)) {
                poolw[so + k] = st[k]
            }
            for (k in range(hsz)) {
                poolw[ho + k] = hw[k]
            }
            if (gi == 1) {
                var inscope sta <- [for (k in range(ssz)); pool[sa + k]]
                var inscope(_, _, ox, _, _) <- dn_rule_oracle(cv, braw, graw, aa, dtb, sta, nkh, nvh, np, ds)
                wrong := ox
            }
        }
        check_buf(t, "dn groups conv rows", mc.buf[by], cvw, BAR_FP, Shape(row_width = cd, head_width = ds))
        check_buf(t, "dn groups out", mc.buf[bo], ow, BAR_FP, Shape(row_width = di, head_width = ds))
        check_buf(t, "dn groups pool: both states and histories", mc.buf[bpool], poolw, BAR_FP, Shape(row_width = ds))
        {
            var inscope hist0 <- [for (k in range(hsz)); pool[hb + k]]
            var inscope st0 <- [for (k in range(ssz)); pool[sb + k]]
            var inscope(cv2, hw2) <- dn_group_conv_oracle(xq, hist0, cw, 2, 2, cd, kd, nkh, ds, dconv, qscale)
            var inscope braw2 <- [for (k in range(2 * nvh)); ba[(2 + k / nvh) * 2 * nvh + k % nvh]]
            var inscope graw2 <- [for (k in range(2 * nvh)); ba[(2 + k / nvh) * 2 * nvh + nvh + k % nvh]]
            var inscope(_, _, _, st2, _) <- dn_rule_oracle(cv2, braw2, graw2, aa, dtb, st0, nkh, nvh, 2, ds)
            var inscope capw : array<float>
            capw |> push_from(st2, hw2)
            check_buf(t, "dn groups capture: group B's state and history after two of its three rows", mc.buf[bcap], capw, BAR_FP, Shape(row_width = ds))
            var inscope capg <- mc |> plane_run(bcap)
            var inscope cap_state <- [for (k in range(ssz)); capg[k]]
            var inscope state3 <- [for (k in range(ssz)); poolw[sb + k]]
            t |> success(all_finite(cap_state) && all_finite(state3), "dn groups capture control: every value it reads is finite")
            var off3 = 0
            for (k in range(ssz)) {
                off3 += abs(capg[k] - poolw[sb + k]) > 1e-3 ? 1 : 0
            }
            t |> success(off3 > 0, "dn groups capture control: the captured state is not the state after all three rows ({off3} elements off)")
        }
        var inscope og <- mc |> plane_run(bo)
        var off = 0
        for (k in range(3 * di)) {
            off += abs(og[2 * di + k] - wrong[k]) > 1e-3 ? 1 : 0
        }
        t |> success(off > 0, "dn groups control: the second group's output against the first group's state misses ({off} elements off)")
    }
}

// The whole recurrent chain vs a sequential CPU mirror — conv+SiLU (history straddle), q/k L2
// norm + q pre-scale, the fused sequential delta rule, the z-gated out-norm — compared at each
// stage's seam so a red localizes to (stage). ds pinned 128 (the serve gate's shape).
def private dn_chain_gate(t : T?; var dev, queue; nkh, nvh, dconv, npos : int; conv_pb : int = 0) {
    let ds = 128
    let kd = nkh * ds
    let di = nvh * ds
    let cd = 2 * kd + di
    let taps = dconv - 1
    let qscale = 1.0 / sqrt(float(ds))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sconv = stamp_of(@@enc_dn_conv)
        let sl2 = stamp_of(@@enc_dn_l2norm)
        let sconv1 = stamp_of(@@enc_dn_conv_n)
        let sconv4 = stamp_of(@@enc_dn_conv_n4)
        var pso_l2 = mc |> keep_stamp(sl2, err)
        let l2_ok = pso_ok(t, "dn l2norm", pso_l2, err)
        var pso_conv1 = mc |> keep_stamp(sconv1, err)
        let conv1_ok = pso_ok(t, "dn conv fused pb1", pso_conv1, err)
        var pso_conv4 = mc |> keep_stamp(sconv4, err)
        return if (!pso_ok(t, "dn conv fused pb4", pso_conv4, err) || !l2_ok || !conv1_ok)
        let shist = stamp_of(@@enc_dn_conv_hist)
        let sscan = stamp_of(@@enc_dn_scan)
        let sgate = stamp_of(@@enc_dn_gate)
        let sgsig = stamp_of(@@enc_dn_gate_sig)
        var pso_conv = mc |> keep_stamp(sconv, err)
        let conv_ok = pso_ok(t, "dn conv", pso_conv, err)
        var pso_hist = mc |> keep_stamp(shist, err)
        let hist_ok = pso_ok(t, "dn hist", pso_hist, err)
        var pso_scan = mc |> keep_stamp(sscan, err)
        let scan_ok = pso_ok(t, "dn scan", pso_scan, err)
        var pso_gate = mc |> keep_stamp(sgate, err)
        let gate_ok = pso_ok(t, "dn gate", pso_gate, err)
        var pso_gate_sig = mc |> keep_stamp(sgsig, err)
        return if (!pso_ok(t, "dn gate sig", pso_gate_sig, err) || !conv_ok || !hist_ok || !scan_ok || !gate_ok)
        // inputs — hash patterns; ssm_a strictly negative (= -exp(A_log)), nonzero history + state
        var inscope xq, hist, cw, braw, graw, aa, dtb, st0, zz, wn : array<float>
        xq |> resize(npos * cd)
        hist |> resize(cd * taps)
        cw |> resize(cd * dconv)
        braw |> resize(npos * nvh)
        graw |> resize(npos * nvh)
        aa |> resize(nvh)
        dtb |> resize(nvh)
        st0 |> resize(nvh * ds * ds)
        zz |> resize(npos * di)
        wn |> resize(ds)
        for (k in range(npos * cd)) {
            xq[k] = 0.03 * float(k % 53) - 0.8
        }
        for (k in range(cd * taps)) {
            hist[k] = 0.05 * float(k % 31) - 0.7
        }
        for (k in range(cd * dconv)) {
            cw[k] = 0.04 * float(k % 23) - 0.4
        }
        for (k in range(npos * nvh)) {
            braw[k] = 0.3 * float(k % 11) - 1.5
            graw[k] = 0.2 * float(k % 13) - 1.0
        }
        for (k in range(nvh)) {
            aa[k] = -(0.4 + 0.15 * float(k))
            dtb[k] = 0.1 * float(k) - 0.2
        }
        for (k in range(nvh * ds * ds)) {
            st0[k] = 0.01 * float(k % 37) - 0.18
        }
        for (k in range(npos * di)) {
            zz[k] = 0.07 * float(k % 27) - 0.9
        }
        for (k in range(ds)) {
            wn[k] = 0.6 + 0.02 * float(k % 17)
        }
        // stage 1 mirror: conv + SiLU (window rows or history straddle), then the history advance
        var inscope cv, hwant : array<float>
        cv |> resize(npos * cd)
        hwant |> resize(cd * taps)
        for (p in range(npos)) {
            for (ch in range(cd)) {
                var acc = 0.0
                for (k in range(dconv)) {
                    let sp = p + k - taps
                    let xv = sp >= 0 ? xq[sp * cd + ch] : hist[ch * taps + p + k]
                    acc += xv * cw[ch * dconv + k]
                }
                cv[p * cd + ch] = acc / (1.0 + exp(-acc))
            }
        }
        // the conv's fused stage 2: per-head L2 over the q/k heads (contiguous at each position's row start), then the q pre-scale
        for (p in range(npos)) {
            unsafe {
                l2_norm_rows(addr(cv[p * cd]), int64(2 * nkh), int64(ds), EPS)
            }
            for (j in range(kd)) {
                cv[p * cd + j] *= qscale
            }
        }
        for (ch in range(cd)) {
            for (k in range(taps)) {
                let src = npos - taps + k
                hwant[ch * taps + k] = src >= 0 ? xq[src * cd + ch] : hist[ch * taps + src + taps]
            }
        }
        // dual-store mirror (npos >= 2): the npos-1 window's history — the MTP verify's shadow store
        var inscope hmid_want : array<float>
        if (npos >= 2) {
            hmid_want |> resize(cd * taps)
            for (ch in range(cd)) {
                for (k in range(taps)) {
                    let src = npos - 1 - taps + k
                    hmid_want[ch * taps + k] = src >= 0 ? xq[src * cd + ch] : hist[ch * taps + src + taps]
                }
            }
        }
        let bx = mc |> in_(xq)
        let bh = mc |> io_(hist)
        let bw = mc |> in_(cw)
        let by = mc |> out_(npos * cd)
        // ONE DnArgs serves all five stages (each ignores the fields it does not read);
        // mid = npos >= 2 arms the dual-store shadow writes in hist and scan
        var ka = DnArgs(cd = uint(cd), dconv = uint(dconv), npos = uint(npos), kd = uint(kd),
            ds = uint(ds), nvh = uint(nvh), nkh = uint(nkh), di = uint(di), eps = EPS,
            qscale = qscale, mid = npos >= 2 ? 1u : 0u, bstr = uint(nvh))
        var inscope grp0 <- [0u, uint(npos), 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u]
        let bgrp = mc |> in_plain(grp0)
        var kn = dn_conv_args(ka)
        mc |> cell_record(t, "dn conv npos={npos} dconv={dconv} pb={conv_pb}") $(enc : MetalComputeEncoder?) {
            if (conv_pb == 1) {
                stamp_run(sconv1, pso_conv1) {
                    invoke(sconv1.enc, enc, mc.buf[bx], mc.buf[by], mc.buf[bh], mc.buf[bw], mc.buf[bgrp], kn, dn_conv_n_wgs(int64(cd), int64(npos)), 1l)
                }
            } elif (conv_pb == 4) {
                stamp_run(sconv4, pso_conv4) {
                    invoke(sconv4.enc, enc, mc.buf[bx], mc.buf[by], mc.buf[bh], mc.buf[bw], mc.buf[bgrp], kn, dn_conv_n_wgs(int64(cd), int64(npos), 4l), 1l)
                }
            } else {
                stamp_run(sconv, pso_conv) {
                    invoke(sconv.enc, enc, mc.buf[bx], mc.buf[bh], mc.buf[bw], mc.buf[by], mc.buf[bgrp], ka, int64(cd), int64(npos), 1l)
                }
                stamp_run(sl2, pso_l2) {
                    invoke(sl2.enc, enc, mc.buf[by], ka, int64(2 * nkh), int64(npos))
                }
            }
        }
        check_buf(t, "dn conv + L2 npos={npos} dconv={dconv} pb={conv_pb}", mc.buf[by], cv, BAR_FP, Shape(row_width = cd, head_width = ds))
        if (conv_pb != 1 && conv_pb != 4) {
            // the twin stamps: the conv and the norm also store each plain f32 row's halves, the norm's over the conv's on the q/k heads
            let sconvh = stamp_of(@@enc_dn_conv_hx)
            let sl2h = stamp_of(@@enc_dn_l2norm_hx)
            var pso_convh = mc |> keep_stamp(sconvh, err)
            var pso_l2h = mc |> keep_stamp(sl2h, err)
            t |> success(pso_convh != null && pso_l2h != null, "dn conv + L2 twin stamps: pipeline: {err}")
            if (pso_convh != null && pso_l2h != null) {
                let byh = mc |> out_(npos * cd)
                let bhh = mc |> out_words(npos * cd, float16(-1000.0))
                mc |> cell_record(t, "dn conv + L2 twin npos={npos} dconv={dconv}") $(enc : MetalComputeEncoder?) {
                    stamp_run(sconvh, pso_convh) {
                        invoke(sconvh.enc, enc, mc.buf[bx], mc.buf[bh], mc.buf[bw], mc.buf[byh], mc.buf[bgrp], ka, mc.buf[bhh], int64(cd), int64(npos), 1l)
                    }
                    stamp_run(sl2h, pso_l2h) {
                        invoke(sl2h.enc, enc, mc.buf[byh], ka, mc.buf[bhh], int64(2 * nkh), int64(npos))
                    }
                }
                check_buf(t, "dn conv + L2 twin npos={npos} dconv={dconv}: the f32 rows", mc.buf[byh], cv, BAR_FP, Shape(row_width = cd, head_width = ds))
                check_hx_narrow(t, "dn conv + L2 twin npos={npos} dconv={dconv}: the halves", mc.buf[bhh], mc.buf[byh], npos * cd, npos * cd)
            }
        }
        let bhm = npos >= 2 ? (mc |> out_words(cd * taps, -1000.0)) : bh
        mc |> cell_record(t, "dn hist npos={npos}") $(enc : MetalComputeEncoder?) {
            stamp_run(shist, pso_hist) {
                invoke(shist.enc, enc, mc.buf[bx], 0ul, mc.buf[bh], mc.buf[bhm], mc.buf[bgrp], ka, mc.buf[bh], int64(cd), 1l)
            }
        }
        check_buf(t, "dn hist npos={npos}", mc.buf[bh], hwant, BAR_FP, Shape(row_width = taps))
        if (npos >= 2) {
            check_buf(t, "dn hist mid npos={npos}", mc.buf[bhm], hmid_want, BAR_FP, Shape(row_width = taps))
        }
        // stage 3 mirror: the sequential delta rule per v-head (k-heads fan via h % nkh)
        var inscope(_, _, owant, stw, stmid) <- dn_rule_oracle(cv, braw, graw, aa, dtb, st0, nkh, nvh, npos, ds)
        let bst = mc |> io_(st0)
        let bbr = mc |> in_(braw)
        let bgr = mc |> in_(graw)
        let baa = mc |> in_(aa)
        let bdt = mc |> in_(dtb)
        let bo = mc |> out_(npos * di)
        let bstm = npos >= 2 ? (mc |> out_words(nvh * ds * ds, -1000.0)) : bst
        mc |> cell_record(t, "dn scan npos={npos} nkh={nkh} nvh={nvh}") $(enc : MetalComputeEncoder?) {
            stamp_run(sscan, pso_scan) {
                invoke(sscan.enc, enc, mc.buf[by], 0ul, mc.buf[bst], mc.buf[bbr], 0ul, mc.buf[bgr], 0ul, mc.buf[baa], mc.buf[bdt], mc.buf[bo], mc.buf[bstm], mc.buf[bgrp], ka, mc.buf[bst], int64(ds), int64(nvh), 1l)
            }
        }
        check_buf(t, "dn scan npos={npos} out", mc.buf[bo], owant, BAR_FP, Shape(row_width = di, head_width = ds))
        check_buf(t, "dn scan npos={npos} state", mc.buf[bst], stw, BAR_FP, Shape(row_width = ds))
        if (npos >= 2) {
            check_buf(t, "dn scan npos={npos} mid state", mc.buf[bstm], stmid, BAR_FP, Shape(row_width = ds))
        }
        // stage 4 mirror: per-head RMS with the shared weight, ⊙ SiLU(z)
        var inscope gwant : array<float>
        gwant |> resize(npos * di)
        for (p in range(npos)) {
            for (h in range(nvh)) {
                let hb = p * di + h * ds
                unsafe {
                    rmsnorm(addr(gwant[hb]), addr<float const?>(owant[hb]), addr<float const?>(wn[0]), int64(ds), EPS)
                }
                for (j in range(ds)) {
                    let zv = zz[hb + j]
                    gwant[hb + j] *= zv / (1.0 + exp(-zv))
                }
            }
        }
        let bz = mc |> in_(zz)
        let bwn = mc |> in_(wn)
        var gka = GkDnGateArgs(nvh = uint(nvh), di = uint(di), ds = uint(ds), o_off = ka.row * uint(di), z_off = ka.row * uint(di), eps = ka.eps)
        mc |> cell_record(t, "dn gate npos={npos}") $(enc : MetalComputeEncoder?) {
            stamp_run(sgate, pso_gate) {
                invoke(sgate.enc, enc, mc.buf[bz], mc.buf[bo], mc.buf[bwn], gka, int64(nvh), int64(npos))
            }
        }
        check_buf(t, "dn gate npos={npos}", mc.buf[bo], gwant, BAR_FP, Shape(row_width = di, head_width = ds))
        // the twin stamp: the gate over the scan oracle's raw rows again, its f32 rows the plain stamp's and its halves theirs
        let sgateh = stamp_of(@@enc_dn_gate_hx)
        var pso_gateh = mc |> keep_stamp(sgateh, err)
        t |> success(pso_gateh != null, "dn gate twin stamp: pipeline: {err}")
        if (pso_gateh != null) {
            let boh2 = mc |> io_(owant)
            let bohh = mc |> out_words(npos * di, float16(-1000.0))
            mc |> cell_record(t, "dn gate twin npos={npos}") $(enc : MetalComputeEncoder?) {
                stamp_run(sgateh, pso_gateh) {
                    invoke(sgateh.enc, enc, mc.buf[bz], mc.buf[boh2], mc.buf[bwn], mc.buf[bohh], gka, int64(nvh), int64(npos))
                }
            }
            check_buf(t, "dn gate twin npos={npos}: the f32 rows", mc.buf[boh2], gwant, BAR_FP, Shape(row_width = di, head_width = ds))
            check_hx_narrow(t, "dn gate twin npos={npos}: the halves", mc.buf[bohh], mc.buf[boh2], npos * di, npos * di)
        }
        // the σ(z) stamp (qwen4exp) on the scan oracle's rows, so its leg stands without the scan: the
        // same norm, the gate a sigmoid; the silu form's oracle is the control it must miss
        var inscope gsig : array<float>
        gsig |> resize(npos * di)
        for (p in range(npos)) {
            for (h in range(nvh)) {
                let hb = p * di + h * ds
                unsafe {
                    rmsnorm(addr(gsig[hb]), addr<float const?>(owant[hb]), addr<float const?>(wn[0]), int64(ds), EPS)
                }
                for (j in range(ds)) {
                    gsig[hb + j] *= 1.0 / (1.0 + exp(-zz[hb + j]))
                }
            }
        }
        let bos = mc |> io_(owant)
        mc |> cell_record(t, "dn gate sig npos={npos}") $(enc : MetalComputeEncoder?) {
            stamp_run(sgsig, pso_gate_sig) {
                invoke(sgsig.enc, enc, mc.buf[bz], mc.buf[bos], mc.buf[bwn], gka, int64(nvh), int64(npos))
            }
        }
        check_buf(t, "dn gate sig npos={npos}", mc.buf[bos], gsig, BAR_FP, Shape(row_width = di, head_width = ds))
        t |> success(mc |> rerun_mismatches(bos, gwant, 1e-4, 0.0, "dn gate sig npos={npos} CONTROL(expected-red)") > 0, "dn gate sig control: the silu form's rows must miss")
    }
}

// The 2x-wide [q|gate] deinterleave + the σ(g) out-gate — trivial mirrors, bit-exact.
def private dn_deint_sigmul_gate(t : T?; var dev, queue; nh, hs, npos : int) {
    let qd = nh * hs
    let tag = "dn_deint_sigmul nh={nh} hs={hs} npos={npos}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sde = stamp_of(@@enc_dn_deint)
        var pso_de = mc |> keep_stamp(sde, err)
        return if (!pso_ok(t, "dn deint", pso_de, err))
        let qs = qd + 64          // a wider destination row stride (the qkv panel form)
        var inscope qg, qwant, gwant : array<float>
        qg |> resize(npos * 2 * qd)
        qwant |> resize(npos * qd)
        gwant |> resize(npos * qd)
        for (k in range(npos * 2 * qd)) {
            qg[k] = 0.09 * float(k % 43) - 1.7
        }
        for (p in range(npos)) {
            for (i in range(qd)) {
                let h = i / hs
                let ii = i % hs
                qwant[p * qd + i] = qg[p * 2 * qd + h * 2 * hs + ii]
                gwant[p * qd + i] = qg[p * 2 * qd + h * 2 * hs + hs + ii]
            }
        }
        let bqg = mc |> in_(qg)
        let bq = mc |> out_(npos * qs)
        let bgt = mc |> out_(npos * qd)
        var ka = DnDeintArgs(hs = uint(hs), qd = uint(qd), qs = uint(qs))
        let dran = mc |> cell_record(t, "dn deint") $(enc : MetalComputeEncoder?) {
            stamp_run(sde, pso_de) {
                invoke(sde.enc, enc, mc.buf[bqg], mc.buf[bq], mc.buf[bgt], ka, int64(qd), int64(npos))
            }
        }
        return if (!dran)
        // the pad tail of each destination row is unwritten — compare only the written columns
        var inscope qall <- mc |> plane_run(bq)
        var inscope qgot <- [for (k in range(npos * qd)); qall[(k / qd) * qs + k % qd]]
        check(t, "{tag} q", qgot, qwant, BAR_EXACT, Shape(row_width = qd, head_width = hs))
        check_buf(t, "{tag} gate", mc.buf[bgt], gwant, BAR_EXACT, Shape(row_width = qd, head_width = hs))
        // sigmul: x ⊙ σ(g) on the deinterleaved gate rows
        var inscope xv, swant : array<float>
        xv |> resize(npos * qd)
        swant |> resize(npos * qd)
        for (k in range(npos * qd)) {
            xv[k] = 0.06 * float(k % 39) - 1.1
            swant[k] = xv[k] / (1.0 + exp(-gwant[k]))
        }
        var inscope sgot <- ew2_gate(t, dev, queue, "sigmul", stamp_of(@@enc_sigmul), xv, gwant, swant, false) $(enc : MetalComputeEncoder?; bx, by, btot, bone : MetalBuffer?; n : int64) {   // the gate rows the deint compare held exact
            enc_sigmul(enc, bx, 0ul, by, 0ul, btot, n)
        }
        // ... and the stamp that writes its rows as halves too
        let shx = stamp_of(@@enc_sigmul_hx)
        var pso_hx = mc |> keep_stamp(shx, err)
        return if (!pso_ok(t, "sigmul hx", pso_hx, err))
        let bx = mc |> io_(xv)
        let bg = mc |> in_(gwant)
        let btot = mc |> in_plain([uint(npos * qd)])
        let bh = mc |> out_words(npos * qd, float16(-1000.0))
        let hran = mc |> cell_record(t, "sigmul hx") $(enc : MetalComputeEncoder?) {
            stamp_run(shx, pso_hx) {
                invoke(shx.enc, enc, mc.buf[bx], 0ul, mc.buf[bg], 0ul, mc.buf[btot], mc.buf[bh], int64(npos * qd))
            }
        }
        return if (!hran)
        check_buf_exact(t, "{tag} hx rows", mc.buf[bx], sgot)
        check_hx_narrow(t, "{tag} hx halves", mc.buf[bh], mc.buf[bx], npos * qd, npos * qd)
    }
}

//! the routed combine's shared-expert stamp (`MetalMoeCombineSh`): row p sums its k slots' down rows under the selection rows'
//! weights, then adds the shared expert's row under the sigmoid of its gate logit, read at p gs + go of the logits rows
def private combine_sh_gate(t : T?; var dev, queue; npos, dim, k, gs, go : int) {
    let tag = "moe_combine_sh npos={npos} dim={dim} k={k} gs={gs} go={go}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_moe_combine_sh)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope sel, dn, sh, gv, want : array<float>
        sel |> resize(npos * 2 * k)
        dn |> resize(npos * k * dim)
        sh |> resize(npos * dim)
        gv |> resize(npos * gs)
        want |> resize(npos * dim)
        for (i in range(npos * 2 * k)) {
            sel[i] = 0.11 * float(i % 7) + 0.05
        }
        for (i in range(npos * k * dim)) {
            dn[i] = 0.03 * float(i % 53) - 0.8
        }
        for (i in range(npos * dim)) {
            sh[i] = 0.07 * float(i % 41) - 1.3
        }
        for (i in range(npos * gs)) {
            gv[i] = 0.6 * float(i % 11) - 3.0
        }
        for (p in range(npos)) {
            for (i in range(dim)) {
                var acc = 0.0
                for (j in range(k)) {
                    acc += sel[p * 2 * k + k + j] * dn[(p * k + j) * dim + i]
                }
                want[p * dim + i] = acc + sh[p * dim + i] / (1.0 + exp(-gv[p * gs + go]))
            }
        }
        let bacc = mc |> out_(npos * dim)
        let bsel = mc |> in_(sel)
        let bdn = mc |> in_(dn)
        let bsh = mc |> in_(sh)
        let bg = mc |> in_(gv)
        var ka = moe_comb_args(int64(dim), int64(k), int64(gs), int64(go))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bacc], mc.buf[bsel], mc.buf[bdn], mc.buf[bsh], mc.buf[bg], ka, int64(dim), int64(npos))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bacc], want, BAR_FP, Shape(row_width = dim))
    }
}

//! The gemma-4 MoE step's three stamps against `g4_comb_ref` over `npos` rows `dim` wide, `k` slots a row whose weights sit in
//! the selection rows (past the k picks): the decode stamp (the slots at p k + j, the next norm's row in f32) and its f16-twin
//! stamp, the window's stamp (the slots through a permutation, no norm out) and the window's over rows the route summed
//! (`presummed`); each residual moved off its input, the twin the RNE narrow of the f32 row, the slot map's step the control
//! the presummed rows' device step misses
def private moe_comb_g4_gate(t : T?; var dev, queue; npos, dim, k : int) {
    let tag = "moe_comb_g4 npos={npos} dim={dim} k={k}"
    let eps = 1.0e-6
    let ascale = 0.75
    var inscope sel : array<uint>
    var inscope sw <- [for (i in range(npos * k)); 0.125 + float(i % 5) * 0.25]
    var inscope ident <- [for (i in range(npos * k)); uint(i)]
    var inscope perm <- [for (i in range(npos * k)); uint((i * 7) % (npos * k))]
    sel |> resize(npos * 2 * k)
    for (p in range(npos)) {
        for (j in range(k)) {
            sel[p * 2 * k + j] = uint(j)
            sel[p * 2 * k + k + j] = float_bits_to_uint(sw[p * k + j])
        }
    }
    var inscope dn <- row_fill(npos * k * dim, 7, 0, 0.13, 5.5, 93)
    var inscope dense <- row_fill(npos * dim, 5, 0, 0.2, 3.0, 41)
    var inscope xs <- row_fill(npos * dim, 11, 0, 0.1, 1.7, 37)
    var inscope summed <- row_fill(npos * dim, 13, 0, 0.11, 4.5, 59)
    var inscope wn <- [for (i in range(4 * dim)); 0.5 + float((i * 3) % 7) * 0.125]
    var inscope wor : array<float>   //! the oracle's row order: the next norm, the dense post, the routed post, the post-FFN
    wor |> reserve(4 * dim)
    wor |> push_from([for (i in range(dim)); wn[3 * dim + i]])
    wor |> push_from([for (i in range(dim)); wn[dim + i]])
    wor |> push_from([for (i in range(dim)); wn[i]])
    wor |> push_from([for (i in range(dim)); wn[2 * dim + i]])
    var want <- g4_comb_ref(dim, k, npos, ident, sw, dn, dense, xs, wor, eps, ascale, false)
    var wantp <- g4_comb_ref(dim, k, npos, perm, sw, dn, dense, xs, wor, eps, ascale, false)
    var wants <- g4_comb_ref(dim, k, npos, perm, sw, summed, dense, xs, wor, eps, ascale, true)
    var ka = moe_g4_args(int64(dim), int64(k), eps, ascale, false)
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_moe_comb_g4)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let bx = mc |> io_(xs)
        let bsel = mc |> in_plain(sel)
        let bdn = mc |> in_(dn)
        let bden = mc |> in_(dense)
        let bwn = mc |> in_(wn)
        let by = mc |> out_(npos * dim)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bx], mc.buf[bsel], mc.buf[bdn], mc.buf[bden], mc.buf[bwn], mc.buf[by], ka, int64(npos))
            }
        }
        return if (!ran)
        var inscope gx <- buf_download(mc.buf[bx], npos * dim, type<float>)
        t |> success(mismatch_approx(gx, xs) > 0, "{tag}: the in-place residual rows moved off their input")
        check_buf(t, "{tag} residual", mc.buf[bx], want.x, BAR_APPROX, Shape(row_width = dim))
        check_buf(t, "{tag} next norm", mc.buf[by], want.y, BAR_APPROX, Shape(row_width = dim))
    }
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_moe_comb_g4_hx)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let bx = mc |> io_(xs)
        let bsel = mc |> in_plain(sel)
        let bdn = mc |> in_(dn)
        let bden = mc |> in_(dense)
        let bwn = mc |> in_(wn)
        let by = mc |> out_(npos * dim)
        let bh = mc |> out_words(npos * dim / 2, NAN_SENTINEL_BITS)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bx], mc.buf[bsel], mc.buf[bdn], mc.buf[bden], mc.buf[bwn], mc.buf[by], mc.buf[bh], ka, int64(npos))
            }
        }
        return if (!ran)
        check_buf(t, "{tag} hx: next norm", mc.buf[by], want.y, BAR_APPROX, Shape(row_width = dim))
        check_hx_narrow(t, "{tag} hx: the f16 twin", mc.buf[bh], mc.buf[by], npos * dim, npos * dim)
    }
    var kps = moe_g4_args(int64(dim), int64(k), eps, ascale, true)
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_moe_comb_g4_pf)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let bx = mc |> io_(xs)
        let bperm = mc |> in_plain(perm)
        let bsel = mc |> in_plain(sel)
        let bdn = mc |> in_(dn)
        let bsum = mc |> in_(summed)
        let bden = mc |> in_(dense)
        let bwn = mc |> in_(wn)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bx], mc.buf[bperm], mc.buf[bsel], mc.buf[bdn], mc.buf[bden], mc.buf[bwn], ka, int64(npos))
            }
        }
        return if (!ran)
        check_buf(t, "{tag} pf: residual", mc.buf[bx], wantp.x, BAR_APPROX, Shape(row_width = dim))
        mc |> plane_upload(bx, xs)
        let ran2 = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bx], mc.buf[bperm], mc.buf[bsel], mc.buf[bsum], mc.buf[bden], mc.buf[bwn], kps, int64(npos))
            }
        }
        return if (!ran2)
        check_buf(t, "{tag} pf presummed: residual", mc.buf[bx], wants.x, BAR_APPROX, Shape(row_width = dim))
        var inscope gx <- buf_download(mc.buf[bx], npos * dim, type<float>)
        t |> success(mismatch_approx(gx, wantp.x) > 0, "{tag}: the slot map's step misses the presummed rows' device step")
    }
    delete want
    delete wantp
    delete wants
}

//! a routing of npos tokens over k distinct experts each, from a seeded walk; the per-expert counts the bucket rail pads
def private routed_counts(npos, k, ne : int; seed : uint) : array<int> {
    var counts : array<int>
    counts |> resize(ne)
    var st = seed
    for (_tok in range(npos)) {
        var picked : array<int>
        while (length(picked) < k) {
            st = st * 1664525u + 1013904223u
            let e = int((st >> 8u) % uint(ne))
            if (find_index(picked, e) < 0) {
                picked |> push(e)
                counts[e]++
            }
        }
        delete picked
    }
    return <- counts
}

[test(description = "pf_moe_padded_rows hits its pinned values and bounds the bucket rail pad (padded_bases) over seeded routings, reached exactly at least once, with a one-row-fewer bound falling under the rail as the tightness control")]
def test_moe_padded_bound(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        t |> equal(pf_moe_padded_rows(0l, 256l), 0l, "no routed rows pad to nothing")
        t |> equal(pf_moe_padded_rows(16l, 256l), 512l, "2 tokens x 8 slots: 16 experts at most, a 32-row tile each")
        t |> equal(pf_moe_padded_rows(64l, 256l), 2048l, "8 tokens: 64 tiles at most")
        t |> equal(pf_moe_padded_rows(4096l, 256l), ((4096l + 256l * 31l + 31l) / 32l) * 32l, "past one row an expert the bound is the old worst case")
        t |> equal(pf_moe_padded_rows(4096l, 256l), 12032l, "...which rounds every expert's pad in")
        // the bound against the bucket rail's own padded prefix (padded_bases is the kernel's CPU twin) over seeded routings
        var tight = 0
        let shapes <- [(npos = 2, k = 8, ne = 256), (npos = 8, k = 8, ne = 256), (npos = 40, k = 8, ne = 256), (npos = 64, k = 8, ne = 256),
            (npos = 300, k = 8, ne = 256), (npos = 1024, k = 8, ne = 256), (npos = 16, k = 4, ne = 60), (npos = 3, k = 8, ne = 512), (npos = 700, k = 10, ne = 512)]
        for (sh in shapes) {
            let npos = sh.npos
            let k = sh.k
            let ne = sh.ne
            for (seed in [11u, 29u, 83u]) {
                var counts <- routed_counts(npos, k, ne, seed)
                var pb <- padded_bases(counts)
                let bound = pf_moe_padded_rows(int64(npos * k), int64(ne))
                t |> success(int64(pb.pad) <= bound, "npos={npos} k={k} ne={ne} seed={seed}: the rail pads to {pb.pad} rows under the bound {bound}")
                if (int64(pb.pad) == bound) {
                    tight++
                    //! the control re-runs the compare with one routed row fewer: the rail's pad then sits above that bound
                    t |> success(int64(pb.pad) > pf_moe_padded_rows(int64(npos * k) - 1l, int64(ne)), "npos={npos} k={k} ne={ne} seed={seed}: a bound for one row fewer sits under the rail's {pb.pad}")
                }
                delete counts
                delete pb
            }
        }
        t |> success(tight > 0, "the bound is reached ({tight} routings pad to it exactly - every routed expert distinct)")
        // the control: the old worst case stands above the bound wherever fewer tokens than experts route
        t |> success(((16l + 256l * 31l + 31l) / 32l) * 32l > pf_moe_padded_rows(16l, 256l), "the worst case over every expert sits above the bound at 2 tokens")
    } else {
        t |> skip("das_metal is not built on this platform")
    }
}

//! the transducer's LSTM gates (`GkRnntPred`, GATES) against `rnnt_gates_ref`: the first layer off the predictor input at h
//! parity 0, the second off the first's new hidden at parity 1, then a state that asks no predictor step and one already done -
//! the pair and the cells bit for bit as they were; the halves exact, the double reference within `RC_PRED_BAR` - 1e-5 relative,
//! where the device's f32 dot of at most 128 halves-exact products and its sigmoid / tanh walk under 1e-6 (`_rnnt_oracle.das`)
def private rnnt_gates_gate(t : T?; var dev, queue; sh : RcShape) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        with_metal_cell(dev, queue) $(var mc : MetalCell) {
            var err : string
            let kd = kernel_of(@@enc_rnnt_gates)
            var pso = mc |> keep_stamp(kd, err)
            return if (!pso_ok(t, "rnnt_gates", pso, err))
            var inscope fx <- rnnt_fixture(sh)
            let bwh = mc |> in_plain(fx.wh)
            let bwf = mc |> in_(fx.wf)
            let bxin = mc |> in_(fx.xin)
            for (leg in fixed_array(int4(0, 0, 1, 0), int4(1, 1, 1, 0), int4(0, 0, 0, 0), int4(1, 0, 1, 1))) {
                let layer = leg.x
                let cur = leg.y
                let active = leg.z != 0 && leg.w == 0
                let tag = "rnnt_gates {rc_tag(sh)} layer {layer} parity {cur} need {leg.z} done {leg.w}"
                var inscope st <- rnnt_state(0, 0, leg.w, leg.z, cur, 0)
                var inscope hb_in <- rnnt_gates_input(fx, layer, cur, active)
                let bst = mc |> in_plain(st)
                let bhb = mc |> io_(hb_in)
                let bcb = mc |> io_(fx.cb)
                var ka = rnnt_gates_args(fx, layer)
                let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                    invoke(kd.enc, enc, pso, mc.buf[bst], mc.buf[bwh], mc.buf[bwf], mc.buf[bxin], mc.buf[bhb], mc.buf[bcb], ka, int64((sh.pd + 7) / 8))
                }
                return if (!ran)
                rnnt_gates_verify(t, tag, mc |> plane_run(bhb), mc |> plane_run(bcb), fx, layer, cur, active)
            }
        }
    }
}

//! joint.pred (`GkRnntPred`, GATES off) against `rnnt_proj_ref` over the last layer's new hidden at both parities, then a state
//! that asks no predictor step: the output keeps its sentinel
def private rnnt_proj_gate(t : T?; var dev, queue; sh : RcShape) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        with_metal_cell(dev, queue) $(var mc : MetalCell) {
            var err : string
            let kd = kernel_of(@@enc_rnnt_proj)
            var pso = mc |> keep_stamp(kd, err)
            return if (!pso_ok(t, "rnnt_proj", pso, err))
            var inscope fx <- rnnt_fixture(sh)
            let bwh = mc |> in_plain(fx.wh)
            let bwf = mc |> in_(fx.wf)
            let bhb = mc |> in_(fx.hb)
            for (leg in fixed_array(int2(0, 1), int2(1, 1), int2(0, 0))) {
                let tag = "rnnt_proj {rc_tag(sh)} parity {leg.x} need {leg.y}"
                var inscope st <- rnnt_state(0, 0, 0, leg.y, leg.x, 0)
                let bst = mc |> in_plain(st)
                let bpred = mc |> out_(sh.jd)
                var ka = fx.pa
                let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                    invoke(kd.enc, enc, pso, mc.buf[bst], mc.buf[bwh], mc.buf[bwf], mc.buf[bhb], mc.buf[bpred], ka, int64((sh.jd + 7) / 8))
                }
                return if (!ran)
                rnnt_proj_verify(t, tag, mc |> plane_run(bpred), fx, leg.x, leg.y != 0)
            }
        }
    }
}

//! the joint's window (`GkRnntJoint`) against `rnnt_joint_ref`: eight frames from frame 0 with the encoder projection's bias
//! added, three frames before the clip's end off a biased projection, then a done clip writing nothing
def private rnnt_joint_gate(t : T?; var dev, queue; sh : RcShape) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        with_metal_cell(dev, queue) $(var mc : MetalCell) {
            var err : string
            let kd = kernel_of(@@enc_rnnt_joint)
            var pso = mc |> keep_stamp(kd, err)
            return if (!pso_ok(t, "rnnt_joint", pso, err))
            var inscope fx <- rnnt_fixture(sh)
            let benc = mc |> in_(fx.encp)
            let bwf = mc |> in_(fx.wf)
            let bpred = mc |> in_(fx.pred)
            let bjw = mc |> in_plain(fx.jw)
            for (leg in fixed_array(int3(0, 1, 0), int3(RC_FRAMES - 3, 0, 0), int3(2, 1, 1))) {
                let tag = "rnnt_joint {rc_tag(sh)} t0 {leg.x} eb_on {leg.y} done {leg.z}"
                var inscope st <- rnnt_state(leg.x, 0, leg.z, 1, 0, 0)
                let bst = mc |> in_plain(st)
                let blg = mc |> out_(8 * sh.lstride)
                var ka = fx.pa
                ka.eb_on = uint(leg.y)
                let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                    invoke(kd.enc, enc, pso, mc.buf[bst], mc.buf[benc], mc.buf[bwf], mc.buf[bpred], mc.buf[bjw], mc.buf[blg], ka, int64(sh.nblk * 4))
                }
                return if (!ran)
                rnnt_joint_verify(t, tag, mc |> plane_run(blg), fx, leg.x, leg.y != 0, leg.z == 0)
            }
        }
    }
}

//! the greedy pick (`GkRnntPick`) against `rnnt_pick_ref` on every case of `rnnt_pick_cases`: the state words, the record and
//! the next input
def private rnnt_pick_gate(t : T?; var dev, queue; sh : RcShape) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        with_metal_cell(dev, queue) $(var mc : MetalCell) {
            var err : string
            let kd = kernel_of(@@enc_rnnt_pick)
            var pso = mc |> keep_stamp(kd, err)
            return if (!pso_ok(t, "rnnt_pick", pso, err))
            var inscope fx <- rnnt_fixture(sh)
            let bwf = mc |> in_(fx.wf)
            var inscope cases <- rnnt_pick_cases(fx)
            for (c in cases) {
                let tag = "rnnt_pick {rc_tag(sh)} {c.tag}"
                var inscope want <- rnnt_pick_ref(c.lg, c.st0, fx, c.pa)
                let bst = mc |> in_plain(c.st0)
                let blg = mc |> in_(c.lg)
                let bxin = mc |> out_(sh.pd)
                let btoks = mc |> out_words(int(c.pa.cap) * 8, NAN_SENTINEL_BITS)
                var ka = c.pa
                let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                    invoke(kd.enc, enc, pso, mc.buf[bst], mc.buf[blg], mc.buf[bwf], mc.buf[bxin], mc.buf[btoks], ka)
                }
                return if (!ran)
                var inscope st <- mc |> plane_as(bst, 0u, int(GK_RNNT_ST_WORDS))
                var inscope toks <- mc |> plane_as(btoks, 0u, int(c.pa.cap) * 8)
                rnnt_pick_verify(t, tag, c, st, toks, mc |> plane_run(bxin), want)
            }
        }
    }
}

[test(description = "The four Metal transducer decode stamps (LSTM gates, joint.pred, joint window, greedy pick) match their CPU references at both fixture shapes: values within 1e-5 relative, skipped legs, state words and records exact")]
def test_metal_rnnt_kernels(t : T?) {
    t |> run("the transducer decode's four stamps == their CPU references, at both fixture shapes (`rc_shapes`)") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            with_metal_gate(t) $(var dev : MetalDevice?; var queue : MetalCommandQueue?) {
                for (sh in rc_shapes()) {
                    rnnt_gates_gate(t, dev, queue, sh)
                    rnnt_proj_gate(t, dev, queue, sh)
                    rnnt_joint_gate(t, dev, queue, sh)
                    rnnt_pick_gate(t, dev, queue, sh)
                }
            }
        } else {
            t |> skip("das_metal is not built on this platform")
        }
    }
}

//! The CTC head's pick (`MetalCtcPick` on `GkCtcPick`, `enc_ctc_pick`) against the CPU row loop: at 34 classes over 64-wide rows (one stride
//! of the 256 threads, the pad unread), at 1025 over 1088 (a tail past four strides) and at 257 with row 0 all NaN - which
//! must pick class 0, its plog not compared. Every row's class exact, its plog within 1e-5 relative (a float sum of at most
//! 1025 exps against the double one, its rounding walk near 1e-6 of a plog of order 1); every record written. The control a
//! poisoned bias element, the input side, moving a pick or a plog off the reference.
def private ctc_pick_gate(t : T?; var dev, queue) {
    for (c in ctc_pick_cases()) {
        let tag = "ctc_pick nc {c.x} rows {c.y} ldl {c.z}{c.w != 0 ? " NaN row" : ""}"
        with_metal_cell(dev, queue) $(var mc : MetalCell) {
            var err : string
            let kd = kernel_of(@@enc_ctc_pick)
            var pso = mc |> keep_stamp(kd, err)
            return if (!pso_ok(t, tag, pso, err))
            var inscope fx <- ctc_pick_fix(c.x, c.y, c.z, c.w != 0)
            let want = ctc_pick_ref(fx)
            let bl = mc |> in_(fx.lg)
            let bw = mc |> in_(fx.wb)
            let bo = mc |> out_words(fx.rows * 2, NAN_SENTINEL_BITS)
            var ka = GkCtcPickArgs(nc = uint(fx.nc), ldl = uint(fx.ldl), boff = uint(fx.boff))
            for (leg in range(2)) {
                if (leg == 1) {
                    fx.wb[fx.boff + 3] += 40.0
                    mc |> plane_upload(bw, fx.wb)
                    mc |> plane_refill(bo)
                }
                let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                    invoke(kd.enc, enc, pso, mc.buf[bl], mc.buf[bw], mc.buf[bo], ka, int64(fx.rows))
                }
                return if (!ran)
                var inscope got <- mc |> plane_as(bo, 0u, fx.rows * 2)
                let r0 = c.w != 0 ? 1 : 0
                var inscope toks <- [for (r in range(r0, fx.rows)); got[r * 2]]
                var inscope wtoks <- [for (r in range(r0, fx.rows)); want.tok[r]]
                var inscope plogs <- [for (r in range(r0, fx.rows)); uint_bits_to_float(got[r * 2 + 1])]
                var inscope wplogs <- [for (r in range(r0, fx.rows)); want.plog[r]]
                let bar = Bar(rel = 1e-5, abs_floor = 1e-6, poison_scaled = true)
                if (leg == 0) {
                    var unwritten = 0
                    for (r in range(fx.rows)) {
                        unwritten += got[r * 2] == NAN_SENTINEL_BITS ? 1 : 0
                    }
                    t |> equal(unwritten, 0, "{tag}: every row's record written")
                    check_exact(t, "{tag}: each row's class", toks, wtoks)
                    check(t, "{tag}: each row's plog", plogs, wplogs, bar, FLAT_SHAPE)
                    if (c.w != 0) {
                        t |> equal(got[0], 0u, "{tag}: the NaN row picks class 0")
                    }
                } else {
                    let moved = mismatch_exact(toks, wtoks) + check_count(plogs, wplogs, bar)
                    t |> success(moved > 0, "{tag}: the control - a poisoned bias element moves {moved} picks or plogs off the reference")
                }
            }
        }
    }
}

[test(description = "The Metal CTC pick returns the CPU row loop's class exactly and its plog within 1e-5 relative at 34, 257 and 1025 classes, writes every record, picks class 0 on an all-NaN row, and a poisoned bias moves the result")]
def test_metal_ctc_pick_kernel(t : T?) {
    t |> run("the CTC head's pick == the CPU row loop, a NaN row picking class 0") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            with_metal_gate(t) $(var dev : MetalDevice?; var queue : MetalCommandQueue?) {
                ctc_pick_gate(t, dev, queue)
            }
        } else {
            t |> skip("das_metal is not built on this platform")
        }
    }
}

//! The Bergamot step's embed rows off the classifier's Q8_0 blocks (`MetalNmtEmbedQ8` on `GkNmtEmbedQ8`, `enc_nmt_embed_q8`)
//! against `nmt_q8_embed_ref`, bit for bit: the encoder's form over four ids at positions 0..3 (a `NMT_NO_TOKEN` row among them)
//! and the step's form, one row whose token and position the state words name; the table at a byte off the block grid
//! (`nmt_q8_blob`), the plane sized to the 256-lane grid past the rows, its slack under the sentinel. The control a poisoned
//! quant of a gathered row.
def private nmt_embed_gate(t : T?; var dev, queue) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        for (step in [false, true]) {
            let tag = "nmt_embed_q8 {step ? "step" : "encode"}"
            with_metal_cell(dev, queue) $(var mc : MetalCell) {
                var err : string
                let kd = kernel_of(@@enc_nmt_embed_q8)
                var pso = mc |> keep_stamp(kd, err)
                return if (!pso_ok(t, tag, pso, err))
                var inscope fx <- nmt_q8_fix()
                var inscope blob <- nmt_q8_blob(fx)
                var inscope ids <- step ? [5u, 2u, 0u, 1u] : [3u, NMT_NO_TOKEN, 0u, 4u]
                let rows = step ? 1 : 4
                let n = rows * NMT_Q8_D
                var inscope want_ids <- step ? [2u] : [3u, NMT_NO_TOKEN, 0u, 4u]
                let scale = sqrt(float(NMT_Q8_D))
                let bids = mc |> in_plain(ids)
                let bq = mc |> in_plain(blob)
                let bpos = mc |> in_(fx.pos)
                let bx = mc |> out_(n, 0, nmt_slack(n))
                var ka = GkNmtEmbedArgs(d = uint(NMT_Q8_D), rows = uint(rows), emb_off = uint(NMT_Q8_BLOB_PAD + NMT_Q8_LEAD / 32 * 34),
                    scale = scale, from_state = step ? 1u : 0u)
                for (leg in range(2)) {
                    if (leg == 1) {
                        let at = NMT_Q8_LEAD + int(want_ids[0]) * NMT_Q8_D + 3
                        fx.q[at] = uint8(uint(fx.q[at]) ^ 0x40u)
                        var inscope poisoned <- nmt_q8_blob(fx)
                        mc |> plane_upload(bq, poisoned)
                        mc |> plane_refill(bx)
                    }
                    let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                        invoke(kd.enc, enc, pso, mc.buf[bids], mc.buf[bq], mc.buf[bq], mc.buf[bpos], mc.buf[bx], ka, int64(n))
                    }
                    return if (!ran)
                    var inscope got <- mc |> plane_run(bx)
                    var inscope fresh <- nmt_q8_fix()
                    var inscope want <- nmt_q8_embed_ref(fresh, want_ids, step ? 5 : 0, scale)
                    if (leg == 0) {
                        check_exact(t, "{tag}: the rows", got, want)
                    } else {
                        check_exceeds(t, "{tag}: the control - a poisoned quant of a gathered row moves the rows", got, want, BAR_EXACT)
                    }
                    var inscope whole <- mc |> plane_whole(bx)
                    nmt_check_slack(t, "{tag} leg {leg}", whole, n)
                }
            }
        }
    }
}

//! The SSRU cell (`MetalNmtSsru` on `GkNmtSsru`, `enc_nmt_ssru`) on layer 1 of two cells against `nmt_ssru_ref` at 1e-6 relative
//! (the device's exp against the CPU's), at a width off the thread grid: the cells after it - moved off their input past the bar -
//! and the output row; layer 0's cells and the cell plane's slack kept, the output row's slack under the sentinel. The control a
//! poisoned forget-bias element moving the rows, through `check_exceeds`.
def private nmt_ssru_gate(t : T?; var dev, queue) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let tag = "nmt_ssru"
        with_metal_cell(dev, queue) $(var mc : MetalCell) {
            var err : string
            let kd = kernel_of(@@enc_nmt_ssru)
            var pso = mc |> keep_stamp(kd, err)
            return if (!pso_ok(t, tag, pso, err))
            var inscope fx <- nmt_ssru_fix()
            var inscope want <- nmt_ssru_ref(fx)
            let slack = nmt_slack(NMT_FIX_D)
            var inscope cell_in <- at_base(fx.cell, 0, slack)
            let bh = mc |> in_(fx.h)
            let bwn = mc |> in_(fx.wn)
            let bcell = mc |> io_(fx.cell, 0, slack)
            let bo = mc |> out_(NMT_FIX_D, 0, slack)
            var ka = GkNmtSsruArgs(d = uint(NMT_FIX_D), bf_off = uint(NMT_FIX_LEAD), cell_off = uint(NMT_FIX_D))
            let bar = Bar(rel = 1e-6, abs_floor = 1e-6, poison_scaled = true)
            let moved_at = NMT_FIX_D + 5
            t |> success(moved_off(want.cell, fx.cell, moved_at, bar), "{tag}: the reference's layer-1 cell {moved_at} sits past the bar off its input ({want.cell[moved_at]} from {fx.cell[moved_at]})")
            for (leg in range(2)) {
                if (leg == 1) {
                    fx.wn[NMT_FIX_LEAD + 5] += 2.0
                    mc |> plane_upload(bwn, fx.wn)
                    mc |> plane_upload(bcell, fx.cell)
                    mc |> plane_refill(bo)
                }
                let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                    invoke(kd.enc, enc, pso, mc.buf[bh], mc.buf[bwn], mc.buf[bcell], mc.buf[bo], ka, int64(NMT_FIX_D))
                }
                return if (!ran)
                var inscope o <- mc |> plane_run(bo)
                var inscope cell <- mc |> plane_run(bcell)
                if (leg == 0) {
                    check_rows(t, "{tag}: the output row", o, want.o, bar, FLAT_ROWS)
                    check_rows(t, "{tag}: the cells", cell, want.cell, bar, FLAT_ROWS)
                    t |> success(moved_off(cell, fx.cell, moved_at, bar), "{tag}: the device's layer-1 cell {moved_at} moved off its input ({cell[moved_at]} from {fx.cell[moved_at]})")
                } else {
                    check_exceeds(t, "{tag}: the control - a poisoned forget bias moves the output row", o, want.o, bar)
                }
                var inscope ow <- mc |> plane_whole(bo)
                nmt_check_slack(t, "{tag} output leg {leg}", ow, NMT_FIX_D)
                var inscope cw <- mc |> plane_whole(bcell)
                nmt_check_kept(t, "{tag} cells leg {leg}: layer 0 and the slack", cw, cell_in, NMT_FIX_D, NMT_FIX_D)
            }
        }
    }
}

//! The greedy pick (`MetalNmtPick` on `GkNmtPick`, `enc_nmt_pick`) against `nmt_pick_ref` at vocabularies of 200 (under one
//! 256-lane stride), 1000 and 32000: a plain step, a tie picking the lower index, the end token, the cap's last step and a done
//! sentence - the state words and the whole record plane exact, `NMT_PICK_SLACK` words past the cap among them. The control, on
//! every case, `nmt_pick_poisoned`: the bias at index 7 past every logit (a done case reopened), the device's words then those of
//! the poisoned case's reference and off the clean case's.
def private nmt_pick_gate(t : T?; var dev, queue) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        for (nv in [200, 1000, 32000]) {
            var inscope cases <- nmt_pick_cases(nv)
            for (c in cases) {
                let tag = "nmt_pick nv {nv} {c.tag}"
                with_metal_cell(dev, queue) $(var mc : MetalCell) {
                    var err : string
                    let kd = kernel_of(@@enc_nmt_pick)
                    var pso = mc |> keep_stamp(kd, err)
                    return if (!pso_ok(t, tag, pso, err))
                    var inscope pc <- nmt_pick_poisoned(c)
                    let nrec = int(c.cap) + NMT_PICK_SLACK
                    let blg = mc |> in_(c.lg)
                    let bwb = mc |> in_(c.wb)
                    let bst = mc |> in_plain(c.st)
                    let btoks = mc |> out_words(nrec, NMT_NO_TOKEN)
                    var ka = GkNmtPickArgs(nv = uint(nv), boff = uint(NMT_FIX_LEAD), eos = c.eos, cap = c.cap)
                    for (leg in range(2)) {
                        if (leg == 1) {
                            mc |> plane_upload(bwb, pc.wb)
                            mc |> plane_upload(bst, pc.st)
                            mc |> plane_refill(btoks)
                        }
                        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                            invoke(kd.enc, enc, pso, mc.buf[blg], mc.buf[bwb], mc.buf[bst], mc.buf[btoks], ka)
                        }
                        return if (!ran)
                        var inscope st <- mc |> plane_as(bst, 0u, int(NMT_ST_WORDS))
                        var inscope toks <- mc |> plane_as(btoks, 0u, nrec)
                        if (leg == 0) {
                            nmt_pick_check(t, tag, st, toks, c)
                        } else {
                            nmt_pick_check(t, "{tag} poisoned", st, toks, pc)
                            nmt_pick_moved(t, tag, st, toks, c)
                        }
                    }
                }
            }
        }
    }
}

//! the remainders past whole 128-row tiles at every op height of the wide stamp: 1-8, 9-16, 17-32, 33-64, 65-96, 97-127
//! rows, an empty expert, one of whole tiles alone, and experts of whole tiles plus a remainder
let private REM_WIDE_COUNTS = fixed_array(0, 3, 8, 9, 16, 17, 32, 33, 64, 65, 96, 97, 127, 128, 131, 168, 356, 129)

[test(description = "The routed tall pair's wide remainder stamp (THW: one threadgroup an expert's remainder, one op at its padded height) writes every live row bit for bit as the THR stamp does behind the 128-row stamp - the f32 rows of the plain store, and the f32 rows and halves of the gated store - on every split-format expert twin (the superblock, per-32, affine and low-bit members) over remainders at every op height, an empty expert and whole tiles with and without a remainder; read one row off, the wide run's remainder rows differ from THR's")]
def test_metal_moe_rem_wide(t : T?) {
    t |> run("the wide remainder == the THR remainder, bit for bit") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            with_metal_gate(t) $(var dev : MetalDevice?; var queue : MetalCommandQueue?) {
                var inscope counts <- [for (c in REM_WIDE_COUNTS); c]
                moe_rem_wide_gate(t, dev, queue, KqFmt.iq2xs, 256, 128, counts)   //! Flash-Next's gate and up
                moe_rem_wide_gate(t, dev, queue, KqFmt.iq3xxs, 512, 64, counts)   //! two superblocks a row
                moe_rem_wide_gate(t, dev, queue, KqFmt.iq4nl32, 128, 128, counts)   //! Flash-Next's down
                for (f in [KqFmt.k2, KqFmt.k3, KqFmt.k4, KqFmt.k5, KqFmt.k6, KqFmt.tq1, KqFmt.tq2, KqFmt.iq1s, KqFmt.iq1m, KqFmt.iq2xxs,
                        KqFmt.iq2s, KqFmt.iq3s, KqFmt.iq3s4, KqFmt.iq4xs, KqFmt.iq4nl, KqFmt.q40, KqFmt.nv4]) {
                    moe_rem_wide_gate(t, dev, queue, f, 256, 64, counts)
                }
                for (f in [KqFmt.q51, KqFmt.q4032, KqFmt.q5032, KqFmt.mlx4, KqFmt.mlx8, KqFmt.mlx4b, KqFmt.mlx8b, KqFmt.q20, KqFmt.q10]) {
                    moe_rem_wide_gate(t, dev, queue, f, 128, 64, counts)
                }
            }
        } else {
            t |> skip("das_metal is not built on this platform")
        }
    }
}

[test(description = "The Metal Bergamot step stamps match their CPU references: embed rows and greedy pick bit for bit, the SSRU cell within 1e-6 relative, plane slack kept, and a poisoned table, bias or forget-bias element moves each result")]
def test_metal_nmt_kernels(t : T?) {
    t |> run("the Bergamot step's three stamps == their CPU references") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            with_metal_gate(t) $(var dev : MetalDevice?; var queue : MetalCommandQueue?) {
                nmt_embed_gate(t, dev, queue)
                nmt_ssru_gate(t, dev, queue)
                nmt_pick_gate(t, dev, queue)
            }
        } else {
            t |> skip("das_metal is not built on this platform")
        }
    }
}
