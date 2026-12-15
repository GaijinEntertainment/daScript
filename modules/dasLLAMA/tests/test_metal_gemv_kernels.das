options gen2
options stack = 524288   // every dasLLAMA program root takes this budget
options _function_length = 0        // per-kernel gates: fixture + builder dispatch + oracle compare, one flat run each
options _cyclomatic_complexity = 0  // same — the arm ladders follow the kernel's own binding/variant axes
options _dasllama_internal = true
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends

require dastest/testing_boost public
require ?das_metal dasllama/dasllama_metal_kernels  // the kq GEMV / KqMv / MoeGemv kernel set (Apple builds)
require ?das_metal dasllama/dasllama_metal_common   // g_dev - the pair walk rides the decode PSOs, so its buffers live on the decode device
require ?das_metal metal/das_metal_boost  // device/pipeline/buffer plumbing + the leak gate
require ?das_metal _metal_kernel_common   // the MetalCell record, check_buf, the device shells, kq plane builders
require dasllama/dasllama_common   // nolint:STYLE030,LINT019 — MTP_MAX_ROWS, the verify's row cap the tiler's third tile reaches (das_metal half)
require _compares   // Bar: the cells' bars
require dasllama/dasllama_kqformat   // KqFmt: the per-format stamp tables' key
require _kernel_oracles   // dense_ref_env, strided_ref: the GEMV references with their envelope
require dasllama/dasllama_convert   // dequant_b32_plane_block: an affine fat plane's weights after its quant bytes flip
require math

// The K-quant decode GEMV corpus (single-stream KqGemv K4/K5/K5C/K6, the small-batch KqMv
// B2/B4/B8 twins, the expert-indexed MoeGemv stamps over every kq format, the dense q8
// row-per-simdgroup form) vs a CPU reference on synthetic planes:
// random bit patterns are valid quant data, scales come from finite f16 values, and the truth
// side dequants each row through the SHIPPED dequant_k*_plane_superblock (the same math the
// loaders and repack verifiers trust) and dots in double. Float GPU accumulation reassociates,
// so the compare bar rides each output's DOT ENVELOPE (sum |w·x| — the test_metal_gemm_vs_portable
// precedent): |gpu-cpu| <= max(2e-4 * env, 1e-3). y buffers are sentinel-filled and compared
// WHOLE, so a write outside the guarded rows/columns is a red, not silence. Without das_metal in
// the build, or with no Metal device, every check skips; a far cell skips by name where the device makes no buffer of its
// planes' length or cannot hold them all.

let private BAR_Q8_APPROX = Bar(rel = 1e-4)   //! the fused W1|W3 outputs: the activation's transcendentals against the double oracle
let private BAR_F16_STORE = Bar(rel = 1e-3, poison_scaled = true)   //! the f16 regions: the store rounds at 2^-11 relative

//! the single-stream kq GEMV stamp of a variant: a format's own stamp, the compact k5 twin (`k5c`) or a grid format's f4
//! twin (the `f4` suffix)
def private kq_gemv_stamp(vform) {   //! generic, as the gates are: the Apple half alone instantiates it
    if (vform == "k4") return stamp_of(@@enc_kq_k4_c)
    if (vform == "k5") return stamp_of(@@enc_kq_k5_c)
    if (vform == "k5c") return stamp_of(@@enc_kq_k5c_c)
    if (vform == "iq4xs") return stamp_of(@@enc_kq_iq4xs_c)
    if (vform == "iq3s4") return stamp_of(@@enc_kq_iq3s4_c)
    if (vform == "k3") return stamp_of(@@enc_kq_k3_c)
    if (vform == "iq3s") return stamp_of(@@enc_kq_iq3s_c)
    if (vform == "iq3sf4") return stamp_of(@@enc_kq_iq3s_f4_c)
    if (vform == "iq3xxs") return stamp_of(@@enc_kq_iq3xxs_c)
    if (vform == "iq3xxsf4") return stamp_of(@@enc_kq_iq3xxs_f4_c)
    if (vform == "q40") return stamp_of(@@enc_kq_q40_c)
    if (vform == "nv4") return stamp_of(@@enc_kq_nv4_c)
    if (vform == "iq4nl") return stamp_of(@@enc_kq_iq4nl_c)
    if (vform == "k2") return stamp_of(@@enc_kq_k2_c)
    if (vform == "tq2") return stamp_of(@@enc_kq_tq2_c)
    if (vform == "iq1s") return stamp_of(@@enc_kq_iq1s_c)
    if (vform == "iq1m") return stamp_of(@@enc_kq_iq1m_c)
    if (vform == "tq1") return stamp_of(@@enc_kq_tq1_c)
    if (vform == "iq2s") return stamp_of(@@enc_kq_iq2s_c)
    if (vform == "iq2xs") return stamp_of(@@enc_kq_iq2xs_c)
    if (vform == "iq2xxs") return stamp_of(@@enc_kq_iq2xxs_c)
    if (vform == "iq2xxsf4") return stamp_of(@@enc_kq_iq2xxs_f4_c)
    return stamp_of(@@enc_kq_k6_c)
}

def private kq_gemv_gate(t : T?; var dev, queue; vform : string; n, d : int) {
    let fmt = vform == "k4" ? 4 : (vform == "k6" ? 6 : (vform == "iq4xs" ? 44 : (vform == "iq3s4" ? 35 : (vform == "k3" ? 3 : (vform == "iq3s" || vform == "iq3sf4" ? 33 : (vform == "iq3xxs" || vform == "iq3xxsf4" ? 34 : (vform == "q40" ? 40 : (vform == "nv4" ? 49 : (vform == "iq4nl" ? 45 : (vform == "iq2s" ? 23 : (vform == "iq2xs" ? 24 : (vform == "iq2xxs" || vform == "iq2xxsf4" ? 25 : (vform == "k2" ? 2 : (vform == "tq2" ? 22 : (vform == "tq1" ? 21 : (vform == "iq1s" ? 13 : (vform == "iq1m" ? 16 : 5)))))))))))))))))
    let tag = "kq_gemv_{vform} n={n} d={d}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = kq_gemv_stamp(vform)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let nb = n / 256
        let nsb = d * nb
        var inscope kq, ks : array<uint8>
        kq_fill_planes(fmt, nsb, kq, ks)
        var inscope xv : array<float>
        xv |> resize(n)
        for (i in range(n)) {
            xv[i] = 0.11 * float(i % 41) - 2.2
        }
        var inscope ref <- dense_ref_env(1, n, d, xv) $(r; var wrow) {
            kq_row_ref(fmt, r * nb, nb, nsb, kq, ks, wrow)
        }
        let bks = mc |> in_plain(ks)
        let bkq = mc |> in_plain(kq)
        let bx = mc |> in_(xv)
        let by = mc |> out_words(d, -1000.0)
        let bn = mc |> in_plain([uint(n)])
        let bd = mc |> in_plain([uint(d)])
        let doff = kq_split_doff(fmt, nsb)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bks], doff, mc.buf[bks], 0ul, mc.buf[bkq], 0ul, mc.buf[bx], 0ul, mc.buf[by], 0ul, mc.buf[bn], mc.buf[bd], int64(d), int64(n))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], ref.want, env_bar(2e-4, ref.env), FLAT_SHAPE, ref.env)
    }
}

// ===== the small-batch KqMv twins (B2/B4/B8 x K4/K5/K6): y[col * ys + row] =====

//! the B2 small-batch kq GEMV stamp of a format
def private kq_mvb2_stamp(f) {
    if (f == KqFmt.iq2xxs) return stamp_of(@@enc_kq_mvb2_iq2xxs_c)
    if (f == KqFmt.iq2xs) return stamp_of(@@enc_kq_mvb2_iq2xs_c)
    if (f == KqFmt.iq2s) return stamp_of(@@enc_kq_mvb2_iq2s_c)
    if (f == KqFmt.q40) return stamp_of(@@enc_kq_mvb2_q40_c)
    if (f == KqFmt.nv4) return stamp_of(@@enc_kq_mvb2_nv4_c)
    if (f == KqFmt.iq4nl) return stamp_of(@@enc_kq_mvb2_iq4nl_c)
    if (f == KqFmt.k2) return stamp_of(@@enc_kq_mvb2_k2_c)
    if (f == KqFmt.tq2) return stamp_of(@@enc_kq_mvb2_tq2_c)
    if (f == KqFmt.iq1s) return stamp_of(@@enc_kq_mvb2_iq1s_c)
    if (f == KqFmt.iq1m) return stamp_of(@@enc_kq_mvb2_iq1m_c)
    if (f == KqFmt.tq1) return stamp_of(@@enc_kq_mvb2_tq1_c)
    if (f == KqFmt.iq3xxs) return stamp_of(@@enc_kq_mvb2_iq3xxs_c)
    if (f == KqFmt.iq3s) return stamp_of(@@enc_kq_mvb2_iq3s_c)
    if (f == KqFmt.k3) return stamp_of(@@enc_kq_mvb2_k3_c)
    if (f == KqFmt.iq4xs) return stamp_of(@@enc_kq_mvb2_iq4xs_c)
    if (f == KqFmt.iq3s4) return stamp_of(@@enc_kq_mvb2_iq3s4_c)
    if (f == KqFmt.k4) return stamp_of(@@enc_kq_mvb2_k4_c)
    if (f == KqFmt.k5) return stamp_of(@@enc_kq_mvb2_k5_c)
    return stamp_of(@@enc_kq_mvb2_k6_c)
}

//! the B4 small-batch kq GEMV stamp of a format
def private kq_mvb4_stamp(f) {
    if (f == KqFmt.iq2xxs) return stamp_of(@@enc_kq_mvb4_iq2xxs_c)
    if (f == KqFmt.iq2xs) return stamp_of(@@enc_kq_mvb4_iq2xs_c)
    if (f == KqFmt.iq2s) return stamp_of(@@enc_kq_mvb4_iq2s_c)
    if (f == KqFmt.q40) return stamp_of(@@enc_kq_mvb4_q40_c)
    if (f == KqFmt.nv4) return stamp_of(@@enc_kq_mvb4_nv4_c)
    if (f == KqFmt.iq4nl) return stamp_of(@@enc_kq_mvb4_iq4nl_c)
    if (f == KqFmt.k2) return stamp_of(@@enc_kq_mvb4_k2_c)
    if (f == KqFmt.tq2) return stamp_of(@@enc_kq_mvb4_tq2_c)
    if (f == KqFmt.iq1s) return stamp_of(@@enc_kq_mvb4_iq1s_c)
    if (f == KqFmt.iq1m) return stamp_of(@@enc_kq_mvb4_iq1m_c)
    if (f == KqFmt.tq1) return stamp_of(@@enc_kq_mvb4_tq1_c)
    if (f == KqFmt.iq3xxs) return stamp_of(@@enc_kq_mvb4_iq3xxs_c)
    if (f == KqFmt.iq3s) return stamp_of(@@enc_kq_mvb4_iq3s_c)
    if (f == KqFmt.k3) return stamp_of(@@enc_kq_mvb4_k3_c)
    if (f == KqFmt.iq4xs) return stamp_of(@@enc_kq_mvb4_iq4xs_c)
    if (f == KqFmt.iq3s4) return stamp_of(@@enc_kq_mvb4_iq3s4_c)
    if (f == KqFmt.k4) return stamp_of(@@enc_kq_mvb4_k4_c)
    if (f == KqFmt.k5) return stamp_of(@@enc_kq_mvb4_k5_c)
    return stamp_of(@@enc_kq_mvb4_k6_c)
}

//! the B8 small-batch kq GEMV stamp of a format
def private kq_mvb8_stamp(f) {
    if (f == KqFmt.iq2xxs) return stamp_of(@@enc_kq_mvb8_iq2xxs_c)
    if (f == KqFmt.iq2xs) return stamp_of(@@enc_kq_mvb8_iq2xs_c)
    if (f == KqFmt.iq2s) return stamp_of(@@enc_kq_mvb8_iq2s_c)
    if (f == KqFmt.q40) return stamp_of(@@enc_kq_mvb8_q40_c)
    if (f == KqFmt.nv4) return stamp_of(@@enc_kq_mvb8_nv4_c)
    if (f == KqFmt.iq4nl) return stamp_of(@@enc_kq_mvb8_iq4nl_c)
    if (f == KqFmt.k2) return stamp_of(@@enc_kq_mvb8_k2_c)
    if (f == KqFmt.tq2) return stamp_of(@@enc_kq_mvb8_tq2_c)
    if (f == KqFmt.iq1s) return stamp_of(@@enc_kq_mvb8_iq1s_c)
    if (f == KqFmt.iq1m) return stamp_of(@@enc_kq_mvb8_iq1m_c)
    if (f == KqFmt.tq1) return stamp_of(@@enc_kq_mvb8_tq1_c)
    if (f == KqFmt.iq3xxs) return stamp_of(@@enc_kq_mvb8_iq3xxs_c)
    if (f == KqFmt.iq3s) return stamp_of(@@enc_kq_mvb8_iq3s_c)
    if (f == KqFmt.k3) return stamp_of(@@enc_kq_mvb8_k3_c)
    if (f == KqFmt.iq4xs) return stamp_of(@@enc_kq_mvb8_iq4xs_c)
    if (f == KqFmt.iq3s4) return stamp_of(@@enc_kq_mvb8_iq3s4_c)
    if (f == KqFmt.k4) return stamp_of(@@enc_kq_mvb8_k4_c)
    if (f == KqFmt.k5) return stamp_of(@@enc_kq_mvb8_k5_c)
    return stamp_of(@@enc_kq_mvb8_k6_c)
}

def private kq_mvb_gate(t : T?; var dev, queue; fmt, bwidth, n, d, nr, ys : int; r2 : bool = false) {
    let form = r2 ? "_r2" : ""
    let tag = "kq_mvb{bwidth}_k{fmt}{form} n={n} d={d} nr={nr} ys={ys}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let f = kq_fmt_of_id(fmt, "kq_mvb_gate")
        let (sr, s2, s4, s8) = (stamp_of(@@enc_kq_mvb2_k4r2_c), kq_mvb2_stamp(f), kq_mvb4_stamp(f), kq_mvb8_stamp(f))
        var pso = r2 ? (mc |> keep_stamp(sr, err)) : (bwidth == 2 ? (mc |> keep_stamp(s2, err)) : (bwidth == 4 ? (mc |> keep_stamp(s4, err)) : (mc |> keep_stamp(s8, err))))
        return if (!pso_ok(t, tag, pso, err))
        let nb = n / 256
        let nsb = d * nb
        var inscope kq, ks : array<uint8>
        kq_fill_planes(fmt, nsb, kq, ks)
        // x is padded to the B2/B4 column-group width (the driver's mp guarantee), pad rows zero; the B8 form restages
        // its last live row past nr, so its x holds the live rows alone
        let gcols = bwidth == 4 ? (nr + 3) / 4 : (bwidth == 8 ? (nr + 7) / 8 : 1)
        let xpad = bwidth == 2 ? 2 : (bwidth == 4 ? gcols * 4 : nr)
        var inscope xv : array<float>
        xv |> resize(xpad * n)
        for (i in range(xpad * n)) {
            xv[i] = i < nr * n ? 0.09 * float(i % 43) - 1.8 : 0.0
        }
        var inscope dense <- dense_ref_env(nr, n, d, xv) $(r; var wrow) {
            kq_row_ref(fmt, r * nb, nb, nsb, kq, ks, wrow)
        }
        var inscope ref <- strided_ref(dense, d, ys, nr, -1000.0)
        let bks = mc |> in_plain(ks)
        let bkq = mc |> in_plain(kq)
        let bx = mc |> in_(xv)
        let by = mc |> out_words(nr * ys, -1000.0)
        var ka = KqMvArgs(ndim = uint(n), ddim = uint(d), ys = uint(ys), nr = uint(nr))
        let doff = kq_split_doff(fmt, nsb)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            let (pks, pkq, px, py) = (mc.buf[bks], mc.buf[bkq], mc.buf[bx], mc.buf[by])
            if (r2) {
                stamp_run(sr, pso) {
                    invoke(sr.enc, enc, pks, doff, pks, 0ul, pkq, 0ul, px, 0ul, py, 0ul, ka, int64(d))
                }
            } elif (bwidth == 2) {
                stamp_run(s2, pso) {
                    invoke(s2.enc, enc, pks, doff, pks, 0ul, pkq, 0ul, px, 0ul, py, 0ul, ka, int64(d))
                }
            } elif (bwidth == 4) {
                stamp_run(s4, pso) {
                    invoke(s4.enc, enc, pks, doff, pks, 0ul, pkq, 0ul, px, 0ul, py, 0ul, ka, int64(d), int64(gcols))
                }
            } else {
                stamp_run(s8, pso) {
                    invoke(s8.enc, enc, pks, doff, pks, 0ul, pkq, 0ul, px, 0ul, py, 0ul, ka, int64(d), int64(gcols))
                }
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], ref.want, env_bar(2e-4, ref.env), Shape(row_width = ys), ref.env)
    }
}

// the k4 pair walk (enc_kq_mvb_k4_pairs): nr columns as two-row tiles plus an odd single pass, on the
// production decode PSOs; ys > d so a misplaced pair lands in the guard band
def private kq_k4_pairs_gate(t : T?; var queue; n, d, nr, ys : int) {
    let tag = "kq_mvb_k4_pairs n={n} d={d} nr={nr} ys={ys}"
    with_metal_cell(g_dev, queue) $(var mc : MetalCell) {
        let nb = n / 256
        let nsb = d * nb
        var inscope kq, ks : array<uint8>
        kq_fill_planes(4, nsb, kq, ks)
        var inscope xv : array<float>
        xv |> resize(nr * n)
        for (i in range(nr * n)) {
            xv[i] = 0.09 * float(i % 43) - 1.8
        }
        var inscope dense <- dense_ref_env(nr, n, d, xv) $(r; var wrow) {
            kq_row_ref(4, r * nb, nb, nsb, kq, ks, wrow)
        }
        var inscope ref <- strided_ref(dense, d, ys, nr, -1000.0)
        let bks = mc |> in_plain(ks)
        let bkq = mc |> in_plain(kq)
        let bx = mc |> in_(xv)
        let by = mc |> out_words(nr * ys, -1000.0)
        let bn = mc |> in_plain([uint(n)])
        let bd = mc |> in_plain([uint(d)])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            enc_kq_mvb_k4_pairs(enc, mc.buf[bkq], 0ul, mc.buf[bks], 0ul, 0ul, mc.buf[bx], mc.buf[by], 0ul, mc.buf[bn], mc.buf[bd], int64(d), int64(n), int64(ys), int64(nr))
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], ref.want, env_bar(2e-4, ref.env), Shape(row_width = ys), ref.env)
    }
}

// a format's half-x route (enc_kq_rows_half: k4's wide forms, every other format's small-batch half stamps):
// nr live rows of an f16 x twin against the CPU reference over the same f16-lattice x, on the production decode
// PSOs; the twin holds eight rows, ys > d so a misplaced column lands in the guard band
def private kq_half_gate(t : T?; var queue; fmt, n, d, nr, ys : int) {
    let f = kq_fmt_of_id(fmt, "kq_half_gate")
    let tag = "kq_rows_half_{f} n={n} d={d} nr={nr} ys={ys}"
    with_metal_cell(g_dev, queue) $(var mc : MetalCell) {
        let nb = n / 256
        let nsb = d * nb
        var inscope kq, ks : array<uint8>
        kq_fill_planes(fmt, nsb, kq, ks)
        var inscope xv : array<float>
        xv |> resize(8 * n)
        for (i in range(8 * n)) {
            xv[i] = i < nr * n ? float(float16(0.09 * float(i % 43) - 1.8)) : 0.0
        }
        var inscope xh <- [for (v in xv); float16(v)]
        var inscope dense <- dense_ref_env(nr, n, d, xv) $(r; var wrow) {
            kq_row_ref(fmt, r * nb, nb, nsb, kq, ks, wrow)
        }
        var inscope ref <- strided_ref(dense, d, ys, nr, -1000.0)
        //! the form's own row count - two, four or eight - sizes y, so a write into a pad row lands in the buffer and reads
        //! as a miss against the sentinel the reference keeps there
        let frows = nr <= 2 ? 2 : (nr <= 4 ? 4 : 8)
        ref.want |> resize(frows * ys)
        ref.env |> resize(frows * ys)
        for (i in range(nr * ys, frows * ys)) {
            ref.want[i] = -1000.0
            ref.env[i] = 0.0
        }
        let bks = mc |> in_plain(ks)
        let bkq = mc |> in_plain(kq)
        let bxh = mc |> in_plain(xh)
        let by = mc |> out_words(frows * ys, -1000.0)
        let doff = kq_split_doff(fmt, nsb)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            enc_kq_rows_half(enc, f, mc.buf[bkq], 0ul, mc.buf[bks], 0ul, doff, mc.buf[bxh], mc.buf[by], 0ul, int64(d), int64(n), int64(ys), int64(nr))
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], ref.want, env_bar(2e-4, ref.env), Shape(row_width = ys), ref.env)
    }
}

//! every K-quant format with a half-x route, by schema id (the race table's rows)
let private KQ_HALF_FORMATS <- [for (f in [KqFmt.k2, KqFmt.tq2, KqFmt.tq1, KqFmt.k3, KqFmt.k4, KqFmt.k5, KqFmt.k6, KqFmt.iq2s, KqFmt.iq2xs, KqFmt.iq2xxs, KqFmt.iq3s, KqFmt.iq3xxs, KqFmt.q40, KqFmt.nv4, KqFmt.iq4xs, KqFmt.iq4nl, KqFmt.iq1s, KqFmt.iq1m]); kq_desc(f).schema_id]

[test(description = "Every K-quant format's half-x route (`enc_kq_rows_half`) over an f16 x twin matches the CPU reference at 2 to 8 live rows with pad rows and the guard band left at the sentinel, k4's wide forms included at K 1024 and 2560.")]
def test_metal_kq_half_forms(t : T?) {
    t |> run("every format's half-x route matches the CPU reference at every row count the dispatcher serves") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            with_metal_decode_gate(t) $(var queue : MetalCommandQueue?) {
                for (fmt in KQ_HALF_FORMATS) {
                    kq_half_gate(t, queue, fmt, 768, 17, 2, 22)   // the two-column form; d=17 leaves a tail row pair
                    kq_half_gate(t, queue, fmt, 768, 17, 3, 22)   // the four-column form with one pad row, kept at the sentinel
                    kq_half_gate(t, queue, fmt, 768, 33, 4, 40)
                    kq_half_gate(t, queue, fmt, 512, 17, 5, 22)   // the eight-row form with three pad rows, kept at the sentinel
                    kq_half_gate(t, queue, fmt, 512, 33, 8, 40)
                }
                // k4's wide forms step four superblocks a lane: a row of one whole stride (1024) and one of two strides and a
                // tail (2560, Qwen3-4B's width), where the gate's 512 and 768 sit under one stride
                kq_half_gate(t, queue, kq_desc(KqFmt.k4).schema_id, 1024, 17, 2, 22)
                kq_half_gate(t, queue, kq_desc(KqFmt.k4).schema_id, 2560, 17, 4, 22)
                kq_half_gate(t, queue, kq_desc(KqFmt.k4).schema_id, 2560, 33, 8, 40)
            }
        } else {
            t |> skip("das_metal is not built on this platform")
        }
    }
}

[test(description = "The k4 pair walk (`enc_kq_mvb_k4_pairs`) on the production decode PSOs matches the CPU reference at 3, 4 and 5 columns - pairs plus an odd tail - with a row-pair tail and the guard band past d untouched.")]
def test_metal_kq_k4_pair_walk(t : T?) {
    t |> run("the k4 pair walk matches the CPU reference at 3, 4 and 5 columns") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            with_metal_decode_gate(t) $(var queue : MetalCommandQueue?) {
                kq_k4_pairs_gate(t, queue, 768, 17, 3, 22)   // one pair + an odd tail; d=17 leaves a tail row pair
                kq_k4_pairs_gate(t, queue, 768, 32, 4, 40)   // two pairs, no tail
                kq_k4_pairs_gate(t, queue, 512, 33, 5, 40)   // two pairs + an odd tail
            }
        } else {
            t |> skip("das_metal is not built on this platform")
        }
    }
}

//! the expert-indexed kq GEMV stamp of a format
def private moe_gemv_stamp(f) {
    if (f == KqFmt.k4) return stamp_of(@@enc_moe_gemv_k4_c)
    if (f == KqFmt.k5) return stamp_of(@@enc_moe_gemv_k5_c)
    if (f == KqFmt.k6) return stamp_of(@@enc_moe_gemv_k6_c)
    if (f == KqFmt.k3) return stamp_of(@@enc_moe_gemv_k3_c)
    if (f == KqFmt.iq3s) return stamp_of(@@enc_moe_gemv_iq3s_c)
    if (f == KqFmt.iq3xxs) return stamp_of(@@enc_moe_gemv_iq3xxs_c)
    if (f == KqFmt.iq2s) return stamp_of(@@enc_moe_gemv_iq2s_c)
    if (f == KqFmt.iq2xs) return stamp_of(@@enc_moe_gemv_iq2xs_c)
    if (f == KqFmt.iq2xxs) return stamp_of(@@enc_moe_gemv_iq2xxs_c)
    if (f == KqFmt.iq4xs) return stamp_of(@@enc_moe_gemv_iq4xs_c)
    if (f == KqFmt.iq3s4) return stamp_of(@@enc_moe_gemv_iq3s4_c)
    if (f == KqFmt.iq4nl) return stamp_of(@@enc_moe_gemv_iq4nl_c)
    if (f == KqFmt.k2) return stamp_of(@@enc_moe_gemv_k2_c)
    if (f == KqFmt.tq2) return stamp_of(@@enc_moe_gemv_tq2_c)
    if (f == KqFmt.iq1s) return stamp_of(@@enc_moe_gemv_iq1s_c)
    if (f == KqFmt.iq1m) return stamp_of(@@enc_moe_gemv_iq1m_c)
    if (f == KqFmt.tq1) return stamp_of(@@enc_moe_gemv_tq1_c)
    if (f == KqFmt.nv4) return stamp_of(@@enc_moe_gemv_nv4_c)
    if (f != KqFmt.q40) {
        panic("moe_gemv_stamp: no expert GEMV for {f}")
    }
    return stamp_of(@@enc_moe_gemv_q40_c)
}

//! `f4` runs the iq3s gathered site's f4-slab twin (the dense twin's crown gates it in serving; the gate compiles it unconditionally)
def private moe_kq_gemv_gate(t : T?; var dev, queue; fmt, n, d, net, k, nst : int; perslot : bool; f4 : bool = false) {
    let tag = "moe_gemv_k{fmt}{f4 ? " f4" : ""} n={n} d={d} net={net} k={k} nst={nst} perslot={perslot}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = f4 ? stamp_of(@@enc_moe_gemv_iq3s_f4_c) : moe_gemv_stamp(kq_fmt_of_id(fmt, "moe_kq_gemv_gate"))
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let nb = n / 256
        let nsb = net * d * nb              // the whole expert stack's superblocks
        var inscope kq, ks : array<uint8>
        kq_fill_planes(fmt, nsb, kq, ks)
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
            xv[i] = 0.07 * float(i % 37) - 1.2
        }
        var inscope want, env : array<float>
        want |> reserve(nst * k * d)
        env |> reserve(nst * k * d)
        for (s in range(nst)) {
            for (j in range(k)) {
                let e = int(sel[s * 2 * k + j])
                let x0 = (perslot ? s * k + j : s) * n
                var inscope xs <- [for (c in range(n)); xv[x0 + c]]
                var inscope ref <- dense_ref_env(1, n, d, xs) $(r; var wrow) {
                    kq_row_ref(fmt, (e * d + r) * nb, nb, nsb, kq, ks, wrow)
                }
                want |> push_from(ref.want)
                env |> push_from(ref.env)
            }
        }
        let bks = mc |> in_plain(ks)
        let bkq = mc |> in_plain(kq)
        let bx = mc |> in_(xv)
        let by = mc |> out_words(nst * k * d, -1000.0)
        let bsel = mc |> in_plain(sel)
        var ka = MoeGemvArgs(ndim = uint(n), ddim = uint(d), eplane = uint(d * nb),
            xs = perslot ? uint(n) : 0u, ss = uint(2 * k),
            bxs = uint((perslot ? k : 1) * n), bys = uint(k * d), hasb = 0u)
        let doff = kq_split_doff(fmt, nsb)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bks], doff, mc.buf[bks], 0ul, mc.buf[bkq], 0ul, mc.buf[bx], mc.buf[by], 0ul, ka, mc.buf[bsel], int64(d), int64(k), int64(nst))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, env_bar(2e-4, env), Shape(row_width = d), env)
    }
}

//! the fat chain's two routed dispatches against the chain they replace, bit for bit: gate + up + act (`MetalMoeGemvGuIq4xs`)
//! against the gathered gate and up dispatches and the swiglu pass; down + shared down + combine onto the stream
//! (`MetalMoeDown2Iq4xs`) against the gathered down a slot, the plain GEMV over the shared row, the shared-expert combine and the
//! add - `net` experts, `k` picks a stream, `nst` streams, the x rows `n` wide, the hidden `d` wide (the down's reduction), the
//! stream `dd` wide
def private moe_fused_gate(t : T?; var dev, queue; n, d, dd, net, k, nst : int) {
    let tag = "moe_fused_iq4xs n={n} d={d} dd={dd} net={net} k={k} nst={nst}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sgu = stamp_of(@@enc_moe_gemv_gu_iq4xs_c)
        let sd2 = stamp_of(@@enc_moe_down2_iq4xs_c)
        let sm = moe_gemv_stamp(KqFmt.iq4xs)
        let sw = stamp_of(@@enc_swiglu)
        let sg = stamp_of(@@enc_kq_iq4xs_c)
        let sc = stamp_of(@@enc_moe_combine_sh)
        var pgu = mc |> keep_stamp(sgu, err)
        return if (!pso_ok(t, tag, pgu, err))
        var pd2 = mc |> keep_stamp(sd2, err)
        return if (!pso_ok(t, tag, pd2, err))
        var pm = mc |> keep_stamp(sm, err)
        return if (!pso_ok(t, tag, pm, err))
        var pw = mc |> keep_stamp(sw, err)
        return if (!pso_ok(t, tag, pw, err))
        var pg = mc |> keep_stamp(sg, err)
        return if (!pso_ok(t, tag, pg, err))
        var pc = mc |> keep_stamp(sc, err)
        return if (!pso_ok(t, tag, pc, err))
        let nb = n / 256
        let nbd = d / 256
        let nsb_gu = net * d * nb      //! the gate and up stacks' superblocks
        let nsb_dn = net * dd * nbd    //! the down stack's
        let nsb_sh = dd * nbd          //! the shared expert's down plane's
        var inscope kq1, ks1, kq3, ks3, kq2, ks2, kqs, kss : array<uint8>
        kq_fill_planes(44, nsb_gu, kq1, ks1)
        kq_fill_planes(44, nsb_gu, kq3, ks3)
        for (i in range(length(kq3))) {   //! the up stack's bytes off the gate stack's
            kq3[i] = uint8(uint(kq3[i]) ^ 0xA5u)
        }
        kq_fill_planes(44, nsb_dn, kq2, ks2)
        kq_fill_planes(44, nsb_sh, kqs, kss)
        for (i in range(length(kqs))) {
            kqs[i] = uint8(uint(kqs[i]) ^ 0x3Cu)
        }
        var inscope sel : array<uint>
        sel |> resize(nst * 2 * k)
        for (s in range(nst)) {
            for (j in range(k)) {
                sel[s * 2 * k + j] = uint((s + j * 3 + net - 1) % net)
                let w = 0.15 + 0.1 * float((s * k + j) % 5)
                sel[s * 2 * k + k + j] = unsafe(reinterpret<uint>(w))
            }
        }
        var inscope xv, shv, lgv, resv : array<float>
        xv |> resize(nst * n)
        for (i in range(nst * n)) {   //! x small enough that the down's sums stay under 1e6: the exact compare's poison is one unit
            xv[i] = (0.07 * float(i % 37) - 1.2) * 3e-4
        }
        shv |> resize(nst * d)
        for (i in range(nst * d)) {
            shv[i] = (0.05 * float(i % 29) - 0.7) * 1e-2
        }
        lgv |> resize(nst * (net + 1))
        for (i in range(nst * (net + 1))) {
            lgv[i] = 0.3 * float(i % 7) - 0.9
        }
        resv |> resize(nst * dd)
        for (i in range(nst * dd)) {
            resv[i] = 0.2 * float(i % 11) - 1.0
        }
        let bks1 = mc |> in_plain(ks1)
        let bkq1 = mc |> in_plain(kq1)
        let bks3 = mc |> in_plain(ks3)
        let bkq3 = mc |> in_plain(kq3)
        let bks2 = mc |> in_plain(ks2)
        let bkq2 = mc |> in_plain(kq2)
        let bkss = mc |> in_plain(kss)
        let bkqs = mc |> in_plain(kqs)
        let bsel = mc |> in_plain(sel)
        let bx = mc |> in_(xv)
        let bsh = mc |> in_(shv)
        let blg = mc |> in_(lgv)
        let bres = mc |> io_(resv)
        let bn = mc |> in_plain([uint(d)])
        let bdd = mc |> in_plain([uint(dd)])
        let bg_ref = mc |> out_words(nst * k * d, -1000.0)
        let bu_ref = mc |> out_words(nst * k * d, -1000.0)
        let bh_ref = mc |> out_words(nst * k * d, -1000.0)
        let bdn_ref = mc |> out_words(nst * k * dd, -1000.0)
        let bsh_ref = mc |> out_words(nst * dd, -1000.0)
        let bacc = mc |> out_words(nst * dd, -1000.0)
        let bh = mc |> out_words(nst * k * d, -1000.0)
        let bst = mc |> out_words(nst * dd, -1000.0)
        let btot = mc |> in_plain([uint(nst * k * d)])
        let doff1 = kq_split_doff(44, nsb_gu)
        let doff2 = kq_split_doff(44, nsb_dn)
        let doffs = kq_split_doff(44, nsb_sh)
        var ka_gu = MoeGemvArgs(ndim = uint(n), ddim = uint(d), eplane = uint(d * nb), xs = 0u, ss = uint(2 * k), bxs = uint(n), bys = uint(k * d), hasb = 0u)
        var ka_dn = MoeGemvArgs(ndim = uint(d), ddim = uint(dd), eplane = uint(dd * nbd), xs = uint(d), ss = uint(2 * k), bxs = uint(k * d), bys = uint(k * dd), hasb = 0u)
        var ka_d2 = ka_dn
        ka_d2.bys = uint(dd)   //! the fused down's `bys` is the stream's residual row stride
        ka_d2.nsh = uint(d)
        ka_d2.gstr = uint(net + 1)
        ka_d2.goff = uint(net)
        ka_d2.yadd = 1u
        var ka_d2s = ka_d2   //! the store form: the sum as the panel's rows
        ka_d2s.yadd = 0u
        var ka_c = moe_comb_args(int64(dd), int64(k), int64(net + 1), int64(net))
        let ran = mc |> cell_record(t, "{tag} reference") $(enc : MetalComputeEncoder?) {
            stamp_run(sm, pm) {
                invoke(sm.enc, enc, mc.buf[bks1], doff1, mc.buf[bks1], 0ul, mc.buf[bkq1], 0ul, mc.buf[bx], mc.buf[bg_ref], 0ul, ka_gu, mc.buf[bsel], int64(d), int64(k), int64(nst))
                invoke(sm.enc, enc, mc.buf[bks3], doff1, mc.buf[bks3], 0ul, mc.buf[bkq3], 0ul, mc.buf[bx], mc.buf[bu_ref], 0ul, ka_gu, mc.buf[bsel], int64(d), int64(k), int64(nst))
            }
        }
        return if (!ran)
        mc |> plane_upload(bh_ref, mc |> plane_run(bg_ref))
        let ran2 = mc |> cell_record(t, "{tag} reference act and down") $(enc : MetalComputeEncoder?) {
            stamp_run(sw, pw) {
                invoke(sw.enc, enc, mc.buf[bh_ref], 0ul, mc.buf[bu_ref], 0ul, mc.buf[btot], int64(nst * k * d))
            }
            stamp_run(sm, pm) {
                invoke(sm.enc, enc, mc.buf[bks2], doff2, mc.buf[bks2], 0ul, mc.buf[bkq2], 0ul, mc.buf[bh_ref], mc.buf[bdn_ref], 0ul, ka_dn, mc.buf[bsel], int64(dd), int64(k), int64(nst))
            }
            stamp_run(sg, pg) {
                for (s in range(nst)) {
                    invoke(sg.enc, enc, mc.buf[bkss], doffs, mc.buf[bkss], 0ul, mc.buf[bkqs], 0ul, mc.buf[bsh], uint64(s * d * 4), mc.buf[bsh_ref], uint64(s * dd * 4), mc.buf[bn], mc.buf[bdd], int64(dd), int64(d))
                }
            }
            stamp_run(sc, pc) {
                invoke(sc.enc, enc, mc.buf[bacc], mc.buf[bsel], mc.buf[bdn_ref], mc.buf[bsh_ref], mc.buf[blg], ka_c, int64(dd), int64(nst))
            }
        }
        return if (!ran2)
        var inscope acc <- mc |> plane_run(bacc)
        var inscope want_res <- [for (i in range(nst * dd)); resv[i] + acc[i]]
        let ran3 = mc |> cell_record(t, "{tag} fused") $(enc : MetalComputeEncoder?) {
            stamp_run(sgu, pgu) {
                invoke(sgu.enc, enc, mc.buf[bks1], doff1, mc.buf[bks1], 0ul, mc.buf[bkq1], 0ul, mc.buf[bx], mc.buf[bh], 0ul, ka_gu, mc.buf[bsel],
                    mc.buf[bks3], doff1, mc.buf[bks3], 0ul, mc.buf[bkq3], 0ul, int64(d), int64(k), int64(nst))
            }
            stamp_run(sd2, pd2) {
                invoke(sd2.enc, enc, mc.buf[bks2], doff2, mc.buf[bks2], 0ul, mc.buf[bkq2], 0ul, mc.buf[bh_ref], mc.buf[bres], 0ul, ka_d2, mc.buf[bsel],
                    mc.buf[bkss], doffs, mc.buf[bkss], 0ul, mc.buf[bkqs], 0ul, mc.buf[bsh], mc.buf[blg], mc.buf[bsel], int64(dd), int64(nst))
                invoke(sd2.enc, enc, mc.buf[bks2], doff2, mc.buf[bks2], 0ul, mc.buf[bkq2], 0ul, mc.buf[bh_ref], mc.buf[bst], 0ul, ka_d2s, mc.buf[bsel],
                    mc.buf[bkss], doffs, mc.buf[bkss], 0ul, mc.buf[bkqs], 0ul, mc.buf[bsh], mc.buf[blg], mc.buf[bsel], int64(dd), int64(nst))
            }
        }
        return if (!ran3)
        check_buf_exact(t, "{tag} gate + up + act", mc.buf[bh], mc |> plane_run(bh_ref))
        check_buf_exact(t, "{tag} down + shared down + combine onto the stream", mc.buf[bres], want_res)
        check_buf_exact(t, "{tag} down + shared down + combine stored", mc.buf[bst], acc)
        t |> success(moved_off(want_res, resv, 0, BAR_EXACT), "{tag}: the stream moved off its input")
    }
}

//! The rows' expert union against the fused pair, bit for bit: the table (`MetalMoeUnion`: the count the distinct picks, the entries
//! ascending, each (row, slot) its entry, the shared expert closing the list over every row), then the union's gate + up + act
//! (`MetalMoeGuUnionIq4xs`) against `MetalMoeGemvGuIq4xs`, and its down into the partial rows with the combine over them
//! (`MetalMoeDnUnionIq4xs`, `MetalMoeDown2PIq4xs`) against `MetalMoeDown2Iq4xs`'s store form - `nst` rows of `k` picks over
//! `net` experts, neighbouring rows sharing most of their picks
def private moe_union_gate(t : T?; var dev, queue; n, d, dd, net, k, nst : int) {
    let tag = "moe_union_iq4xs n={n} d={d} dd={dd} net={net} k={k} nst={nst}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sgu = stamp_of(@@enc_moe_gemv_gu_iq4xs_c)
        let sd2 = stamp_of(@@enc_moe_down2_iq4xs_c)
        let sun = stamp_of(@@enc_moe_union_c)
        let sgv = stamp_of(@@enc_moe_gu_union_iq4xs_c)
        let sdv = stamp_of(@@enc_moe_dn_union_iq4xs_c)
        let sdp = stamp_of(@@enc_moe_down2p_iq4xs_c)
        var pgu = mc |> keep_stamp(sgu, err)
        return if (!pso_ok(t, tag, pgu, err))
        var pd2 = mc |> keep_stamp(sd2, err)
        return if (!pso_ok(t, tag, pd2, err))
        var pun = mc |> keep_stamp(sun, err)
        return if (!pso_ok(t, tag, pun, err))
        var pgv = mc |> keep_stamp(sgv, err)
        return if (!pso_ok(t, tag, pgv, err))
        var pdv = mc |> keep_stamp(sdv, err)
        return if (!pso_ok(t, tag, pdv, err))
        var pdp = mc |> keep_stamp(sdp, err)
        return if (!pso_ok(t, tag, pdp, err))
        let nb = n / 256
        let nbd = d / 256
        let nsb_gu = net * d * nb
        let nsb_dn = net * dd * nbd
        let nsb_sh = dd * nbd
        var inscope kq1, ks1, kq3, ks3, kq2, ks2, kqs, kss : array<uint8>
        kq_fill_planes(44, nsb_gu, kq1, ks1)
        kq_fill_planes(44, nsb_gu, kq3, ks3)
        for (i in range(length(kq3))) {
            kq3[i] = uint8(uint(kq3[i]) ^ 0xA5u)
        }
        kq_fill_planes(44, nsb_dn, kq2, ks2)
        kq_fill_planes(44, nsb_sh, kqs, kss)
        for (i in range(length(kqs))) {
            kqs[i] = uint8(uint(kqs[i]) ^ 0x3Cu)
        }
        var inscope sel : array<uint>
        sel |> resize(nst * 2 * k)
        var picked : table<uint; bool>
        for (s in range(nst)) {
            for (j in range(k)) {
                let e = uint((s + j * 3 + net - 1) % net)
                sel[s * 2 * k + j] = e
                picked |> insert(e, true)
                let w = 0.15 + 0.1 * float((s * k + j) % 5)
                sel[s * 2 * k + k + j] = unsafe(reinterpret<uint>(w))
            }
        }
        let distinct = length(picked)
        delete picked
        t |> success(distinct < nst * k, "{tag}: the rows share picks ({distinct} distinct of {nst * k})")
        var inscope xv, shv, lgv : array<float>
        xv |> resize(nst * n)
        for (i in range(nst * n)) {
            xv[i] = (0.07 * float(i % 37) - 1.2) * 3e-4
        }
        shv |> resize(nst * d)
        for (i in range(nst * d)) {
            shv[i] = (0.05 * float(i % 29) - 0.7) * 1e-2
        }
        lgv |> resize(nst * (net + 1))
        for (i in range(nst * (net + 1))) {
            lgv[i] = 0.3 * float(i % 7) - 0.9
        }
        let bks1 = mc |> in_plain(ks1)
        let bkq1 = mc |> in_plain(kq1)
        let bks3 = mc |> in_plain(ks3)
        let bkq3 = mc |> in_plain(kq3)
        let bks2 = mc |> in_plain(ks2)
        let bkq2 = mc |> in_plain(kq2)
        let bkss = mc |> in_plain(kss)
        let bkqs = mc |> in_plain(kqs)
        let bsel = mc |> in_plain(sel)
        let bx = mc |> in_(xv)
        let bsh = mc |> in_(shv)
        let blg = mc |> in_(lgv)
        let bh_ref = mc |> out_words(nst * k * d, -1000.0)
        let bst_ref = mc |> out_words(nst * dd, -1000.0)
        let bh = mc |> out_words(nst * k * d, -1000.0)
        let bst = mc |> out_words(nst * dd, -1000.0)
        let bun = mc |> out_words(515 + 16 * 16, 0xFFFFFFFFu)
        let bpart = mc |> out_words(nst * k * dd, -1000.0)
        let doff1 = kq_split_doff(44, nsb_gu)
        let doff2 = kq_split_doff(44, nsb_dn)
        let doffs = kq_split_doff(44, nsb_sh)
        var ka_gu = MoeGemvArgs(ndim = uint(n), ddim = uint(d), eplane = uint(d * nb), xs = 0u, ss = uint(2 * k), bxs = uint(n), bys = uint(k * d), hasb = 0u)
        var ka_dn = MoeGemvArgs(ndim = uint(d), ddim = uint(dd), eplane = uint(dd * nbd), xs = uint(d), ss = uint(2 * k), bxs = uint(k * d), bys = uint(k * dd), hasb = 0u)
        var ka_d2 = ka_dn
        ka_d2.bys = uint(dd)
        ka_d2.nsh = uint(d)
        ka_d2.gstr = uint(net + 1)
        ka_d2.goff = uint(net)
        ka_d2.yadd = 0u
        let ue = int64(min(nst * k, net))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(sgu, pgu) {
                invoke(sgu.enc, enc, mc.buf[bks1], doff1, mc.buf[bks1], 0ul, mc.buf[bkq1], 0ul, mc.buf[bx], mc.buf[bh_ref], 0ul, ka_gu, mc.buf[bsel],
                    mc.buf[bks3], doff1, mc.buf[bks3], 0ul, mc.buf[bkq3], 0ul, int64(d), int64(k), int64(nst))
            }
            stamp_run(sun, pun) {
                invoke(sun.enc, enc, mc.buf[bsel], mc.buf[bun], MoeUnionArgs(ne = uint(net), nr = uint(nst), k = uint(k), ss = uint(2 * k)))
            }
            stamp_run(sgv, pgv) {
                invoke(sgv.enc, enc, mc.buf[bks1], doff1, mc.buf[bks1], 0ul, mc.buf[bkq1], 0ul, mc.buf[bx], mc.buf[bh], 0ul, ka_gu, mc.buf[bsel],
                    mc.buf[bks3], doff1, mc.buf[bks3], 0ul, mc.buf[bkq3], 0ul, mc.buf[bun], int64(d), ue)
            }
        }
        return if (!ran)
        check_buf_exact(t, "{tag} union gate + up + act", mc.buf[bh], mc |> plane_run(bh_ref))
        var inscope tab <- buf_download(mc.buf[bun], 515 + nst * k, type<uint>)
        let nu = int(tab[0])
        var ascending = nu == distinct && tab[1 + nu] == uint(net) && tab[258 + nu] == (1u << uint(nst)) - 1u
        for (u in range(1, nu)) {
            ascending = ascending && tab[1 + u - 1] < tab[1 + u]
        }
        var inv_ok = true
        for (i in range(nst * k)) {
            let u = int(tab[515 + i])
            inv_ok = inv_ok && u < nu && tab[1 + u] == sel[(i / k) * 2 * k + i % k] && ((tab[258 + u] >> uint(i / k)) & 1u) != 0u
        }
        t |> success(ascending, "{tag}: the table counts {nu} entries, the distinct picks ascending, the shared expert closing them over every row")
        t |> success(inv_ok, "{tag}: every (row, slot) names the entry of its pick, its row in the entry's mask")
        let ran2 = mc |> cell_record(t, "{tag} down") $(enc : MetalComputeEncoder?) {
            stamp_run(sd2, pd2) {
                invoke(sd2.enc, enc, mc.buf[bks2], doff2, mc.buf[bks2], 0ul, mc.buf[bkq2], 0ul, mc.buf[bh_ref], mc.buf[bst_ref], 0ul, ka_d2, mc.buf[bsel],
                    mc.buf[bkss], doffs, mc.buf[bkss], 0ul, mc.buf[bkqs], 0ul, mc.buf[bsh], mc.buf[blg], mc.buf[bsel], int64(dd), int64(nst))
            }
            stamp_run(sdv, pdv) {
                invoke(sdv.enc, enc, mc.buf[bks2], doff2, mc.buf[bks2], 0ul, mc.buf[bkq2], 0ul, mc.buf[bh_ref], mc.buf[bpart], 0ul, ka_dn, mc.buf[bsel], mc.buf[bun],
                    int64(dd), ue)
            }
            stamp_run(sdp, pdp) {
                invoke(sdp.enc, enc, mc.buf[bks2], doff2, mc.buf[bks2], 0ul, mc.buf[bkq2], 0ul, mc.buf[bh_ref], mc.buf[bst], 0ul, ka_d2, mc.buf[bsel],
                    mc.buf[bkss], doffs, mc.buf[bkss], 0ul, mc.buf[bkqs], 0ul, mc.buf[bsh], mc.buf[blg], mc.buf[bsel], mc.buf[bpart], int64(dd), int64(nst))
            }
        }
        return if (!ran2)
        check_buf_exact(t, "{tag} union down + shared down + combine stored", mc.buf[bst], mc |> plane_run(bst_ref))
        t |> success(moved_off(mc |> plane_run(bst_ref), [for (_i in range(nst * dd)); -1000.0], 0, BAR_EXACT), "{tag}: the combine wrote its rows")
    }
}

//! the Flash-Next routed pair: gate + up + act on the iq3s grid stacks (`MetalMoeGemvGuIq3sF4`) bit for bit the gathered iq3s_f4
//! gate and up dispatches and the swiglu pass; the iq4nl32 down with the shared down - iq4nl32, or a q8 blob (`sh_q8`) - and the
//! combine landed on the stream rows (`hc` 0) or scattered into `hc` streams: with the shared gate shut, the routed part bit for
//! bit the gathered iq4nl32 down a slot and the plain combine; the whole within the double form's envelope - `net` experts, `k`
//! picks a stream, `nst` streams, x `n` wide, the hidden `d` wide, the stream `dd` wide
def private moe_fused_fn_gate(t : T?; var dev, queue; sh_q8 : bool; hc, n, d, dd, net, k, nst : int) {
    let tag = "moe_fused_fn sh={sh_q8 ? "q8" : "iq4nl32"} hc={hc} n={n} d={d} dd={dd} net={net} k={k} nst={nst}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sgu = stamp_of(@@enc_moe_gemv_gu_iq3s_f4_c)
        let sm3 = stamp_of(@@enc_moe_gemv_iq3s_f4_c)
        let sw = stamp_of(@@enc_swiglu)
        let smd = stamp_of(@@enc_moe_gemv_iq4nl32_c)
        let sc = stamp_of(@@enc_moe_combine)
        let sd8 = stamp_of(@@enc_moe_down2_iq4nl32_shq8_c)
        let sdn = stamp_of(@@enc_moe_down2_iq4nl32_c)
        let sdh8 = stamp_of(@@enc_moe_down2_iq4nl32_shq8_hc_c)
        let sdhn = stamp_of(@@enc_moe_down2_iq4nl32_hc_c)
        var pgu = mc |> keep_stamp(sgu, err)
        return if (!pso_ok(t, tag, pgu, err))
        var pm3 = mc |> keep_stamp(sm3, err)
        return if (!pso_ok(t, tag, pm3, err))
        var pw = mc |> keep_stamp(sw, err)
        return if (!pso_ok(t, tag, pw, err))
        var pmd = mc |> keep_stamp(smd, err)
        return if (!pso_ok(t, tag, pmd, err))
        var pc = mc |> keep_stamp(sc, err)
        return if (!pso_ok(t, tag, pc, err))
        var pd = sh_q8 ? mc |> keep_stamp(sd8, err) : mc |> keep_stamp(sdn, err)
        return if (!pso_ok(t, tag, pd, err))
        var pdh = sh_q8 ? mc |> keep_stamp(sdh8, err) : mc |> keep_stamp(sdhn, err)
        return if (!pso_ok(t, tag, pdh, err))
        let nb = n / 256
        let nbd = d / 32
        let nsb_gu = net * d * nb
        var inscope kq1, ks1, kq3, ks3, dq, ds, sq, ss, sblob : array<uint8>
        var inscope dref, sref : array<float>
        kq_fill_planes(33, nsb_gu, kq1, ks1)
        kq_fill_planes(33, nsb_gu, kq3, ks3)
        for (i in range(length(kq3))) {   //! the up stack's bytes off the gate stack's
            kq3[i] = uint8(uint(kq3[i]) ^ 0xA5u)
        }
        iq4nl32_test_planes(net * dd, d, dq, ds, dref, iq4nl_lut())
        let sqoff = uint64(length(dq))   //! the iq4nl32 shared plane sits behind the expert stack in the format's one plane pair, bound at an offset
        let ssoff = uint64(length(ds))
        if (sh_q8) {
            q8_blob_fill(dd, nbd, sblob, sref)
        } else {
            iq4nl32_test_planes(dd, d, sq, ss, sref, iq4nl_lut())
            dq |> push_from(sq)
            ds |> push_from(ss)
        }
        var inscope sel : array<uint>
        var inscope selw : array<float>
        sel |> resize(nst * 2 * k)
        selw |> resize(nst * k)
        for (s in range(nst)) {
            for (j in range(k)) {
                sel[s * 2 * k + j] = uint((s + j * 3 + net - 1) % net)
                let w = 0.15 + 0.1 * float((s * k + j) % 5)
                selw[s * k + j] = w
                sel[s * 2 * k + k + j] = unsafe(reinterpret<uint>(w))
            }
        }
        let hcw = max(hc, 1)
        var inscope xv, shv, lgv, lgs, resv, injv : array<float>
        xv |> resize(nst * n)
        for (i in range(nst * n)) {   //! x small enough that the down's sums stay under 1e6: the exact compare's poison is one unit
            xv[i] = (0.07 * float(i % 37) - 1.2) * 3e-4
        }
        shv |> resize(nst * d)
        for (i in range(nst * d)) {
            shv[i] = (0.05 * float(i % 29) - 0.7) * 1e-2
        }
        lgv |> resize(nst * (net + 1))
        lgs |> resize(nst * (net + 1))
        for (i in range(nst * (net + 1))) {
            lgv[i] = 0.3 * float(i % 7) - 0.9
            lgs[i] = -1e9   //! the shared gate shut: the fused dispatch's sum is the routed part alone
        }
        resv |> resize(nst * hcw * dd)
        for (i in range(nst * hcw * dd)) {
            resv[i] = 0.2 * float(i % 11) - 1.0
        }
        injv |> resize(nst * hcw)
        for (i in range(nst * hcw)) {
            injv[i] = 0.4 * float(i % 5) - 0.7
        }
        let bks1 = mc |> in_plain(ks1)
        let bkq1 = mc |> in_plain(kq1)
        let bks3 = mc |> in_plain(ks3)
        let bkq3 = mc |> in_plain(kq3)
        let bdq = mc |> in_plain(dq)
        let bds = mc |> in_plain(ds)
        let bsq = mc |> in_plain(sh_q8 ? sblob : sq)
        let bss = mc |> in_plain(sh_q8 ? sblob : ss)
        let bsel = mc |> in_plain(sel)
        let bx = mc |> in_(xv)
        let bsh = mc |> in_(shv)
        let blg = mc |> in_(lgv)
        let blgs = mc |> in_(lgs)
        let bres = mc |> io_(resv)
        let binj = mc |> in_(injv)
        let bhc = mc |> in_plain([uint(hcw)])
        let bg_ref = mc |> out_words(nst * k * d, -1000.0)
        let bu_ref = mc |> out_words(nst * k * d, -1000.0)
        let bh_ref = mc |> out_words(nst * k * d, -1000.0)
        let bdn_ref = mc |> out_words(nst * k * dd, -1000.0)
        let bacc = mc |> out_words(nst * dd, -1000.0)
        let bh = mc |> out_words(nst * k * d, -1000.0)
        let bst = mc |> out_words(nst * dd, -1000.0)
        let btot = mc |> in_plain([uint(nst * k * d)])
        let doff1 = kq_split_doff(33, nsb_gu)
        var ka_gu = MoeGemvArgs(ndim = uint(n), ddim = uint(d), eplane = uint(d * nb), xs = 0u, ss = uint(2 * k), bxs = uint(n), bys = uint(k * d), hasb = 0u)
        var ka_dn = MoeGemvArgs(ndim = uint(d), ddim = uint(dd), eplane = uint(dd * nbd), xs = uint(d), ss = uint(2 * k), bxs = uint(k * d), bys = uint(k * dd), hasb = 0u)
        var ka_d2 = ka_dn
        ka_d2.bys = uint(dd)   //! the fused down's `bys` is the stream's row stride
        ka_d2.nsh = uint(d)
        ka_d2.gstr = uint(net + 1)
        ka_d2.goff = uint(net)
        ka_d2.yadd = 0u
        var ka_d2a = ka_d2
        ka_d2a.yadd = 1u
        var ka_c = moe_comb_args(int64(dd), int64(k))
        let ran = mc |> cell_record(t, "{tag} reference gate and up") $(enc : MetalComputeEncoder?) {
            stamp_run(sm3, pm3) {
                invoke(sm3.enc, enc, mc.buf[bks1], doff1, mc.buf[bks1], 0ul, mc.buf[bkq1], 0ul, mc.buf[bx], mc.buf[bg_ref], 0ul, ka_gu, mc.buf[bsel], int64(d), int64(k), int64(nst))
                invoke(sm3.enc, enc, mc.buf[bks3], doff1, mc.buf[bks3], 0ul, mc.buf[bkq3], 0ul, mc.buf[bx], mc.buf[bu_ref], 0ul, ka_gu, mc.buf[bsel], int64(d), int64(k), int64(nst))
            }
        }
        return if (!ran)
        mc |> plane_upload(bh_ref, mc |> plane_run(bg_ref))
        let ran2 = mc |> cell_record(t, "{tag} reference act, down and combine") $(enc : MetalComputeEncoder?) {
            stamp_run(sw, pw) {
                invoke(sw.enc, enc, mc.buf[bh_ref], 0ul, mc.buf[bu_ref], 0ul, mc.buf[btot], int64(nst * k * d))
            }
            stamp_run(smd, pmd) {
                invoke(smd.enc, enc, mc.buf[bdq], 0ul, mc.buf[bds], 0ul, mc.buf[bh_ref], mc.buf[bdn_ref], 0ul, ka_dn, mc.buf[bsel], int64(dd), int64(k), int64(nst))
            }
            stamp_run(sc, pc) {
                invoke(sc.enc, enc, mc.buf[bacc], mc.buf[bsel], mc.buf[bdn_ref], ka_c, int64(dd), int64(nst))
            }
        }
        return if (!ran2)
        let ran3 = mc |> cell_record(t, "{tag} fused") $(enc : MetalComputeEncoder?) {
            stamp_run(sgu, pgu) {
                invoke(sgu.enc, enc, mc.buf[bks1], doff1, mc.buf[bks1], 0ul, mc.buf[bkq1], 0ul, mc.buf[bx], mc.buf[bh], 0ul, ka_gu, mc.buf[bsel],
                    mc.buf[bks3], doff1, mc.buf[bks3], 0ul, mc.buf[bkq3], 0ul, int64(d), int64(k), int64(nst))
            }
            //! the shut gate: the routed part alone, stored; then the whole landed on the rows, or scattered into the streams
            if (sh_q8) {
                stamp_run(sd8, pd) {
                    invoke(sd8.enc, enc, mc.buf[bdq], 0ul, mc.buf[bds], 0ul, mc.buf[bh_ref], mc.buf[bst], 0ul, ka_d2, mc.buf[bsel],
                        mc.buf[bsq], 0ul, mc.buf[bsq], mc.buf[bsh], mc.buf[blgs], mc.buf[bsel], int64(dd), int64(nst))
                    if (hc == 0) {
                        invoke(sd8.enc, enc, mc.buf[bdq], 0ul, mc.buf[bds], 0ul, mc.buf[bh_ref], mc.buf[bres], 0ul, ka_d2a, mc.buf[bsel],
                            mc.buf[bsq], 0ul, mc.buf[bsq], mc.buf[bsh], mc.buf[blg], mc.buf[bsel], int64(dd), int64(nst))
                    }
                }
                if (hc > 0) {
                    stamp_run(sdh8, pdh) {
                        invoke(sdh8.enc, enc, mc.buf[bdq], 0ul, mc.buf[bds], 0ul, mc.buf[bh_ref], mc.buf[bres], 0ul, ka_d2a, mc.buf[bsel],
                            mc.buf[bsq], 0ul, mc.buf[bsq], mc.buf[bsh], mc.buf[blg], mc.buf[bsel], mc.buf[binj], mc.buf[bhc], int64(dd), int64(nst), int64(hc))
                    }
                }
            } else {
                stamp_run(sdn, pd) {
                    invoke(sdn.enc, enc, mc.buf[bdq], 0ul, mc.buf[bds], 0ul, mc.buf[bh_ref], mc.buf[bst], 0ul, ka_d2, mc.buf[bsel],
                        mc.buf[bdq], sqoff, mc.buf[bds], ssoff, mc.buf[bsh], mc.buf[blgs], mc.buf[bsel], int64(dd), int64(nst))
                    if (hc == 0) {
                        invoke(sdn.enc, enc, mc.buf[bdq], 0ul, mc.buf[bds], 0ul, mc.buf[bh_ref], mc.buf[bres], 0ul, ka_d2a, mc.buf[bsel],
                            mc.buf[bdq], sqoff, mc.buf[bds], ssoff, mc.buf[bsh], mc.buf[blg], mc.buf[bsel], int64(dd), int64(nst))
                    }
                }
                if (hc > 0) {
                    stamp_run(sdhn, pdh) {
                        invoke(sdhn.enc, enc, mc.buf[bdq], 0ul, mc.buf[bds], 0ul, mc.buf[bh_ref], mc.buf[bres], 0ul, ka_d2a, mc.buf[bsel],
                            mc.buf[bdq], sqoff, mc.buf[bds], ssoff, mc.buf[bsh], mc.buf[blg], mc.buf[bsel], mc.buf[binj], mc.buf[bhc], int64(dd), int64(nst), int64(hc))
                    }
                }
            }
        }
        return if (!ran3)
        check_buf_exact(t, "{tag} gate + up + act", mc.buf[bh], mc |> plane_run(bh_ref))
        check_buf_exact(t, "{tag} routed down stored, the shared gate shut", mc.buf[bst], mc |> plane_run(bacc))
        var inscope hv <- mc |> plane_run(bh_ref)
        var inscope want, env : array<float>
        want |> resize(nst * hcw * dd)
        env |> resize(nst * hcw * dd)
        for (s in range(nst)) {
            let g = 1.0lf / (1.0lf + exp(-double(lgv[s * (net + 1) + net])))
            for (row in range(dd)) {
                var acc = 0.0lf
                var ae = 0.0lf
                for (j in range(k)) {
                    let e = int(sel[s * 2 * k + j])
                    var dsum = 0.0lf
                    var dabs = 0.0lf
                    for (i in range(d)) {
                        let p = double(dref[(e * dd + row) * d + i]) * double(hv[(s * k + j) * d + i])
                        dsum += p
                        dabs += abs(p)
                    }
                    acc += double(selw[s * k + j]) * dsum
                    ae += abs(double(selw[s * k + j])) * dabs
                }
                var ssum = 0.0lf
                var sabs = 0.0lf
                for (i in range(d)) {
                    let p = double(sref[row * d + i]) * double(shv[s * d + i])
                    ssum += p
                    sabs += abs(p)
                }
                let tot = acc + g * ssum
                let te = ae + g * sabs
                if (hc > 0) {
                    for (c in range(hc)) {
                        let w = 2.0lf / (1.0lf + exp(-double(injv[s * hc + c]) / double(hc)))
                        let yi = (s * hc + c) * dd + row
                        want[yi] = float(double(resv[yi]) + tot * w)
                        env[yi] = float(te * w)
                    }
                } else {
                    want[s * dd + row] = float(double(resv[s * dd + row]) + tot)
                    env[s * dd + row] = float(te)
                }
            }
        }
        check_buf(t, "{tag} down + shared down + combine landed", mc.buf[bres], want, env_bar(2e-4, env), Shape(row_width = dd), env)
        t |> success(moved_off(want, resv, 0, BAR_EXACT), "{tag}: the stream moved off its input")
    }
}

//! the routed pair's per-32 stamps for an affine member: gate + up + act, the wide gathered GEMV, the down with its shared
//! down, and the down's scatter twin
def private aff_gu_stamp(f) => kq_form_ladder(f, "stamp_of", "enc_moe_gu_%_c", "b32")
def private aff_gemv_stamp(f) => kq_form_ladder(f, "stamp_of", "enc_moe_gemv_%_w_c", "b32")
def private aff_down_stamp(f) => kq_form_ladder(f, "stamp_of", "enc_moe_down2_%_c", "b32")
def private aff_down_hc_stamp(f) => kq_form_ladder(f, "stamp_of", "enc_moe_down2_%_hc_c", "b32")

//! the routed pair over an affine member's stacks (the Flash-Next pack's mlx4b experts and shared expert, the draft head's
//! mlx8b): gate + up + act (`MetalB32GuT`) bit for bit the wide gathered GEMV twice and the swiglu pass; the down with its
//! shared down in the same member and the combine, stored with the shared gate shut, bit for bit the wide gathered down a slot and
//! the plain combine; the whole landed (or scattered into `hc` streams) within the double form's envelope
def private moe_fused_aff_gate(t : T?; var dev, queue; fmt : KqFmt; hc, n, d, dd, net, k, nst : int) {
    let tag = "moe_fused {fmt} hc={hc} n={n} d={d} dd={dd} net={net} k={k} nst={nst}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sgu = aff_gu_stamp(fmt)
        let smg = aff_gemv_stamp(fmt)
        let sw = stamp_of(@@enc_swiglu)
        let sc = stamp_of(@@enc_moe_combine)
        let sdn = aff_down_stamp(fmt)
        let sdh = aff_down_hc_stamp(fmt)
        var pgu = mc |> keep_stamp(sgu, err)
        var pmg = mc |> keep_stamp(smg, err)
        var pw = mc |> keep_stamp(sw, err)
        var pc = mc |> keep_stamp(sc, err)
        var pd = mc |> keep_stamp(sdn, err)
        var pdh = mc |> keep_stamp(sdh, err)
        return if (!pso_ok(t, tag, pgu, err) || !pso_ok(t, tag, pmg, err) || !pso_ok(t, tag, pw, err) || !pso_ok(t, tag, pc, err)
            || !pso_ok(t, tag, pd, err) || !pso_ok(t, tag, pdh, err))
        var inscope gq, gs, uq, us, dq, ds, sq, ss : array<uint8>
        var inscope gref, uref, dref, sref : array<float>
        mlx_test_planes(fmt, net * d, n, gq, gs, gref)
        mlx_test_planes(fmt, net * d, n, uq, us, uref)
        for (i in range(length(uq))) {   //! the up stack's codes off the gate stack's
            uq[i] = uint8(uint(uq[i]) ^ 0xA5u)
        }
        mlx_test_planes(fmt, net * dd, d, dq, ds, dref)
        mlx_test_planes(fmt, dd, d, sq, ss, sref)
        let sqoff = uint64(length(dq))   //! the shared plane behind the expert stack in the member's one plane pair, bound at an offset
        let ssoff = uint64(length(ds))
        dq |> push_from(sq)
        ds |> push_from(ss)
        var inscope sel : array<uint>
        var inscope selw : array<float>
        sel |> resize(nst * 2 * k)
        selw |> resize(nst * k)
        for (s in range(nst)) {
            for (j in range(k)) {
                sel[s * 2 * k + j] = uint((s + j * 3 + net - 1) % net)
                let w = 0.15 + 0.1 * float((s * k + j) % 5)
                selw[s * k + j] = w
                sel[s * 2 * k + k + j] = unsafe(reinterpret<uint>(w))
            }
        }
        let hcw = max(hc, 1)
        var inscope xv, shv, lgv, lgs, resv, injv : array<float>
        xv |> resize(nst * n)
        for (i in range(nst * n)) {
            xv[i] = (0.07 * float(i % 37) - 1.2) * 3e-4
        }
        shv |> resize(nst * d)
        for (i in range(nst * d)) {
            shv[i] = (0.05 * float(i % 29) - 0.7) * 1e-2
        }
        lgv |> resize(nst * (net + 1))
        lgs |> resize(nst * (net + 1))
        for (i in range(nst * (net + 1))) {
            lgv[i] = 0.3 * float(i % 7) - 0.9
            lgs[i] = -1e9
        }
        resv |> resize(nst * hcw * dd)
        for (i in range(nst * hcw * dd)) {
            resv[i] = 0.2 * float(i % 11) - 1.0
        }
        injv |> resize(nst * hcw)
        for (i in range(nst * hcw)) {
            injv[i] = 0.4 * float(i % 5) - 0.7
        }
        let bgq = mc |> in_plain(gq)
        let bgs = mc |> in_plain(gs)
        let buq = mc |> in_plain(uq)
        let bus = mc |> in_plain(us)
        let bdq = mc |> in_plain(dq)
        let bds = mc |> in_plain(ds)
        let bsel = mc |> in_plain(sel)
        let bx = mc |> in_(xv)
        let bsh = mc |> in_(shv)
        let blg = mc |> in_(lgv)
        let blgs = mc |> in_(lgs)
        let bres = mc |> io_(resv)
        let binj = mc |> in_(injv)
        let bhc = mc |> in_plain([uint(hcw)])
        let bg_ref = mc |> out_words(nst * k * d, -1000.0)
        let bu_ref = mc |> out_words(nst * k * d, -1000.0)
        let bh_ref = mc |> out_words(nst * k * d, -1000.0)
        let bdn_ref = mc |> out_words(nst * k * dd, -1000.0)
        let bacc = mc |> out_words(nst * dd, -1000.0)
        let bh = mc |> out_words(nst * k * d, -1000.0)
        let bst = mc |> out_words(nst * dd, -1000.0)
        let btot = mc |> in_plain([uint(nst * k * d)])
        var ka_gu = MoeGemvArgs(ndim = uint(n), ddim = uint(d), eplane = uint(d * n / 32), xs = 0u, ss = uint(2 * k), bxs = uint(n), bys = uint(k * d), hasb = 0u)
        var ka_dn = MoeGemvArgs(ndim = uint(d), ddim = uint(dd), eplane = uint(dd * d / 32), xs = uint(d), ss = uint(2 * k), bxs = uint(k * d), bys = uint(k * dd), hasb = 0u)
        var ka_d2 = ka_dn
        ka_d2.bys = uint(dd)
        ka_d2.nsh = uint(d)
        ka_d2.gstr = uint(net + 1)
        ka_d2.goff = uint(net)
        ka_d2.yadd = 0u
        var ka_d2a = ka_d2
        ka_d2a.yadd = 1u
        var ka_c = moe_comb_args(int64(dd), int64(k))
        let ran = mc |> cell_record(t, "{tag} reference gate and up") $(enc : MetalComputeEncoder?) {
            stamp_run(smg, pmg) {
                invoke(smg.enc, enc, mc.buf[bgq], 0ul, mc.buf[bgs], 0ul, mc.buf[bx], mc.buf[bg_ref], 0ul, ka_gu, mc.buf[bsel], int64(d), int64(k), int64(nst))
                invoke(smg.enc, enc, mc.buf[buq], 0ul, mc.buf[bus], 0ul, mc.buf[bx], mc.buf[bu_ref], 0ul, ka_gu, mc.buf[bsel], int64(d), int64(k), int64(nst))
            }
        }
        return if (!ran)
        mc |> plane_upload(bh_ref, mc |> plane_run(bg_ref))
        let ran2 = mc |> cell_record(t, "{tag} reference act, down and combine") $(enc : MetalComputeEncoder?) {
            stamp_run(sw, pw) {
                invoke(sw.enc, enc, mc.buf[bh_ref], 0ul, mc.buf[bu_ref], 0ul, mc.buf[btot], int64(nst * k * d))
            }
            stamp_run(smg, pmg) {
                invoke(smg.enc, enc, mc.buf[bdq], 0ul, mc.buf[bds], 0ul, mc.buf[bh_ref], mc.buf[bdn_ref], 0ul, ka_dn, mc.buf[bsel], int64(dd), int64(k), int64(nst))
            }
            stamp_run(sc, pc) {
                invoke(sc.enc, enc, mc.buf[bacc], mc.buf[bsel], mc.buf[bdn_ref], ka_c, int64(dd), int64(nst))
            }
        }
        return if (!ran2)
        let ran3 = mc |> cell_record(t, "{tag} fused") $(enc : MetalComputeEncoder?) {
            stamp_run(sgu, pgu) {
                invoke(sgu.enc, enc, mc.buf[bgq], 0ul, mc.buf[bgs], 0ul, mc.buf[bx], mc.buf[bh], 0ul, ka_gu, mc.buf[bsel],
                    mc.buf[buq], 0ul, mc.buf[bus], 0ul, int64(d), int64(k), int64(nst))
            }
            stamp_run(sdn, pd) {
                invoke(sdn.enc, enc, mc.buf[bdq], 0ul, mc.buf[bds], 0ul, mc.buf[bh_ref], mc.buf[bst], 0ul, ka_d2, mc.buf[bsel],
                    mc.buf[bdq], sqoff, mc.buf[bds], ssoff, mc.buf[bsh], mc.buf[blgs], mc.buf[bsel], int64(dd), int64(nst))
                if (hc == 0) {
                    invoke(sdn.enc, enc, mc.buf[bdq], 0ul, mc.buf[bds], 0ul, mc.buf[bh_ref], mc.buf[bres], 0ul, ka_d2a, mc.buf[bsel],
                        mc.buf[bdq], sqoff, mc.buf[bds], ssoff, mc.buf[bsh], mc.buf[blg], mc.buf[bsel], int64(dd), int64(nst))
                }
            }
            if (hc > 0) {
                stamp_run(sdh, pdh) {
                    invoke(sdh.enc, enc, mc.buf[bdq], 0ul, mc.buf[bds], 0ul, mc.buf[bh_ref], mc.buf[bres], 0ul, ka_d2a, mc.buf[bsel],
                        mc.buf[bdq], sqoff, mc.buf[bds], ssoff, mc.buf[bsh], mc.buf[blg], mc.buf[bsel], mc.buf[binj], mc.buf[bhc], int64(dd), int64(nst), int64(hc))
                }
            }
        }
        return if (!ran3)
        check_buf_exact(t, "{tag} gate + up + act", mc.buf[bh], mc |> plane_run(bh_ref))
        check_buf_exact(t, "{tag} routed down stored, the shared gate shut", mc.buf[bst], mc |> plane_run(bacc))
        var inscope hv <- mc |> plane_run(bh_ref)
        var inscope want, env : array<float>
        want |> resize(nst * hcw * dd)
        env |> resize(nst * hcw * dd)
        for (s in range(nst)) {
            let g = 1.0lf / (1.0lf + exp(-double(lgv[s * (net + 1) + net])))
            for (row in range(dd)) {
                var acc = 0.0lf
                var ae = 0.0lf
                for (j in range(k)) {
                    let e = int(sel[s * 2 * k + j])
                    var dsum = 0.0lf
                    var dabs = 0.0lf
                    for (i in range(d)) {
                        let p = double(dref[(e * dd + row) * d + i]) * double(hv[(s * k + j) * d + i])
                        dsum += p
                        dabs += abs(p)
                    }
                    acc += double(selw[s * k + j]) * dsum
                    ae += abs(double(selw[s * k + j])) * dabs
                }
                var ssum = 0.0lf
                var sabs = 0.0lf
                for (i in range(d)) {
                    let p = double(sref[row * d + i]) * double(shv[s * d + i])
                    ssum += p
                    sabs += abs(p)
                }
                let tot = acc + g * ssum
                let te = ae + g * sabs
                if (hc > 0) {
                    for (c in range(hc)) {
                        let w = 2.0lf / (1.0lf + exp(-double(injv[s * hc + c]) / double(hc)))
                        let yi = (s * hc + c) * dd + row
                        want[yi] = float(double(resv[yi]) + tot * w)
                        env[yi] = float(te * w)
                    }
                } else {
                    want[s * dd + row] = float(double(resv[s * dd + row]) + tot)
                    env[s * dd + row] = float(te)
                }
            }
        }
        check_buf(t, "{tag} down + shared down + combine landed", mc.buf[bres], want, env_bar(2e-4, env), Shape(row_width = dd), env)
        t |> success(moved_off(want, resv, 0, BAR_EXACT), "{tag}: the stream moved off its input")
    }
}

//! The routed down's row tiles over an mlx4b stack: the list (`MetalMoeTiles`) against the same pairing on the host - the picked
//! experts ascending, an expert picked n times as ceil(n / 2) tiles, every tile past the last marked none - then each (row,
//! slot)'s down row (`MetalMoeDnTilesMlx4b`) within the double form's envelope over the dequantized plane: `nst` rows of `k`
//! picks over `net` experts, neighbouring rows sharing most of their picks, a down of `dd` rows over the experts' width `d`
def private moe_row_tiles_gate(t : T?; var dev, queue; d, dd, net, k, nst : int; live : int = 0) {
    let live_tag = live > 0 ? " live={live}" : ""
    let tag = "moe_row_tiles mlx4b d={d} dd={dd} net={net} k={k} nst={nst}{live_tag}"
    let rows_live = live > 0 ? live : nst   //! under `live` rows the rows past them take no tile: their down rows keep the sentinel
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let stl = stamp_of(@@enc_moe_tiles_c)
        let sdn = stamp_of(@@enc_moe_dn_tiles_mlx4b_c)
        var ptl = mc |> keep_stamp(stl, err)
        var pdn = mc |> keep_stamp(sdn, err)
        return if (!pso_ok(t, tag, ptl, err) || !pso_ok(t, tag, pdn, err))
        var inscope dq, ds : array<uint8>
        var inscope dref : array<float>
        mlx_test_planes(KqFmt.mlx4b, net * dd, d, dq, ds, dref)
        var inscope sel : array<uint>
        sel |> resize(nst * 2 * k)
        for (s in range(nst)) {
            for (j in range(k)) {
                sel[s * 2 * k + j] = uint((s + j * 3 + net - 1) % net)
                sel[s * 2 * k + k + j] = unsafe(reinterpret<uint>(0.25))
            }
        }
        //! the host's pairing: a slot row = row x picks + slot
        var inscope tiles_want : array<uint>
        for (e in range(net)) {
            var have = -1
            for (i in range(rows_live * k)) {
                continue if (int(sel[(i / k) * 2 * k + i % k]) != e)
                if (have < 0) {
                    have = i
                } else {
                    tiles_want |> push_from([uint(e), uint(have), uint(i), 0u])
                    have = -1
                }
            }
            if (have >= 0) {
                tiles_want |> push_from([uint(e), uint(have), MOE_TILE_NONE, 0u])
            }
        }
        let ntiles = length(tiles_want) / 4
        if (live == 0) {
            t |> success(ntiles < rows_live * k, "{tag}: the rows share picks ({ntiles} tiles for {rows_live * k} slot rows)")
        }
        for (_ in range(ntiles, nst * k)) {
            tiles_want |> push_from([MOE_TILE_NONE, MOE_TILE_NONE, MOE_TILE_NONE, 0u])
        }
        var inscope hv : array<float>
        hv |> resize(nst * k * d)
        for (i in range(nst * k * d)) {
            hv[i] = (0.05 * float(i % 31) - 0.7) * 1e-2
        }
        let bdq = mc |> in_plain(dq)
        let bds = mc |> in_plain(ds)
        let bsel = mc |> in_plain(sel)
        let bh = mc |> in_(hv)
        let blive = mc |> in_plain([uint(rows_live)])
        let btl = mc |> out_words(nst * k * 4, 0x55555555u)
        let bpart = mc |> out_words(nst * k * dd, -1000.0)
        var ua = MoeTilesArgs(ne = uint(net), nr = uint(nst), k = uint(k), ss = uint(2 * k), nfe = uint(d), dim = uint(dd),
            eplane = uint(dd * d / 32), xs = uint(d), bxs = uint(k * d))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(stl, ptl) {
                invoke(stl.enc, enc, mc.buf[bsel], mc.buf[btl], ua, mc.buf[blive])
            }
            stamp_run(sdn, pdn) {
                invoke(sdn.enc, enc, mc.buf[bdq], 0ul, mc.buf[bds], 0ul, mc.buf[bh], mc.buf[bpart], mc.buf[btl], ua, int64(dd), int64(nst * k))
            }
        }
        return if (!ran)
        var inscope tiles_got <- buf_download(mc.buf[btl], nst * k * 4, type<uint>)
        check_exact(t, "{tag}: the device's tile list is the host's pairing", tiles_got, tiles_want)
        var inscope want, env : array<float>
        want |> resize(nst * k * dd)
        env |> resize(nst * k * dd)
        for (i in range(nst * k)) {
            let e = int(sel[(i / k) * 2 * k + i % k])
            for (row in range(dd)) {
                var dsum = 0.0lf
                var dabs = 0.0lf
                if (i >= rows_live * k) {   //! a row past the live ones: no tile, the sentinel stands
                    want[i * dd + row] = -1000.0
                    env[i * dd + row] = 0.0
                    continue
                }
                for (c in range(d)) {
                    let p = double(dref[(e * dd + row) * d + c]) * double(hv[i * d + c])
                    dsum += p
                    dabs += abs(p)
                }
                want[i * dd + row] = float(dsum)
                env[i * dd + row] = float(dabs)
            }
        }
        check_buf(t, "{tag} each (row, slot)'s down row", mc.buf[bpart], want, env_bar(2e-4, env), Shape(row_width = dd), env)
    }
}

//! The fused gate and up under a step's live rows (`MetalMoeGuMlx4bLive`) against the pair's own stamp over the same stacks,
//! picks and rows: the live rows' activations bit for bit, the rows past them left at the sentinel - `nst` rows, `live` of them
//! live (all of them: the stamp is the pair's)
def private moe_gu_live_gate(t : T?; var dev, queue; n, d, net, k, nst, live : int) {
    let tag = "moe_gu_live mlx4b n={n} d={d} net={net} k={k} nst={nst} live={live}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sgu = stamp_of(@@enc_moe_gu_mlx4b_c)
        let sgl = stamp_of(@@enc_moe_gu_mlx4b_live_c)
        var pgu = mc |> keep_stamp(sgu, err)
        var pgl = mc |> keep_stamp(sgl, err)
        return if (!pso_ok(t, tag, pgu, err) || !pso_ok(t, tag, pgl, err))
        var inscope gq, gs, uq, us : array<uint8>
        var inscope gref, uref : array<float>
        mlx_test_planes(KqFmt.mlx4b, net * d, n, gq, gs, gref)
        mlx_test_planes(KqFmt.mlx4b, net * d, n, uq, us, uref)
        for (i in range(length(uq))) {   //! the up stack's codes off the gate stack's
            uq[i] = uint8(uint(uq[i]) ^ 0xA5u)
        }
        var inscope sel : array<uint>
        sel |> resize(nst * 2 * k)
        for (s in range(nst)) {
            for (j in range(k)) {
                sel[s * 2 * k + j] = uint((s + j * 3 + net - 1) % net)
                sel[s * 2 * k + k + j] = unsafe(reinterpret<uint>(0.25))
            }
        }
        var inscope xv : array<float>
        xv |> resize(nst * n)
        for (i in range(nst * n)) {
            xv[i] = (0.07 * float(i % 37) - 1.2) * 3e-4
        }
        let bgq = mc |> in_plain(gq)
        let bgs = mc |> in_plain(gs)
        let buq = mc |> in_plain(uq)
        let bus = mc |> in_plain(us)
        let bsel = mc |> in_plain(sel)
        let bx = mc |> in_(xv)
        let blive = mc |> in_plain([uint(live)])
        let bh_ref = mc |> out_words(nst * k * d, -1000.0)
        let bh = mc |> out_words(nst * k * d, -1000.0)
        var ka = MoeGemvArgs(ndim = uint(n), ddim = uint(d), eplane = uint(d * n / 32), xs = 0u, ss = uint(2 * k), bxs = uint(n), bys = uint(k * d), hasb = 0u)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(sgu, pgu) {
                invoke(sgu.enc, enc, mc.buf[bgq], 0ul, mc.buf[bgs], 0ul, mc.buf[bx], mc.buf[bh_ref], 0ul, ka, mc.buf[bsel],
                    mc.buf[buq], 0ul, mc.buf[bus], 0ul, int64(d), int64(k), int64(nst))
            }
            stamp_run(sgl, pgl) {
                invoke(sgl.enc, enc, mc.buf[bgq], 0ul, mc.buf[bgs], 0ul, mc.buf[bx], mc.buf[bh], 0ul, ka, mc.buf[blive], mc.buf[bsel],
                    mc.buf[buq], 0ul, mc.buf[bus], 0ul, int64(d), int64(k), int64(nst))
            }
        }
        return if (!ran)
        var inscope want <- mc |> plane_run(bh_ref)
        t |> success(moved_off(want, [for (_ in range(nst * k * d)); -1000.0], 0, BAR_EXACT), "{tag}: the pair's stamp wrote its rows")
        for (i in range(live * k * d, nst * k * d)) {
            want[i] = -1000.0
        }
        check_buf_exact(t, "{tag}: the live rows the pair's bit for bit, the rows past them unwritten", mc.buf[bh], want)
    }
}

// ===== the fused QKV rope-store pair (MetalQ8GemvQkvRsF16/F32) =====

// One dispatch = q8 GEMV over all three QKV segments + rope + segment stores: q rows to qo
// (f32), k rows roped into the region (f16 clamped / f32), v rows straight. Segments bind ONE
// blob at per-segment byte offsets — the production @off scheme. The exact-arithmetic fixture
// makes qo (and the f32 twin's k/v) BIT-exact; the f16 twin's k/v differ only by store rounding.
def private qkv_rs_gate(t : T?; var dev, queue; f16 : bool; neox, has_bias : bool; ndim, qd, kvd, hs : int; far : bool = false) {
    let tag = "qkv_rs{f16 ? 16 : 32}{neox ? " neox" : ""}{has_bias ? " bias" : ""} n={ndim} qd={qd} kvd={kvd}{far ? " far" : ""}"
    return if (far && !far_room(t, dev, tag, [FAR_BIND_ROOM, FAR_BIND_ROOM]))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = f16 ? stamp_of(@@enc_qkvrs16_c) : stamp_of(@@enc_qkvrs32_c)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let ddim = qd + 2 * kvd
        let half = hs / 2
        let nb = ndim / 32
        var inscope blob : array<uint8>
        var inscope wdeq : array<float>
        q8_blob_fill(ddim, nb, blob, wdeq)   // one stacked blob: q rows, then k, then v (segment offsets)
        var inscope xf : array<float>
        q8_x_fill(ndim, xf)
        var inscope tcos, tsin : array<float>
        tcos |> resize(half)
        tsin |> resize(half)
        for (j in range(half)) {
            tcos[j] = float((j * 3) % 5 - 2) * 0.5
            tsin[j] = float((j * 7 + 1) % 5 - 2) * 0.25
        }
        var inscope bias : array<float>
        bias |> resize(ddim)
        for (i in range(ddim)) {
            bias[i] = float((i * 13) % 9 - 4) * 0.25
        }
        var inscope qwant, kwant, vwant : array<float>
        qwant |> resize(qd)
        kwant |> resize(kvd)
        vwant |> resize(kvd)
        for (pr in range(ddim / 2)) {
            var row = pr * 2
            var row2 = row + 1
            if (neox && row < qd + kvd) {
                let lp = row < qd ? pr : pr - qd / 2
                let seg = row < qd ? 0 : qd
                row = seg + (lp / half) * hs + lp % half
                row2 = row + half
            }
            var a0 = 0.0lf
            var a1 = 0.0lf
            for (c in range(ndim)) {
                a0 += double(wdeq[row * ndim + c]) * double(xf[c])
                a1 += double(wdeq[row2 * ndim + c]) * double(xf[c])
            }
            if (has_bias) {
                a0 += double(bias[row])
                a1 += double(bias[row2])
            }
            if (row < qd) {
                let j = neox ? row % hs : (row % hs) / 2
                qwant[row] = float(a0 * double(tcos[j]) - a1 * double(tsin[j]))
                qwant[row2] = float(a0 * double(tsin[j]) + a1 * double(tcos[j]))
            } elif (row < qd + kvd) {
                let ik = row - qd
                let j = neox ? ik % hs : (ik % hs) / 2
                kwant[ik] = float(a0 * double(tcos[j]) - a1 * double(tsin[j]))
                kwant[row2 - qd] = float(a0 * double(tsin[j]) + a1 * double(tcos[j]))
            } else {
                let iv = row - qd - kvd
                vwant[iv] = float(a0)
                vwant[iv + 1] = float(a1)
            }
        }
        var ka = Q8QkvRsArgs(ndim = uint(ndim), qd = uint(qd), kvd = uint(kvd),
            hs = uint(hs), neox = neox ? 1u : 0u, has_bias = has_bias ? 1u : 0u)
        let koffb = uint64(qd * nb * 34)         // k segment's byte offset into the stacked blob
        let voffb = uint64((qd + kvd) * nb * 34)
        let bw = mc |> in_plain(blob)
        let bx = mc |> in_(xf)
        let bqo = mc |> out_words(qd, -1000.0)
        let bkd = f16 ? (mc |> row_out(kvd, float16(-1000.0), bind_at(far))) : (mc |> row_out(kvd, -1000.0, bind_at(far)))
        let bvd = f16 ? (mc |> row_out(kvd, float16(-1000.0), bind_at(far))) : (mc |> row_out(kvd, -1000.0, bind_at(far)))
        let bcos = mc |> in_(tcos)
        let bsin = mc |> in_(tsin)
        let bbias = mc |> in_(bias)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            let w = mc.buf[bw]   // one blob: the q, k and v segments' byte and half-scale views at their segment offsets
            stamp_run(st, pso) {
                invoke(st.enc, enc, w, 0ul, w, mc.buf[bx], mc.buf[bqo], mc.buf[bkd], bind_at(far), mc.buf[bvd], bind_at(far), mc.buf[bcos], mc.buf[bsin], mc.buf[bbias],
                    w, koffb, w, w, voffb, w, ka, int64(ddim / 2))
            }
        }
        return if (!ran)
        let heads = Shape(row_width = hs)
        check_buf(t, "{tag} q", mc.buf[bqo], qwant, BAR_EXACT, heads)
        let ck = mc |> row_seen(bkd, bind_at(far))
        let cv = mc |> row_seen(bvd, bind_at(far))
        if (f16) {
            check_buf_h(t, "{tag} k", mc.buf[ck], kwant, BAR_F16_STORE, heads)
            check_buf_h(t, "{tag} v", mc.buf[cv], vwant, BAR_F16_STORE, heads)
        } else {
            check_buf(t, "{tag} k", mc.buf[ck], kwant, BAR_EXACT, heads)
            check_buf(t, "{tag} v", mc.buf[cv], vwant, BAR_EXACT, heads)
        }
        row_low_untouched(t, mc, tag, [bkd, bvd], kvd * 4, 1, bind_at(far))
    }
}

// ===== the fused W1|W3 + activation family =====

def private silu_gelu_ref(g, u : double; gelu : bool) : float {
    if (!gelu) {
        return float((g / (1.0lf + exp(-g))) * u)
    }
    let ga = 0.7978845608028654lf * (g + 0.044715lf * g * g * g)
    return float(0.5lf * g * (2.0lf - 2.0lf / (1.0lf + exp(2.0lf * ga))) * u)
}

//! the fused W1|W3 reference over `nrows` rows of `xf`: gate rows [0, hidden) and up rows [hidden, 2 * hidden) of `wdeq`
//! dotted in double, act(g) * u at [row * hidden + r]
def private w13_want(wdeq, xf : array<float>; nrows, ndim, hidden : int; gelu : bool) : array<float> {
    var want : array<float>
    want |> resize(nrows * hidden)
    for (b in range(nrows)) {
        for (r in range(hidden)) {
            var g = 0.0lf
            var u = 0.0lf
            for (c in range(ndim)) {
                g += double(wdeq[r * ndim + c]) * double(xf[b * ndim + c])
                u += double(wdeq[(hidden + r) * ndim + c]) * double(xf[b * ndim + c])
            }
            want[b * hidden + r] = silu_gelu_ref(g, u, gelu)
        }
    }
    return <- want
}

// MetalQ8GemvW13Sw: one threadgroup dots gate row (w1) AND up row (w3), stores act(g)·u.
//! the row-per-simdgroup form takes 4 elements per threadgroup, on the ceil grid behind a row guard; else the split form
def private w13sw_gate(t : T?; var dev, queue; gelu : bool; ndim, hidden : int; row_per_sg : bool = false) {
    let tag = "w13sw{gelu ? " gelu" : ""}{row_per_sg ? " sg" : ""} n={ndim} h={hidden}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = row_per_sg ? stamp_of(@@enc_w13sw_sg_c) : stamp_of(@@enc_w13sw_c)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let nb = ndim / 32
        var inscope blob1 : array<uint8>
        var inscope wdeq1 : array<float>
        q8_blob_fill(2 * hidden, nb, blob1, wdeq1)   // one generator, two slices: w1 rows then w3 rows
        var inscope blob3 <- [for (i in range(hidden * nb * 34)); blob1[hidden * nb * 34 + i]]
        var inscope xf : array<float>
        q8_x_fill(ndim, xf)
        var inscope want <- w13_want(wdeq1, xf, 1, ndim, hidden, gelu)
        let bw1 = mc |> in_plain(blob1)
        let bw3 = mc |> in_plain(blob3)
        let bx = mc |> in_(xf)
        // the output carries a sentinel tail past hidden: the !SPLIT stamp's row guard (r >= hidden)
        // is otherwise unobservable, because its ceil grid hands the last threadgroup up to three
        // rows past hidden and a guard that let them through would write exactly here
        let tailn = 8
        let sentinel = -1000.0
        let bh = mc |> out_words(hidden + tailn, sentinel)
        let bn = mc |> in_plain([uint(ndim)])
        let bhid = mc |> in_plain([uint(hidden)])
        let bact = mc |> in_plain([gelu ? 1u : 0u])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bw1], 0ul, mc.buf[bw1], mc.buf[bx], mc.buf[bh], mc.buf[bn], mc.buf[bhid], mc.buf[bw3], 0ul, mc.buf[bw3], mc.buf[bact], int64(hidden))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bh], want, lead_poisoned(BAR_Q8_APPROX, want), FLAT_SHAPE)
        var inscope got <- mc |> plane_run(bh)
        var touched = 0
        for (i in range(tailn)) {
            touched += got[hidden + i] == sentinel ? 0 : 1
        }
        t |> equal(touched, 0, "{tag}: the row guard kept the sentinel tail past hidden")
    }
}

// MetalGemvW13SwB2/B4: the fixed-B batch twins under silu or gelu (binding 1 is SKIPPED by the class —
// scale views sit at 2/9). ndim = 320 walks one full 256-elem X panel plus the strided tail.
def private w13sw_b_gate(t : T?; var dev, queue; bwidth, ndim, hidden : int; gelu : bool) {
    let tag = "w13sw_b{bwidth} n={ndim} h={hidden} {gelu ? "gelu" : "silu"}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = bwidth == 2 ? stamp_of(@@enc_w13sw_b2_c) : stamp_of(@@enc_w13sw_b4_c)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let nb = ndim / 32
        var inscope blob1 : array<uint8>
        var inscope wdeq1 : array<float>
        q8_blob_fill(2 * hidden, nb, blob1, wdeq1)
        var inscope blob3 <- [for (i in range(hidden * nb * 34)); blob1[hidden * nb * 34 + i]]
        var inscope xf : array<float>
        q8_x_fill(bwidth * ndim, xf)
        var inscope want <- w13_want(wdeq1, xf, bwidth, ndim, hidden, gelu)
        let bw1 = mc |> in_plain(blob1)
        let bw3 = mc |> in_plain(blob3)
        let bx = mc |> in_(xf)
        let by = mc |> out_words(bwidth * hidden, -1000.0)
        let bn = mc |> in_plain([uint(ndim)])
        let bhid = mc |> in_plain([uint(hidden)])
        let bact = mc |> in_plain([gelu ? 1u : 0u])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bw1], 0ul, mc.buf[bw1], mc.buf[bx], 0ul, mc.buf[by], 0ul, mc.buf[bn], mc.buf[bhid], mc.buf[bact], mc.buf[bw3], 0ul, mc.buf[bw3], int64(hidden))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, lead_poisoned(BAR_Q8_APPROX, want), Shape(row_width = hidden))
    }
}

// ===== the fixed-B batched q8 GEMV twins =====

// MetalGemvB2/B4 (x-staged panel form): dense [B x ndim] X, y at ROW stride ys — the exact
// fixture makes every output BIT-exact, and ys > ddim gap columns stay sentinel.
def private gemv_b_gate(t : T?; var dev, queue; bwidth, ndim, ddim, ys : int) {
    let tag = "gemv_b{bwidth} n={ndim} d={ddim} ys={ys}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = bwidth == 2 ? stamp_of(@@enc_gemv_b2_c) : stamp_of(@@enc_gemv_b4_c)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope blob : array<uint8>
        var inscope wdeq : array<float>
        q8_blob_fill(ddim, ndim / 32, blob, wdeq)
        var inscope xf : array<float>
        q8_x_fill(bwidth * ndim, xf)
        var inscope ref <- strided_ref(dense_ref_rows(wdeq, xf, bwidth, ndim, ddim), ddim, ys, bwidth, -1000.0)
        let bw = mc |> in_plain(blob)
        let bx = mc |> in_(xf)
        let by = mc |> out_words(bwidth * ys, -1000.0)
        let bn = mc |> in_plain([uint(ndim)])
        let bd = mc |> in_plain([uint(ddim)])
        let bys = mc |> in_plain([uint(ys)])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bw], 0ul, mc.buf[bw], mc.buf[bx], 0ul, mc.buf[by], 0ul, mc.buf[bn], mc.buf[bd], mc.buf[bys], int64(ddim))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], ref.want, BAR_EXACT, Shape(row_width = ys))
    }
}

// MetalQ8MvB2/B4 (streamed skinny form, 64-thread tg; b2 walks 256-quant stripes, b4 128):
// X rows at float4 stride xs4; BOTH forms gate stores on nrows — pad columns compute and
// discard (b4's x2/x3 clamp; the x1 phantom read stays in the padded x rows), so rows past
// nrows keep the sentinel and the compare asserts it.
def private q8_mv_b_gate(t : T?; var dev, queue; bwidth, ndim, ddim, nrows, xs4, ys : int) {
    let tag = "q8_mv_b{bwidth} n={ndim} d={ddim} nr={nrows} xs4={xs4} ys={ys}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = bwidth == 2 ? stamp_of(@@enc_mv_b2_c) : stamp_of(@@enc_mv_b4_c)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope blob : array<uint8>
        var inscope wdeq : array<float>
        q8_blob_fill(ddim, ndim / 32, blob, wdeq)
        var inscope xf : array<float>
        q8_x_fill(max(nrows, 2) * xs4 * 4, xf)   // the unclamped x1 phantom read needs a row-1 backing
        let nwr = bwidth == 2 ? 2 : 4   // the form's column count: rows past nrows must stay sentinel
        var inscope want : array<float>
        want |> resize(nwr * ys)
        for (i in range(nwr * ys)) {
            want[i] = -1000.0
        }
        for (b in range(nrows)) {
            for (r in range(ddim)) {
                var acc = 0.0lf
                for (c in range(ndim)) {
                    acc += double(wdeq[r * ndim + c]) * double(xf[b * xs4 * 4 + c])
                }
                want[b * ys + r] = float(acc)
            }
        }
        var ka = Q8MvArgs(ndim = uint(ndim), ddim = uint(ddim), nrows = uint(nrows),
            xs4 = uint(xs4), ys = uint(ys))
        let bw = mc |> in_plain(blob)
        let bx = mc |> in_(xf)
        let by = mc |> out_words(nwr * ys, -1000.0)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bw], 0ul, mc.buf[bw], mc.buf[bx], 0ul, mc.buf[by], 0ul, ka, int64(ddim))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, BAR_EXACT, Shape(row_width = ys))
    }
}

//! a fat slot over the cell's planes `ks` / `kq` (bound at 0, the d tail `doff` bytes in), `rows` rows into `by` at column `ycol`
let private FAT_EPS = 1e-5   //! the fat cell's norm epsilon
//! the fat prologue's normed row against the seam kernel's: the same column order and spelling, but two kernel bodies round
//! `w * (x * inv)` apart under the compiler's math mode by one ulp on a third of the columns - a few ulps, a 1e-3 poison the control
let private BAR_FAT_NORM = Bar(rel = 5e-7, abs_floor = 1e-7, poison = 1e-3, poison_at = 0)
let private FAT_NORM_ENV_REL = 1e-6   //! ... and a dot over that row: those ulps times the row's envelope (the truth bar is 2e-4 of it)

//! `mc` untyped: the cell and the segment record sit behind the optional das_metal require
def private fat_seg(var mc; fmt : KqFmt; ks, kq : int; doff : uint64; rows, ycol : int)
    => KqFatSeg(bq = mc.buf[kq], qoff = 0ul, bs = mc.buf[ks], soff = 0ul, doff = doff, yoff = uint64(ycol * 4), rows = int64(rows), fmt = fmt)

//! a fat cell's family: the split-scale superblock formats (the fixture's format id), or the affine per-32 members
struct private FatSplit {
    id : int
    fmt : KqFmt
}

struct private FatAff {
    fmt : KqFmt
}

struct private FatQ8 {
    fmt : KqFmt
}

//! `rows` rows of the family's planes over a reduction of `n`, their dense weights and the d tail's byte offset in the scale
//! plane; `flip` flips every quant byte, so two planes of one shape differ. `rows`, `n` untyped: the planes helpers sit behind
//! the optional das_metal require
def private fat_fill(fam : FatSplit; rows, n; flip : bool; var pq, ps : array<uint8>; var w : array<float>) : uint64 {
    let nb = n / 256
    kq_fill_planes(fam.id, rows * nb, pq, ps)
    if (flip) {
        for (b in pq) {
            b = uint8(uint(b) ^ 0x5Au)
        }
    }
    w |> resize(rows * n)
    var inscope wrow : array<float>
    wrow |> resize(n)
    for (r in range(rows)) {
        kq_row_ref(fam.id, r * nb, nb, rows * nb, pq, ps, wrow)
        for (c in range(n)) {
            w[r * n + c] = wrow[c]
        }
    }
    return kq_split_doff(fam.id, rows * nb)
}

def private fat_fill(fam : FatAff; rows, n; flip : bool; var pq, ps : array<uint8>; var w : array<float>) : uint64 {
    mlx_test_planes(fam.fmt, rows, n, pq, ps, w)
    if (flip) {
        for (b in pq) {
            b = uint8(uint(b) ^ 0x5Au)
        }
        for (b in range(rows * n / 32)) {
            dequant_b32_plane_block(fam.fmt, pq, ps, int64(b), w, int64(b * 32))
        }
    }
    return 0ul
}

//! q8's blob as both planes; the flipped plane spans the whole int8 range
def private fat_fill(fam : FatQ8; rows, n; flip : bool; var pq, ps : array<uint8>; var w : array<float>) : uint64 {
    q8_blob_fill(rows, n / 32, pq, w, flip ? 256 : 16)
    ps := pq
    return 0ul
}

//! the family's plain GEMV over one plane: `rows` rows of `bx` into `by` - the split-scale builder binds the scale plane twice
//! (the d tail, the strips), the per-32 one its pair
def private fat_plain(fam : FatSplit; sg; enc; bs; doff : uint64; bq, bx, by, bn, bd; rows, n : int) {
    invoke(sg.enc, enc, bs, doff, bs, 0ul, bq, 0ul, bx, 0ul, by, 0ul, bn, bd, int64(rows), int64(n))
}

def private fat_plain(fam : FatAff; sg; enc; bs; doff : uint64; bq, bx, by, bn, bd; rows, n : int) {
    invoke(sg.enc, enc, bq, 0ul, bs, 0ul, bx, 0ul, by, 0ul, bn, bd, int64(rows), int64(n))
}

//! q8's plain stamp: the row-per-simdgroup GEMV, the blob bound twice
def private fat_plain(fam : FatQ8; sg; enc; bs; doff : uint64; bq, bx, by, bn, bd; rows, n : int) {
    invoke(sg.enc, enc, bq, 0ul, bq, bx, 0ul, by, 0ul, bn, bd, int64(rows))
}

def private kq_fat_q8_gate(t : T?; var dev, queue; n, d0, d1, d2 : int) {
    kq_fat_gate(t, dev, queue, FatQ8(fmt = KqFmt.q8), n, d0, d1, d2, stamp_of(@@enc_q8_fat_c), stamp_of(@@enc_q8_fat_n_c),
        stamp_of(@@enc_q8_fat_a_c), stamp_of(@@enc_q8_fat_nx_c), stamp_of(@@enc_gemv_sg_c))
}

def private fat_sb_stamp(f) => kq_form_ladder(f, "stamp_of", "enc_kq_fat_%_c", "!b32")   //! generic, as the gates are: the Apple half alone instantiates it
def private fat_sb_n_stamp(f) => kq_form_ladder(f, "stamp_of", "enc_kq_fat_%_n_c", "!b32")
def private fat_sb_a_stamp(f) => kq_form_ladder(f, "stamp_of", "enc_kq_fat_%_a_c", "!b32")
def private fat_sb_nx_stamp(f) => kq_form_ladder(f, "stamp_of", "enc_kq_fat_%_nx_c", "!b32")
def private fat_sb_plain_stamp(f) => kq_form_ladder(f, "stamp_of", "enc_kq_%_c", "!b32")

//! a superblock member's cell: `id` its fixture format id
def private kq_fat_sb_gate(t : T?; var dev, queue; fmt : KqFmt; id, n, d0, d1, d2 : int) {
    kq_fat_gate(t, dev, queue, FatSplit(id = id, fmt = fmt), n, d0, d1, d2, fat_sb_stamp(fmt), fat_sb_n_stamp(fmt), fat_sb_a_stamp(fmt),
        fat_sb_nx_stamp(fmt), fat_sb_plain_stamp(fmt))
}

def private fat_aff_stamp(f) => kq_form_ladder(f, "stamp_of", "enc_kq_fat_%_c", "b32")
def private fat_aff_n_stamp(f) => kq_form_ladder(f, "stamp_of", "enc_kq_fat_%_n_c", "b32")
def private fat_aff_a_stamp(f) => kq_form_ladder(f, "stamp_of", "enc_kq_fat_%_a_c", "b32")
def private fat_aff_nx_stamp(f) => kq_form_ladder(f, "stamp_of", "enc_kq_fat_%_nx_c", "b32")
def private fat_aff_plain_stamp(f) => kq_form_ladder(f, "stamp_of", "enc_kq_%_w_c", "b32")   //! the wide one-row form: the lane map the affine fat stamps walk

def private kq_fat_aff_gate(t : T?; var dev, queue; fmt : KqFmt; n, d0, d1, d2 : int) {
    kq_fat_gate(t, dev, queue, FatAff(fmt = fmt), n, d0, d1, d2, fat_aff_stamp(fmt), fat_aff_n_stamp(fmt), fat_aff_a_stamp(fmt),
        fat_aff_nx_stamp(fmt), fat_aff_plain_stamp(fmt))
}

//! a fat-threadgroup family's four stamps against its plain stamp `sg` and the seam kernels they fuse: three planes in one plain
//! dispatch bit for bit the plain GEMV's rows (plane 0 within the double dot's envelope too), the normed-prologue dispatch within
//! ulps of the residual seam's norm followed by the plain GEMV, the add epilogue bit for bit resid + the plain row - a separate y
//! and in place - and the gate/up act dispatch within ulps of the seam's norm, two plain GEMVs and the swiglu pass, its stored x
//! the seam's norm
def private kq_fat_gate(t : T?; var dev, queue; fam; n, d0, d1, d2 : int; sf, sn, sa, sx, sg) {
    let tag = "kq_fat {fam.fmt} n={n} d={d0},{d1},{d2}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sr = stamp_of(@@enc_addrms_c)
        let sw = stamp_of(@@enc_swiglu)
        var pf = mc |> keep_stamp(sf, err)
        return if (!pso_ok(t, tag, pf, err))
        var pn = mc |> keep_stamp(sn, err)
        return if (!pso_ok(t, tag, pn, err))
        var pa_ = mc |> keep_stamp(sa, err)
        return if (!pso_ok(t, tag, pa_, err))
        var px = mc |> keep_stamp(sx, err)
        return if (!pso_ok(t, tag, px, err))
        var pg = mc |> keep_stamp(sg, err)
        return if (!pso_ok(t, tag, pg, err))
        var pr = mc |> keep_stamp(sr, err)
        return if (!pso_ok(t, tag, pr, err))
        var pw = mc |> keep_stamp(sw, err)
        return if (!pso_ok(t, tag, pw, err))
        let ds = fixed_array(d0, d1, d2, d0)   //! the fourth plane: the act dispatch's up rows, as many as plane 0's
        var ks, kq : array<int>
        var doffs : array<uint64>
        var inscope ws : array<array<float>>
        var inscope xv, nw, rv, zero : array<float>
        xv |> resize(n)
        nw |> resize(n)
        zero |> resize(n)
        rv |> resize(d0)
        for (i in range(n)) {
            xv[i] = 0.11 * float(i % 41) - 2.2
            nw[i] = 0.4 + 0.05 * float(i % 11)
        }
        for (i in range(d0)) {
            rv[i] = 0.3 * float(i % 7) - 1.0
        }
        for (p in range(4)) {
            var inscope pq, ps : array<uint8>
            var inscope w : array<float>
            doffs |> push(fat_fill(fam, ds[p], n, p == 3, pq, ps, w))   //! the up plane: the gate plane's quant bytes flipped, so the act's two inputs differ
            ks |> push(mc |> in_plain(ps))
            kq |> push(mc |> in_plain(pq))
            ws |> emplace(w)
        }
        var inscope ref <- dense_ref_env(1, n, d0, xv) $(r; var wrow) {
            wrow |> resize(n)
            for (c in range(n)) {
                wrow[c] = ws[0][r * n + c]
            }
        }
        let bx = mc |> in_(xv)
        let bxs = mc |> io_(xv)   //! the seam's own row: x + 0 written back as x
        let bzero = mc |> in_(zero)
        let bnw = mc |> in_(nw)
        let bres = mc |> in_(rv)
        let bres2 = mc |> io_(rv)
        let bn = mc |> in_plain([uint(n)])
        let bxn_ref = mc |> out_words(n, -1000.0)
        let bxn = mc |> out_words(n, -1000.0)
        let btot = mc |> in_plain([uint(d0)])
        var yp, yn, yf, yfn, bd : array<int>
        for (p in range(4)) {
            yp |> push(mc |> out_words(ds[p], -1000.0))
            yn |> push(mc |> out_words(ds[p], -1000.0))
            yf |> push(mc |> out_words(ds[p], -1000.0))
            yfn |> push(mc |> out_words(ds[p], -1000.0))
            bd |> push(mc |> in_plain([uint(ds[p])]))
        }
        let bya = mc |> out_words(d0, -1000.0)
        let bh = mc |> out_words(d0, -1000.0)
        let bg = mc |> out_words(d0, -1000.0)
        var ka = GkAddRmsArgs(dim = uint(n), add_on = 1u, eps = FAT_EPS, ascale = 1.0)
        let ran = mc |> cell_record(t, "{tag} reference") $(enc : MetalComputeEncoder?) {
            stamp_run(sr, pr) {
                invoke(sr.enc, enc, mc.buf[bxs], mc.buf[bzero], mc.buf[bnw], mc.buf[bxn_ref], ka)
            }
            stamp_run(sg, pg) {
                for (p in range(4)) {
                    fat_plain(fam, sg, enc, mc.buf[ks[p]], doffs[p], mc.buf[kq[p]], mc.buf[bx], mc.buf[yp[p]], mc.buf[bn], mc.buf[bd[p]], ds[p], n)
                    fat_plain(fam, sg, enc, mc.buf[ks[p]], doffs[p], mc.buf[kq[p]], mc.buf[bxn_ref], mc.buf[yn[p]], mc.buf[bn], mc.buf[bd[p]], ds[p], n)
                }
            }
        }
        return if (!ran)
        check_buf(t, "{tag} plain plane 0 vs cpu", mc.buf[yp[0]], ref.want, env_bar(2e-4, ref.env), FLAT_SHAPE, ref.env)
        //! the normed rows' envelopes: a dot over the seam's normed x amplifies its ulps by the row's sum of |w x|
        var inscope xn_cpu <- mc |> plane_run(bxn_ref)
        var inscope envs : array<array<float>>
        for (p in range(4)) {
            var inscope rp <- dense_ref_env(1, n, ds[p], xn_cpu) $(r; var wrow) {
                wrow |> resize(n)
                for (c in range(n)) {
                    wrow[c] = ws[p][r * n + c]
                }
            }
            envs |> emplace(rp.env)
        }
        var inscope gref <- mc |> plane_run(yn[0])
        mc |> plane_upload(bg, gref)
        let ran2 = mc |> cell_record(t, "{tag} act reference") $(enc : MetalComputeEncoder?) {
            stamp_run(sw, pw) {
                invoke(sw.enc, enc, mc.buf[bg], 0ul, mc.buf[yn[3]], 0ul, mc.buf[btot], int64(d0))
            }
        }
        return if (!ran2)
        var segs : KqFatSeg[3]
        for (p in range(3)) {
            segs[p] = fat_seg(mc, fam.fmt, ks[p], kq[p], doffs[p], ds[p], 0)
        }
        var sega = fat_seg(mc, fam.fmt, ks[0], kq[0], doffs[0], d0, 0)
        var segu = fat_seg(mc, fam.fmt, ks[3], kq[3], doffs[3], d0, 0)
        let ran3 = mc |> cell_record(t, "{tag} fat") $(enc : MetalComputeEncoder?) {
            stamp_run(sf, pf) {
                enc_kq_fat(enc, segs, 3, mc.buf[bx], int64(n), mc.buf[yf[0]], mc.buf[yf[1]], mc.buf[yf[2]])
            }
            stamp_run(sn, pn) {
                enc_kq_fat_norm(enc, segs, 3, mc.buf[bx], int64(n), mc.buf[bnw], FAT_EPS, mc.buf[yfn[0]], mc.buf[yfn[1]], mc.buf[yfn[2]])
            }
            stamp_run(sa, pa_) {
                enc_kq_fat_add(enc, sega, mc.buf[bx], int64(n), mc.buf[bres], mc.buf[bya])
                enc_kq_fat_add(enc, sega, mc.buf[bx], int64(n), mc.buf[bres2], mc.buf[bres2])
            }
            stamp_run(sx, px) {
                enc_kq_fat_act(enc, sega, segu, mc.buf[bx], int64(n), mc.buf[bnw], FAT_EPS, mc.buf[bxn], mc.buf[bh])
            }
        }
        return if (!ran3)
        for (p in range(3)) {
            check_buf_exact(t, "{tag} plain slot {p}", mc.buf[yf[p]], mc |> plane_run(yp[p]))
            check_buf(t, "{tag} normed slot {p}", mc.buf[yfn[p]], mc |> plane_run(yn[p]), env_bar(FAT_NORM_ENV_REL, envs[p]), FLAT_SHAPE, envs[p])
        }
        var inscope yp0 <- mc |> plane_run(yp[0])
        var inscope want_add <- [for (i in range(d0)); rv[i] + yp0[i]]
        check_buf_exact(t, "{tag} add epilogue", mc.buf[bya], want_add)
        check_buf_exact(t, "{tag} add epilogue in place", mc.buf[bres2], want_add)
        //! the act's envelope: the gate row's ulps under |up| and the up row's under |silu(gate)|
        var inscope uref <- mc |> plane_run(yn[3])
        var inscope env_h <- [for (i in range(d0)); envs[0][i] * abs(uref[i]) + envs[3][i] * abs(float(silu_d(double(gref[i]))))]
        check_buf(t, "{tag} act epilogue", mc.buf[bh], mc |> plane_run(bg), env_bar(FAT_NORM_ENV_REL, env_h), FLAT_SHAPE, env_h)
        check_buf(t, "{tag} stored normed x", mc.buf[bxn], xn_cpu, BAR_FAT_NORM, FLAT_SHAPE)
        t |> success(length(xn_cpu) == n, "{tag}: the normed row read back whole")
    }
}

def private rg_n_stamp(f) => kq_form_ladder(f, "stamp_of", "enc_rg_%_n_c", "b32")
def private rg_a_stamp(f) => kq_form_ladder(f, "stamp_of", "enc_rg_%_a_c", "b32")
def private rg_nx_stamp(f) => kq_form_ladder(f, "stamp_of", "enc_rg_%_nx_c", "b32")
def private rg_p_stamp(f) => kq_form_ladder(f, "stamp_of", "enc_rg_%_p_c", "b32")

//! the row's rms norm under the weights `nw` in double: `nw * (x / sqrt(mean(x^2) + eps))`, a row of `xr` rows of `n`
def private rms_rows_cpu(x, nw : array<float>; n, xr : int; eps : float) : array<float> {
    var xn <- [for (_i in range(n * xr)); 0.0]
    for (b in range(xr)) {
        var ss = 0.0lf
        for (c in range(n)) {
            ss += double(x[b * n + c]) * double(x[b * n + c])
        }
        let inv = 1.0lf / sqrt(ss / double(n) + double(eps))
        for (c in range(n)) {
            xn[b * n + c] = float(double(nw[c]) * double(x[b * n + c]) * inv)
        }
    }
    return <- xn
}

//! An affine member's row-grid stamps over `xr` x rows against the dot in double (each within 2e-4 of its envelope, a row's
//! floats past its outputs left at the fill): three planes over rows normed as they are read, at each slot's own y stride;
//! the gate/up act with the normed rows stored; the add stamp landing onto y in place; and the plain stamp's three planes
//! over the rows as they stand. The x rows differ in every element and in their norm, so a row read as another shows
def private kq_rowgrid_gate(t : T?; var dev, queue; fmt : KqFmt; n, d0, d1, d2, xr : int) {
    let tag = "row grid {fmt} n={n} d={d0},{d1},{d2} x rows={xr}"
    let fam = FatAff(fmt = fmt)
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let (sn, sa, sx) = (rg_n_stamp(fmt), rg_a_stamp(fmt), rg_nx_stamp(fmt))
        var pn = mc |> keep_stamp(sn, err)
        return if (!pso_ok(t, tag, pn, err))
        var pa_ = mc |> keep_stamp(sa, err)
        return if (!pso_ok(t, tag, pa_, err))
        var px = mc |> keep_stamp(sx, err)
        return if (!pso_ok(t, tag, px, err))
        let sp = rg_p_stamp(fmt)
        var pp = mc |> keep_stamp(sp, err)
        return if (!pso_ok(t, tag, pp, err))
        let ds = fixed_array(d0, d1, d2, d0)   //! the fourth plane: the act dispatch's up rows
        var ks, kq : array<int>
        var inscope ws : array<array<float>>
        for (p in range(4)) {
            var inscope pq, ps : array<uint8>
            var inscope w : array<float>
            fat_fill(fam, ds[p], n, p == 3, pq, ps, w)
            ks |> push(mc |> in_plain(ps))
            kq |> push(mc |> in_plain(pq))
            ws |> emplace(w)
        }
        var inscope xv <- [for (i in range(n * xr)); (0.11 - 0.03 * float(i / n)) * float((i + 5 * (i / n)) % 41) - 2.2 + 1.3 * float(i / n)]
        var inscope nw <- [for (i in range(n)); 0.4 + 0.05 * float(i % 11)]
        var inscope xn <- rms_rows_cpu(xv, nw, n, xr, FAT_EPS)
        let bx = mc |> in_(xv)
        let bnw = mc |> in_(nw)
        var segs : KqFatSeg[3]
        var yn, yp : array<int>
        for (p in range(3)) {
            segs[p] = fat_seg(mc, fmt, ks[p], kq[p], 0ul, ds[p], 0)
            segs[p].ys = int64(ds[p] + 3)
            yn |> push(mc |> out_words(xr * (ds[p] + 3), -1000.0))
            yp |> push(mc |> out_words(xr * (ds[p] + 3), -1000.0))
        }
        var sega = segs[0]
        var segu = fat_seg(mc, fmt, ks[3], kq[3], 0ul, d0, 0)
        let ys0 = d0 + 3
        var inscope res <- [for (i in range(xr * ys0)); 0.3 * float(i % 7) - 1.0]   //! the rows the add stamp lands onto
        let bres = mc |> io_(res)
        let bh = mc |> out_words(xr * ys0, -1000.0)
        let bxn = mc |> out_words(xr * n, -1000.0)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(sn, pn) {
                enc_kq_rowgrid_norm(enc, segs, 3, mc.buf[bx], int64(n), mc.buf[bnw], FAT_EPS, mc.buf[yn[0]], mc.buf[yn[1]], mc.buf[yn[2]], int64(xr))
            }
            stamp_run(sa, pa_) {
                enc_kq_rowgrid_add(enc, sega, mc.buf[bx], int64(n), mc.buf[bres], int64(xr))
            }
            stamp_run(sx, px) {
                enc_kq_rowgrid_act(enc, sega, segu, mc.buf[bx], int64(n), mc.buf[bnw], FAT_EPS, mc.buf[bxn], mc.buf[bh], int64(xr))
            }
            stamp_run(sp, pp) {
                enc_kq_rowgrid_norm(enc, segs, 3, mc.buf[bx], int64(n), null, 0.0, mc.buf[yp[0]], mc.buf[yp[1]], mc.buf[yp[2]], int64(xr))
            }
        }
        return if (!ran)
        var inscope refs : array<DenseRef>   //! the normed rows against planes 0..3, x row major
        for (p in range(4)) {
            refs |> emplace(dense_ref_env(xr, n, ds[p], xn) $(r; var wrow) {
                for (c in range(n)) {
                    wrow[c] = ws[p][r * n + c]
                }
            })
        }
        for (p in range(3)) {
            var inscope st <- strided_ref(refs[p], ds[p], ds[p] + 3, xr, -1000.0)
            check_buf(t, "{tag} normed slot {p}", mc.buf[yn[p]], st.want, env_bar(2e-4, st.env), Shape(row_width = ds[p] + 3), st.env)
        }
        if (xr > 1) {
            var differ = 0
            for (i in range(d0)) {
                differ += refs[0].want[i] != refs[0].want[d0 + i] ? 1 : 0
            }
            t |> success(differ * 2 > d0, "{tag}: the first two x rows' outputs differ on most rows ({differ} of {d0}) - a row read as another shows")
        }
        //! the act: silu(gate) x up over the normed rows; its envelope the gate's under |up| and the up's under |silu(gate)|
        var act : DenseRef
        act.want <- [for (g, u in refs[0].want, refs[3].want); float(silu_d(double(g)) * double(u))]
        act.env <- [for (g, u, eg, eu in refs[0].want, refs[3].want, refs[0].env, refs[3].env); eg * abs(u) + eu * abs(float(silu_d(double(g))))]
        var inscope sact <- strided_ref(act, d0, ys0, xr, -1000.0)
        check_buf(t, "{tag} act", mc.buf[bh], sact.want, env_bar(2e-4, sact.env), Shape(row_width = ys0), sact.env)
        check_buf(t, "{tag} stored normed rows", mc.buf[bxn], xn, Bar(rel = 2e-6, abs_floor = 1e-7, poison = 1e-3, poison_at = 0), FLAT_SHAPE)
        //! the add: y's rows plus the dot over the raw x rows, the floats past a row's outputs y's own
        var inscope raw <- dense_ref_env(xr, n, d0, xv) $(r; var wrow) {
            for (c in range(n)) {
                wrow[c] = ws[0][r * n + c]
            }
        }
        var inscope sraw <- strided_ref(raw, d0, ys0, xr, 0.0)
        var inscope want_add <- [for (v, b in sraw.want, res); b + v]
        check_buf(t, "{tag} add in place", mc.buf[bres], want_add, env_bar(2e-4, sraw.env), Shape(row_width = ys0), sraw.env)
        //! the plain stamp: each plane's dot over the raw x rows, the floats past a row's outputs left at the fill
        for (p in range(3)) {
            var inscope rawp <- dense_ref_env(xr, n, ds[p], xv) $(r; var wrow) {
                for (c in range(n)) {
                    wrow[c] = ws[p][r * n + c]
                }
            }
            var inscope sp_ref <- strided_ref(rawp, ds[p], ds[p] + 3, xr, -1000.0)
            check_buf(t, "{tag} plain slot {p}", mc.buf[yp[p]], sp_ref.want, env_bar(2e-4, sp_ref.env), Shape(row_width = ds[p] + 3), sp_ref.env)
        }
        delete act
    }
}

[test(description = "The Metal decode GEMV corpus - single-stream kq and iquant GEMVs, the fat-threadgroup and fused MoE chains, small-batch twins, expert-indexed GEMVs, fused QKV rope-store, W1-W3 activation and fixed-B q8 GEMVs - matches the plane-dequant CPU reference on row-tail shapes.")]
def test_metal_kq_gemv_kernels(t : T?) {
    t |> run("kq GEMV / KqMv / MoeGemv-kq kernels == the plane-dequant CPU reference") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            with_metal_gate(t) $(var dev : MetalDevice?; var queue : MetalCommandQueue?) {
                // single-stream: all four variants; d = 11 exercises the row-guard tails
                kq_gemv_gate(t, dev, queue, "k4", 1280, 11)
                kq_gemv_gate(t, dev, queue, "k5", 1280, 11)
                kq_gemv_gate(t, dev, queue, "k5c", 1280, 11)
                kq_gemv_gate(t, dev, queue, "k6", 1280, 11)
                kq_gemv_gate(t, dev, queue, "k4", 512, 30)
                kq_gemv_gate(t, dev, queue, "k6", 512, 30)
                kq_gemv_gate(t, dev, queue, "iq4xs", 1280, 11)
                kq_gemv_gate(t, dev, queue, "iq4xs", 512, 30)
                kq_gemv_gate(t, dev, queue, "iq3s4", 1280, 11)
                kq_gemv_gate(t, dev, queue, "iq3s4", 512, 30)
                kq_gemv_gate(t, dev, queue, "k3", 1280, 11)
                kq_gemv_gate(t, dev, queue, "k3", 512, 30)
                kq_gemv_gate(t, dev, queue, "iq3s", 1280, 11)
                kq_gemv_gate(t, dev, queue, "iq3s", 512, 30)
                kq_gemv_gate(t, dev, queue, "iq3xxs", 1280, 11)
                kq_gemv_gate(t, dev, queue, "iq3xxs", 512, 30)
                kq_gemv_gate(t, dev, queue, "iq3sf4", 1280, 11)
                kq_gemv_gate(t, dev, queue, "iq3sf4", 512, 30)
                kq_gemv_gate(t, dev, queue, "iq3xxsf4", 1280, 11)
                kq_gemv_gate(t, dev, queue, "iq3xxsf4", 512, 30)
                kq_gemv_gate(t, dev, queue, "iq4nl", 1280, 11)
                kq_gemv_gate(t, dev, queue, "iq4nl", 512, 30)
                kq_gemv_gate(t, dev, queue, "q40", 1280, 11)
                kq_gemv_gate(t, dev, queue, "q40", 512, 30)
                kq_gemv_gate(t, dev, queue, "nv4", 1280, 11)
                kq_gemv_gate(t, dev, queue, "nv4", 512, 30)
                kq_gemv_gate(t, dev, queue, "k2", 1280, 11)
                kq_gemv_gate(t, dev, queue, "k2", 512, 30)
                kq_gemv_gate(t, dev, queue, "tq2", 1280, 11)
                kq_gemv_gate(t, dev, queue, "iq1s", 1280, 11)
                kq_gemv_gate(t, dev, queue, "iq1m", 1280, 11)
                kq_gemv_gate(t, dev, queue, "tq2", 512, 30)
                kq_gemv_gate(t, dev, queue, "iq1s", 512, 30)
                kq_gemv_gate(t, dev, queue, "iq1m", 512, 30)
                kq_gemv_gate(t, dev, queue, "tq1", 1280, 11)
                kq_gemv_gate(t, dev, queue, "tq1", 512, 30)
                kq_gemv_gate(t, dev, queue, "iq2s", 1280, 11)
                kq_gemv_gate(t, dev, queue, "iq2s", 512, 30)
                kq_gemv_gate(t, dev, queue, "iq2xs", 1280, 11)
                kq_gemv_gate(t, dev, queue, "iq2xs", 512, 30)
                kq_gemv_gate(t, dev, queue, "iq2xxs", 1280, 11)
                kq_gemv_gate(t, dev, queue, "iq2xxs", 512, 30)
                kq_gemv_gate(t, dev, queue, "iq2xxsf4", 1280, 11)
                kq_gemv_gate(t, dev, queue, "iq2xxsf4", 512, 30)
                // the fat-threadgroup family: row tails past the 16-row threadgroup, a one-row slot, K 2048, 512 and the stash's widest 6144
                for (f, id in fixed_array(KqFmt.iq4xs, KqFmt.iq3s4, KqFmt.iq4nl, KqFmt.q40, KqFmt.nv4, KqFmt.k4, KqFmt.k5, KqFmt.k6, KqFmt.k3, KqFmt.k2),
                        fixed_array(44, 35, 45, 40, 49, 4, 5, 6, 3, 2)) {
                    kq_fat_sb_gate(t, dev, queue, f, id, 2048, 40, 16, 5)
                    kq_fat_sb_gate(t, dev, queue, f, id, 512, 17, 32, 1)
                    kq_fat_sb_gate(t, dev, queue, f, id, 6144, 33, 16, 2)
                }
                for (f in fixed_array(KqFmt.mlx4, KqFmt.mlx8, KqFmt.mlx4b, KqFmt.mlx8b)) {   //! the affine members; 1088: seventeen 64-groups, a reduction off the 256 stride
                    kq_fat_aff_gate(t, dev, queue, f, 2048, 40, 16, 5)
                    kq_fat_aff_gate(t, dev, queue, f, 1088, 17, 32, 1)
                    kq_fat_aff_gate(t, dev, queue, f, 6144, 33, 16, 2)
                    kq_rowgrid_gate(t, dev, queue, f, 2048, 40, 16, 5, 2)   //! the row-grid family: row tails past the 8-row threadgroup, two and three x rows
                    kq_rowgrid_gate(t, dev, queue, f, 1088, 17, 32, 1, 3)   //! 1088: a lane's last step a partial sweep
                    kq_rowgrid_gate(t, dev, queue, f, 4096, 33, 16, 2, 2)
                    kq_rowgrid_gate(t, dev, queue, f, 2048, 40, 16, 5, 1)
                }
                kq_fat_q8_gate(t, dev, queue, 2048, 40, 16, 5)
                kq_fat_q8_gate(t, dev, queue, 1056, 17, 32, 1)   //! 33 blocks: lanes past the four-block stride take the tail
                kq_fat_q8_gate(t, dev, queue, 6144, 33, 16, 2)
                // the fat chain's routed pair: a stream tail past the row pair (dd = 500), then the 35B's widths at eight picks
                moe_fused_gate(t, dev, queue, 512, 512, 500, 5, 3, 2)
                moe_fused_gate(t, dev, queue, 2048, 512, 2048, 6, 8, 1)
                moe_fused_gate(t, dev, queue, 2048, 512, 2048, 16, 8, 8)   //! the verify's eight rows, picks shared across rows
                moe_union_gate(t, dev, queue, 512, 512, 512, 12, 4, 8)   //! eight rows, 32 picks over 12 experts
                moe_union_gate(t, dev, queue, 2048, 512, 2048, 40, 8, 5)
                // the Flash-Next pair: iq3s grid gate/up, iq4nl32 down, a q8 or iq4nl32 shared down; landed on the rows or into four streams
                moe_fused_fn_gate(t, dev, queue, true, 4, 512, 640, 96, 5, 3, 2)
                moe_fused_fn_gate(t, dev, queue, false, 4, 512, 640, 96, 5, 3, 2)
                moe_fused_fn_gate(t, dev, queue, true, 0, 512, 640, 100, 5, 3, 2)
                moe_fused_fn_gate(t, dev, queue, false, 0, 2560, 640, 2560, 6, 10, 1)
                for (fa in [KqFmt.mlx4b, KqFmt.mlx8b]) {   //! the affine arms: the pack's 4-bit routed stacks, the draft head's 8-bit
                    moe_fused_aff_gate(t, dev, queue, fa, 4, 512, 640, 128, 5, 3, 2)
                    moe_fused_aff_gate(t, dev, queue, fa, 0, 512, 640, 128, 5, 3, 2)
                    moe_fused_aff_gate(t, dev, queue, fa, 0, 2560, 640, 256, 6, 10, 1)
                    moe_fused_aff_gate(t, dev, queue, fa, 4, 512, 1088, 98, 5, 3, 2)   //! a 34-block down: a lane's second block
                }
                moe_row_tiles_gate(t, dev, queue, 512, 256, 12, 4, 8)    //! eight rows, 32 picks over 12 experts: most tiles two rows
                moe_row_tiles_gate(t, dev, queue, 640, 384, 40, 8, 5)    //! the wide experts' ten 64-groups, an odd row count
                moe_row_tiles_gate(t, dev, queue, 512, 1024, 16, 8, 2)   //! two rows of eight picks: the fewest rows the form takes
                moe_row_tiles_gate(t, dev, queue, 512, 256, 12, 4, 8, 3)   //! a kept depth of three rows: five rows take no tile
                moe_row_tiles_gate(t, dev, queue, 512, 256, 12, 4, 8, 1)   //! ... and of the anchor alone
                moe_gu_live_gate(t, dev, queue, 512, 640, 12, 4, 8, 3)
                moe_gu_live_gate(t, dev, queue, 2048, 512, 16, 8, 8, 8)
                moe_fused_aff_gate(t, dev, queue, KqFmt.mlx4b, 0, 512, 640, 128, 12, 4, 8)   //! the pair's stamp at the live gate's shapes, against the double form
                moe_fused_aff_gate(t, dev, queue, KqFmt.mlx4b, 0, 2048, 512, 256, 16, 8, 8)
                // the small-batch twins: nr = 2 / 3 (b4 col guard) / 6 (b8 pad), ys > d
                for (fmt in [4, 5, 6, 44, 35, 3, 33, 34, 45, 40, 49, 2, 22, 21, 13, 16, 23, 24, 25]) {
                    kq_mvb_gate(t, dev, queue, fmt, 2, 768, 17, 2, 22)
                    if (fmt == 4) {   // the two-row tile: d=17 leaves a tail pair with one live row, d=32 none
                        kq_mvb_gate(t, dev, queue, fmt, 2, 768, 17, 2, 22, true)
                        kq_mvb_gate(t, dev, queue, fmt, 2, 768, 32, 2, 40, true)
                    }
                    kq_mvb_gate(t, dev, queue, fmt, 4, 768, 17, 3, 22)
                    kq_mvb_gate(t, dev, queue, fmt, 4, 768, 17, 6, 22)   // two column groups: the reduce's colbase term
                    kq_mvb_gate(t, dev, queue, fmt, 8, 768, 17, 6, 22)
                    kq_mvb_gate(t, dev, queue, fmt, 8, 768, 17, 9, 22)    // the depth-8 verify's nine rows: two column groups, one dispatch
                    kq_mvb_gate(t, dev, queue, fmt, 8, 768, 17, 16, 22)   // two full groups
                }
                // expert-indexed: shared-x (gate/up) and per-slot (down) forms
                for (fmt in [4, 5, 6, 3, 33, 34, 23, 24, 25, 44, 35, 40, 49, 45, 2, 22, 21, 13, 16]) {
                    moe_kq_gemv_gate(t, dev, queue, fmt, 512, 9, 5, 3, 2, false)
                    moe_kq_gemv_gate(t, dev, queue, fmt, 512, 9, 5, 3, 2, true)
                }
                // the q40 expert row at the gemma-4-26B-A4B decode geometry: n = dim 2816 (the
                // gate/up site's reduction), d = 7 rows of the 704-wide stack
                moe_kq_gemv_gate(t, dev, queue, 40, 2816, 7, 5, 3, 2, false)
                // the iq3s gathered f4-slab twin: the cell shapes above (a row tail past the 8-row tile), then the
                // Qwen3.6-35B expert geometry - gate/up n = dim 2048 over d = 512, down n = 512 over d = 2048
                moe_kq_gemv_gate(t, dev, queue, 33, 512, 9, 5, 3, 2, false, true)
                moe_kq_gemv_gate(t, dev, queue, 33, 512, 9, 5, 3, 2, true, true)
                moe_kq_gemv_gate(t, dev, queue, 33, 2048, 512, 4, 2, 2, false, true)
                moe_kq_gemv_gate(t, dev, queue, 33, 512, 2048, 4, 2, 1, true, true)
                // the fused QKV rope-store pair: norm/neox x bias x f16/f32 region
                qkv_rs_gate(t, dev, queue, true, false, true, 64, 16, 8, 8)
                qkv_rs_gate(t, dev, queue, true, true, false, 64, 16, 8, 8)
                qkv_rs_gate(t, dev, queue, false, true, true, 64, 16, 8, 8)
                qkv_rs_gate(t, dev, queue, false, false, false, 64, 16, 8, 8)
                qkv_rs_gate(t, dev, queue, true, true, true, 64, 16, 8, 8, far = true)
                qkv_rs_gate(t, dev, queue, false, true, true, 64, 16, 8, 8, far = true)
                // production-depth reduction: nb=128 blocks puts work on all 4 simdgroups AND
                // wraps the 32-block round - a gate-shape ndim leaves sgs 1-3 idle and the
                // wrap unexecuted (both were mutation-deletable with the suite green)
                qkv_rs_gate(t, dev, queue, true, true, true, 4096, 16, 8, 8)
                // the fused W1|W3 + activation family (h=18: the row guard / min-clamp tails)
                w13sw_gate(t, dev, queue, false, 320, 18)
                w13sw_gate(t, dev, queue, true, 64, 8)
                w13sw_gate(t, dev, queue, false, 2048, 6)   // nb=64: the multi-round wrap arm
                w13sw_gate(t, dev, queue, false, 320, 18, row_per_sg = true)   // h=18 leaves a partial threadgroup behind the row guard
                w13sw_gate(t, dev, queue, true, 64, 8, row_per_sg = true)
                w13sw_gate(t, dev, queue, false, 896, 12, row_per_sg = true)   // nb=28: three full 8-block rounds plus a partial one per simdgroup
                w13sw_gate(t, dev, queue, false, 320, 21, row_per_sg = true)   // h%4 == 1: the row guard's widest slack - three rows past hidden in the last threadgroup
                w13sw_b_gate(t, dev, queue, 2, 320, 18, false)
                w13sw_b_gate(t, dev, queue, 4, 320, 18, false)
                w13sw_b_gate(t, dev, queue, 2, 320, 18, true)   //! the gemma rows' geglu
                w13sw_b_gate(t, dev, queue, 4, 320, 18, true)
                // the fixed-B q8 GEMV twins: panel+tail ndim, min-clamp d, ys gaps, padded xs4,
                // and the b4 nrows=3 store gate / pad-column clamp
                gemv_b_gate(t, dev, queue, 2, 320, 18, 18)
                gemv_b_gate(t, dev, queue, 2, 256, 8, 24)
                gemv_b_gate(t, dev, queue, 4, 320, 18, 18)
                gemv_b_gate(t, dev, queue, 4, 256, 8, 24)
                gemv_b_gate(t, dev, queue, 4, 2112, 18, 18)   // K off the 256 stripe (gemma-4-26B's dense hidden): the tail loop, not the mv forms' contract
                gemv_b_gate(t, dev, queue, 2, 2112, 8, 24)
                q8_mv_b_gate(t, dev, queue, 2, 512, 11, 2, 128, 11)
                q8_mv_b_gate(t, dev, queue, 2, 256, 8, 2, 68, 20)
                q8_mv_b_gate(t, dev, queue, 4, 512, 11, 3, 128, 11)
                q8_mv_b_gate(t, dev, queue, 4, 256, 8, 4, 64, 8)
                // the store-gate controls: nrows=1 on b2 (row 1 must stay sentinel — the
                // ungated kernel phantom-wrote it) and nrows=2 on b4 (the GEMV tail's r==2 shape)
                q8_mv_b_gate(t, dev, queue, 2, 512, 11, 1, 128, 11)
                q8_mv_b_gate(t, dev, queue, 4, 512, 11, 2, 128, 11)
            }
        } else {
            t |> skip("das_metal is not built on this platform; kq GEMV kernel checks skipped")
        }
    }
}

// ===== the verify's q8 row tilers (enc_gemv_rows / enc_gemv_w13sw_rows over the decode PSOs) =====

// the rows a tiler writes at nrows live rows: the ladder repeats every twelve rows, and of a pass's rows the B2 form covers two,
// every B4 tile four
def private tiler_rows_written(nrows : int) : int {
    let tail = nrows % 12
    return nrows - tail + (tail == 0 ? 0 : tail <= 2 ? 2 : ((tail + 3) / 4) * 4)
}

//! a q8 rows tiler against the CPU dot: `enc_gemv_rows`, which writes whole tiles, or under `site` the mv site's
//! (`enc_mv_site`), whose forms store live rows alone. The compare covers the whole padded panel, so a live row the tiler
//! skipped keeps its sentinel and reads as a mismatch
def private gemv_rows_gate(t : T?; var queue; nrows, ndim, ddim, ys : int; site : bool = false) {
    let tag = "{site ? "mv_site" : "gemv_rows"} nrows={nrows} n={ndim} d={ddim} ys={ys}"
    with_metal_cell(g_dev, queue) $(var mc : MetalCell) {
        let mp = ((nrows + 3) / 4) * 4
        let wrote = site ? nrows : tiler_rows_written(nrows)
        var inscope blob : array<uint8>
        var inscope wdeq : array<float>
        q8_blob_fill(ddim, ndim / 32, blob, wdeq)
        var inscope xf : array<float>
        q8_x_fill(nrows * ndim, xf)
        xf |> resize(mp * ndim)
        var inscope ref <- strided_ref(dense_ref_rows(wdeq, xf, wrote, ndim, ddim), ddim, ys, mp, -1000.0)
        let bw = mc |> in_plain(blob)
        let bx = mc |> in_(xf)
        let by = mc |> out_words(mp * ys, -1000.0)
        let bn = mc |> in_plain([uint(ndim)])
        let bd = mc |> in_plain([uint(ddim)])
        let bys = mc |> in_plain([uint(ys)])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            if (site) {
                enc_mv_site(enc, mc.buf[bw], 0ul, mc.buf[bx], mc.buf[by], int64(ndim), int64(ndim / 4), int64(ddim), int64(nrows), int64(ys))
            } else {
                enc_gemv_rows(enc, int64(nrows), mc.buf[bw], 0ul, mc.buf[bx], mc.buf[by], mc.buf[bn], mc.buf[bd], mc.buf[bys], int64(ndim), int64(ddim), int64(ys))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], ref.want, lead_poisoned(BAR_EXACT, ref.want), Shape(row_width = ys))
    }
}

//! the row-per-simdgroup dense q8 GEMV over the decode PSO: every row against the CPU dot, the rows past the last full threadgroup included
def private gemv_sg_gate(t : T?; var queue; ndim, ddim : int) {
    let tag = "gemv_sg n={ndim} d={ddim}"
    with_metal_cell(g_dev, queue) $(var mc : MetalCell) {
        var inscope blob : array<uint8>
        var inscope wdeq : array<float>
        q8_blob_fill(ddim, ndim / 32, blob, wdeq)
        var inscope xf : array<float>
        q8_x_fill(ndim, xf)
        var inscope ref <- dense_ref_rows(wdeq, xf, 1, ndim, ddim)
        let bw = mc |> in_plain(blob)
        let bx = mc |> in_(xf)
        let by = mc |> out_words(ddim, -1000.0)
        let bn = mc |> in_plain([uint(ndim)])
        let bd = mc |> in_plain([uint(ddim)])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            enc_gemv_sg(enc, mc.buf[bw], 0ul, mc.buf[bx], mc.buf[by], mc.buf[bn], mc.buf[bd], int64(ddim))
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], ref.want, lead_poisoned(BAR_EXACT, ref.want), FLAT_SHAPE)
    }
}

// the fused W1|W3 + act tiler on one blob holding the w1 rows then the w3 rows
def private w13sw_rows_gate(t : T?; var queue; nrows, ndim, hidden : int; gelu : bool) {
    let tag = "w13sw_rows nrows={nrows} n={ndim} h={hidden} {gelu ? "gelu" : "silu"}"
    with_metal_cell(g_dev, queue) $(var mc : MetalCell) {
        let mp = ((nrows + 3) / 4) * 4
        let wrote = tiler_rows_written(nrows)
        let nb = ndim / 32
        var inscope blob : array<uint8>
        var inscope wdeq : array<float>
        q8_blob_fill(2 * hidden, nb, blob, wdeq)
        let w3off = uint64(hidden * nb * 34)
        var inscope xf : array<float>
        q8_x_fill(nrows * ndim, xf)
        xf |> resize(mp * ndim)
        var inscope want <- w13_want(wdeq, xf, wrote, ndim, hidden, gelu)
        want |> resize(mp * hidden)
        for (i in range(wrote * hidden, mp * hidden)) {
            want[i] = -1000.0
        }
        let bw = mc |> in_plain(blob)
        let bx = mc |> in_(xf)
        let by = mc |> out_words(mp * hidden, -1000.0)
        let bn = mc |> in_plain([uint(ndim)])
        let bhid = mc |> in_plain([uint(hidden)])
        let bact = mc |> in_plain([gelu ? 1u : 0u])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            enc_gemv_w13sw_rows(enc, int64(nrows), mc.buf[bw], 0ul, w3off, mc.buf[bx], mc.buf[by], mc.buf[bn], mc.buf[bhid], mc.buf[bact], int64(ndim), int64(hidden))
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, lead_poisoned(BAR_Q8_APPROX, want), Shape(row_width = hidden))
    }
}

[test(description = "The q8 row tilers (`enc_gemv_rows`, `enc_gemv_w13sw_rows`, `enc_mv_site`) write every live row to the CPU reference at 2, 5 and 9 rows and past one twelve-row pass of the tile ladder - 13 rows, whose second pass is the two-row form, and 16, whose second pass is a four-row tile - over the whole padded panel so a skipped row keeps its sentinel and fails.")]
def test_metal_gemv_rows_tiles(t : T?) {
    t |> run("the q8 row tilers write every live row at 2, 5, 9, 13 and 16 rows") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            with_metal_decode_gate(t) $(var queue : MetalCommandQueue?) {
                gemv_rows_gate(t, queue, 2, 256, 8, 24)
                gemv_rows_gate(t, queue, 5, 256, 8, 24)
                t |> equal(MTP_MAX_ROWS, 9l, "the verify's row cap is the nine rows the cell names")
                gemv_rows_gate(t, queue, int(MTP_MAX_ROWS), 256, 8, 24)
                gemv_rows_gate(t, queue, 13, 256, 8, 24)
                gemv_rows_gate(t, queue, 16, 256, 8, 24)
                w13sw_rows_gate(t, queue, 5, 320, 18, false)
                w13sw_rows_gate(t, queue, 9, 320, 18, true)
                w13sw_rows_gate(t, queue, 13, 320, 18, false)
                w13sw_rows_gate(t, queue, 16, 320, 18, true)
                gemv_rows_gate(t, queue, 5, 256, 8, 20, true)
                gemv_rows_gate(t, queue, 13, 256, 8, 20, true)
                gemv_rows_gate(t, queue, 16, 256, 8, 20, true)
            }
        } else {
            t |> skip("das_metal is not built on this platform")
        }
    }
}

[test(description = "The row-per-simdgroup q8 GEMV (`enc_gemv_sg`) matches the CPU dot on every row - the tail walk alone, four strides of the batched walk plus a tail, and the Qwen2.5-0.5B fused-QKV width.")]
def test_metal_gemv_sg(t : T?) {
    t |> run("the row-per-simdgroup q8 GEMV matches the CPU dot on the tail, the strided walk and a 0.5B site") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            with_metal_decode_gate(t) $(var queue : MetalCommandQueue?) {
                gemv_sg_gate(t, queue, 320, 17)      // nb4=80: the tail walk alone; d=17 = two threadgroups, the second one row deep
                gemv_sg_gate(t, queue, 2048, 40)     // nb4=512: four 128-strides of the batched walk, then the tail
                gemv_sg_gate(t, queue, 896, 1152)    // the Qwen2.5-0.5B fused-QKV width
            }
        } else {
            t |> skip("das_metal is not built on this platform")
        }
    }
}
