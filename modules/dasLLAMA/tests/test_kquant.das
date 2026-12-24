//! The K-quant and grid formats: plane dequants, dots, the grp repack, the bf16 panel, tiles and GEMVs against in-test references, and the model-gated load cells. Skips: an interpreted run and a missing stocked model (the model cells), no gen backend registered (batch groupn), a backend with no kq slots (the repacked-plane serve cell), a format whose stamp is a bf16 tile (the 4-token tile cells), and a build without dasLLVM (the affine members' row-major cells).
options gen2
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options persistent_heap   // the layout arm loads a multi-GB model; explicit delete below
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama_gemm_tile_sb   // TSB_PLANES_* - the lattice kernel's symbol planes
require dasllama/dasllama_gemm_rows_rm   // RM_PLANE_CAP - the plane GEMV's longest row
require dasllama/dasllama_layout   // moe_gpu_gather_stack_kq - the device-plane gather oracle
require _model_tier
require _kq_fixtures   // the synthetic superblocks and plane regions; dot_kq and the kernel stamps on the run-time format
require _gguf_writer   // half_bits: the affine planes' scale and bias halves
require _kquant_cells   // dequant_plane_prefix, read_prefix, the kq-native placement cells on this file's loads
require _cpu_gpu_model   // with_cpu_and_gpu_model, cpu_cells_form: the 26B Q4_0 file's block
require _parity_cells   // the parity cells the block's parity knob reaches (`_::`): the 26B Q4_0 file's model_specs parity row on its block
require dasllama/dasllama_gguf
require dasllama/dasllama_common   // dequant_kq_plane_sb - the carrier-form dispatcher; mm_b_kq - the site-scale epilogue cell's matmul
require dasllama/dasllama_core   // create_session - the session that matmul takes
require dasllama/dasllama_convert
require dasllama/dasllama_math   // with_kernel_backend - the layout arm needs disk-order planes
require dasllama/dasllama_math_default   // dot_kq on the format tag — the kernel arms gate it vs the plane dequant
require dasllama/dasllama_math_gen   // dequant_kq_row_grp, kq_groupn_gen, the bf16 panels
require dasllama/dasllama_repack     // repack_kq_grp
require dasllama/dasllama_par   // maybe_parallel_for: the tied table's rows on job lanes
require dasllama/dasllama_gemm_schema   // kq_qsb/kq_ssb — the fmt-id plane strides
require dasllama/dasllama_gpu_math   // ue4m3_half_f32 - the nv4 plane cell's scale formula
require daslib/math_bits   // float_bits_to_uint - the nv4 device row's per-tensor scale word
require dasllama/dasllama_transformer   // umbrella fires each arch [init] registration for load_gguf
require daslib/jobque_boost   // team_parallel_for - the lane-context arm of the iq4nl dequant
require daslib/algorithm   // fill - the NaN sentinel over a reused output
require daslib/enum_trait   // the device-row decode cell walks every KqFmt member
require math
require daslib/fio   // the cell's temp directory, its dumps
require _child_run   // child_cmd / run_child - the compile-only dump children
require ../../dasLLVM/tests/_exe_test_common.das   // function_ir - a dumped function's IR

// K-quant (Q4_K / Q6_K) superblock dequant gates. The synthetic arms hand-pack one superblock
// with the on-disk bit layout written in the PACK direction (independent of the reader's unpack),
// so a layout misread fails loudly with no model files needed. The dequant arithmetic itself is
// proven bit-exact against gguf-py's dequantize (harness/q4k_dequant_probe.das); the real-file
// arm cross-checks against the Q8_0 twin of the same weights at known quantization-error levels.
// The repacked-plane cell is JIT-only, needs gemma-4-26B_q4_0-it.gguf
// (the gemma4-moe category's, `--category gemma4-moe`) and a backend carrying kq slots - each absence is a loud skip. That file's block also carries its
// model_specs parity row on the row's CPU form (`parity_spec_cell`), skipped where the box cannot take DASLLAMA_PIN_BACKEND's pin.

//! the superblock format ids the kq gates walk
let private KQ_IDS = fixed_array(kq_schema_id(KqFmt.k4), kq_schema_id(KqFmt.k5), kq_schema_id(KqFmt.k6), kq_schema_id(KqFmt.q40),
    kq_schema_id(KqFmt.iq4xs), kq_schema_id(KqFmt.k3), kq_schema_id(KqFmt.iq3s), kq_schema_id(KqFmt.iq3xxs), kq_schema_id(KqFmt.iq4nl),
    kq_schema_id(KqFmt.k2), kq_schema_id(KqFmt.iq2s), kq_schema_id(KqFmt.iq2xs), kq_schema_id(KqFmt.iq2xxs), kq_schema_id(KqFmt.iq3s4),
    kq_schema_id(KqFmt.nv4), kq_schema_id(KqFmt.iq1s), kq_schema_id(KqFmt.iq1m), kq_schema_id(KqFmt.tq2), kq_schema_id(KqFmt.tq1))

//! the row-major bar: a row-major stamp against another kernel shape over the same rows, its folds on other accumulator sets
let private BAR_ROW_MAJOR = Bar(kind = BarKind.rel_of_max, rel = 5.0e-5, abs_floor = 1.0e-4, poison = 1.0e-3, poison_of_max = true, poison_abs = 1.0e-2)

//! a kq shape's bar against another: bit-exact on one fold order, the row-major bar where a row-major GEMV meets a panel tile (the 1-bit members)
def private kq_shape_bar(fmt : int) : Bar => kq_is_grid1(fmt) ? BAR_ROW_MAJOR : BAR_EXACT

// the codebook value of element k of synthetic block `blk` (k < 16 low nibble, else high)
def private iq4nl32_w(blk, k : int) : float {
    let q = iq4nl_qs_pat(blk * 16 + (k % 16))
    let nib = k < 16 ? q & 15 : q >> 4
    return iq4nl32_d(blk) * float(int(IQ4NL_LUT[nib]))
}

//! `nw` values of `f` - the element-by-element formula a synthetic superblock's dequant must reproduce
def private formula_row(nw : int; f : block<(k : int) : float>) : array<float> {
    var w : array<float>
    w |> resize(nw)
    for (k in range(nw)) {
        w[k] = invoke(f, k)
    }
    return <- w
}

[test(description = "The Q4_K, Q5_K and Q6_K superblock dequants reproduce hand-packed superblocks, written in the pack direction, bit for bit against the element formula")]
def test_q4k_synthetic(t : T?) {
    t |> run("Q4_K superblock unpacks the 6-bit scale/min packing") @(t : T?) {
        let blkb <- build_q4k_block()
        var dst : array<float>
        dst |> resize(256)
        dequant_q4k_superblock(blkb, 0l, dst, 0l)
        let want <- formula_row(256) $(k) {
            let sub = k / 32
            return SYNTH_D * float(SYNTH_SC[sub]) * float(q4_pat(k)) - SYNTH_DMIN * float(SYNTH_MN[sub])
        }
        check(t, "Q4_K elements against the hand-packed values", dst, want, BAR_EXACT, FLAT_SHAPE)
    }
    t |> run("Q5_K superblock unpacks the split high-bit plane") @(t : T?) {
        let blkb <- build_q5k_block()
        var dst : array<float>
        dst |> resize(256)
        dequant_q5k_superblock(blkb, 0l, dst, 0l)
        let want <- formula_row(256) $(k) {
            let sub = k / 32
            return SYNTH_D * float(SYNTH_SC[sub]) * float(q5_pat(k)) - SYNTH_DMIN * float(SYNTH_MN[sub])
        }
        check(t, "Q5_K elements against the hand-packed values", dst, want, BAR_EXACT, FLAT_SHAPE)
    }
    t |> run("Q6_K superblock unpacks the ql/qh split and signed sub-scales") @(t : T?) {
        let blkb <- build_q6k_block()
        var dst : array<float>
        dst |> resize(256)
        dequant_q6k_superblock(blkb, 0l, dst, 0l)
        let want <- formula_row(256) $(k) => 0.25 * float(SYNTH_SCQ[k / 16]) * float(q6_pat(k) - 32)
        check(t, "Q6_K elements against the hand-packed values", dst, want, BAR_EXACT, FLAT_SHAPE)
    }
}

//! One synthetic block's planes as format `kf` writes them and their dequant: a superblock's 256 values, or a per-32
//! disk block's 32 (q20's two-block group's 64, q10's four-block group's 128)
struct PlaneRow {
    kq : array<uint8>
    ks : array<uint8>
    w : array<float>
}

//! `blkb` transcoded into format `kf`'s plane pair at the format's own strides, and that pair dequanted
def private plane_row(kf : KqFmt; blkb : array<uint8>) : PlaneRow {
    var p : PlaneRow
    let sg = kq_sgroup(kf)
    p.kq |> resize(kq_qsb(kf) * sg)
    p.ks |> resize(kq_sbytes(kf, sg))
    kq_transcode_superblock(kf, blkb, 0l, p.kq, 0l, p.ks, 0l)
    p.w <- nan_plane(int(kq_block32(kf) ? kq_group_elems(kf) : KQ_SB_ELEMS))
    if (kq_block32(kf)) {
        for (j in range64(sg)) {
            dequant_b32_plane_block(kf, p.kq, p.ks, j, p.w, j * KQ_B32_ELEMS)
        }
    } else {
        dequant_kq_plane_sb(kf, p.kq, p.ks, 0l, false, p.w, 0l)
    }
    return <- p
}

//! the file dequant of `blkb` through `dequant` - a K-quant plane's bit-exact reference
def private file_dequant(blkb : array<uint8>; dequant : block<(b : array<uint8>; var dst : array<float>) : void>) : array<float> {
    var want : array<float>
    want |> resize(256)
    invoke(dequant, blkb, want)
    return <- want
}

[test(description = "Every K-quant, grid, iq2 lattice and per-32 format's transcoded plane pair dequants a hand-packed synthetic block bit for bit to the file dequant or the format's element formula")]
def test_kq_transcode_planes(t : T?) {
    kquant_plane_cells(t)
    grid_plane_cells(t)
    lattice_plane_cells(t)
    q20_plane_cells(t)
    q10_plane_cells(t)
    grid1_plane_cells(t)
}

//! a hand-packed IQ1_S / IQ1_M synthetic superblock's weight: dl x (grid value + delta) off the packed grid, in ggml's float order
def private grid1_formula(dl : float; ib, l, j : int; neg : bool) : float {
    let g = int((iq1_grid_entry(IQ1S_GRID, iq1_ix_pat(ib, l)) >> uint(2 * j)) & 3u) - 1
    return dl * (float(g) + (neg ? -IQ1_DELTA : IQ1_DELTA))
}

//! the 1-bit plane cells over the hand-packed IQ1_S and IQ1_M synthetic superblocks (`build_iq1s_block`, `build_iq1m_block`)
def private grid1_plane_cells(t : T?) {
    t |> run("iq1s planes keep the disk bytes and dequant the hand-packed IQ1_S superblock exactly") @(t : T?) {
        let blkb <- build_iq1s_block()
        var inscope p <- plane_row(KqFmt.iq1s, blkb)
        for (i in range(48)) {
            t |> equal(int(p.kq[i]), int(blkb[2 + i]), "quant byte {i}: the disk qs then qh, verbatim")
        }
        t |> success(int(p.ks[0]) == int(blkb[0]) && int(p.ks[1]) == int(blkb[1]), "the scale plane is the disk d")
        let e601 = iq1_grid_entry(IQ1S_GRID, 601)
        var vals : int[3]
        for (j in range(8)) {
            vals[int((e601 >> uint(2 * j)) & 3u)]++
        }
        t |> success(vals[0] > 0 && vals[1] > 0 && vals[2] > 0, "block 0's first octet reads a grid entry with -1, 0 and +1")
        let want <- formula_row(256) $(k) {
            let ib = k / 32
            return grid1_formula(IQ1S_SYNTH_D * float(2 * iq1s_sc_pat(ib) + 1), ib, (k % 32) / 8, k % 8, iq1s_neg_pat(ib))
        }
        check(t, "iq1s plane against the hand-packed values", p.w, want, BAR_EXACT, FLAT_SHAPE)
        let flip <- formula_row(256) $(k) {
            let ib = k / 32
            return grid1_formula(IQ1S_SYNTH_D * float(2 * iq1s_sc_pat(ib) + 1), ib, (k % 32) / 8, k % 8, !iq1s_neg_pat(ib))
        }
        check_exceeds(t, "control: the delta sign read the other way must miss", p.w, flip, BAR_EXACT)
    }
    t |> run("iq1m planes keep the disk bytes and dequant the hand-packed IQ1_M superblock exactly, d off four different nibbles") @(t : T?) {
        let blkb <- build_iq1m_block()
        var inscope p <- plane_row(KqFmt.iq1m, blkb)
        for (i in range(48)) {
            t |> equal(int(p.kq[i]), int(blkb[i]), "quant byte {i}: the disk qs then qh, verbatim")
        }
        for (i in range(8)) {
            t |> equal(int(p.ks[i]), int(blkb[48 + i]), "scale byte {i}: the disk scale words, verbatim")
        }
        let dn = fixed_array(IQ1M_SYNTH_D_BITS & 15u, (IQ1M_SYNTH_D_BITS >> 4u) & 15u, (IQ1M_SYNTH_D_BITS >> 8u) & 15u, IQ1M_SYNTH_D_BITS >> 12u)
        t |> success(dn[0] != dn[1] && dn[0] != dn[2] && dn[0] != dn[3] && dn[1] != dn[2] && dn[1] != dn[3] && dn[2] != dn[3], "the d's four nibbles differ")
        let d = f16_to_f32(IQ1M_SYNTH_D_BITS)
        let want <- formula_row(256) $(k) {
            let ib = k / 32
            let l = (k % 32) / 8
            return grid1_formula(d * float(2 * iq1m_sc_pat(2 * ib + l / 2) + 1), ib, l, k % 8, iq1m_neg_pat(ib, l))
        }
        check(t, "iq1m plane against the hand-packed values", p.w, want, BAR_EXACT, FLAT_SHAPE)
        let swapped <- formula_row(256) $(k) {
            let ib = k / 32
            let l = (k % 32) / 8
            return grid1_formula(d * float(2 * iq1m_sc_pat(2 * ib + 1 - l / 2) + 1), ib, l, k % 8, iq1m_neg_pat(ib, l))
        }
        check_exceeds(t, "control: the half-blocks' scales read in swapped order must miss", p.w, swapped, BAR_EXACT)
    }
}

//! the K-quant and q40 / iq4xs / k3 plane cells
def private kquant_plane_cells(t : T?) {
    // The transcoded planes ARE the kernel-facing format, and they are verbatim disk splits for
    // all three formats (kq v2) — every plane dequant must equal the FILE dequant bit-exactly.
    t |> run("k4 planes reproduce the Q4_K dequant bit-exactly") @(t : T?) {
        let blkb <- build_q4k_block()
        var inscope p <- plane_row(KqFmt.k4, blkb)
        let want <- file_dequant(blkb) $(b; var dst) {
            dequant_q4k_superblock(b, 0l, dst, 0l)
        }
        check(t, "k4 plane against the file dequant", p.w, want, BAR_EXACT, FLAT_SHAPE)
    }
    t |> run("k5 planes reproduce the Q5_K dequant bit-exactly") @(t : T?) {
        let blkb <- build_q5k_block()
        var inscope p <- plane_row(KqFmt.k5, blkb)
        let want <- file_dequant(blkb) $(b; var dst) {
            dequant_q5k_superblock(b, 0l, dst, 0l)
        }
        check(t, "k5 plane against the file dequant", p.w, want, BAR_EXACT, FLAT_SHAPE)
    }
    t |> run("k6 planes reproduce the Q6_K dequant bit-exactly") @(t : T?) {
        let blkb <- build_q6k_block()
        var inscope p <- plane_row(KqFmt.k6, blkb)
        let want <- file_dequant(blkb) $(b; var dst) {
            dequant_q6k_superblock(b, 0l, dst, 0l)
        }
        check(t, "k6 plane against the file dequant", p.w, want, BAR_EXACT, FLAT_SHAPE)
    }
    t |> run("q40 planes unpack the hand-packed Q4_0 blocks exactly") @(t : T?) {
        var inscope p <- plane_row(KqFmt.q40, build_q40_block())
        let want <- formula_row(256) $(k) => q40_d(k / 32) * float(q4_pat(k) - 8)
        check(t, "q40 plane against the hand-packed values", p.w, want, BAR_EXACT, FLAT_SHAPE)
    }
    t |> run("nv4 planes re-pair the hand-packed NVFP4 blocks into the k4 tiling exactly") @(t : T?) {
        var inscope p <- plane_row(KqFmt.nv4, build_nv4_block())
        for (s in range(16)) {
            t |> equal(uint(p.ks[s]), NV4_SC[s], "sub-block scale byte {s} verbatim, in sub-block order")
        }
        let want <- formula_row(256) $(k) => float(int(MX4_LUT[q4_pat(k)])) * ue4m3_half_f32(NV4_SC[k / 16])
        check(t, "nv4 plane against the hand-packed values", p.w, want, BAR_EXACT, FLAT_SHAPE)
    }
    t |> run("iq4xs planes decode the 6-bit sub-scales and the codebook exactly") @(t : T?) {
        var inscope p <- plane_row(KqFmt.iq4xs, build_iq4xs_block())
        for (blk in range(8)) {
            t |> equal(iq4xs_sc(p.ks, 0l, int64(blk)), SYNTH_SC[blk] - 32, "decoded sub-scale is ls - 32, signed")
        }
        let want <- formula_row(256) $(k) => (SYNTH_D * float(SYNTH_SC[k / 32] - 32)) * float(IQ4NL_LUT[q4_pat(k)])
        check(t, "iq4xs plane against the upstream dequant", p.w, want, BAR_EXACT, FLAT_SHAPE)
    }
    t |> run("k3 planes decode the packed 6-bit sub-scales and compose the 3-bit quants exactly") @(t : T?) {
        var inscope p <- plane_row(KqFmt.k3, build_q3k_block())
        for (i in range(16)) {
            t |> equal(int(int8(p.ks[i])), SYNTH_SC[i % 8] - 32, "decoded sub-scale is scale - 32, signed")
        }
        let want <- formula_row(256) $(k) => (SYNTH_D * float(SYNTH_SC[(k / 16) % 8] - 32)) * float(q3_pat(k) - 4)
        check(t, "k3 plane against the upstream dequant", p.w, want, BAR_EXACT, FLAT_SHAPE)
    }
}

def private grid_plane_cells(t : T?) {
    t |> run("iq3s planes decode the 4-bit sub-scales and gather the grid exactly") @(t : T?) {
        var inscope p <- plane_row(KqFmt.iq3s, build_iq3s_block())
        for (b in range(8)) {
            t |> equal(int(int8(p.ks[4 + b])), 1 + 2 * (SYNTH_SC[b] & 15), "decoded sub-scale is 1 + 2s")
        }
        let want <- formula_row(256) $(k) {
            let b = k / 32
            let l = (k % 32) / 8
            let hj = k % 8
            let qi = iq3s_qs_pat(b * 8 + 2 * l + hj / 4) | ((iq3s_qh_pat(b) << (hj < 4 ? 8 - 2 * l : 7 - 2 * l)) & 256)
            let g = int((IQ3S_GRID[qi] >> uint(8 * (hj % 4))) & 0xFFu)
            let sgn = ((iq3s_sg_pat(b * 4 + l) >> hj) & 1) != 0 ? -1.0 : 1.0
            return (SYNTH_D * float(1 + 2 * (SYNTH_SC[b] & 15))) * float(g) * sgn
        }
        check(t, "iq3s plane against the upstream dequant", p.w, want, BAR_EXACT, FLAT_SHAPE)
    }
    t |> run("iq3s4 planes are the iq3s superblock's exact served twin: 16-value codebook, iq3s's scale row") @(t : T?) {
        var blkb <- build_iq3s_block()
        var st = 0x2545F491u
        for (rep in range(8)) {   // rep 0 = the synthetic block; then LCG-perturbed grid/qh/sign/scale bytes (every IQ3_S byte is legal)
            if (rep > 0) {
                for (i in range(2, 110)) {
                    st = st * 1664525u + 1013904223u
                    blkb[i] = uint8(st >> 24u)
                }
            }
            var inscope p3 <- plane_row(KqFmt.iq3s, blkb)
            var inscope p4 <- plane_row(KqFmt.iq3s4, blkb)
            check_exact(t, "rep {rep}: the iq3s4 scale row against iq3s's", p4.ks, p3.ks)
            check(t, "rep {rep}: iq3s4 weights through the codebook against iq3s's through the grid", p4.w, p3.w, BAR_EXACT, FLAT_SHAPE)
        }
        for (v in [-15, -1, 1, 15]) {
            t |> equal(int(IQ3S4_LUT[iq3s4_index(v)]), v, "the codebook round-trips its own index")
        }
    }
    t |> run("k2 planes reorder the header and compose the 2-bit quants exactly") @(t : T?) {
        var inscope p <- plane_row(KqFmt.k2, build_q2k_block())
        let want <- formula_row(256) $(k) {
            let g = k / 16
            return SYNTH_D * float(SYNTH_SC[g % 8] & 15) * float(q2_pat(k)) - SYNTH_DMIN * float(SYNTH_MN[g % 8] & 15)
        }
        check(t, "k2 plane against the upstream dequant", p.w, want, BAR_EXACT, FLAT_SHAPE)
    }
    t |> run("tq2 planes keep the 2-bit quants verbatim under the one f16 d and dequant (q - 1) x d exactly") @(t : T?) {
        let blkb <- build_tq2_block()
        var inscope p <- plane_row(KqFmt.tq2, blkb)
        check_exact(t, "the tq2 quant plane against the disk qs", p.kq, [for (i in range(64)); blkb[i]])
        check_exact(t, "the tq2 scale plane against the disk d", p.ks, [for (i in range(64, 66)); blkb[i]])
        let want <- formula_row(256) $(k) => float(ternary_pat(k) - 1) * SYNTH_D
        check(t, "tq2 plane against the upstream dequant", p.w, want, BAR_EXACT, FLAT_SHAPE)
    }
    t |> run("tq1 planes keep the trit bytes verbatim under the one f16 d and dequant (q - 1) x d exactly over the qs, the 16-byte qs tail and the qh") @(t : T?) {
        let blkb <- build_tq1_block()
        var inscope p <- plane_row(KqFmt.tq1, blkb)
        check_exact(t, "the tq1 quant plane against the disk qs and qh", p.kq, [for (i in range(52)); blkb[i]])
        check_exact(t, "the tq1 scale plane against the disk d", p.ks, [for (i in range(52, 54)); blkb[i]])
        let want <- formula_row(256) $(k) => float(ternary_pat(k) - 1) * SYNTH_D
        check(t, "tq1 plane against the upstream dequant", p.w, want, BAR_EXACT, FLAT_SHAPE)
    }
}

//! the iq2 family's and the per-32 formats' plane cells
def private lattice_plane_cells(t : T?) {
    t |> run("iq2xs planes eighth the d, decode the strips, and gather the 512-entry grid + ksigns exactly") @(t : T?) {
        var inscope p <- plane_row(KqFmt.iq2xs, build_iq2xs_block())
        for (g in range(16)) {
            t |> equal(int(p.ks[4 + g]), 1 + 2 * (SYNTH_SC[g % 8] & 15), "decoded strip is 1 + 2s")
        }
        let d8 = SYNTH_D * 0.125
        let want <- formula_row(256) $(k) {
            let b = k / 32
            let l = (k % 32) / 8
            let j = k % 8
            let idx = iq2xs_ix_pat(b * 4 + l)
            let gw = j < 4 ? IQ2XS_GRID[idx * 2] : IQ2XS_GRID[idx * 2 + 1]
            let g = int((gw >> uint(8 * (j % 4))) & 0xFFu)
            let sgn = ((int(KSIGNS_IQ2XS[iq2xs_sg7_pat(b * 4 + l)]) >> j) & 1) != 0 ? -1.0 : 1.0
            return (d8 * float(1 + 2 * (SYNTH_SC[(2 * b + l / 2) % 8] & 15))) * float(g) * sgn
        }
        check(t, "iq2xs plane against the upstream dequant", p.w, want, BAR_EXACT, FLAT_SHAPE)
    }
    t |> run("iq2xxs planes eighth the d, decode the per-32 strips, and gather the 256-entry grid + ksigns exactly") @(t : T?) {
        var inscope p <- plane_row(KqFmt.iq2xxs, build_iq2xxs_block())
        for (b in range(8)) {
            t |> equal(int(p.ks[4 + b]), 1 + 2 * (SYNTH_SC[b % 8] & 15), "decoded per-32 strip is 1 + 2s")
        }
        let d8 = SYNTH_D * 0.125
        let want <- formula_row(256) $(k) {
            let b = k / 32
            let l = (k % 32) / 8
            let j = k % 8
            let idx = iq2xxs_ix_pat(b * 4 + l)
            let gw = j < 4 ? IQ2XXS_GRID[idx * 2] : IQ2XXS_GRID[idx * 2 + 1]
            let g = int((gw >> uint(8 * (j % 4))) & 0xFFu)
            let sgn = ((int(KSIGNS_IQ2XS[iq2xxs_sg7_pat(b * 4 + l)]) >> j) & 1) != 0 ? -1.0 : 1.0
            return (d8 * float(1 + 2 * (SYNTH_SC[b % 8] & 15))) * float(g) * sgn
        }
        check(t, "iq2xxs plane against the upstream dequant", p.w, want, BAR_EXACT, FLAT_SHAPE)
    }
    t |> run("iq2s planes eighth the d, decode the strips, and gather the u64 grid exactly") @(t : T?) {
        var inscope p <- plane_row(KqFmt.iq2s, build_iq2s_block())
        for (g in range(16)) {
            t |> equal(int(p.ks[4 + g]), 1 + 2 * (SYNTH_SC[g % 8] & 15), "decoded strip is 1 + 2s")
        }
        let d8 = SYNTH_D * 0.125
        let want <- formula_row(256) $(k) {
            let b = k / 32
            let l = (k % 32) / 8
            let j = k % 8
            let idx = iq2s_ix_pat(b * 4 + l) | ((iq2s_qh_pat(b) << (8 - 2 * l)) & 0x300)
            let gw = j < 4 ? IQ2S_GRID[idx * 2] : IQ2S_GRID[idx * 2 + 1]
            let g = int((gw >> uint(8 * (j % 4))) & 0xFFu)
            let sgn = ((iq2s_sg_pat(b * 4 + l) >> j) & 1) != 0 ? -1.0 : 1.0
            return (d8 * float(1 + 2 * (SYNTH_SC[(2 * b + l / 2) % 8] & 15))) * float(g) * sgn
        }
        check(t, "iq2s plane against the upstream dequant", p.w, want, BAR_EXACT, FLAT_SHAPE)
    }
    t |> run("q51 planes unpack the hand-packed Q5_1 blocks exactly") @(t : T?) {
        for (blk in range(4)) {
            var inscope p <- plane_row(KqFmt.q51, build_q51_block(blk))
            var inscope want <- formula_row(32) $(k) => q51_d(blk) * float(q5_pat(k + blk)) + q51_m(blk)
            check(t, "q51 block {blk} plane against the hand-packed values", p.w, want, BAR_EXACT, FLAT_SHAPE)
        }
    }
    t |> run("iq4nl32 planes unpack the hand-packed IQ4_NL blocks through the codebook exactly") @(t : T?) {
        for (blk in range(4)) {
            var inscope p <- plane_row(KqFmt.iq4nl32, build_iq4nl32_block(blk))
            var inscope want <- formula_row(32) $(k) => iq4nl32_w(blk, k)
            check(t, "iq4nl32 block {blk} plane against the hand-packed values", p.w, want, BAR_EXACT, FLAT_SHAPE)
        }
    }
    t |> run("q5032 planes unpack the hand-packed Q5_0 blocks to d x (q - 16) exactly") @(t : T?) {
        for (blk in range(4)) {
            var inscope p <- plane_row(KqFmt.q5032, build_q50_block(blk))
            var inscope want <- formula_row(32) $(k) => float(q5_pat(k + blk) - 16) * q51_d(blk)
            check(t, "q5032 block {blk} plane against the hand-packed values", p.w, want, BAR_EXACT, FLAT_SHAPE)
            var inscope off <- formula_row(32) $(k) => float(q5_pat(k + blk)) * q51_d(blk)
            t |> success(mismatch_exact(p.w, off) > 0, "control: the unsigned level (no - 16) must miss the plane dequant")
        }
    }
}

//! the q20 plane cell: hand-packed Q2_0 groups, both halves under the group's one d
def private q20_plane_cells(t : T?) {
    t |> run("q20 planes unpack the hand-packed Q2_0 groups to (q - 1) x d exactly, both 32-weight halves under the group's one d") @(t : T?) {
        for (h in range(2)) {
            var seen = 0
            for (k in range(32)) {
                seen |= 1 << q20_pat(0, h * 32 + k)
            }
            t |> equal(seen, 15, "half {h} of the synthetic group carries every code 0..3")
        }
        var apart = 0
        for (k in range(32)) {
            apart += q20_pat(0, k) != q20_pat(0, k + 32) ? 1 : 0
        }
        t |> success(apart > 0, "the synthetic group's two halves differ")
        for (blk in range(4)) {
            var inscope p <- plane_row(KqFmt.q20, build_q20_block(blk))
            var inscope want <- formula_row(64) $(k) => float(q20_pat(blk, k) - 1) * q51_d(blk)
            check(t, "q20 group {blk} plane against the hand-packed values", p.w, want, BAR_EXACT, FLAT_SHAPE)
            var inscope off <- formula_row(64) $(k) => float(q20_pat(blk, k)) * q51_d(blk)
            check_exceeds(t, "control: the unsigned level (no - 1) must miss the plane dequant", p.w, off, BAR_EXACT)
            var inscope flip <- formula_row(64) $(k) => float(q20_pat(blk, k ^ 3) - 1) * q51_d(blk)
            check_exceeds(t, "control: the codes read off a byte's top bits first must miss", p.w, flip, BAR_EXACT)
        }
    }
}

//! the q10 plane cell: hand-packed Q1_0 groups, all four 32-weight blocks under the group's one d
def private q10_plane_cells(t : T?) {
    t |> run("q10 planes unpack the hand-packed Q1_0 groups to +d where a bit is set and -d where it is clear, exactly, all four blocks under the group's one d") @(t : T?) {
        for (h in range(4)) {
            var ones = 0
            for (k in range(32)) {
                ones += q10_pat(0, h * 32 + k)
            }
            t |> success(ones > 0 && ones < 32, "block {h} of the synthetic group carries both signs ({ones} set)")
            for (o in range(h)) {
                var apart = 0
                for (k in range(32)) {
                    apart += q10_pat(0, h * 32 + k) != q10_pat(0, o * 32 + k) ? 1 : 0
                }
                t |> success(apart > 0, "the synthetic group's blocks {o} and {h} differ")
            }
        }
        for (blk in range(4)) {
            var inscope p <- plane_row(KqFmt.q10, build_q10_block(blk))
            var inscope want <- formula_row(128) $(k) => q10_pat(blk, k) != 0 ? q51_d(blk) : -q51_d(blk)
            check(t, "q10 group {blk} plane against the hand-packed values", p.w, want, BAR_EXACT, FLAT_SHAPE)
            var inscope off <- formula_row(128) $(k) => float(q10_pat(blk, k)) * q51_d(blk)
            check_exceeds(t, "control: the bit as an unsigned level (no 2 x bit - 1) must miss the plane dequant", p.w, off, BAR_EXACT)
            var inscope flip <- formula_row(128) $(k) => q10_pat(blk, k ^ 7) != 0 ? q51_d(blk) : -q51_d(blk)
            check_exceeds(t, "control: the bits read off a byte's top bit first must miss", p.w, flip, BAR_EXACT)
        }
    }
}

// the per-32 gates (q51, iq4nl32 - not the superblock lattice): one gate a stage over the format's tag, the overloads below its per-format calls

def private p32_fmt(_f : KqTag_q51) : KqFmt => KqFmt.q51
def private p32_fmt(_f : KqTag_iq4nl32) : KqFmt => KqFmt.iq4nl32
def private p32_n(_f : KqTag_q51) : int64 => 704l   // the real 26B-A4B expert row: % 32, NOT % 256 — why the tier exists
def private p32_n(_f : KqTag_iq4nl32) : int64 => 2560l   // the qwen4exp expert row: % 32, NOT % 256 - why the format exists
def private p32_block(blk : int; _f : KqTag_q51) : array<uint8> => build_q51_block(blk)
def private p32_block(blk : int; _f : KqTag_iq4nl32) : array<uint8> => build_iq4nl32_block(blk)
def private p32_dequant(kq : array<uint8>; ko : int64; ks : array<uint8>; so : int64; var w : array<float>; wo : int64; _f : KqTag_q51) => dequant_q51_plane_block(kq, ko, ks, so, w, wo)
def private p32_dequant(kq : array<uint8>; ko : int64; ks : array<uint8>; so : int64; var w : array<float>; wo : int64; _f : KqTag_iq4nl32) => dequant_iq4nl32_plane_block(kq, ko, ks, so, w, wo)
def private p32_dot(wq : uint8 const?; ws : uint8 const?; xq : int8 const?; xs : float const?; n : int64; _f : KqTag_q51) : float => dot_q51q8_scalar(wq, ws, xq, xs, n)
def private p32_dot(wq : uint8 const?; ws : uint8 const?; xq : int8 const?; xs : float const?; n : int64; _f : KqTag_iq4nl32) : float => dot_iq4nl32q8_scalar(wq, ws, xq, xs, n)
//! the per-32 slot calls: one body over the tag's format
def private p32_groupn(var y : array<float>; kq, ks : array<uint8>; offs : array<int64>;
                       nreg : int64; xq : array<int8>; xs : array<float>; n, d : int64; f) {
    matmul_b32q8_groupn(y, kq, ks, offs, nreg, xq, xs, n, d, p32_fmt(f))
}
def private p32_batch(var y : array<float>; kq, ks : array<uint8>; woff : int64; xq : array<int8>;
                      xs : array<float>; n, d, ntok : int64; f) {
    matmul_b32q8_batch(y, kq, ks, woff, xq, xs, n, d, ntok, p32_fmt(f))
}
def private p32_batch_groupn(var y : array<float>; kq, ks : array<uint8>; offs : array<int64>;
                             nreg : int64; xq : array<int8>; xs : array<float>; n, d : int64; f) {
    matmul_b32q8_batch_groupn(y, kq, ks, offs, nreg, xq, xs, n, d, p32_fmt(f))
}
def private p32_gather(m : Model; n, d : int64; var wq, ws : array<uint8>; f) {
    moe_gpu_gather_b32_stack(m, p32_fmt(f), 0l, n, d, d, wq, ws)
}
def private p32_grp_row_dot(qg : uint8 const?; sg : uint8 const?; r, mr : int64; xq : int8 const?; xs : float const?; xbs : int const?; n : int64; _f : KqTag_q51) : float => q51_grp_row_dot(qg, sg, r, mr, xq, xs, xbs, n)
def private p32_grp_row_dot(qg : uint8 const?; sg : uint8 const?; r, mr : int64; xq : int8 const?; xs : float const?; _xbs : int const?; n : int64; _f : KqTag_iq4nl32) : float => iq4nl32_grp_row_dot(qg, sg, r, mr, xq, xs, n)
def private p32_expand_grp_row(gq : uint8 const?; r, mr : int64; var qe : int8?; nb : int64; _f : KqTag_q51) => expand_q51_grp_row(gq, r, mr, qe, nb)
def private p32_expand_grp_row(gq : uint8 const?; r, mr : int64; var qe : int8?; nb : int64; _f : KqTag_iq4nl32) => expand_iq4nl32_grp_row(gq, r, mr, qe, nb)
def private p32_grp_scales(gs : uint8 const?; r, mr : int64; var ss : uint8?; nb : int64; _f : KqTag_q51) => gather_q51_grp_scales(gs, r, mr, ss, nb)
def private p32_grp_scales(gs : uint8 const?; r, mr : int64; var ss : uint8?; nb : int64; _f : KqTag_iq4nl32) => gather_iq4nl32_grp_scales(gs, r, mr, ss, nb)
def private p32_expand_row(wq : uint8 const?; var qe : int8?; nb : int64; _f : KqTag_q51) => expand_q51_row(wq, qe, nb)
def private p32_expand_row(wq : uint8 const?; var qe : int8?; nb : int64; _f : KqTag_iq4nl32) => expand_iq4nl32_row(wq, qe, nb)
def private p32_dot_e(qe : int8 const?; ws : uint8 const?; xq : int8 const?; xs : float const?; n : int64; _f : KqTag_q51) : float => dot_q51e(qe, ws, xq, xs, n)
def private p32_dot_e(qe : int8 const?; ws : uint8 const?; xq : int8 const?; xs : float const?; n : int64; _f : KqTag_iq4nl32) : float => dot_iq4nl32e(qe, ws, xq, xs, n)
//! q4032: the Q4_0 block is iq4nl32's byte form (an f16 d, 16 nibble bytes), so the hand-packed blocks are iq4nl32's read under q - 8
def private p32_fmt(_f : KqTag_q4032) : KqFmt => KqFmt.q4032
def private p32_n(_f : KqTag_q4032) : int64 => 1408l   // the Qwen1.5-MoE expert down row: % 32, NOT % 256
def private p32_block(blk : int; _f : KqTag_q4032) : array<uint8> => build_iq4nl32_block(blk)
def private p32_dequant(kq : array<uint8>; ko : int64; ks : array<uint8>; so : int64; var w : array<float>; wo : int64; _f : KqTag_q4032) => dequant_q4032_plane_block(kq, ko, ks, so, w, wo)
def private p32_dot(wq : uint8 const?; ws : uint8 const?; xq : int8 const?; xs : float const?; n : int64; _f : KqTag_q4032) : float => dot_q4032q8_scalar(wq, ws, xq, xs, n)
def private p32_grp_row_dot(qg : uint8 const?; sg : uint8 const?; r, mr : int64; xq : int8 const?; xs : float const?; _xbs : int const?; n : int64; _f : KqTag_q4032) : float => q4032_grp_row_dot(qg, sg, r, mr, xq, xs, n)
def private p32_expand_grp_row(gq : uint8 const?; r, mr : int64; var qe : int8?; nb : int64; _f : KqTag_q4032) => expand_q4032_grp_row(gq, r, mr, qe, nb)
def private p32_grp_scales(gs : uint8 const?; r, mr : int64; var ss : uint8?; nb : int64; _f : KqTag_q4032) => gather_iq4nl32_grp_scales(gs, r, mr, ss, nb)
def private p32_expand_row(wq : uint8 const?; var qe : int8?; nb : int64; _f : KqTag_q4032) => expand_q4032_row(wq, qe, nb)
def private p32_dot_e(qe : int8 const?; ws : uint8 const?; xq : int8 const?; xs : float const?; n : int64; _f : KqTag_q4032) : float => dot_iq4nl32e(qe, ws, xq, xs, n)
//! q5032: the Q5_0 block - q51's quant form under one f16 d, the signed q - 16 level
def private p32_fmt(_f : KqTag_q5032) : KqFmt => KqFmt.q5032
def private p32_n(_f : KqTag_q5032) : int64 => 1408l   // the Qwen1.5-MoE expert down row: % 32, NOT % 256
def private p32_block(blk : int; _f : KqTag_q5032) : array<uint8> => build_q50_block(blk)
def private p32_dequant(kq : array<uint8>; ko : int64; ks : array<uint8>; so : int64; var w : array<float>; wo : int64; _f : KqTag_q5032) => dequant_q5032_plane_block(kq, ko, ks, so, w, wo)
def private p32_dot(wq : uint8 const?; ws : uint8 const?; xq : int8 const?; xs : float const?; n : int64; _f : KqTag_q5032) : float => dot_q5032q8_scalar(wq, ws, xq, xs, n)
def private p32_grp_row_dot(qg : uint8 const?; sg : uint8 const?; r, mr : int64; xq : int8 const?; xs : float const?; _xbs : int const?; n : int64; _f : KqTag_q5032) : float => q5032_grp_row_dot(qg, sg, r, mr, xq, xs, n)
def private p32_expand_grp_row(gq : uint8 const?; r, mr : int64; var qe : int8?; nb : int64; _f : KqTag_q5032) => expand_q5032_grp_row(gq, r, mr, qe, nb)
def private p32_grp_scales(gs : uint8 const?; r, mr : int64; var ss : uint8?; nb : int64; _f : KqTag_q5032) => gather_iq4nl32_grp_scales(gs, r, mr, ss, nb)
def private p32_expand_row(wq : uint8 const?; var qe : int8?; nb : int64; _f : KqTag_q5032) => expand_q5032_row(wq, qe, nb)
def private p32_dot_e(qe : int8 const?; ws : uint8 const?; xq : int8 const?; xs : float const?; n : int64; _f : KqTag_q5032) : float => dot_iq4nl32e(qe, ws, xq, xs, n)

//! `m`'s per-32 plane pair of the tag's format set to `kq` / `ks`
def private p32_put_planes(var m : Model; kq, ks : array<uint8>; f : auto(TT)) {
    kq_plane_pair(m, p32_fmt(f)) $(var q : array<uint8>; var s : array<uint8>) {
        q := kq
        s := ks
    }
}

//! `rows` per-32 plane rows of n; row r block b packs synthetic block r*31 + b, so no two blocks share data and offset bugs can't cancel
def private p32_fill_planes(var kq : array<uint8>; var ks : array<uint8>; rows, n : int64; f : auto(TT)) {
    let kf = p32_fmt(f)
    let qgb = kq_qsb(kf) * kq_sgroup(kf)
    let sb = kq_sbytes(kf, kq_sgroup(kf))
    let ng = n / kq_group_elems(kf)
    kq |> resize(rows * ng * qgb)
    ks |> resize(rows * ng * sb)
    for (r in range64(rows)) {
        for (b in range64(ng)) {
            var inscope blkb <- p32_block(int(r * 31l + b), f)
            kq_transcode_superblock(kf, blkb, 0l, kq, (r * ng + b) * qgb, ks, (r * ng + b) * sb)
        }
    }
}

// smooth per-row-shifted activation rows -> the Q8_0-form image (per-32 scales, no block sums)
def private q51_fill_acts(var xq : array<int8>; var xs : array<float>; rows, n : int64) {
    var src : array<float>
    src |> resize(n)
    xq |> resize(rows * n)
    xs |> resize(rows * (n / 32l))
    for (r in range64(rows)) {
        for (i in range64(n)) {
            src[i] = 1.7 * sin(float(i + r * 37l) * 0.23) + 0.3 * cos(float(i) * 0.071)
        }
        quantize_q8_0_into(src, n, xq, xs, r * n, r * (n / 32l))
    }
    delete src
}

def private p32_dot_gate(t : T?; f : auto(TT)) {
    let n = p32_n(f)
    let kf = p32_fmt(f)
    var inscope kq, ks : array<uint8>
    p32_fill_planes(kq, ks, 1l, n, f)
    var inscope w : array<float>
    w |> resize(n)
    for (b in range64(n / 32l)) {
        p32_dequant(kq, b * kq_qsb(kf), ks, kq_soff(kf, b), w, b * 32l, f)
    }
    var inscope xq : array<int8>
    var inscope xs : array<float>
    q51_fill_acts(xq, xs, 1l, n)
    var ref = 0.0lf
    for (i in range64(n)) {
        ref += double(w[i]) * double(xq[i]) * double(xs[i / 32l])
    }
    let got = p32_dot(unsafe(addr(kq[0])), unsafe(addr(ks[0])), unsafe(addr(xq[0])), unsafe(addr(xs[0])), n, f)
    let denom = max(abs(float(ref)), 1.0e-6)
    t |> success(abs(got - float(ref)) / denom < 1.0e-4, "the {kf} scalar dot must match the fp64 plane-dequant reference")
    t |> success(abs(got - float(ref) + 0.5) / denom >= 1.0e-4, "the dot bar's control: an added 0.5 must land outside it")
}

//! the scalar row dots of rows [r0, r0 + d) of a per-32 plane against activation row `xr`, for every (region, row) pair
//! `rows` names: element i is the dot of plane row `wrow(i)` with activation row `xrow(i)`
def private p32_row_dots(kq, ks : array<uint8>; xq : array<int8>; xs : array<float>; n : int64; cnt : int64;
                         wrow : block<(i : int64) : int64>; xrow : block<(i : int64) : int64>; f : auto(TT)) : array<float> {
    let kf = p32_fmt(f)
    let rq = n / 32l * kq_qsb(kf)
    let rs = kq_sbytes(kf, n / 32l)
    var want <- nan_plane(int(cnt))
    unsafe {
        for (i in range64(cnt)) {
            let wr = invoke(wrow, i)
            let xr = invoke(xrow, i)
            want[i] = p32_dot(addr(kq[wr * rq]), addr(ks[wr * rs]), addr(xq[xr * n]), addr(xs[xr * (n / 32l)]), n, f)
        }
    }
    return <- want
}

def private p32_groupn_gate(t : T?; f : auto(TT); bar : Bar = BAR_EXACT; d : int64 = 8l) {
    let n = p32_n(f)
    let kf = p32_fmt(f)
    let nreg = 3l
    var inscope kq, ks : array<uint8>
    p32_fill_planes(kq, ks, nreg * d, n, f)
    var inscope xq : array<int8>
    var inscope xs : array<float>
    q51_fill_acts(xq, xs, nreg, n)
    var inscope offs : array<int64>
    offs |> reserve(nreg * 2l)
    for (r in range64(nreg)) {   // (weight element off, activation element off) pairs
        offs |> push(r * d * n)
        offs |> push(r * n)
    }
    var inscope y <- nan_plane(int(nreg * d))
    p32_groupn(y, kq, ks, offs, nreg, xq, xs, n, d, f)
    var inscope want <- p32_row_dots(kq, ks, xq, xs, n, nreg * d, $(i) => i, $(i) => i / d, f)
    check(t, "{kf} groupn rows against the scalar row dots", y, want, bar, Shape(row_width = int(d)))
}

def private p32_batch_gate(t : T?; f : auto(TT); bar : Bar = BAR_EXACT; d : int64 = 8l) {
    let n = p32_n(f)
    let kf = p32_fmt(f)
    let ntok = 5l
    let nreg = 2l
    var inscope kq, ks : array<uint8>
    p32_fill_planes(kq, ks, nreg * d, n, f)
    var inscope xq : array<int8>
    var inscope xs : array<float>
    q51_fill_acts(xq, xs, ntok, n)
    // batch off region 1's rows — the non-zero element woff pins the wrapper's /32 plane math
    var inscope y <- nan_plane(int(ntok * d))
    p32_batch(y, kq, ks, d * n, xq, xs, n, d, ntok, f)
    var inscope want <- p32_row_dots(kq, ks, xq, xs, n, ntok * d, $(i) => d + i % d, $(i) => i / d, f)
    check(t, "{kf} batch cells against the scalar row dots", y, want, bar, Shape(row_width = int(d)))
    // batch groupn: (woff, row0, cnt) triples — tokens 0..2 hit region 0, 2..5 region 1
    let offs <- [0l, 0l, 2l, d * n, 2l, 3l]
    var inscope yg <- nan_plane(int(ntok * d))
    p32_batch_groupn(yg, kq, ks, offs, nreg, xq, xs, n, d, f)
    var inscope wantg <- p32_row_dots(kq, ks, xq, xs, n, ntok * d, $(i) => (i / d < 2l ? 0l : d) + i % d, $(i) => i / d, f)
    check(t, "{kf} batch-groupn cells against the scalar row dots", yg, wantg, bar, Shape(row_width = int(d)))
}

// the grp<mr> per-32 layout (the stamped family's plane): repack round-trip, the grp scalar walk,
// the grp expand twins, and the untouched disk-order tail rows — all bit-exact vs disk
def private p32_grp_gate(t : T?; f : auto(TT)) {
    let n = p32_n(f)
    let kf = p32_fmt(f)
    let rq = n / 32l * kq_qsb(kf)
    let rs = n / 32l * kq_ssb(kf)
    let nb = n / 32l
    let d = 26l   // 3 grp8 (6 grp4) groups + a 2-row disk-order tail
    var inscope kq, ks : array<uint8>
    p32_fill_planes(kq, ks, d, n, f)
    var inscope xq : array<int8>
    var inscope xs : array<float>
    q51_fill_acts(xq, xs, 1l, n)
    var inscope xbs : array<int>
    xbs |> resize(nb)
    for (bi in range64(nb)) {
        var s = 0
        for (j in range64(32l)) {
            s += int(xq[bi * 32l + j])
        }
        xbs[bi] = s
    }
    var inscope yref <- p32_row_dots(kq, ks, xq, xs, n, d, $(i) => i, $(_i) => 0l, f)
    unsafe {
        var inscope qe : array<int8>
        qe |> resize(n)
        var inscope qe2 : array<int8>
        qe2 |> resize(n)
        var inscope sc : array<uint8>
        sc |> resize(nb * kq_ssb(kf))
        for (mr in fixed_array(4l, 8l)) {
            var inscope gq := kq
            var inscope gs := ks
            repack_kq_grp(kf, addr(gq[0]), addr(gs[0]), n, d, mr)
            let grpRows = (d / mr) * mr
            t |> success(mismatch_exact(gq, kq) > 0, "grp{mr}: the repack must move the quant bytes (the round-trip is not vacuous)")
            var inscope got <- nan_plane(int(d))
            var inscope ge <- nan_plane(int(grpRows))
            var inscope de <- nan_plane(int(grpRows))
            for (r in range64(d)) {
                if (r < grpRows) {
                    let gbase = (r / mr) * mr * nb
                    got[r] = p32_grp_row_dot(addr(gq[0]) + gbase * kq_qsb(kf), addr(gs[0]) + gbase * kq_ssb(kf), r % mr, mr,
                                             addr(xq[0]), addr(xs[0]), addr(xbs[0]), n, f)
                    p32_expand_grp_row(addr(gq[0]) + gbase * kq_qsb(kf), r % mr, mr, addr(qe[0]), nb, f)
                    p32_grp_scales(addr(gs[0]) + gbase * kq_ssb(kf), r % mr, mr, addr(sc[0]), nb, f)
                    p32_expand_row(addr(kq[0]) + r * rq, addr(qe2[0]), nb, f)
                    ge[r] = p32_dot_e(addr(qe[0]), addr(sc[0]), addr(xq[0]), addr(xs[0]), n, f)
                    de[r] = p32_dot_e(addr(qe2[0]), addr(ks[0]) + r * rs, addr(xq[0]), addr(xs[0]), n, f)
                } else {
                    got[r] = p32_dot(addr(gq[0]) + r * rq, addr(gs[0]) + r * rs, addr(xq[0]), addr(xs[0]), n, f)
                }
            }
            check(t, "grp{mr}: the {kf} grp row dots (and the disk-order tail rows) against the disk scalar dots", got, yref, BAR_EXACT, FLAT_SHAPE)
            check(t, "grp{mr}: the {kf} grp expand twins against the disk expand", ge, de, BAR_EXACT, FLAT_SHAPE)
            var inscope ydisk <- copy_span(yref, 0l, grpRows)
            check(t, "grp{mr}: the {kf} disk expand's dot against the scalar dot", de, ydisk, BAR_EXACT, FLAT_SHAPE)
        }
    }
}

//! the GPU tier's per-32 expert gather: the device planes (disk order, row-major) gathered off the disk-order plane are the
//! plane itself, byte for byte
def private p32_gather_gate(t : T?; f : auto(TT)) {
    let n = p32_n(f)
    let kf = p32_fmt(f)
    let nb = n / 32l
    let d = 26l
    var inscope kq, ks : array<uint8>
    p32_fill_planes(kq, ks, d, n, f)
    var m = Model()
    p32_put_planes(m, kq, ks, f)
    var inscope wqDisk, wsDisk : array<uint8>
    p32_gather(m, n, d, wqDisk, wsDisk, f)
    check_exact(t, "the {kf} disk-order gather against the plane itself", wqDisk, kq)
    t |> equal(long_length(wqDisk), d * nb * kq_qsb(kf))
    t |> equal(long_length(wsDisk), d * nb * kq_ssb(kf))
    delete m
}

//! the five per-32 cells of the tag's format, named for it
def private p32_cells(t : T?; f : auto(TT)) {
    let kf = p32_fmt(f)
    let n = p32_n(f)
    // the cells hold the portable slots' disk-order contract; an earlier model load pins the box's grp<mr> backend
    let seat = kernel_backend_seat()
    pin_kernel_backend("portable")
    t |> run("dot_{kf}q8_scalar matches the fp64 plane-dequant reference at n={int(n)}") @(t : T?) {
        p32_dot_gate(t, f)
    }
    t |> run("the GPU tier's {kf} gather off the disk-order plane is the plane itself") @(t : T?) {
        p32_gather_gate(t, f)
    }
    t |> run("{kf} groupn bit-matches scalar row dots") @(t : T?) {
        p32_groupn_gate(t, f)
    }
    t |> run("{kf} grp<mr> planes bit-match disk (repack + grp walk + expand twins + tails)") @(t : T?) {
        p32_grp_gate(t, f)
    }
    t |> run("{kf} batch + batch-groupn bit-match scalar row dots") @(t : T?) {
        p32_batch_gate(t, f)
    }
    t |> run("the dense routers over a {kf} plane (mm_f, mm_pre_f, mm_b_f) bit-match the scalar row dots") @(t : T?) {
        p32_dense_gate(t, f)
    }
    restore_kernel_backend(seat)
}

//! the dense routers a {q51, iq4nl32}-tagged attention or FFN plane takes on the CPU, over a Model shell's planes at a
//! non-zero offset (region 1 of two): `mm_f` and `mm_pre_f` on one row, `mm_b_f` on three, each against the scalar row
//! dots of the same Q8_0 activation rows the routers quantize; the activation is the routers' own, so the bar is exact
def private p32_dense_gate(t : T?; f : auto(TT)) {
    let n = p32_n(f)
    let kf = p32_fmt(f)
    let d = 8l
    let npos = 3l
    var inscope kq, ks : array<uint8>
    p32_fill_planes(kq, ks, 2l * d, n, f)
    var m = Model()
    p32_put_planes(m, kq, ks, f)
    m.quant = QuantMode.q8
    var inscope x : array<float>
    x |> resize(npos * n)
    for (i in range64(npos * n)) {
        x[i] = 1.3 * sin(float(i) * 0.19) + 0.2 * cos(float(i) * 0.057)
    }
    var inscope xq : array<int8>
    var inscope xs : array<float>
    xq |> resize(npos * n)
    xs |> resize(npos * n / 32l)
    requant_rows_q8(x, n, npos, xq, xs, false)
    var inscope want <- p32_row_dots(kq, ks, xq, xs, n, npos * d, $(i) => d + i % d, $(i) => i / d, f)
    var inscope want0 <- copy_span(want, 0l, d)
    var inscope row0 <- copy_span(x, 0l, n)
    var inscope sq : array<int8>
    var inscope ss : array<float>
    var inscope sbs : array<int>
    sq |> resize(n)
    ss |> resize(n / 32l)
    var inscope y1 <- nan_plane(int(d))
    mm_f(y1, m, kf, d * n, row0, sq, ss, sbs, n, d)
    check(t, "mm_f over the {kf} plane against the scalar row dots", y1, want0, BAR_EXACT, Shape(row_width = int(d)))
    var inscope xq0 <- copy_span(xq, 0l, n)
    var inscope xs0 <- copy_span(xs, 0l, n / 32l)
    var inscope kxq : array<int8>
    var inscope kxs : array<float>
    var inscope kxbs : array<int>
    var inscope y2 <- nan_plane(int(d))
    mm_pre_f(y2, m, kf, d * n, xq0, xs0, kxq, kxs, kxbs, n, d)
    check(t, "mm_pre_f over the {kf} plane against the scalar row dots", y2, want0, BAR_EXACT, Shape(row_width = int(d)))
    var s = Session()
    s.xqb |> reserve_resize(npos * n)
    s.xsb |> reserve_resize(npos * n / 32l)
    var inscope y3 <- nan_plane(int(npos * d))
    mm_b_f(s, y3, m, kf, d * n, x, n, d, npos)
    check(t, "mm_b_f over the {kf} plane against the scalar row dots", y3, want, BAR_EXACT, Shape(row_width = int(d)))
    delete s
    delete m
}

//! the code of element k of synthetic affine block `blk` at `bits` - a pattern no nibble pairing reproduces by accident
def private mlx_code_pat(blk, k, bits : int) : int => (k * 7 + blk * 3 + (k >> 3) * 5) & ((1 << bits) - 1)

//! group g's (scale, bias): exact in both F16 and BF16, scales of both signs (the quantizer signs them)
def private mlx_scale_pat(g : int) : float => (g % 2 == 0 ? 1.0 : -1.0) * 0.0078125 * float(1 + g % 3)
def private mlx_bias_pat(g : int) : float => -0.0625 * float(g % 5) + 0.03125

//! the quant bytes of synthetic block `blk` packed in the triplet's order (`q40_order`: the Q4_0 k / k + 16 pairing instead)
def private mlx_pack_block(blk, bits : int; q40_order : bool) : array<uint8> {
    if (bits == 8) {
        return <- [for (k in range(32)); uint8(mlx_code_pat(blk, k, 8))]
    }
    if (bits == 6) {   //! four codes a 3-byte triple, code k at bits 6k of the triple's little-endian 24 bits (`q40_order`: the triple's bytes reversed)
        var out : array<uint8>
        out |> reserve(24)
        for (tq in range(8)) {
            var v = 0
            for (i in range(4)) {
                v += mlx_code_pat(blk, tq * 4 + i, 6) << (6 * i)
            }
            for (j in range(3)) {
                out |> push(uint8((v >> (8 * (q40_order ? 2 - j : j))) & 255))
            }
        }
        return <- out
    }
    return <- [for (j in range(16)); uint8((q40_order ? mlx_code_pat(blk, j, 4) : mlx_code_pat(blk, 2 * j, 4))
        | ((q40_order ? mlx_code_pat(blk, j + 16, 4) : mlx_code_pat(blk, 2 * j + 1, 4)) << 4))]
}

//! `rows` affine plane rows of n: block b of row r is synthetic block r * nb + b, its group's pair the pattern's
def private mlx_fill_planes(var kq : array<uint8>; var ks : array<uint8>; rows, n : int64; kf : KqFmt; q40_order : bool) {
    let nb = n / 32l
    kq |> clear()
    ks |> clear()
    ks |> reserve(rows * nb * MLX_SB)
    for (blk in range64(rows * nb)) {
        var inscope pb <- mlx_pack_block(int(blk), kq_mlx_bits(kf), q40_order)
        kq |> push_from(pb)
        if (blk % 2l == 0l) {
            let g = int(blk / 2l)
            for (h in [half_bits(mlx_scale_pat(g), kq_mlx_bf16(kf)), half_bits(mlx_bias_pat(g), kq_mlx_bf16(kf))]) {
                ks |> push(uint8(h & 0xFFu))
                ks |> push(uint8(h >> 8u))
            }
        }
    }
}

def private p32_fmt(_f : KqTag_mlx4) : KqFmt => KqFmt.mlx4
def private p32_fmt(_f : KqTag_mlx8) : KqFmt => KqFmt.mlx8
def private p32_fmt(_f : KqTag_mlx4b) : KqFmt => KqFmt.mlx4b
def private p32_fmt(_f : KqTag_mlx8b) : KqFmt => KqFmt.mlx8b
def private p32_fmt(_f : KqTag_mlx6b) : KqFmt => KqFmt.mlx6b
def private p32_n(_f : KqTag_mlx4 | KqTag_mlx8 | KqTag_mlx4b | KqTag_mlx8b | KqTag_mlx6b) : int64 => 1408l   // 22 groups: % 64, NOT % 256
def private p32_fill_planes(var kq : array<uint8>; var ks : array<uint8>; rows, n : int64; f : KqTag_mlx4 | KqTag_mlx8 | KqTag_mlx4b | KqTag_mlx8b | KqTag_mlx6b) {
    mlx_fill_planes(kq, ks, rows, n, p32_fmt(f), false)
}
def private p32_dequant(kq : array<uint8>; ko : int64; ks : array<uint8>; so : int64; var w : array<float>; wo : int64; f : KqTag_mlx4 | KqTag_mlx8 | KqTag_mlx4b | KqTag_mlx8b | KqTag_mlx6b) => dequant_mlx_plane_block(kq, ko, ks, so, w, wo, f)
def private p32_dot(wq : uint8 const?; ws : uint8 const?; xq : int8 const?; xs : float const?; n : int64; f : KqTag_mlx4 | KqTag_mlx8 | KqTag_mlx4b | KqTag_mlx8b | KqTag_mlx6b) : float => dot_mlxq8_scalar(wq, ws, xq, xs, n, f)
def private p32_expand_grp_row(gq : uint8 const?; r, mr : int64; var qe : int8?; nb : int64; f : KqTag_mlx4 | KqTag_mlx8 | KqTag_mlx4b | KqTag_mlx8b | KqTag_mlx6b) => expand_mlx_grp_row(gq, r, mr, qe, nb, f)
def private p32_grp_scales(gs : uint8 const?; r, mr : int64; var ss : uint8?; nb : int64; _f : KqTag_mlx4 | KqTag_mlx8 | KqTag_mlx4b | KqTag_mlx8b | KqTag_mlx6b) => gather_iq4nl32_grp_scales(gs, r, mr, ss, nb)
def private p32_expand_row(wq : uint8 const?; var qe : int8?; nb : int64; f : KqTag_mlx4 | KqTag_mlx8 | KqTag_mlx4b | KqTag_mlx8b | KqTag_mlx6b) => expand_mlx_row(wq, qe, nb, f)
def private p32_dot_e(qe : int8 const?; ws : uint8 const?; xq : int8 const?; xs : float const?; n : int64; f : KqTag_mlx4 | KqTag_mlx8 | KqTag_mlx4b | KqTag_mlx8b | KqTag_mlx6b) : float => dot_mlxe(qe, ws, xq, xs, n, f)
//! the affine grp row: the row's codes off the interleave and its pairs gathered, through the expanded MAC (no gen-tier walk exists)
def private p32_grp_row_dot(qg : uint8 const?; sg : uint8 const?; r, mr : int64; xq : int8 const?; xs : float const?; _xbs : int const?; n : int64; f : KqTag_mlx4 | KqTag_mlx8 | KqTag_mlx4b | KqTag_mlx8b | KqTag_mlx6b) : float {
    var qe : array<int8>
    qe |> resize(n)
    var sc : array<uint8>
    sc |> resize(n / 32l * MLX_SB)
    unsafe {
        expand_mlx_grp_row(qg, r, mr, addr(qe[0]), n / 32l, f)
        gather_iq4nl32_grp_scales(sg, r, mr, addr(sc[0]), n / 32l)
        return dot_mlxe(addr(qe[0]), addr(sc[0]), xq, xs, n, f)
    }
}

//! every row-major perm of the member - the gemv over `d` rows of one token, the four-token tile - against the scalar row
//! dots over the same disk-order planes (the device layout: no repack interleaves an affine or q20 plane); a generated perm
//! folds in vector order, so the bar is relative to the rows' largest magnitude
def private b32_rm_gate(t : T?; f : auto(TT); d : int64 = 12l) {
    let n = p32_n(f)
    let kf = p32_fmt(f)
    static_if (!typeinfo builtin_module_exists(llvm)) {
        t |> skip("{kf}: no dasLLVM in this build - the row-major registry has no generated rows")
        return
    }
    var regs <- kq_registries(f)
    if (empty(regs.rm_gemv)) {
        t |> failure("{kf}: the build carries dasLLVM and the row-major registry holds no rows")
        delete regs
        return
    }
    var inscope kq, ks : array<uint8>
    p32_fill_planes(kq, ks, d, n, f)
    var inscope xq : array<int8>
    var inscope xs : array<float>
    q51_fill_acts(xq, xs, 4l, n)
    var inscope want <- p32_row_dots(kq, ks, xq, xs, n, 4l * d, $(i) => i % d, $(i) => i / d, f)
    var inscope want0 <- copy_span(want, 0l, d)
    let bar = BAR_ROW_MAJOR
    var emitted = 0
    for (row, wit in regs.rm_gemv, regs.rm_witness) {
        var inscope y <- nan_plane(int(d))
        unsafe {
            invoke(row._1, addr(y[0]), addr<uint8 const?>(kq[0]), addr<uint8 const?>(ks[0]), addr<int8 const?>(xq[0]), addr<float const?>(xs[0]), null, n, 0l, d)
        }
        check(t, "{kf}q8_rm_gemv_gen {row._0} against the scalar row dots", y, want0, bar, Shape(row_width = int(d)))
        emitted += invoke(wit._1) ? 1 : 0
    }
    for (row in regs.rm_tile4) {
        var inscope y <- nan_plane(int(4l * d))
        unsafe {
            invoke(row._1, addr(y[0]), addr<uint8 const?>(kq[0]), addr<uint8 const?>(ks[0]), addr<int8 const?>(xq[0]), addr<float const?>(xs[0]), null, n, d)
        }
        check(t, "{kf}q8_rm_tile4_gen {row._0} against the scalar row dots", y, want, bar, Shape(row_width = int(d)))
    }
    to_log(LOG_INFO, "{kf}: {length(regs.rm_gemv)} row-major rows, {emitted} of them generated on this box\n")
    delete regs
}

//! the affine members' per-32 cells: the plane gates of `p32_cells` but the GPU gather (no GPU home stamps them)
def private mlx_cells(t : T?; f : auto(TT)) {
    let kf = p32_fmt(f)
    t |> run("the {kf} planes dequant the hand-packed triplet order to scale x q + bias exactly; the Q4_0 pairing misses") @(t : T?) {
        let n = 128l
        var inscope kq, ks : array<uint8>
        mlx_fill_planes(kq, ks, 1l, n, kf, false)
        var inscope w <- nan_plane(int(n))
        for (b in range64(n / 32l)) {
            dequant_b32_plane_block(kf, kq, ks, b, w, b * 32l)
        }
        var inscope want <- formula_row(int(n)) $(k) => mlx_scale_pat(k / 64) * float(mlx_code_pat(k / 32, k % 32, kq_mlx_bits(kf))) + mlx_bias_pat(k / 64)
        check(t, "{kf} plane dequant against the hand-packed values", w, want, BAR_EXACT, FLAT_SHAPE)
        if (kq_mlx_bits(kf) != 8) {
            var inscope kq4, ks4 : array<uint8>
            mlx_fill_planes(kq4, ks4, 1l, n, kf, true)
            var inscope w4 <- nan_plane(int(n))
            for (b in range64(n / 32l)) {
                dequant_b32_plane_block(kf, kq4, ks4, b, w4, b * 32l)
            }
            t |> success(mismatch_exact(w4, want) > 0, "control: a block packed in another order (4-bit: the Q4_0 k / k + 16 pairing; 6-bit: each triple's bytes reversed) must miss the triplet's order")
        }
        var inscope wrong <- formula_row(int(n)) $(k) => mlx_scale_pat(k / 32) * float(mlx_code_pat(k / 32, k % 32, kq_mlx_bits(kf))) + mlx_bias_pat(k / 32)
        t |> success(mismatch_exact(w, wrong) > 0, "control: a pair a 32-block (not a 64-group) must miss the plane dequant")
    }
    t |> run("dot_mlxq8_scalar ({kf}) matches the fp64 plane-dequant reference") @(t : T?) {
        p32_dot_gate(t, f)
    }
    t |> run("{kf} groupn bit-matches scalar row dots") @(t : T?) {
        p32_groupn_gate(t, f)
    }
    t |> run("{kf} grp<mr> planes bit-match disk (repack + grp expand + gathered pairs + tails)") @(t : T?) {
        p32_grp_gate(t, f)
    }
    t |> run("{kf} batch + batch-groupn bit-match scalar row dots") @(t : T?) {
        p32_batch_gate(t, f)
    }
    t |> run("the dense routers over a {kf} plane (mm_f, mm_pre_f, mm_b_f) bit-match the scalar row dots") @(t : T?) {
        p32_dense_gate(t, f)
    }
    t |> run("every {kf} row-major perm (gemv and four-token tile) matches the scalar row dots") @(t : T?) {
        b32_rm_gate(t, f)
    }
}

//! q20: the Q2_0 64-weight group - two 32-blocks of 2-bit codes in the disk order under one f16 d
def private p32_fmt(_f : KqTag_q20) : KqFmt => KqFmt.q20
def private p32_n(_f : KqTag_q20) : int64 => 1408l
def private p32_block(blk : int; _f : KqTag_q20) : array<uint8> => build_q20_block(blk)
def private p32_dequant(kq : array<uint8>; ko : int64; ks : array<uint8>; so : int64; var w : array<float>; wo : int64; _f : KqTag_q20) => dequant_q20_plane_block(kq, ko, ks, so, w, wo)
def private p32_dot(wq : uint8 const?; ws : uint8 const?; xq : int8 const?; xs : float const?; n : int64; _f : KqTag_q20) : float => dot_q20q8_scalar(wq, ws, xq, xs, n)
def private p32_rm_live(_f : KqTag_q20) : bool => q20q8_rm_witness_gen()

//! q10: the Q1_0 128-weight group - four 32-blocks of sign bits in the disk order under one f16 d
def private p32_fmt(_f : KqTag_q10) : KqFmt => KqFmt.q10
def private p32_n(_f : KqTag_q10) : int64 => 1408l
def private p32_block(blk : int; _f : KqTag_q10) : array<uint8> => build_q10_block(blk)
def private p32_dequant(kq : array<uint8>; ko : int64; ks : array<uint8>; so : int64; var w : array<float>; wo : int64; _f : KqTag_q10) => dequant_q10_plane_block(kq, ko, ks, so, w, wo)
def private p32_dot(wq : uint8 const?; ws : uint8 const?; xq : int8 const?; xs : float const?; n : int64; _f : KqTag_q10) : float => dot_q10q8_scalar(wq, ws, xq, xs, n)
def private p32_rm_live(_f : KqTag_q10) : bool => q10q8_rm_witness_gen()

//! a low-bit member's per-32 cells: `p32_cells`' gates less the grp repack and GPU gather; `rm_rows` sits off the row-lane multiple so the one-row tail runs
def private lowbit_cells(t : T?; f : auto(TT); rm_rows : int64) {
    let kf = p32_fmt(f)
    let seat = kernel_backend_seat()
    pin_kernel_backend("portable")
    t |> run("the {kf} scalar dot matches the fp64 plane-dequant reference at n={int(p32_n(f))}") @(t : T?) {
        p32_dot_gate(t, f)
    }
    t |> run("{kf} groupn bit-matches scalar row dots") @(t : T?) {
        p32_groupn_gate(t, f)
    }
    t |> run("{kf} batch + batch-groupn bit-match scalar row dots") @(t : T?) {
        p32_batch_gate(t, f)
    }
    t |> run("the dense routers over a {kf} plane (mm_f, mm_pre_f, mm_b_f) bit-match the scalar row dots") @(t : T?) {
        p32_dense_gate(t, f)
    }
    t |> run("every {kf} row-major perm (gemv and four-token tile) matches the scalar row dots over {rm_rows} rows") @(t : T?) {
        b32_rm_gate(t, f, rm_rows)
    }
    restore_kernel_backend(seat)
}

[test(description = "Under the portable backend at a 1408-wide row, the q20 scalar dot matches an fp64 plane-dequant reference, its groupn, batch, batch-groupn and dense-router kernels bit-match the disk-order scalar dots, and its row-major kernels hold the row-major bar")]
def test_q20_kernels(t : T?) {
    lowbit_cells(t, KqTag_q20(), 12l)
}

[test(description = "Under the portable backend at a 1408-wide row, the q10 scalar dot matches an fp64 plane-dequant reference, its groupn, batch, batch-groupn and dense-router kernels bit-match the disk-order scalar dots, and every row-major perm over 13 rows - the row-lane form and its one-row tail - lands within the row-major bar")]
def test_q10_kernels(t : T?) {
    lowbit_cells(t, KqTag_q10(), 13l)
}

//! every stamped row-major GEMV perm of a low-bit member against the scalar row dots at row length `n`. On an arm64 box
//! the stamp is the grid's one neon perm, the plane GEMV: it keeps its activation planes in the smallest stack tier that
//! holds `n`, and past `RM_PLANE_CAP` takes the block walk
def private lowbit_plane_tier_gate(t : T?; f : auto(TT); n : int64) {
    let kf = p32_fmt(f)
    let d = 5l
    var regs <- kq_registries(f)
    var inscope kq, ks : array<uint8>
    p32_fill_planes(kq, ks, d, n, f)
    var inscope xq : array<int8>
    var inscope xs : array<float>
    q51_fill_acts(xq, xs, 1l, n)
    var inscope want <- p32_row_dots(kq, ks, xq, xs, n, d, $(i) => i, $(_i) => 0l, f)
    var stamped = 0
    for (row, wit in regs.rm_gemv, regs.rm_witness) {
        continue if (!invoke(wit._1))
        stamped++
        var inscope y <- nan_plane(int(d))
        unsafe {
            invoke(row._1, addr(y[0]), addr<uint8 const?>(kq[0]), addr<uint8 const?>(ks[0]), addr<int8 const?>(xq[0]),
                addr<float const?>(xs[0]), null, n, 0l, d)
        }
        check(t, "{kf}q8_rm_gemv_gen {row._0} at n={n} against the scalar row dots", y, want, BAR_ROW_MAJOR, Shape(row_width = int(d)))
    }
    if (stamped == 0) {
        t |> skip("{kf}: no row-major GEMV perm is stamped here (no LLVM JIT, or no perm this box carries)")
    }
    delete regs
}

[test(description = "The stamped q20 and q10 row-major GEMV perms - on arm64 the plane GEMV - match the scalar row dots over 5 rows at the top of each activation-plane stack tier (n = 1024, 2048, 4096, 8192 and the 16384 cap) and one 128-element span past the cap, where the perm takes the block walk")]
def test_lowbit_plane_gemv_tiers(t : T?) {
    for (n in [1024l, 2048l, 4096l, 8192l, RM_PLANE_CAP, RM_PLANE_CAP + 128l]) {
        t |> run("the q20 plane GEMV at n={n}") @(t : T?) {
            lowbit_plane_tier_gate(t, KqTag_q20(), n)
        }
        t |> run("the q10 plane GEMV at n={n}") @(t : T?) {
            lowbit_plane_tier_gate(t, KqTag_q10(), n)
        }
    }
}

//! rows [0, d) of a low-bit plane pair through the stamped q8 tile at tokens 0..3, built the long way: every row's levels
//! (`expand_lowbit_row`) under the q8 repack at the stamp's mr, k-group and bias, a block's binary16 scale bits a row, the
//! biased stamp's activation sums
def private lowbit_q8_tile_rows(var want : array<float>; kq, ks : array<uint8>; xq : array<int8>; xs : array<float>; n, d : int64; f : auto(TT)) {
    let nb = n / 32l
    let mr = int64(q8q8_layout_gen())
    let wbias = int64(q8q8_wbias_gen())
    var inscope lv : array<int8>
    lv |> resize(d * n)
    var inscope unused : array<float>
    unused |> resize(d * nb)
    var inscope s16 : array<uint16>
    s16 |> resize(d * nb)
    var inscope sums : array<int>
    sums |> resize(4l * nb)
    for (i in range64(4l * nb)) {
        var acc = 0
        for (j in range64(32l)) {
            acc += int(xq[i * 32l + j])
        }
        sums[i] = -128 * acc
    }
    unsafe {
        for (r in range64(d)) {
            expand_lowbit_row(addr<uint8 const?>(kq[r * nb * b32_qb(f)]), addr(lv[r * n]), nb, f)
            for (bi in range64(nb)) {
                s16[(r / mr * nb + bi) * mr + r % mr] = uint16(u16_le(addr<uint8 const?>(ks[r * b32_sbytes(nb, f)]), b32_soff(bi, f)))
            }
        }
        repack_q8q8_grp(addr(lv[0]), addr(unused[0]), n, d, mr, wbias, int64(q8q8_kgroup_gen()))
        let xbsp = wbias != 0l ? addr<int const?>(sums[0]) : null
        for (g in range64(d / mr)) {
            let wg = addr<int8 const?>(lv[g * mr * n])
            let sg = addr<uint16 const?>(s16[g * mr * nb])
            if (q8q8_tokstep_gen() != 4) {
                q8q8_tile4_s16_gen(addr(want[0]), wg, sg, addr<int8 const?>(xq[0]), addr<float const?>(xs[0]), xbsp, n, d, g, 0l)
            } else {
                q8q8_tile_s16_gen(addr(want[0]), wg, sg, addr<int8 const?>(xq[0]), addr<float const?>(xs[0]), xbsp, n, d, g, 0l)
            }
        }
    }
}

//! a low-bit member's gen-tier batch over 16 rows, bit for bit the stamps called direct: four tokens the q8 tile over the
//! rows' levels, one token the row-major GEMV
def private lowbit_gen_stamp_gate(t : T?; f : auto(TT)) {
    let kf = p32_fmt(f)
    let n = p32_n(f)
    let d = 16l
    var inscope kq, ks : array<uint8>
    p32_fill_planes(kq, ks, d, n, f)
    var inscope xq : array<int8>
    var inscope xs : array<float>
    q51_fill_acts(xq, xs, 4l, n)
    var inscope want4 <- nan_plane(int(4l * d))
    var inscope want1 <- nan_plane(int(d))
    lowbit_q8_tile_rows(want4, kq, ks, xq, xs, n, d, f)
    unsafe {
        rm_gemv_gen(addr(want1[0]), addr<uint8 const?>(kq[0]), addr<uint8 const?>(ks[0]), addr<int8 const?>(xq[0]), addr<float const?>(xs[0]), null, n, 0l, d, f)
    }
    var inscope y4 <- nan_plane(int(4l * d))
    p32_batch(y4, kq, ks, 0l, xq, xs, n, d, 4l, f)
    check(t, "the {kf} gen batch over four tokens against the stamped q8 tile over the rows' levels", y4, want4, BAR_EXACT, Shape(row_width = int(d)))
    var inscope dots4 <- p32_row_dots(kq, ks, xq, xs, n, 4l * d, $(i) => i % d, $(i) => i / d, f)
    check(t, "the {kf} gen batch over four tokens against the scalar row dots", y4, dots4, BAR_ROW_MAJOR, Shape(row_width = int(d)))
    var inscope y1 <- nan_plane(int(d))
    p32_batch(y1, kq, ks, 0l, xq, xs, n, d, 1l, f)
    check(t, "the {kf} gen batch over one token against the stamped row-major GEMV", y1, want1, BAR_EXACT, Shape(row_width = int(d)))
    var inscope next <- [for (i in range64(d)); want4[d + i]]
    check_exceeds(t, "control: the {kf} one-token batch against the tile's second token, its activation row one off", y1, next, BAR_EXACT)
    var inscope flipped : array<uint8> := kq
    flipped[0] = uint8(uint(flipped[0]) ^ 1u)
    var inscope y4f <- nan_plane(int(4l * d))
    p32_batch(y4f, flipped, ks, 0l, xq, xs, n, d, 4l, f)
    check_exceeds(t, "control: one code bit of row 0 flipped moves the {kf} four-token batch off the tile", y4f, want4, BAR_EXACT)
}

//! true where the box carries a gen backend - the JIT, on arm64 or on an x64 CPU with AVX2 (`dasllama_math_gen`'s registration);
//! else false, `what`'s skip registered
def private gen_backend_box(t : T?; what : string) : bool {
    return false if (!jit_only(t))
    return true if (get_architecture_name() == "arm64" || cpu_supports("avx2"))
    t |> skip("{what}: the x64 gen backend needs AVX2, which this CPU lacks")
    return false
}

//! a low-bit member's gen slots on the box's gen backend: every slot shape over 44 rows - whole walk groups and a tail under an 8- or 16-row q8 stamp - and 16 rows against the stamps
def private lowbit_gen_slots(t : T?; f : auto(TT)) {
    let kf = p32_fmt(f)
    return if (!gen_backend_box(t, "the {kf} gen slots"))
    let gen = get_architecture_name() == "arm64" ? "arm64-gen" : "x64-gen"
    let ran = with_kernel_backend(gen) $ {
        let bar = BAR_ROW_MAJOR
        p32_groupn_gate(t, f, bar, 44l)
        p32_batch_gate(t, f, bar, 44l)
        lowbit_gen_stamp_gate(t, f)
    }
    t |> success(ran, "the {gen} backend took the pin on a box that registers it")
}

[test(description = "On the gen backend, q20's batch, groupn and batch-groupn slots read the disk-order planes: a four-token batch equals the stamped q8 tile over the rows' expanded levels bit for bit and moves off it under one flipped code bit, a one-token batch equals the stamped row-major GEMV and misses the tile's next token, and every slot shape over walk groups and a tail lands within the row-major bar of the scalar row dots")]
def test_q20_gen_slots(t : T?) {
    lowbit_gen_slots(t, KqTag_q20())
}

[test(description = "On the gen backend, q10's batch, groupn and batch-groupn slots read the disk-order planes: a four-token batch equals the stamped q8 tile over the rows' expanded levels bit for bit and moves off it under one flipped code bit, a one-token batch equals the stamped row-major GEMV and misses the tile's next token, and every slot shape over walk groups and a tail lands within the row-major bar of the scalar row dots")]
def test_q10_gen_slots(t : T?) {
    lowbit_gen_slots(t, KqTag_q10())
}

//! a per-32 member's rows core on the box's gen backend - the fused chains' seat: the second and third row groups of a plane
//! in the backend's active layout (rows [8, 24) at a group of eight rows or fewer, [16, 48) at sixteen - the core takes whole
//! groups) against the scalar row dots of the disk-order plane
def private p32_rows_gate(t : T?; f : auto(TT)) {
    let kf = p32_fmt(f)
    let n = p32_n(f)
    let rb = max(active_b32_layout_mr(kf), 8l)
    let d = 3l * rb
    t |> success(kernel_backend_has_b32_rows(kf), "the gen backend carries a {kf} rows core, the fused chains' seat")
    return if (!kernel_backend_has_b32_rows(kf))
    var inscope kq, ks : array<uint8>
    p32_fill_planes(kq, ks, d, n, f)
    var inscope xq : array<int8>
    var inscope xs : array<float>
    q51_fill_acts(xq, xs, 1l, n)
    var inscope want <- p32_row_dots(kq, ks, xq, xs, n, d - rb, $(i) => rb + i, $(_i) => 0l, f)
    var inscope y <- nan_plane(int(d))
    unsafe {
        invoke(active_repack_b32(kf), addr(kq[0]), addr(ks[0]), null, null, n, d)
        invoke(b32_rows_fn(kf), addr(y[0]), addr<uint8 const?>(kq[0]), addr<uint8 const?>(ks[0]), addr<int8 const?>(xq[0]),
            addr<float const?>(xs[0]), null, n, rb, d)
    }
    var inscope got <- [for (i in range64(d - rb)); y[rb + i]]
    check(t, "{kf} rows core over rows [{rb}, {d}) against the scalar row dots", got, want, BAR_ROW_MAJOR, Shape(row_width = int(d - rb)))
}

[test(description = "On the gen backend every per-32 member - q51, iq4nl32, q4032, q5032, q20 and q10 - carries the rows core the fused decode chains read, and its rows over a plane in the backend's layout match the scalar row dots within the row-major bar")]
def test_per32_rows_cores(t : T?) {
    return if (!gen_backend_box(t, "the per-32 rows cores"))
    let gen = get_architecture_name() == "arm64" ? "arm64-gen" : "x64-gen"
    let ran = with_kernel_backend(gen) $ {
        p32_rows_gate(t, KqTag_q51())
        p32_rows_gate(t, KqTag_iq4nl32())
        p32_rows_gate(t, KqTag_q4032())
        p32_rows_gate(t, KqTag_q5032())
        p32_rows_gate(t, KqTag_q20())
        p32_rows_gate(t, KqTag_q10())
    }
    t |> success(ran, "the {gen} backend took the pin on a box that registers it")
}

[test(description = "The five MLX affine members dequant hand-packed blocks to scale x q + bias exactly (another packing order misses), and their dot, groupn, grp, batch, dense-router and row-major kernels match the scalar row dots")]
def test_mlx_affine_kernels(t : T?) {
    mlx_cells(t, KqTag_mlx4())
    mlx_cells(t, KqTag_mlx8())
    mlx_cells(t, KqTag_mlx4b())
    mlx_cells(t, KqTag_mlx8b())
    mlx_cells(t, KqTag_mlx6b())
}

[test(description = "Under the portable backend at a 704-wide row, the q51 scalar dot matches an fp64 plane-dequant reference and its GPU gather, groupn, grp repack, batch and dense routers bit-match the disk-order scalar dots")]
def test_q51_kernels(t : T?) {
    p32_cells(t, KqTag_q51())
}

[test(description = "Under the portable backend at a 2560-wide row, the iq4nl32 scalar dot matches an fp64 plane-dequant reference and its GPU gather, groupn, grp repack, batch and dense routers bit-match the disk-order scalar dots")]
def test_iq4nl32_kernels(t : T?) {
    p32_cells(t, KqTag_iq4nl32())
}

[test(description = "Under the portable backend at a 1408-wide row, the q4032 scalar dot matches an fp64 plane-dequant reference and its GPU gather, groupn, grp repack, batch and dense routers bit-match the disk-order scalar dots")]
def test_q4032_kernels(t : T?) {
    p32_cells(t, KqTag_q4032())
}

[test(description = "Under the portable backend at a 1408-wide row, the q5032 scalar dot matches an fp64 plane-dequant reference and its GPU gather, groupn, grp repack, batch and dense routers bit-match the disk-order scalar dots")]
def test_q5032_kernels(t : T?) {
    p32_cells(t, KqTag_q5032())
}

//! the disk-order row dequant of `rows` rows of `n` elements off format-`kf` planes: the gates' reference weights
def private plane_dequant(kf : KqFmt; kq, ks : array<uint8>; rows, n : int64) : array<float> {
    var w <- nan_plane(int(rows * n))
    for (sb in range64(rows * n / 256l)) {
        dequant_kq_plane_sb(kf, kq, ks, sb, false, w, sb * 256l)
    }
    return <- w
}

//! the integer-domain dot over LCG-distinct superblocks (no offset bug cancels) against the fp64 dot over the plane dequant. The
//! last superblock's scale row is zero, and so are bytes 4 .. 15 of superblock 1's, so a dot that does not step its scale row fails
def private kq_dot_gate(t : T?; fmt : int; n : int64 = 512l) {
    let kf = kq_fmt_of_id(fmt, "kq_dot_gate")
    var inscope kq, ks : array<uint8>
    synth_kq_region(fmt, kq, ks, 1l, n, 0x12345u, 0u)
    let ssb = kq_ssb(fmt)
    let nsb = n / 256l
    for (i in range64(ssb)) {
        ks[(nsb - 1l) * ssb + i] = 0u8
    }
    if (nsb > 2l && ssb >= 16l) {
        for (i in range64(4l, 16l)) {
            ks[ssb + i] = 0u8
        }
    }
    var inscope w <- plane_dequant(kf, kq, ks, 1l, n)   // the reference weights
    var inscope x <- build_q8k_acts(1l, n, Wave(a = 1.7, fa = 0.23, b = 0.3, fb = 0.071))   // kq v2: Q8_K-form activations, all formats
    // fp64 elementwise reference over the SAME quantized activation (Q8_K form: per-256 scale)
    var ref = 0.0lf
    for (i in range64(n)) {
        ref += double(w[i]) * double(x.xq[i]) * double(x.xs[i / 256l])
    }
    var got : float
    unsafe {
        got = dot_kq(addr(kq[0]), addr(ks[0]), addr(x.xq[0]), addr(x.xs[0]), addr(x.xbs[0]), n, kf)
    }
    let denom = max(abs(float(ref)), 1.0e-6)
    t |> success(abs(got - float(ref)) / denom < 1.0e-4, "kernel dot must match the fp64 plane-dequant reference")
}

[test(description = "For every superblock format at n = 512, 1024 and 3072, the integer-domain `dot_kq` over LCG-distinct superblocks lands within 1e-4 relative of an fp64 dot over the plane dequant and the Q8_K activation; the last superblock's scale row is zero, and from n = 1024 up a format with 16 or more scale bytes also has bytes 4 .. 15 of superblock 1's row zero")]
def test_kq_dots(t : T?) {
    // beside 512, the 122B-class widths: 3072 (qwen35moe-122B gate/up/cls) and 1024 (its k5 down_exps)
    for (fmt in KQ_IDS) {
        let kf = kq_fmt_of_id(fmt, "test_kq_dots")
        for (nn in fixed_array(512l, 1024l, 3072l)) {
            t |> run("dot_{kf}q8 matches the fp64 reference at n={int(nn)}") @(t : T?) {
                kq_dot_gate(t, fmt, nn)
            }
        }
    }
}

//! matmul_kq at one token (the disk-order kq_gemm_kernel rail) bit-matches the per-row disk dots: it holds the per-row plane strides - a scale-row stride error reads every row past row 0 off the wrong scale rows - which the single-superblock dot gate never exercises
def private kq_gemv_rows_gate(t : T?; fmt : int; n : int64 = 512l) {
    let d = 8l
    let nsb = n / 256l
    let qsb = kq_qsb(fmt)
    let ssb = kq_ssb(fmt)
    let kf = kq_fmt_of_id(fmt, "kq_gemv_gate")
    var inscope kq, ks : array<uint8>
    synth_kq_region(fmt, kq, ks, d, n, 0x9E3779Bu, 0x85EBCA6Bu)   // per-row LCG over the quant payload only (scale planes stay valid f16/int8)
    var inscope x <- build_q8k_acts(1l, n, Wave(a = 1.1, fa = 0.31, b = 0.5, fb = 0.043))
    var inscope y <- nan_plane(int(d))
    matmul_kq(fmt, y, kq, ks, 0l, x.xq, x.xs, x.xbs, n, d)
    var inscope want <- nan_plane(int(d))
    unsafe {
        for (r in range64(d)) {
            want[r] = dot_kq(addr(kq[r * nsb * qsb]), addr(ks[r * nsb * ssb]), addr(x.xq[0]), addr(x.xs[0]), addr(x.xbs[0]), n, kf)
        }
    }
    check(t, "portable {kf} multi-row GEMV against the per-row disk dots", y, want, BAR_EXACT, FLAT_SHAPE)
}

[test(description = "For every superblock format, the portable `matmul_kq` over eight LCG-distinct rows bit-matches the per-row disk dots, pinning the per-row quant and scale plane strides past row 0")]
def test_kq_gemv_rows(t : T?) {
    for (fmt in KQ_IDS) {
        let kf = kq_fmt_of_id(fmt, "test_kq_gemv_rows")
        for (nn in fixed_array(512l, 1024l, 3072l)) {
            t |> run("portable {kf} GEMV rows bit-match per-row disk dots at n={int(nn)}") @(t : T?) {
                kq_gemv_rows_gate(t, fmt, nn)
            }
        }
    }
}

//! the disk-order batch GEMM (`matmul_kq_rows_at` off unrepacked planes) bit-matches the GEMV run a token at a time: a token's activation offsets and its output row are what this gate holds
def private kq_gemm_disk_gate(t : T?; fmt : int; n : int64 = 512l) {
    let d = 8l
    let ntok = 3l
    let nsb = n / 256l
    let nh = n / Q8K_SUM_ELEMS
    var inscope kq, ks : array<uint8>
    synth_kq_region(fmt, kq, ks, d, n, 0x9E3779Bu, 0x85EBCA6Bu)
    var inscope x <- build_q8k_acts(ntok, n, Wave(a = 1.1, fa = 0.31, b = 0.5, fb = 0.043))
    var inscope y <- nan_plane(int(d * ntok))
    unsafe {
        matmul_kq_rows_at(fmt, false, addr(y[0]), addr(kq[0]), addr(ks[0]), addr(x.xq[0]), addr(x.xs[0]), addr(x.xbs[0]), n, d, ntok)
    }
    var inscope want <- nan_plane(int(d * ntok))
    for (tk in range64(ntok)) {
        var inscope row <- nan_plane(int(d))
        unsafe {
            matmul_kq_rows_at(fmt, false, addr(row[0]), addr(kq[0]), addr(ks[0]), addr(x.xq[tk * n]), addr(x.xs[tk * nsb]), addr(x.xbs[tk * nh]), n, d, 1l)
        }
        for (r in range64(d)) {
            want[tk * d + r] = row[r]
        }
    }
    let kf = kq_fmt_of_id(fmt, "kq_gemm_disk_gate")
    check(t, "portable {kf} disk-order batch GEMM against the GEMV a token at a time", y, want, BAR_EXACT, FLAT_SHAPE)
    // and against an fp64 dot over the plane dequant, a truth no kernel computes
    var inscope w <- plane_dequant(kf, kq, ks, d, n)
    var inscope ref <- [for (o in range64(ntok * d)); kq_disk_ref(w, x, o / d, o % d, n, nsb)]
    check(t, "portable {kf} disk-order batch GEMM against the fp64 plane-dequant reference", y, ref, KQ_DISK_FP64_BAR, FLAT_SHAPE)
}

//! The kernel's sub-block dots are exact int32 sums, scaled and added in f32: at most n / 16 = 192 f32 terms at n = 3072, so its
//! rounding stays within 192 * 2^-24 (1.1e-5) of the terms' magnitude sum - 1e-4 of the reference's largest output leaves the
//! terms' sum up to nine times that output; the poisoned expectation moves a fifth of that largest output.
let private KQ_DISK_FP64_BAR = Bar(kind = BarKind.rel_of_max, rel = 1e-4, poison = 0.2, poison_of_max = true)

//! output `r` of token `tk`: the fp64 dot of the dequantized plane row against the token's Q8_K activation
def private kq_disk_ref(w : array<float>; x : Q8kActs; tk, r, n, nsb : int64) : float {
    var acc = 0.0lf
    for (i in range64(n)) {
        acc += double(w[r * n + i]) * double(x.xq[tk * n + i]) * double(x.xs[tk * nsb + i / KQ_SB_ELEMS])
    }
    return float(acc)
}

[test(description = "For every superblock format, the disk-order three-token batch GEMM bit-matches the GEMV run a token at a time and lands within 1e-4 of the largest output of an fp64 plane-dequant reference")]
def test_kq_gemm_disk_batch(t : T?) {
    for (fmt in KQ_IDS) {
        let kf = kq_fmt_of_id(fmt, "test_kq_gemm_disk_batch")
        for (nn in fixed_array(512l, 1024l, 3072l)) {
            t |> run("portable {kf} disk-order batch GEMM bit-matches the GEMV a token at a time at n={int(nn)}") @(t : T?) {
                kq_gemm_disk_gate(t, fmt, nn)
            }
        }
    }
}

// A bf16 panel holds every weight of `wrow` at its pair-layout slot within `rel` of the weight
// plus `slack`; the same slots against their pair neighbors' weights must miss. A slot the
// builder never wrote keeps its NaN and counts as off.
def private bf16_panel_holds(t : T?; panel : array<uint16>; wrow : array<float>; n, d : int64; rel, slack : float; what : string) {
    var bad = 0
    var worst = 0.0
    var worstRow = 0l
    var worstCol = 0l
    var neighborSeen = 0
    for (r in range64(d)) {
        for (k in range64(n)) {
            let slot = (r / 16l) * 16l * n + (k / 32l) * 512l + ((k % 32l) / 2l) * 32l + (r % 16l) * 2l + (k & 1l)
            let w = wrow[r * n + k]
            let df = abs(bf16_value(panel[slot]) - w)
            if (!(df <= abs(w) * rel + slack)) {
                bad++
            }
            if (!(df <= worst)) {
                worst = df
                worstRow = r
                worstCol = k
            }
            let wn = wrow[r * n + (k ^ 1l)]
            if (!(abs(bf16_value(panel[slot]) - wn) <= abs(wn) * rel + slack)) {
                neighborSeen++
            }
        }
    }
    to_log(LOG_INFO, "{what}: max err {worst} at row {int(worstRow)} weight {int(worstCol)}\n")
    t |> success(bad == 0, "{what}: {bad} of {int(d * n)} slots off the weight, max err {worst} at row {int(worstRow)} weight {int(worstCol)}")
    t |> success(neighborSeen > 0, "{what}: a slot compared against its pair neighbor's weight must be seen off, and was not")
}

// The bf16 panel over grp16 planes: the row-dequant panel rounds to nearest, half a bf16 step
// (2^-8 of the weight); the panel a bf16 stamp builds (a tile form above 0 - off one the
// companion is an empty body) sits within a whole step plus the f32 slack of its fused scale fold.
def private bf16_panel_cell(t : T?; fmt : int; kq : array<uint8>; ks : array<uint8>; wrow : array<float>; n, d : int64) {
    let kf = kq_fmt_of_id(fmt, "bf16_panel_cell")
    let ngr = d / 16l
    var mag = 0.0
    for (w in wrow) {
        mag = max(mag, abs(w))
    }
    var panel : array<uint16>
    panel |> resize(ngr * 16l * n)
    for (h in panel) {
        h = uint16(0x7FC0)
    }
    unsafe {
        kq_panel_rows_bf16(fmt, addr<uint8 const?>(kq[0]), addr<uint8 const?>(ks[0]), 16l, n / 256l, n, ngr, addr(panel[0]))
    }
    bf16_panel_holds(t, panel, wrow, n, d, 0.00390625, 0.0, "{kf} row-dequant bf16 panel")
    if (kq_tileform_of(fmt) > 0) {
        for (h in panel) {
            h = uint16(0x7FC0)
        }
        unsafe {
            kq_panel_bf16(fmt, addr<uint8 const?>(kq[0]), addr<uint8 const?>(ks[0]), 16l, n / 256l, n, ngr, addr(panel[0]))
        }
        bf16_panel_holds(t, panel, wrow, n, d, 0.0078125, mag * 1.0e-5, "{kf} stamped bf16 panel")
    }
    delete panel
}

// Stage-4 repack oracle core: build a d-row disk plane of `fmt` (transcoded synthetic
// superblocks, per-row LCG-perturbed quant payloads — every quant bit pattern is valid),
// capture the portable disk dots + row dequants, repack in place at `mr`, and require the
// grp<mr> scalar row dot (the stamped cores' reference body, the kernel under test) and the grp
// row dequant to reproduce them BIT-EXACTLY (same block order, exact integer sub-sums — only the
// plane layout moved).
def private kq_repack_gate(t : T?; fmt : int; mr : int64; n : int64 = 512l) {
    let d = 32l
    let nsb = n / 256l
    let qsb = kq_qsb(fmt)
    let ssb = kq_ssb(fmt)
    let kf = kq_fmt_of_id(fmt, "kq_rows_gate")
    var inscope kq, ks : array<uint8>
    synth_kq_region(fmt, kq, ks, d, n, 0x9E3779Bu, 0x85EBCA6Bu)
    var inscope x <- build_q8k_acts(1l, n, Wave(a = 1.3, fa = 0.19, b = -0.4, fb = 0.057))
    var inscope want <- nan_plane(int(d))
    var inscope wrow <- plane_dequant(kf, kq, ks, d, n)
    var inscope got <- nan_plane(int(d))
    var inscope row <- nan_plane(int(d * n))
    unsafe {
        for (r in range64(d)) {
            want[r] = dot_kq(addr(kq[r * nsb * qsb]), addr(ks[r * nsb * ssb]), addr(x.xq[0]), addr(x.xs[0]), addr(x.xbs[0]), n, kf)
        }
        repack_kq_grp(kf, addr(kq[0]), addr(ks[0]), n, d, mr)
        for (r in range64(d)) {
            let g = r / mr
            let kqg = addr(kq[g * mr * nsb * qsb])
            let ksg = addr(ks[g * mr * nsb * ssb])
            got[r] = kq_grp_row_dot_rt(kf, kqg, ksg, r % mr, mr, addr(x.xq[0]), addr(x.xs[0]), addr(x.xbs[0]), n)
            dequant_kq_row_grp(int64(fmt), kqg, ksg, r % mr, mr, n, addr(row[r * n]))
        }
    }
    check(t, "grp<{mr}> {kf} row dots against the disk dots after repack", got, want, BAR_EXACT, FLAT_SHAPE)
    check(t, "grp<{mr}> {kf} row dequant against the disk row dequant after repack", row, wrow, BAR_EXACT, Shape(row_width = int(n)))
    if (mr == 16l) {
        bf16_panel_cell(t, fmt, kq, ks, wrow, n, d)
    }
}

//! a 1-bit member's grp repack at `mr` over 40 rows - whole groups and a tail - moves no byte
def private grid1_repack_bytes_cell(t : T?; fmt : int; mr : int64) {
    let d = 40l
    let n = 512l
    let kf = kq_fmt_of_id(fmt, "grid1_repack_bytes_cell")
    var inscope kq, ks : array<uint8>
    synth_kq_region(fmt, kq, ks, d, n, 0x2545F491u, 0x9E3779Bu)
    var inscope dq := kq
    var inscope ds := ks
    unsafe {
        repack_kq_grp(kf, addr(kq[0]), addr(ks[0]), n, d, mr)
    }
    t |> equal(kq_qsb(fmt) + kq_ssb(fmt), kq_desc(kf).disk_bytes, "{kf}: the quant and scale planes carry the disk superblock's bytes")
    t |> equal(length(kq), length(dq), "{kf} grp<{mr}>: the quant plane keeps its length")
    t |> equal(length(ks), length(ds), "{kf} grp<{mr}>: the scale plane keeps its length")
    t |> equal(count_differing_bytes(kq, dq), 0, "{kf} grp<{mr}>: no quant byte moves")
    t |> equal(count_differing_bytes(ks, ds), 0, "{kf} grp<{mr}>: no scale byte moves")
}

//! the positions where two byte planes of one length differ
def private count_differing_bytes(a, b : array<uint8>) : int {
    var moved = 0
    for (x, y in a, b) {
        moved += x != y ? 1 : 0
    }
    return moved
}

[test(description = "For every superblock format, the grp repack at mr 4, 8 and 16 keeps row dots and row dequants bit-exact to the disk plane, and at mr 16 the bf16 panels hold each weight within a bf16 step at its pair slot; the 1-bit members' repack keeps the disk bytes in place, 50 or 56 a superblock")]
def test_kq_repack_grp(t : T?) {
    for (fmt in KQ_IDS) {
        let kf = kq_fmt_of_id(fmt, "test_kq_repack_grp")
        if (kq_is_grid1(fmt)) {
            for (mr in fixed_array(4l, 8l, 16l)) {
                t |> run("repack_{kf}_grp mr={mr} keeps the disk bytes") @(t : T?) {
                    grid1_repack_bytes_cell(t, fmt, mr)
                }
            }
        }
        for (mr in fixed_array(4l, 8l, 16l)) {
            t |> run("repack_{kf}_grp mr={mr} preserves dots and row dequants") @(t : T?) {
                kq_repack_gate(t, fmt, mr)
            }
        }
        for (nn in fixed_array(1024l, 3072l)) {
            t |> run("repack_{kf}_grp mr=8 preserves dots and row dequants at n={int(nn)}") @(t : T?) {
                kq_repack_gate(t, fmt, 8l, nn)
            }
        }
    }
}

// Tile-vs-GEMV gate: the kq 4-token tile must be BIT-exact vs 4 per-token GEMVs over the same
// repacked planes (the tile's per-token fold order IS the GEMV's). Repack at the layout
// companion's mr — the same value the stubs/kernels read, so this holds on the reference
// bodies (interp) AND the stamped kernels (-jit) alike.
def private kq_tile_gate(t : T?; fmt : int; n : int64 = 512l) {
    if (kq_tileform_of(fmt) > 0) {
        t |> skip("the stamped tile is the bf16 tile - it reads a bf16 panel over 32 tokens, not the quant planes over 4; test_prefill_cpu_kernels reaches it through the batch kernel")
        return
    }
    let d = 32l
    let ntok = 7l   // 4-token tile + a 3-token gemv tail
    let nsb = n / 256l
    let mr = kq_layout_of(fmt)   // the format's OWN layout companion (per-format tune families)
    let qsb = kq_qsb(fmt)
    let ssb = kq_ssb(fmt)
    let kf = kq_fmt_of_id(fmt, "kq_tile_gate")
    var inscope kq : array<uint8>
    var inscope ks : array<uint8>
    synth_kq_region(fmt, kq, ks, d, n, 0xDEADBEFu, 0x9E3779Bu)
    unsafe {
        repack_kq_grp(kf, addr(kq[0]), addr(ks[0]), n, d, mr)
    }
    var inscope x <- build_q8k_acts(ntok, n, Wave(a = 0.9, fa = 0.31, b = 0.5, fb = 0.043))   // ntok-row activation image, bs-quantized per row
    var inscope ytile <- nan_plane(int(ntok * d))
    var inscope ygemv <- nan_plane(int(ntok * d))
    // k5/k6 tiles read the byte-expanded panel the batch cell unpacks per (group, token-block)
    // — the gate covers unpack_kq_panel_grp too (tile-over-panel vs gemv-over-packed planes);
    // k4/q40 tiles read the packed planes directly
    let packed = kq_reads_packed_planes(int64(fmt))
    var inscope panel : array<uint8>
    if (!packed) {
        panel |> resize(mr * nsb * 256l + (kq_is_grid1(fmt) ? grid1_scale_panel_bytes(mr, nsb) : 0l))
    }
    unsafe {
        for (g in range64(d / mr)) {
            let kqg = addr(kq[g * mr * nsb * qsb])
            var ksg = addr<uint8 const?>(ks[g * mr * nsb * ssb])
            if (!packed) {
                ksg = unpack_kq_tile_panel(int64(fmt), kqg, ksg, addr(panel[0]), mr, nsb)
            }
            let tsrc = packed ? kqg : addr(panel[0])
            var tk = 0l
            while (tk + 4l <= ntok) {   // whole tiles
                kq_tile_rt(kf, addr(ytile[0]), tsrc, ksg, addr(x.xq[0]), addr(x.xs[0]), addr(x.xbs[0]), n, d, g, tk)
                tk += 4l
            }
            while (tk < ntok) {   // token tail via the rows core (the batch cell's shape)
                kq_gemv_rt(kf, addr(ytile[tk * d]), addr(kq[0]), addr(ks[0]), addr(x.xq[tk * n]), addr(x.xs[tk * nsb]), addr(x.xbs[tk * (n / 16l)]), n, g * mr, (g + 1l) * mr)
                tk++
            }
        }
        for (p in range64(ntok)) {   // reference: one full GEMV per token
            kq_gemv_rt(kf, addr(ygemv[p * d]), addr(kq[0]), addr(ks[0]), addr(x.xq[p * n]), addr(x.xs[p * nsb]), addr(x.xbs[p * (n / 16l)]), n, 0l, d)
        }
    }
    check(t, "{kf} 4-token tile against per-token GEMVs", ytile, ygemv, kq_shape_bar(fmt), Shape(row_width = int(d)))
}

[test(description = "For every superblock format not stamped as a bf16 tile, the 4-token kq tile over grp-repacked planes, with a 3-token GEMV tail, is bit-exact to one full GEMV per token - within the row-major bar on the 1-bit members, whose GEMV is the row-major stamp")]
def test_kq_tile(t : T?) {
    for (fmt in KQ_IDS) {
        let kf = kq_fmt_of_id(fmt, "test_kq_tile")
        t |> run("{kf} 4-token tile bit-matches per-token GEMVs") @(t : T?) {
            kq_tile_gate(t, fmt)
        }
        for (nn in fixed_array(1024l, 3072l)) {
            t |> run("{kf} 4-token tile bit-matches per-token GEMVs at n={int(nn)}") @(t : T?) {
                kq_tile_gate(t, fmt, nn)
            }
        }
    }
}

// Groupn gate: the region-list kq GEMV (the MoE expert dispatch) must be BIT-exact vs per-row
// disk dots — disk-order (the portable matmul_kq_groupn) AND repacked (kq_groupn_gen over
// per-region grp slices, the per-expert-slice repack shape). Regions carry distinct LCG
// payloads; both offs forms run — the shared activation image (gate/up, xoff 0) and
// per-region activation rows (down, xoff = r*n).
def private kq_groupn_gate(t : T?; fmt : int; n : int64 = 512l; d : int64 = 32l; nreg : int64 = 3l) {
    let nsb = n / 256l
    let qsb = kq_qsb(fmt)
    let ssb = kq_ssb(fmt)
    let kf = kq_fmt_of_id(fmt, "kq_groupn_gate")
    var inscope kq, ks : array<uint8>
    synth_kq_region(fmt, kq, ks, nreg * d, n, 0x51ED270Bu, 0x85EBCA6Bu)
    var inscope x <- build_q8k_acts(nreg, n, Wave(a = 1.1, fa = 0.23, b = -0.6, fb = 0.071))   // nreg activation rows, bs-quantized per row
    var inscope offs_sh, offs_pr : array<int64>
    offs_sh |> reserve(nreg * 2l)
    offs_pr |> reserve(nreg * 2l)
    for (r in range64(nreg)) {
        offs_sh |> push(r * d * n)
        offs_sh |> push(0l)
        offs_pr |> push(r * d * n)
        offs_pr |> push(r * n)
    }
    // references: per-row disk dots for both activation bindings
    var inscope want_sh <- nan_plane(int(nreg * d))
    var inscope want_pr <- nan_plane(int(nreg * d))
    unsafe {
        for (r in range64(nreg)) {
            for (row in range64(d)) {
                let sb = (r * d + row) * nsb
                let kqr = addr(kq[sb * qsb])
                let ksr = addr(ks[sb * ssb])
                want_sh[r * d + row] = dot_kq(kqr, ksr, addr(x.xq[0]), addr(x.xs[0]), addr(x.xbs[0]), n, kf)
                want_pr[r * d + row] = dot_kq(kqr, ksr, addr(x.xq[r * n]), addr(x.xs[r * nsb]), addr(x.xbs[r * (n / 16l)]), n, kf)
            }
        }
    }
    let rows = Shape(row_width = int(d))
    var inscope y <- nan_plane(int(nreg * d))
    matmul_kq_groupn(fmt, y, kq, ks, offs_sh, nreg, x.xq, x.xs, x.xbs, n, d)
    check(t, "{kf} disk groupn against per-row dots (shared image)", y, want_sh, BAR_EXACT, rows)
    y |> fill(NAN_SENTINEL)
    matmul_kq_groupn(fmt, y, kq, ks, offs_pr, nreg, x.xq, x.xs, x.xbs, n, d)
    check(t, "{kf} disk groupn against per-row dots (per-region rows)", y, want_pr, BAR_EXACT, rows)
    // per-region grp repack (the per-expert-slice shape), then the gen driver over the slices.
    // The grp reference is the ROWS CORE itself (one full-region call per region): under -jit
    // that's the stamped kernel, whose float fold order differs from the portable dots at the
    // last bit — the groupn driver's job is the region walk, so THAT must be bit-exact vs the
    // per-region core calls (interp and stamped alike). Rows-core-vs-disk exactness for the
    // das reference body is kq_repack_gate's gate.
    let mr = kq_layout_of(fmt)   // the format's OWN layout companion (per-format tune families)
    unsafe {
        for (r in range64(nreg)) {
            repack_kq_grp(kf, addr(kq[r * d * nsb * qsb]), addr(ks[r * d * nsb * ssb]), n, d, mr)
        }
        want_sh |> fill(NAN_SENTINEL)
        want_pr |> fill(NAN_SENTINEL)
        for (r in range64(nreg)) {   // grp references: one direct rows-core call per region, both bindings
            let kqr = addr(kq[r * d * nsb * qsb])
            let ksr = addr(ks[r * d * nsb * ssb])
            kq_gemv_rt(kf, addr(want_sh[r * d]), kqr, ksr, addr(x.xq[0]), addr(x.xs[0]), addr(x.xbs[0]), n, 0l, d)
            kq_gemv_rt(kf, addr(want_pr[r * d]), kqr, ksr, addr(x.xq[r * n]), addr(x.xs[r * nsb]), addr(x.xbs[r * (n / 16l)]), n, 0l, d)
        }
        y |> fill(NAN_SENTINEL)
        kq_groupn_gen(fmt, addr(y[0]), addr(kq[0]), addr(ks[0]), addr(offs_sh[0]), nreg, addr(x.xq[0]), addr(x.xs[0]), addr(x.xbs[0]), n, d)
    }
    check(t, "{kf} grp groupn against per-region rows-core calls (shared image)", y, want_sh, BAR_EXACT, rows)
    unsafe {
        y |> fill(NAN_SENTINEL)
        kq_groupn_gen(fmt, addr(y[0]), addr(kq[0]), addr(ks[0]), addr(offs_pr[0]), nreg, addr(x.xq[0]), addr(x.xs[0]), addr(x.xbs[0]), n, d)
    }
    check(t, "{kf} grp groupn against per-region rows-core calls (per-region rows)", y, want_pr, BAR_EXACT, rows)
}

[test(description = "The region-list kq GEMV bit-matches per-row disk dots on disk planes and per-region rows-core calls on grp slices, under shared and per-region activations, up to the 122B expert slice shapes")]
def test_kq_groupn(t : T?) {
    for (fmt in KQ_IDS) {
        let kf = kq_fmt_of_id(fmt, "test_kq_groupn")
        t |> run("{kf} region-list GEMV bit-matches per-row dots (disk + grp slices)") @(t : T?) {
            kq_groupn_gate(t, fmt)
        }
        for (nn in fixed_array(1024l, 3072l)) {
            t |> run("{kf} region-list GEMV bit-matches per-row dots at n={int(nn)}") @(t : T?) {
                kq_groupn_gate(t, fmt, nn)
            }
        }
    }
    // the qwen35moe-122B expert slice shapes: gate/up k4 n=3072 d=1024, down k5 n=1024 d=3072,
    // top-8 regions — the small-d arms above never walk >4 mr-groups per region
    t |> run("k4 region-list GEMV at the 122B gate/up slice shape (n=3072 d=1024 nreg=8)") @(t : T?) {
        kq_groupn_gate(t, 4, 3072l, 1024l, 8l)
    }
    t |> run("k5 region-list GEMV at the 122B down slice shape (n=1024 d=3072 nreg=8)") @(t : T?) {
        kq_groupn_gate(t, 5, 1024l, 3072l, 8l)
    }
}

// Batch-groupn gate: the fused MoE prefill's kq batch GEMM (matmul_kq_batch_groupn — triple offs
// (woff, row0, cnt), token-major y over the gathered image) must bit-match per-(region, token)
// rows-core calls over the same repacked planes. This drives kq_batch_cell_gen's TB/tile/tail
// walk over bucket-shaped token runs — the rail no per-region gate above reaches.
def private kq_batch_groupn_gate(t : T?; fmt : int; n : int64 = 512l; d : int64 = 32l) {
    // matmul_kq_batch_groupn dispatches through the active backend and only the gen tier carries
    // the slot; a pin that does not take (interp, no avx2, declined stamp) runs no cell
    let ran = with_kernel_backend(get_architecture_name() == "arm64" ? "arm64-gen" : "x64-gen") $ {
        if (!kernel_backend_has_kq_batch_groupn()) {
            t |> skip("no gen backend registered (kq_batch_groupn is JIT-only)")
            return
        }
        kq_batch_groupn_cell(t, fmt, n, d)
    }
    if (!ran) {
        t |> skip("no gen backend registered (kq_batch_groupn is JIT-only)")
    }
}

def private kq_batch_groupn_cell(t : T?; fmt : int; n, d : int64) {
    let nsb = n / 256l
    let qsb = kq_qsb(fmt)
    let ssb = kq_ssb(fmt)
    let mr = kq_layout_of(fmt)
    let kf = kq_fmt_of_id(fmt, "kq_batch_groupn_gate")
    // bucket mix: a 1-row run (pure gemv tail), whole tiles, tile+tail, and a TB-spanning run;
    // every run is under a bf16 tile's 32 tokens, so on that stamp the rows core serves them all
    // and the compare stays exact (test_prefill_cpu_kernels holds the longer runs' envelope)
    let cnts = fixed_array(1l, 4l, 6l, 13l)
    let nreg = 4l
    var nk = 0l
    for (c in cnts) {
        nk += c
    }
    var inscope kq, ks : array<uint8>
    synth_kq_region(fmt, kq, ks, nreg * d, n, 0x7F4A7C15u, 0x85EBCA6Bu)
    unsafe {
        for (r in range64(nreg)) {   // per-region grp repack — the per-expert-slice shape
            repack_kq_grp(kf, addr(kq[r * d * nsb * qsb]), addr(ks[r * d * nsb * ssb]), n, d, mr)
        }
    }
    var inscope x <- build_q8k_acts(nk, n, Wave(a = 0.8, fa = 0.29, b = -0.4, fb = 0.057))   // gathered activation image: nk rows, Q8_K-quantized per row
    // region triples + per-(region, token) rows-core references
    var inscope offs : array<int64>
    offs |> reserve(nreg * 3l)
    var inscope want <- nan_plane(int(nk * d))
    var inscope y <- nan_plane(int(nk * d))
    var row0 = 0l
    unsafe {
        for (r in range64(nreg)) {
            offs |> push(r * d * n)   // triple stream, not a collectable comprehension
            offs |> push(row0)
            offs |> push(cnts[r])
            let kqr = addr(kq[r * d * nsb * qsb])
            let ksr = addr(ks[r * d * nsb * ssb])
            for (tk in range64(row0, row0 + cnts[r])) {
                kq_gemv_rt(kf, addr(want[tk * d]), kqr, ksr, addr(x.xq[tk * n]), addr(x.xs[tk * nsb]), addr(x.xbs[tk * (n / 16l)]), n, 0l, d)
            }
            row0 += cnts[r]
        }
    }
    matmul_kq_batch_groupn(fmt, y, kq, ks, offs, nreg, x.xq, x.xs, x.xbs, n, d)
    check(t, "{kf} batch groupn against per-(region, token) rows-core calls", y, want, kq_shape_bar(fmt), Shape(row_width = int(d)))
}

[test(description = "On the gen backend, the fused-prefill `matmul_kq_batch_groupn` over runs of 1, 4, 6 and 13 tokens per region bit-matches per-(region, token) rows-core calls - within the row-major bar on the 1-bit members -, up to the 122B slice shapes")]
def test_kq_batch_groupn(t : T?) {
    for (fmt in KQ_IDS) {
        let kf = kq_fmt_of_id(fmt, "test_kq_batch_groupn")
        t |> run("{kf} batch groupn bit-matches per-token rows-core calls") @(t : T?) {
            kq_batch_groupn_gate(t, fmt)
        }
    }
    // the qwen35moe-122B fused-prefill slice shapes
    t |> run("k4 batch groupn at the 122B gate/up slice shape (n=3072 d=1024)") @(t : T?) {
        kq_batch_groupn_gate(t, 4, 3072l, 1024l)
    }
    t |> run("k5 batch groupn at the 122B down slice shape (n=1024 d=3072)") @(t : T?) {
        kq_batch_groupn_gate(t, 5, 1024l, 3072l)
    }
}

[test(description = "The bs Q8 quantizer writes the same quants and scales as `quantize_q8_0` byte for byte, plus per-16 sums equal to the exact integer sums of those quants")]
def test_quantize_bs(t : T?) {
    t |> run("bs quantizer matches quantize_q8_0 byte-for-byte plus exact per-16 sums") @(t : T?) {
        let n = 4096l
        var src : array<float>
        src |> resize(n)
        for (i in range64(n)) {
            src[i] = 2.0 * sin(float(i) * 0.37) - 0.11 * float(i % 13l)
        }
        let want <- quantize_q8_0(src, n)
        var qdst : array<int8>
        var sdst : array<float>
        var bdst : array<int>
        qdst |> resize(n)
        sdst |> resize(n / 32l)
        bdst |> resize(n / 16l)
        quantize_q8_0_bs_into(src, n, qdst, sdst, bdst, 0l, 0l, 0l)
        var bs : array<int>
        bs |> resize(n / 16l)
        for (h in range64(n / 16l)) {
            for (i in range64(16l)) {
                bs[h] += int(want.q[h * 16l + i])
            }
        }
        check_exact(t, "quants against quantize_q8_0", qdst, want.q)
        check_exact(t, "scales against quantize_q8_0", sdst, want.scales)
        check_exact(t, "per-16 sums", bdst, bs)
    }
}

//! the q40 tier's end-to-end placement oracle on gemma-4-26B Q4_0 QAT `tr`, loaded with the native K-quant and Q4_0 planes
//! on under the portable pin (the planes stay disk-order): the file is 265 x Q4_0 + F32 norms/router + one Q6_K embd, its q40
//! planes VERBATIM disk splits, so every plane-dequant prefix bit-matches the file dequant (the k6 exactness class)
def private q40_placement_cell(t : T?; tr : Model; path : string) {
    t |> success(!tr.kq_repacked, "portable-pinned load keeps the q40 planes disk-order")
    t |> success(tr.kquant_native, "load detected native Q4_0 tensors")
    t |> success(tr.wq_fmt[0] == KqFmt.q40, "blk.0.attn_q tagged q40")
    let n = 262144l
    var have : array<float>
    have |> resize(n)
    var gt = 0
    // deep-layer q40 tensor: catches cursor drift accumulated across every earlier tensor
    let l = tr.config.n_layers - 1l
    dequant_plane_prefix(tr, tr.wq_fmt[l], tr.wq_offs[l], n, have)
    var fdq <- read_prefix(path, "blk.{l}.attn_q.weight", n, gt)
    t |> equal(gt, GGML_TYPE_Q4_0)
    check(t, "deep-layer q40 plane against the file dequant (verbatim split)", have, fdq, BAR_EXACT, FLAT_SHAPE)
    delete fdq
    delete have
}

let private Q40_CTX = 4096l   //! the 26B Q4_0 forms' context: their cells read planes, no session
let private Q20_EXPS_CTX = 4096l   //! the Q2_0 expert mint's form's context: its cell reads planes, no session

[test(description = "gemma-4-26B Q4_0 QAT, loaded once a form with the native K-quant and Q4_0 planes on: under the portable pin every Q4_0 plane-dequant prefix bit-matches the file dequant at its cursor offset; on the box's own backend the repacked expert gate and up regions dot the fused tensor's rows exactly on an exact Q8_K row, the tied k6 embedding matches the file, and the region-list dispatch matches per-region GEMVs; on the parity row's CPU form (the native K-quant planes), the file's frozen greedy ids token for token; each form loads once")]
def test_kq_q40_planes(t : T?) {
    return if (!family_on(t, "gemma4moe"))
    let forms <- [cpu_cells_form(backend = "portable"), cpu_cells_form()]
    with_cpu_and_gpu_model(t, "llm", "gemma-4-26B_q4_0-it.gguf", Q40_CTX, forms, parity = true) $(var m, form) {
        let path = path_join(models_dir(), "gemma-4-26B_q4_0-it.gguf")
        unsafe {   //! the cells capture the loaded model by reference
            if (form.backend == "portable") {
                t |> run("q40 load places Q4_0 tensors at their cursor offsets (gemma-4-26B QAT q4_0)") @capture(& m)(t : T ?) {
                    q40_placement_cell(t, m, path)
                }
            } else {
                t |> run("repacked q40 expert planes and the tied k6 classifier serve exactly (gemma-4-26B QAT q4_0)") @capture(& m)(t : T ?) {
                    q40_repacked_cell(t, m, path)
                }
            }
        }
    }
}

//! the REPACKED twin of the placement cell on `tr` loaded on the box's own backend: the grp<mr> repack, the per-expert offsets
//! of the fused ffn_gate_up_exps split, the tied-k6 classifier plane and the region-list expert dispatch, each held to the
//! file's own dequant at the 26B's production widths (dim 2816, n_ff_exp 704, 128 experts)
def private q40_repacked_cell(t : T?; tr : Model; path : string) {
    let c = tr.config
    let dim = c.dim
    let nfe = c.n_ff_exp
    let ege = dim * nfe
    t |> equal(dim, 2816l, "the 26B's dim")
    t |> equal(nfe, 704l, "the 26B's n_ff_exp")
    t |> equal(c.n_expert, 128l, "the 26B's expert count")
    t |> success(tr.kquant_native, "load detected native Q4_0 tensors")
    t |> success(tr.emb_fmt == KqFmt.k6 && cls_kq(tr), "the Q6_K token_embd serves as the tied kq classifier")
    t |> success(fmt_at(tr.we1_fmt, 0l) == KqFmt.q40 && fmt_at(tr.we3_fmt, 0l) == KqFmt.q40,
        "the fused ffn_gate_up_exps split keeps both halves on the q40 plane")
    t |> success(fmt_at(tr.we2_fmt, 0l) == KqFmt.q4032, "the 704-wide down stacks keep their Q4_0 bytes on the q4032 per-32 planes")
    if (!tr.kq_repacked) {
        t |> skip("this box's backend carries no kq slots - the planes stay disk-order (the portable-pinned form's placement cell covers that)")
        return
    }
    var gt = 0
    let rows = 64l
    // the tied classifier's rows read through the grp<mr> gather: bit-exact vs the file dequant
    var femb <- read_prefix(path, "token_embd.weight", rows * dim, gt)
    var emb <- nan_plane(int(rows * dim))
    for (r in range64(rows)) {
        embed_row(tr, r, unsafe(addr(emb[r * dim])))
    }
    check(t, "embedding rows off the repacked k6 plane against the file dequant", emb, femb, BAR_EXACT, Shape(row_width = int(dim)))
    delete emb
    delete femb
    var x : array<float>
    x |> resize(dim)
    exact_q8k_row(x, dim, 0l)
    var xq : array<int8>
    xq |> resize(dim)
    var xs : array<float>
    xs |> resize(dim / 32l + 8l)
    var xbs : array<int>
    xbs |> resize(dim / 16l + 8l)
    var y : array<float>
    y |> resize(nfe)
    // expert e of the fused stack sits at file rows e*2*nfe (gate) and e*2*nfe + nfe (up);
    // the plane splits them into two regions at we1_offs/we3_offs + e*ege
    var gatebad = 0.0
    var upbad = 0.0
    var mustred = 0.0
    for (e in range64(4l)) {
        var inscope wg <- read_prefix(path, "blk.0.ffn_gate_up_exps.weight", rows * dim, gt, e * 2l * nfe * dim)
        var inscope wu <- read_prefix(path, "blk.0.ffn_gate_up_exps.weight", rows * dim, gt, (e * 2l * nfe + nfe) * dim)
        mm_f(y, tr, fmt_at(tr.we1_fmt, 0l), tr.we1_offs[0] + e * ege, x, xq, xs, xbs, dim, nfe)
        gatebad = max(gatebad, rows_dot_dev(wg, x, y, dim, rows))
        mustred = max(mustred, rows_dot_dev(wu, x, y, dim, rows))
        mm_f(y, tr, fmt_at(tr.we3_fmt, 0l), tr.we3_offs[0] + e * ege, x, xq, xs, xbs, dim, nfe)
        upbad = max(upbad, rows_dot_dev(wu, x, y, dim, rows))
        delete wu
        delete wg
    }
    t |> success(gatebad == 0.0, "every expert's gate region dots the fused tensor's gate rows exactly")
    t |> success(upbad == 0.0, "every expert's up region dots the fused tensor's up rows exactly")
    t |> success(mustred > 0.1, "the control: the gate region must NOT read the up half's rows")
    routed_dispatch_cell(t, tr, x, xq, xs, xbs, y)
    delete y
    delete xbs
    delete xs
    delete xq
    delete x
}

//! the routed dispatch reads the same planes through a region list - scattered experts, one call
def private routed_dispatch_cell(t : T?; tr : Model; x : array<float>; var xq : array<int8>; var xs : array<float>; var xbs : array<int>; var y : array<float>) {
    let dim = tr.config.dim
    let nfe = tr.config.n_ff_exp
    let ege = dim * nfe
    let k = 4l
    var offs : array<int64>
    offs |> resize(k * 2l)
    for (j in range64(k)) {
        offs[j * 2l] = tr.we1_offs[0] + (j * 7l + 3l) * ege
        offs[j * 2l + 1l] = 0l
    }
    var gu : array<float>
    gu |> resize(k * nfe)
    quantize_q8_k_into(x, dim, xq, xs, xbs, 0l, 0l, 0l)
    mm_at_kq_groupn(gu, tr, fmt_at(tr.we1_fmt, 0l), offs, k, xq, xs, xbs, dim, nfe)
    var want <- nan_plane(int(k * nfe))
    for (j in range64(k)) {
        mm_f(y, tr, fmt_at(tr.we1_fmt, 0l), offs[j * 2l], x, xq, xs, xbs, dim, nfe)
        for (r in range64(nfe)) {
            want[j * nfe + r] = y[r]
        }
    }
    check(t, "the region-list expert dispatch against the per-region GEMV", gu, want, BAR_EXACT, Shape(row_width = int(nfe)))
    delete want
    delete gu
    delete offs
}

[test(description = "The Qwen1.5-MoE-A2.7B three-block cut with every routed expert stack Q2_0, on its K-quant native CPU form, on every box: every routed site loads native - the expert planes as q20 - and layer 0's expert gate, up and down rows match the file rows' dot within f32 reassociation; the form loads once")]
def test_q20_expert_sites_cpu(t : T?) {
    return if (!family_on(t, "qwen2moe"))
    let forms <- [cpu_cells_form()]
    with_cpu_and_gpu_model(t, "llm", "moe-formats/Qwen1.5-MoE-A2.7B-3L-exps-Q2_0-local.gguf", Q20_EXPS_CTX, forms, false) $(var m, form) {
        return if (!form.alone)
        cut_within(t, "the q20 expert carrier: ", m, 3l, "qwen2moe")
        let path = path_join(models_dir(), "moe-formats/Qwen1.5-MoE-A2.7B-3L-exps-Q2_0-local.gguf")
        unsafe {   //! the cell captures the loaded model by reference
            t |> run("moe-formats/Qwen1.5-MoE-A2.7B-3L-exps-Q2_0-local.gguf: the routed expert stacks serve their own q20 bytes on the CPU") @capture(& m)(t : T ?) {
                kq_expert_sites_cell(t, m, path, KqFmt.q20, 0l)
            }
        }
    }
}

[test(description = "The iq3xxs plane pair dequants a hand-packed superblock bit for bit to an independent recomputation off the disk bytes through the grid and ksigns tables")]
def test_iq3xxs_planes(t : T?) {
    t |> run("iq3xxs planes fold the 0.25 into d and the grid, and decode exactly") @(t : T?) {
        let blkb <- build_iq3xxs_block()
        var inscope p <- plane_row(KqFmt.iq3xxs, blkb)
        // independent recomputation off the DISK bytes through the identity tables
        let dh = f16_to_f32(f16_half_bits(uint(blkb[0]) | (uint(blkb[1]) << 8u)))
        let grid = iq3xxs_grid()
        let signs = ksigns_iq2xs()
        let want <- formula_row(256) $(k) {
            let b = k / 32
            let l = (k % 32) / 8
            let hj = k % 8
            var aux = 0u
            for (tt in range(4)) {
                aux |= uint(iq3xxs_aux_pat(b * 4 + tt)) << uint(8 * tt)
            }
            let db = dh * float(1 + 2 * int(aux >> 28u))
            let sgnb = int(signs[int((aux >> uint(7 * l)) & 127u)])
            let g = grid[iq3xxs_qs_pat(b * 8 + 2 * l + hj / 4)]
            let mag = float((g >> uint(8 * (hj % 4))) & 0xFFu)
            let sgn = ((sgnb >> hj) & 1) != 0 ? -1.0 : 1.0
            return db * mag * sgn
        }
        check(t, "iq3xxs plane against the table recomputation", p.w, want, BAR_EXACT, FLAT_SHAPE)
    }
}

[test(description = "The iq4nl plane dequant matches a codebook recomputation exactly and reads the same values on a jobque team lane as on the main thread, and q8 plane transcode and grp repack both panic")]
def test_iq4nl_planes(t : T?) {
    t |> run("iq4nl planes split q40's bytes and decode through the codebook exactly") @(t : T?) {
        let blkb <- build_iq4nl_block()
        var inscope p <- plane_row(KqFmt.iq4nl, blkb)
        let want <- formula_row(256) $(k) {
            let b = k / 32
            let l = k % 32
            let d = f16_to_f32(uint(blkb[b * 18]) | (uint(blkb[b * 18 + 1]) << 8u))
            let q = iq4nl_qs_pat(b * 16 + (l % 16))
            let nib = l < 16 ? q & 15 : q >> 4
            return d * float(int(IQ4NL_LUT[nib]))
        }
        check(t, "iq4nl plane against the codebook recomputation", p.w, want, BAR_EXACT, FLAT_SHAPE)
    }
    t |> run("the per-32 formats refuse the lattice codecs by name: q8 has no plane transcode and no grp repack") @(t : T?) {
        var blkb : array<uint8>
        blkb |> resize(34)
        var kq, ks : array<uint8>
        kq |> resize(128)
        ks |> resize(16)
        var tripped = false
        try {
            kq_transcode_superblock(KqFmt.q8, blkb, 0l, kq, 0l, ks, 0l)
        } recover {
            tripped = true
        }
        t |> success(tripped, "q8 plane transcode panics")
        tripped = false
        try {
            unsafe {
                repack_kq_grp(KqFmt.q8, addr(kq[0]), addr(ks[0]), 32l, 1l, 4l)
            }
        } recover {
            tripped = true
        }
        t |> success(tripped, "q8 grp repack panics")
        delete blkb
        delete kq
        delete ks
    }
    t |> run("iq4nl plane dequant reads its codebook on a team lane: lane values == main-thread values") @(t : T?) {
        iq4nl_lane_cell(t)
    }
}

def private iq4nl_lane_cell(t : T?) {
    let blkb <- build_iq4nl_block()
    var kq, ks : array<uint8>
    kq |> resize(128)
    ks |> resize(16)
    kq_transcode_superblock(KqFmt.iq4nl, blkb, 0l, kq, 0l, ks, 0l)
    var main_dst : array<float>
    main_dst |> resize(256)
    dequant_iq4nl_plane_superblock(kq, 0l, ks, 0l, main_dst, 0l)
    var lane_dst : array<float>
    lane_dst |> resize(256)
    var ran = 0
    with_job_que() {
        set_jobque_fork_pool(true, true)
        set_jobque_team_mode(true)
        unsafe {
            let kqp = addr(kq)
            let ksp = addr(ks)
            var dp = addr(lane_dst)
            var rp = addr(ran)
            team_parallel_for(0, 1, 1) <| @(rb, re : int) {
                feint("{rb} {re}")
                dequant_iq4nl_plane_superblock(*kqp, 0l, *ksp, 0l, *dp, 0l)
                unsafe(rp[0]) = 1
            }
        }
        set_jobque_team_mode(false)
    }
    t |> equal(ran, 1, "the lane body ran")
    var nonzero = 0
    for (a in main_dst) {
        if (a != 0.0) {
            nonzero++
        }
    }
    t |> success(nonzero > 200, "the fixture's expected weights are not zero ({nonzero} nonzero of 256)")
    check(t, "the lane's dequant against the main thread's", lane_dst, main_dst, BAR_EXACT, FLAT_SHAPE)
    delete kq
    delete ks
    delete main_dst
    delete lane_dst
}

// the Metal-blob carrier splits a format's scale plane into [16B strips of every superblock]
// [the d tails] (ARCHITECTURE_GPU_QUANT_PLANES.md#metal-kq-split-scale-plane); this rebuilds that form from the
// CPU row form the way metal_kq_scale_land does for the 20B rows: [f16 d][2 pad][16B strips]
def private split_scale_plane(ks : array<uint8>; ssb : int64) : array<uint8> {
    let nsb = long_length(ks) / ssb
    var out : array<uint8>
    out |> resize(nsb * 18l)
    for (sb in range64(nsb)) {
        for (i in range64(16l)) {
            out[sb * 16l + i] = ks[sb * ssb + 4l + i]
        }
        out[nsb * 16l + sb * 2l] = ks[sb * ssb]
        out[nsb * 16l + sb * 2l + 1l] = ks[sb * ssb + 1l]
    }
    return <- out
}

[test(description = "For the iq2, iq3 and iq4xs formats, `dequant_kq_plane_sb` over the Metal-blob split scale plane reads random-byte superblocks to exactly the row form's values")]
def test_kq_plane_sb_metal_blob_form(t : T?) {
    t |> run("dequant_kq_plane_sb reads the Metal-blob split scale plane to the same values as the row form") <| @(t : T?) {
        // one superblock per format from random disk bytes: transcode, dequant the row form, then
        // dequant the split form through the metal_blob arm - the values must agree exactly
        let gtypes <- [GGML_TYPE_IQ2_XXS, GGML_TYPE_IQ2_XS, GGML_TYPE_IQ2_S, GGML_TYPE_IQ3_XXS, GGML_TYPE_IQ3_S, GGML_TYPE_IQ4_XS]
        var seed = 11
        for (gtype in gtypes) {
            let fmt = gguf_kq_fmt_of_type(gtype)
            let sbb = ggml_type_bytes(gtype, 256l)
            var inscope bytes : array<uint8>
            bytes |> reserve(sbb * 3l)
            var x = uint(seed) * 2654435761u
            for (_i in range64(sbb * 3l)) {
                x = x * 1664525u + 1013904223u
                bytes |> push(uint8((x >> 24u) & 0xFFu))
            }
            let qsb = kq_qsb(fmt)
            let ssb = kq_ssb(fmt)
            var inscope kq, ks : array<uint8>
            kq |> resize(int(qsb * 3l))
            ks |> resize(int(ssb * 3l))
            for (sb in range64(3l)) {
                kq_transcode_superblock(fmt, bytes, sb * sbb, kq, sb * qsb, ks, sb * ssb)
            }
            var inscope rowform, blobform : array<float>
            rowform |> resize(768)
            blobform |> resize(768)
            var inscope split <- split_scale_plane(ks, ssb)
            for (sb in range64(3l)) {
                dequant_kq_plane_sb(fmt, kq, ks, sb, false, rowform, sb * 256l)
                dequant_kq_plane_sb(fmt, kq, split, sb, true, blobform, sb * 256l)
            }
            var bad = 0
            for (i in range(768)) {
                // random f16 scale bits can be NaN on both sides - a NaN pair is agreement
                if (rowform[i] != blobform[i] && !(rowform[i] != rowform[i] && blobform[i] != blobform[i])) {
                    bad++
                }
            }
            t |> equal(bad, 0, "{fmt}: split form == row form ({bad} of 768 differ)")
            delete bytes
            delete kq
            delete ks
            delete rowform
            delete blobform
            seed++
        }
    }
}

// The lattice kernel's symbol planes are pure host-side data - prove them on any box, no VBMI needed:
// every grid entry's packed symbols decode back to the grid's own bytes through the format's magnitudes.
def private grid_words(kq : int) : array<uint> {
    if (kq == 34) {
        return <- [for (w in iq3xxs_grid()); w]
    } elif (kq == 33) {
        return <- [for (w in iq3s_grid()); w]
    } elif (kq == 25) {
        return <- [for (w in iq2xxs_grid2()); w]
    } elif (kq == 24) {
        return <- [for (w in iq2xs_grid2()); w]
    }
    return <- [for (w in iq2s_grid2()); w]
}

def private lattice_magnitudes(kq : int) : array<int> {
    if (kq == 34) return <- [2, 6, 10, 14, 18, 22, 26, 31]
    if (kq == 33) return <- [1, 3, 5, 7, 9, 11, 13, 15]
    return <- [8, 25, 43]
}

def private lattice_plane_gate(t : T?; kq : int; planes : auto) {
    let magnitudes <- lattice_magnitudes(kq)
    let iq3 = kq == 33 || kq == 34
    let bits = iq3 ? 3 : 2
    let per_plane = iq3 ? 2 : 4
    let words <- grid_words(kq)
    let entries = iq3 ? length(words) : length(words) / 2
    var bad = 0
    for (e in range(entries)) {
        for (half in range(2)) {   // iq3: an entry is one word, two bytes a plane; iq2: two words, one a plane
            let w = iq3 ? (words[e] >> uint(16 * half)) : words[2 * e + half]
            let code = int(planes[half * TSB_SYMBOL_PLANE + e])
            for (tb in range(per_plane)) {
                let sym = (code >> (bits * tb)) & ((1 << bits) - 1)
                let orig = int((w >> uint(8 * tb)) & 0xFFu)
                if (sym >= length(magnitudes) || magnitudes[sym] != orig) {
                    bad++
                }
            }
        }
    }
    t |> success(entries > 0, "kq {kq}: the grid has entries")
    t |> equal(bad, 0, "kq {kq}: every grid byte round-trips through its symbol plane and the magnitudes")
}

[test(description = "The lattice kernel's symbol planes are self-consistent on any box: every iq2 and iq3 grid byte round-trips through its packed symbol and the format's magnitudes")]
def test_lattice_symbol_planes(t : T?) {
    t |> run("the iq2xxs planes round-trip the grid") @(t : T?) {
        lattice_plane_gate(t, 25, TSB_PLANES_IQ2XXS)
    }
    t |> run("the iq2xs planes round-trip the grid") @(t : T?) {
        lattice_plane_gate(t, 24, TSB_PLANES_IQ2XS)
    }
    t |> run("the iq2s planes round-trip the grid") @(t : T?) {
        lattice_plane_gate(t, 23, TSB_PLANES_IQ2S)
    }
    t |> run("the iq3xxs planes round-trip the grid") @(t : T?) {
        lattice_plane_gate(t, 34, TSB_PLANES_IQ3XXS)
    }
    t |> run("the iq3s planes round-trip the grid") @(t : T?) {
        lattice_plane_gate(t, 33, TSB_PLANES_IQ3S)
    }
}

//! the decoded sub-scale byte a synthetic plane row carries at (row, blk): iq4xs's ls - 32, the iq3 family's 1 + 2s
def private iq_plane_sc(fmt : KqFmt; r, blk : int64) : int =>
    fmt == KqFmt.iq4xs ? int((r * 5l + blk * 7l) % 64l) - 32 : 1 + 2 * int((r * 3l + blk * 5l) % 16l)

def private iq_plane_d(r : int64) : float => 0.25 + 0.5 * float(r)

def private kq_gpu_gather_iq_gate(t : T?; fmt : KqFmt) {
    let n = 512l
    let d = 16l
    let nsb = n / 256l
    let qsb = kq_qsb(fmt)
    let ssb = kq_ssb(fmt)
    var kq, ks : array<uint8>
    kq |> resize(d * nsb * qsb)
    ks |> resize(d * nsb * ssb)
    var st = 0xC0FFEEu
    for (i in range64(d * nsb * qsb)) {
        st = st * 1664525u + 1013904223u
        kq[i] = uint8(st >> 24u)
    }
    for (r in range64(d)) {
        for (sbi in range64(nsb)) {
            let ro = (r * nsb + sbi) * ssb
            let dh = f32_to_f16(iq_plane_d(r + sbi))
            ks[ro] = uint8(dh & 0xFFu)
            ks[ro + 1l] = uint8((dh >> 8u) & 0xFFu)
            for (blk in range64(8l)) {
                ks[ro + 4l + blk] = uint8(iq_plane_sc(fmt, r + sbi, blk) & 0xFF)
            }
        }
    }
    var m = Model()
    m.kq[int(fmt)].q := kq
    m.kq[int(fmt)].s := ks
    var wqDisk, wsDisk : array<uint8>
    moe_gpu_gather_stack_kq(m, fmt, 0l, n, d, d, wqDisk, wsDisk)
    // the device row is two words: word 0 = the f16 d with iq4xs's high scale bits above it, word 1 = eight 4-bit fields
    var bad = 0
    for (r in range64(d)) {
        for (sbi in range64(nsb)) {
            let wo = (r * nsb + sbi) * 8l
            let w0 = uint(wsDisk[wo]) | (uint(wsDisk[wo + 1l]) << 8u) | (uint(wsDisk[wo + 2l]) << 16u) | (uint(wsDisk[wo + 3l]) << 24u)
            let w1 = uint(wsDisk[wo + 4l]) | (uint(wsDisk[wo + 5l]) << 8u) | (uint(wsDisk[wo + 6l]) << 16u) | (uint(wsDisk[wo + 7l]) << 24u)
            if (f16_to_f32(w0 & 0xFFFFu) != iq_plane_d(r + sbi)) {
                bad++
            }
            for (blk in range64(8l)) {
                let f = int((w1 >> uint(4l * blk)) & 15u) | (int((w0 >> uint(16l + 2l * blk)) & 3u) << 4)
                let got = fmt == KqFmt.iq4xs ? f - 32 : 1 + 2 * f
                if (got != iq_plane_sc(fmt, r + sbi, blk)) {
                    bad++
                }
            }
        }
    }
    t |> equal(bad, 0, "kq {fmt}: the two-word device scale rows decode back to the plane's d and sub-scales")
    t |> equal(long_length(wqDisk), d * nsb * qsb, "kq {fmt}: the quant plane gathers whole")
    delete wqDisk
    delete wsDisk
    delete m
}

[test(description = "For the iq4xs, iq3 and iq2xxs codebook formats, the GPU expert gather's two-word device scale rows decode back to the plane's f16 d and sub-scales")]
def test_kq_gpu_gather_iq(t : T?) {
    for (fmt in [KqFmt.iq4xs, KqFmt.iq3s, KqFmt.iq3xxs, KqFmt.iq2xxs, KqFmt.iq3s4]) {
        t |> run("moe_gpu_gather_stack_kq {fmt}: the codebook format's two-word device scale rows") @(t : T?) {
            kq_gpu_gather_iq_gate(t, fmt)
        }
    }
}

let private NV4_ROW_LENGTH_OFF = 1000000   //! `nv4_gather_row_misses` when the gathered planes are not 144 quant bytes and one scale word a superblock

//! the count of codes, bytes and words off the nv4 device unit the gather writes under a slice's site scale: the plane's 256 codes in the file's pairing (a sub-block's byte j its element j low and j + 8 high), the sixteen UE4M3 codes verbatim in sub-block order after them, and that scale's f32 bits the scale plane's word
//! a two-expert stack of two row groups each gathered as two slices, the first expert under `scale0`, the second under `scale1`
def private nv4_gather_row_misses(scale0, scale1 : float) : int {
    let n = 512l
    let nv4_id = kq_schema_id(KqFmt.nv4)
    let mr = kq_layout_of(nv4_id)
    let slice = 2l * mr
    let rows = 2l * slice
    var inscope kq, ks : array<uint8>
    synth_kq_region(nv4_id, kq, ks, rows, n, 0xC0FFEEu, 0x9E3779Bu)
    var m = Model()
    m.kq[int(KqFmt.nv4)].q := kq
    m.kq[int(KqFmt.nv4)].s := ks
    m.site_scale[site_scale_key(KqFmt.nv4, 0l)] = scale0
    m.site_scale[site_scale_key(KqFmt.nv4, slice * n)] = scale1
    var inscope wq, ws : array<uint8>
    moe_gpu_gather_stack_kq(m, KqFmt.nv4, 0l, n, rows, slice, wq, ws)
    if (long_length(ws) != rows * (n / 256l) * 4l || long_length(wq) != rows * (n / 256l) * 144l) {
        delete m
        return NV4_ROW_LENGTH_OFF
    }
    var miss = 0
    for (sb in range64(rows * n / 256l)) {
        for (e in range64(256l)) {   // element e: the plane's k4 byte holds it low (e % 32 < 16) or high, the unit's byte by the file's pairing
            let plane = (uint(kq[sb * 128l + (e / 32l) * 16l + e % 16l]) >> uint(((e % 32l) / 16l) * 4l)) & 15u
            let unit = (uint(wq[sb * 144l + (e / 32l) * 16l + ((e % 32l) / 16l) * 8l + e % 8l]) >> uint(((e % 16l) / 8l) * 4l)) & 15u
            miss += plane != unit ? 1 : 0
        }
        for (si in range64(16l)) {
            miss += wq[sb * 144l + 128l + si] != ks[sb * 16l + si] ? 1 : 0
        }
        let w = uint(ws[sb * 4l]) | (uint(ws[sb * 4l + 1l]) << 8u) | (uint(ws[sb * 4l + 2l]) << 16u) | (uint(ws[sb * 4l + 3l]) << 24u)
        miss += w != float_bits_to_uint(sb < slice * (n / 256l) ? scale0 : scale1) ? 1 : 0
    }
    delete m
    return miss
}

[test(description = "The nv4 GPU gather writes each 144-byte device unit as the superblock's codes in the file's pairing, then its sixteen UE4M3 codes verbatim, and its slice's site-scale f32 word in the scale plane, per expert")]
def test_kq_gpu_gather_nv4_row(t : T?) {
    t |> run("moe_gpu_gather_stack_kq nv4: the device unit is the codes in the file's pairing and the UE4M3 codes, the scale plane the slice's scale word") @(t : T?) {
        t |> equal(nv4_gather_row_misses(1.0299681e-4, 1.0299681e-4), 0, "every unit carries its codes and scales and the 0.8B's scale word")
        t |> equal(nv4_gather_row_misses(1.0, 1.0), 0, "a plane with no `.scale` carries 1.0")
        t |> equal(nv4_gather_row_misses(1.0299681e-4, 7.5e-3), 0, "a stack whose experts carry their own scales lands each expert's word on its slice")
    }
}

def private float_bits(v : array<float>) : array<uint> => [for (x in v); float_bits_to_uint(x)]

//! the rows of a plane pair in format `f` - a superblock format's synthetic superblocks with LCG-salted quants, a per-32 format's
//! LCG bytes - gathered to device layout by the device gather off disk order, each decoded off the device pair by
//! `kq_dev_row_f32` and held bit for bit to the plane row decoder at mr 1 over the source pair
def private dev_row_gate(t : T?; f : KqFmt) {
    let rows = 6l
    let n = kq_sb(f) ? 512l : 1024l
    var inscope kq, ks : array<uint8>
    if (kq_sb(f)) {
        synth_kq_region(kq_schema_id(f), kq, ks, rows, n, 0xC0FFEEu, 0x9E3779Bu)
    } else {
        let nb = n / KQ_B32_ELEMS
        kq |> resize(rows * nb * kq_qsb(f))
        ks |> resize(rows * kq_sbytes(f, nb))
        var st = 0x2545F491u
        for (b in kq) {
            st = st * 1664525u + 1013904223u
            b = uint8(st >> 24u)
        }
        for (b in ks) {
            st = st * 1664525u + 1013904223u
            b = uint8(st >> 24u)
        }
    }
    var m = Model()
    kq_plane_pair(m, f) $(var q : array<uint8>; var s : array<uint8>) {
        q := kq
        s := ks
    }
    var inscope wq, ws : array<uint8>
    if (kq_sb(f)) {
        moe_gpu_gather_stack_kq(m, f, 0l, n, rows, rows, wq, ws)
    } else {
        moe_gpu_gather_b32_stack(m, f, 0l, n, rows, rows, wq, ws)
    }
    let want = dev_rows_bytes(f, n, rows)
    t |> equal(long_length(wq), want.q, "{f}: the device quant plane is `dev_rows_bytes`'s")
    t |> equal(long_length(ws), want.s, "{f}: the device scale plane is `dev_rows_bytes`'s")
    var inscope got, ref : array<float>
    got |> resize(rows * n)
    ref |> resize(rows * n)
    for (r in range64(rows)) {
        kq_dev_row_f32(f, wq, ws, n, r, unsafe(addr(got[r * n])))
        kq_plane_row_f32(f, kq, ks, n, rows, 1l, r, ref, r * n)
    }
    var inscope gb <- float_bits(got)
    var inscope rb <- float_bits(ref)
    check_exact(t, "{f}: the device rows decode to the plane rows", gb, rb)
    delete m
}

//! q8: LCG int8 quants under finite f16 scales as Q8_0 blocks, split to the device pair by the q8 gather at one row a group,
//! each row decoded off the pair by `kq_dev_row_f32` and held bit for bit to the Q8_0 block decoder over the blocks
def private dev_row_gate_q8(t : T?) {
    let rows = 6l
    let n = 512l
    let nb = rows * n / Q8_BLOCK_ELEMS
    var inscope blocks : array<uint8>
    var inscope qplane : array<int8>
    var inscope s16 : array<uint16>
    blocks |> resize(nb * Q8_BLOCK_BYTES)
    qplane |> resize(rows * n)
    s16 |> resize(nb)
    var st = 0x9E3779B9u
    for (b in range64(nb)) {
        s16[b] = uint16(f32_to_f16(0.001953125 * float(1l + b % 37l) * (b % 2l == 0l ? 1.0 : -1.0)))
        blocks[b * Q8_BLOCK_BYTES] = uint8(uint(s16[b]) & 0xFFu)
        blocks[b * Q8_BLOCK_BYTES + 1l] = uint8(uint(s16[b]) >> 8u)
        for (k in range64(Q8_BLOCK_ELEMS)) {
            st = st * 1664525u + 1013904223u
            let q = int8(int(st >> 24u) - 128)
            qplane[b * Q8_BLOCK_ELEMS + k] = q
            blocks[b * Q8_BLOCK_BYTES + 2l + k] = uint8(int(q) & 0xFF)
        }
    }
    var inscope wq, ws : array<uint8>
    let want = dev_rows_bytes(KqFmt.q8, n, rows)
    wq |> resize(want.q)
    ws |> resize(want.s)
    unsafe {
        q8_gather_rows(addr<int8 const?>(qplane[0]), addr<uint16 const?>(s16[0]), null, n, rows, rows, wq, ws)
    }
    var inscope got, ref : array<float>
    got |> resize(rows * n)
    ref |> resize(rows * n)
    for (r in range64(rows)) {
        kq_dev_row_f32(KqFmt.q8, wq, ws, n, r, unsafe(addr(got[r * n])))
    }
    dequant_q8_blocks(unsafe(addr<uint8 const?>(blocks[0])), nb, unsafe(addr(ref[0])))
    var inscope gb <- float_bits(got)
    var inscope rb <- float_bits(ref)
    check_exact(t, "q8: the device rows decode to the Q8_0 blocks' rows", gb, rb)
}

[test(description = "For q8, every superblock format and every per-32 format, a token-table row in device layout - the plane pair gathered by the device gather - decodes through `kq_dev_row_f32` to the plane row decoder's f32 row over the source pair bit for bit")]
def test_kq_dev_row_decode(t : T?) {
    t |> run("q8: device rows against the Q8_0 block decoder") @(t : T?) {
        dev_row_gate_q8(t)
    }
    for (f in type<KqFmt>) {
        continue if (!kq_sb(f) && !kq_dense_b32(f))
        t |> run("{f}: device rows against the plane row decoder") @(t : T?) {
            dev_row_gate(t, f)
        }
    }
}

//! every UE4M3 code through the live nv4 row-major gemv: row r's first strip carries code r under all-6.0 nibbles (the doubled
//! lattice's 12), its other strips the zero code, x the all-127 row (a Q8_K scale of 1.0) - so y[r] is ue4m3_half_f32(r) x 12 x
//! 16 x 127 exactly; the count of rows off that word
def private nv4_ue4m3_code_misses() : int {
    let n = 256l
    let rows = 128l
    let ssb = kq_dev_ssb(KqFmt.nv4)
    let qsb = kq_dev_qsb(KqFmt.nv4)
    var dq, ds : array<uint8>
    dq |> resize(rows * qsb)
    ds |> resize(rows * ssb)
    let one = float_bits_to_uint(1.0)
    for (r in range64(rows)) {
        for (i in range64(NV4_QSB)) {
            dq[r * qsb + i] = uint8(0x77)
        }
        dq[r * qsb + NV4_QSB] = uint8(r)   // the unit's scale bytes follow its nibbles: the first strip's code, the rest zero
        for (i in range64(4l)) {
            ds[r * ssb + i] = uint8((one >> uint(8l * i)) & 0xFFu)
        }
    }
    var x : array<float>
    x |> resize(n)
    for (v in x) {
        v = 127.0
    }
    var xq : array<int8>
    var xs : array<float>
    var xbs : array<int>
    xq |> resize(n)
    xs |> resize(1)
    xbs |> resize(n / 16l)
    quantize_q8_k_into(x, n, xq, xs, xbs, 0l, 0l, 0l)
    var y : array<float>
    y |> resize(rows)
    unsafe {
        nv4q8_rm_gemv_gen(addr(y[0]), addr<uint8 const?>(dq[0]), addr<uint8 const?>(ds[0]), addr<int8 const?>(xq[0]), addr<float const?>(xs[0]), addr<int const?>(xbs[0]), n, 0l, rows)
    }
    var miss = 0
    for (r in range64(rows)) {
        let want = ue4m3_half_f32(uint(r)) * (12.0 * 16.0 * 127.0)
        miss += float_bits_to_uint(y[r]) != float_bits_to_uint(want) ? 1 : 0
    }
    return miss
}

[test(description = "The live nv4 row-major GEMV decodes each of the 128 UE4M3 scale codes, subnormals and the NaN code included, to `ue4m3_half_f32`'s exact float word on a constant-nibble, all-127 row")]
def test_nv4_rm_gemv_ue4m3_codes(t : T?) {
    t |> run("nv4q8_rm_gemv_gen: every UE4M3 scale code decodes to ue4m3_half_f32's word, the subnormals and the nan code among them") @(t : T?) {
        t |> equal(nv4_ue4m3_code_misses(), 0, "128 codes, every row's word exact")
    }
}

let private Q8P_NIN = 96l   //! three Q8_0 blocks a row

//! `nout` rows of 96 quantized by `quantize_q8_0_into` (amaxes whose /127 scales sit off the f16 lattice), repacked by
//! `repack_q8q8_grp` at `mr` / `kgroup` / `wbias`, every row read back by `q8_plane_row_f32` against q x its block's f32 scale
def private q8_plane_row_arm(t : T?; mr, kgroup, wbias, nout, tail : int64) {
    let tag = "q8_plane_row_f32 mr {mr} kgroup {kgroup} wbias {wbias} nout {nout}"
    t |> equal(nout % mr, tail, "{tag}: the rows past the last group of {mr}")
    let n = nout * Q8P_NIN
    let nb = Q8P_NIN / 32l
    var src <- [for (i in range64(n)); float((i * 37l + 11l) % 101l) * 0.0123457 - 0.61]
    var q : array<int8>
    var s : array<float>
    q |> resize(n)
    s |> resize(nout * nb)
    quantize_q8_0_into(src, n, q, s, 0l, 0l)
    var qr := q
    var sr := s
    unsafe {
        repack_q8q8_grp(addr(qr[0]), addr(sr[0]), Q8P_NIN, nout, mr, wbias, kgroup)
    }
    let lay : Q8RepackLayout = (repacked = true, mr = mr, kgroup = kgroup, wbias = wbias)
    var row : array<float>
    row |> resize(Q8P_NIN)
    var off_f32 = 0
    var off_f16 = 0
    for (r in range64(nout)) {
        unsafe {
            q8_plane_row_f32(addr<int8 const?>(qr[0]), addr<float const?>(sr[0]), Q8P_NIN, nout, lay, r, addr(row[0]))
        }
        for (j in range64(Q8P_NIN)) {
            let qv = float(q[r * Q8P_NIN + j])
            let d = s[r * nb + j / 32l]
            off_f32 += row[j] == qv * d ? 0 : 1
            off_f16 += row[j] == qv * float(float16(d)) ? 0 : 1
        }
    }
    t |> equal(off_f32, 0, "{tag}: every element is q x its block's f32 scale, bit for bit")
    t |> success(off_f16 > 0, "{tag}: the f16-rounded scale's product misses {off_f16} of {n} elements (the control: the compare sees a rounded scale)")
    delete src
    delete q
    delete s
    delete qr
    delete sr
    delete row
}

[test(description = "`q8_plane_row_f32` reads Q8_0 rows repacked at grp4 biased and grp16 unbiased, with and without a row tail, back as q x the block's f32 scale bit for bit, where an f16-rounded scale misses")]
def test_q8_plane_row_f32(t : T?) {
    t |> run("q8_plane_row_f32: grp4 kgroup 8 bias128, 12 group rows and 15 with a tail of 3, q x the f32 scale bit for bit") @(t : T?) {
        q8_plane_row_arm(t, 4l, 8l, 128l, 12l, 0l)
        q8_plane_row_arm(t, 4l, 8l, 128l, 15l, 3l)
    }
    t |> run("q8_plane_row_f32: grp16 kgroup 8 unbiased, 32 group rows and 37 with a tail of 5, q x the f32 scale bit for bit") @(t : T?) {
        q8_plane_row_arm(t, 16l, 8l, 0l, 32l, 0l)
        q8_plane_row_arm(t, 16l, 8l, 0l, 37l, 5l)
    }
}

//! a q8 token table of `vocab` rows of Q8P_NIN on a bare Model: disk-order rows at emb_q8_off 0, or (`tied`) the same
//! rows repacked as a tied classifier plane at `lay`, its embed reading the plane; `rep_mark` false reads it as disk rows
def private q8_table_model(q : array<int8>; s : array<float>; vocab : int64; f16, tied, rep_mark : bool; lay : Q8RepackLayout) : Model {
    var m = Model()
    m.config.dim = Q8P_NIN
    m.config.vocab_size = vocab
    m.config.shared_weights = tied
    m.emb_q8 = true
    m.cls_q8 = tied
    m.mx4_repacked = tied && rep_mark
    m.wcls_off = tied ? 0l : -1l
    m.emb_q8_off = 0l
    m.wscale_f16 = f16
    m.qblob := q
    if (f16) {
        m.qscales16 <- [for (v in s); uint16(f32_to_f16(v))]
    } else {
        m.qscales := s
    }
    if (tied) {
        unsafe {
            if (f16) {
                repack_q8q8_grp(addr(m.qblob[0]), addr(m.qscales16[0]), Q8P_NIN, vocab, lay.mr, lay.wbias, lay.kgroup)
            } else {
                repack_q8q8_grp(addr(m.qblob[0]), addr(m.qscales[0]), Q8P_NIN, vocab, lay.mr, lay.wbias, lay.kgroup)
            }
        }
    }
    return <- m
}

//! the rows of `m` and `lin` whose `embed_row` words differ
def private embed_row_misses(m, lin : Model) : int {
    var a, b : array<float>
    a |> resize(Q8P_NIN)
    b |> resize(Q8P_NIN)
    var miss = 0
    for (r in range64(lin.config.vocab_size)) {
        embed_row(m, r, unsafe(addr(a[0])))
        embed_row(lin, r, unsafe(addr(b[0])))
        var same = true
        for (x, y in a, b) {
            same = same && float_bits_to_uint(x) == float_bits_to_uint(y)
        }
        miss += same ? 0 : 1
    }
    delete a
    delete b
    return miss
}

//! the rows of `m` embedded on job lanes, the interleaves read on this thread (`embed_q8_layout`), that miss the rows
//! `embed_row` reads here
def private lane_embed_misses(m : Model) : int {
    let vocab = m.config.vocab_size
    var here, lanes : array<float>
    here |> resize(vocab * Q8P_NIN)
    lanes |> resize(vocab * Q8P_NIN)
    for (r in range64(vocab)) {
        embed_row(m, r, unsafe(addr(here[r * Q8P_NIN])))
    }
    let b32mr = embed_b32_mr(m)
    let q8lay = embed_q8_layout(m)
    let mp = unsafe(addr(m))
    var lp = unsafe(addr(lanes[0]))
    with_dasllama_jobque_() {
        maybe_parallel_for(true, 0, int(vocab), get_dispatch_lanes()) $(rb, re) {
            for (r in range(rb, re)) {
                embed_row(*mp, int64(r), unsafe(lp + int64(r) * Q8P_NIN), b32mr, q8lay)
            }
        }
    }
    var miss = 0
    for (x, y in here, lanes) {
        miss += float_bits_to_uint(x) == float_bits_to_uint(y) ? 0 : 1
    }
    delete here
    delete lanes
    return miss
}

//! the active backend's tied q8 table read by `embed_row` through the classifier plane against the disk-order rows, f16 and
//! f32 scales, a row tail included; the control reads the plane as disk rows and misses
def private tied_q8_embed_arm(t : T?; backend : string) {
    let lay = active_q8_repack_layout(true)
    let vocab = 5l * lay.mr + max(lay.mr - 1l, 0l)
    let tag = "{backend} mr {lay.mr} kgroup {lay.kgroup} wbias {lay.wbias} vocab {vocab}"
    let n = vocab * Q8P_NIN
    var src <- [for (i in range64(n)); float((i * 37l + 11l) % 101l) * 0.0123457 - 0.61]
    var q : array<int8>
    var s : array<float>
    q |> resize(n)
    s |> resize(n / 32l)
    quantize_q8_0_into(src, n, q, s, 0l, 0l)
    for (f16 in fixed_array(true, false)) {
        var lin <- q8_table_model(q, s, vocab, f16, false, false, lay)
        var tied <- q8_table_model(q, s, vocab, f16, true, true, lay)
        var blind <- q8_table_model(q, s, vocab, f16, true, false, lay)
        t |> equal(embed_row_misses(tied, lin), 0, "{tag} f16 {f16}: every row off the classifier plane is the disk row, word for word")
        t |> equal(lane_embed_misses(tied), 0, "{tag} f16 {f16}: rows embedded on job lanes, the interleave read on the caller's thread, are the rows read here")
        let groups = (vocab / lay.mr) * lay.mr
        t |> success(lay.mr == 1l || embed_row_misses(blind, lin) == int(groups),
            "{tag} f16 {f16}: the plane read as disk rows misses each of the {groups} group rows (the control)")
        delete lin
        delete tied
        delete blind
    }
    delete src
    delete q
    delete s
}

[test(description = "A tied q8 token table held once as the classifier's repacked plane: `embed_row` reads every row, the row tail included, word for word what the disk-order rows held, at every repacking kernel backend's layout on this box with f16 and f32 scales, on job lanes too with the interleave read on the caller's thread")]
def test_tied_q8_embed_reads_the_classifier_plane(t : T?) {
    var ran = 0
    for (name in kernel_backend_names()) {
        continue if (!kernel_backend_needs_repack(name))
        let done = with_kernel_backend(name) $ {
            t |> run("tied q8 embed row off the classifier plane: {name}") @(tt : T?) {
                tied_q8_embed_arm(tt, name)
            }
        }
        ran += done ? 1 : 0
    }
    t |> success(ran > 0, "at least one repacking backend ran ({ran})")
}

//! whether a loop of the dumped function `fname` (`_rm_row_jam_ir_root.das`'s two, each on the q8 row
//! signature) carries `llvm.loop.unroll_and_jam.disable`; false where `dump` defines no such function. The function is
//! its wrapper and, where the optimizer kept the body apart, its implementation.
def private row_loop_unjammed(dump : string; fname : string) : bool {
    let sig = "`{fname} 1`Lt`f`Gt`? C1`Lt`Ci8`Gt`? C1`Lt`Cu16`Gt`? C1`Lt`Ci8`Gt`? C1`Lt`Cf`Gt`? Ci64 Ci64 Ci64"
    let ir = function_ir(dump, sig) + function_ir(dump, "{sig} implementation")
    var unjammed = false
    peek_data(dump) $(d) {
        let flag_at = find(d, "!\{!\"llvm.loop.unroll_and_jam.disable\"\}")
        return if (flag_at < 0)
        let flag_from = rfind(d, "\n!", flag_at) + 1
        let flag_node = slice(d, flag_from, find(d, " = ", flag_from))
        peek_data(ir) $(body) {
            var from = 0
            while (!unjammed) {
                let at = find(body, "!llvm.loop !", from)
                break if (at < 0)
                let id_from = at + length("!llvm.loop ")
                var id_to = id_from + 1
                while (id_to < length(body) && is_number(int(body[id_to]))) {
                    id_to++
                }
                let node_at = find(d, "\n{slice(body, id_from, id_to)} = ")
                if (node_at >= 0) {
                    let node_end = find(d, "\n", node_at + 1)
                    let ops_at = find(d, "{flag_node},", node_at)
                    let end_at = find(d, "{flag_node}\}", node_at)
                    unjammed = (ops_at >= 0 && ops_at < node_end) || (end_at >= 0 && end_at < node_end)
                }
                from = id_to
            }
        }
    }
    return unjammed
}

[test(description = "The row-major q8 kernel marks the row loop of its 256-bit form `llvm.loop.unroll_and_jam.disable` and leaves the 128-bit form's to the optimizer, on an aarch64 and on an x86-64 compile-only dump alike - the dumped functions' own loop nodes are read, so a kernel that lost the hint or grew it on the narrow form reds", timeout = 1200)]
def test_rm_row_loop_unjam_metadata(t : T?) {
    if (!jit_enabled()) {
        t |> skip("an interpreted run: a [tune] family stamps under a JIT alone")
        return
    }
    let dirRes = create_temp_directory_result("rm_row_jam_ir_")
    if (dirRes is error) {
        t |> failure("could not create a temp dir: {dirRes as error}")
        return
    }
    let work = dirRes as value
    let stamped = "wide_row"
    let bare = "narrow_row"
    for (triple in fixed_array("aarch64-unknown-linux-gnu", "x86_64-unknown-linux-gnu")) {
        let dump = path_join(work, "{triple}.ll")
        var out = ""
        let cmd = child_cmd("_rm_row_jam_ir_root.das", [(name = "DAS_JIT_X64_FORCE_FEATURES", value = "avx2,f16c,fma")],
            "--jit-compile-only --jit-wrappers=wrapper --jit-target={triple} --jit-dump=\"{dump}\"", true)
        let rc = run_child(replace(cmd, " -jit ", " -jit -jit-no-cache -no-module-cache "), out)
        t |> equal(0, rc, "the {triple} compile-only child runs: {out}")
        let text = fread(dump)
        t |> success(find(text, "`{bare} 1`") >= 0, "{triple}: {bare} is in the dump")
        t |> success(row_loop_unjammed(text, stamped), "{triple}: {stamped}'s row loop carries unroll_and_jam.disable")
        t |> success(!row_loop_unjammed(text, bare), "{triple}: {bare}'s row loop does not")
    }
    rmdir_rec(work)
}

[test(description = "A stamp that binds a format a kernel helper's stride ladder does not name fails the JIT compile, naming the stamp and `kq_ladder_unnamed`: the ladder's last arm stays a call, which a stamped kernel may not make.", timeout = 1200)]
def test_kq_ladder_unnamed_fails_the_stamp(t : T?) {
    if (!jit_enabled()) {
        t |> skip("a stamp exists only under the JIT")
        return
    }
    var out = ""
    let none : array<tuple<name : string; value : string>>
    let cmd = child_cmd("_ladder_unnamed_root.das", none, "", true)
    let rc = run_child(replace(cmd, " -jit ", " -jit -jit-no-cache -no-module-cache "), out)
    t |> success(rc != 0, "the compile fails: {out}")
    t |> success(find(out, "a stamped kernel makes a call:") >= 0, "the error says why: {out}")
    t |> success(find(out, "`ladder_stamp Ci calls ") >= 0 && find(out, "kq_ladder_unnamed") >= 0, "it names the stamp and the ladder's last arm: {out}")
}

