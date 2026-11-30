options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_math_gen shared public
options _function_length = 0   // kernel generator bodies are the domain shape

require dasllama/dasllama_lint public
require dasllama/dasllama_math
require dasllama/dasllama_math_aarch64_neon
require dasllama/dasllama_math_default  // the row-major tail dots of the slot walks
require dasllama/dasllama_gpu_math      // ue4m3_half_f32 - the nv4 sub-block scale's one decode
require daslib/math_bits
require dasllama/dasllama_tune  // [from_template]: the slot walks stamped per scale plane
require dasllama/dasllama_repack  // the grp<mr> repack family + kq panel unpack (pure transforms; the _gen/_bake twins below feed them numbers)
require daslib/f16_cvt  // the kq reference bodies widen the f16 (s, o) scale pairs
require daslib/enum_trait  // for (kf in type<KqFmt>) - the family census walk
require daslib/tune public  // [tune]/[tune_perm]/[tune_companion] + [llvm_code], inert without dasLLVM; PUBLIC so the auto-policy infer pass reaches app roots that require this module
require [tune_framework] public  // PUBLIC so tune_status reaches app roots that require this module; the one framework call below sits under static_if
require dasllama/dasllama_tune_scope  // nolint:STYLE029,LINT019 — an ORDER dependency, not a symbol use: the dasllama [tune_scope] must be on the AST before this module's [tune] kernels pick their perms
require dasllama/dasllama_gemm_schema
require dasllama/dasllama_convert  // widen_bf16 - the bf16w family's rounded activations widened for its tails
require daslib/jobque_boost public
require dasllama/dasllama_par
require dasllama/dasllama_env  // DASLLAMA_ALLOW_UNTUNED wires tune_suppress_mint at [init]
require math

// The GEMM family as a [tune] client (gemm_generator_plan.md part 3; promoted from the M2
// GO/NO-GO experiment): the perm grid below stamps dasllama_gemm_gen::q8q8_tile perms through
// [llvm_code], and the [tune_companion] rows stamp q8q8_layout_gen + q8q8_wbias_gen +
// q8q8_kgroup_gen + q8q8_tokstep_gen + q8q8_gemv_gen + mx4q8_gemv_gen + q8q8_family_live from
// the same entry — the eight-function stamp: the runtime repacks (Q8 AND mx4 planes) ask the
// layout companion which interleave the stamped cores read, the wbias companion how the plane
// bytes are baked (bias128), the kgroup companion how the plane groups its k-bytes (kg8 on
// smmla stamps), the tokstep companion how many tokens one tile call covers (16·nrsplit on
// amx stamps — the batch wrapper walks its space off it), the witness answers "did the family
// actually emit", the q8q8_tile_s16_gen/q8q8_gemv_s16_gen twins serve the wscale_f16 rail
// (same perm, only the scale-fold load widens binary16), and ALL the generators share one
// decline predicate, so kernels, repacks, walk shape and availability cannot desync on any
// tier. Normal runs stamp exactly one winner (manifest > the per-ISA fallback chain:
// biased busd512 on AVX512-VNNI boxes / biased busd256 on VEX-VNNI / maddubs on plain AVX2 /
// kstep2 elsewhere — each ISA's measured tune winner as the manifest-less default);
// DAS_TUNE_MODE=tune/test stamps the grid + the *_variants() registries for the harness
// (gen_parity_probe / gen_tune_probe). The K-quant kernels are their OWN four [tune]
// families (k4/k5/k6/q40q8_tile_gen + gemv/layout companions, one manifest entry per format) —
// the kq tiles measurably prefer different (mr, nrsplit) than the q8 crown (M1 2026-07-12:
// k5 tile +30% on grp4/single-unpack vs the q8 grp8/nrsplit2 stamp), and per-format layout
// companions let each format's planes take their own interleave. This module registers TWO
// backends over the SAME
// ISA-agnostic slot traversals: "arm64-gen" (priority 25, the arm64 load-select tier since
// slice C) and "x64-gen" (priority 25, witness-gated — only selectable when the stamped
// family emitted). dasllama_common requires it, so any Q8/mx4 model load on a gen-capable box
// runs the generated family. The generators live in dasllama/dasllama_gemm_gen.das (llvm-jit
// context, reached through the llvm_code_generator group).

//! The layout companion (six-function stamp): the repack interleave (mr) the stamped tile reads.
//! Reference body = the reference tile's grp4; generator declines in lockstep with the tile
//! generator, so a perm the tile can't emit keeps the grp4 reference pair on both sides.
def q8q8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

//! The wbias companion (slice H): additive bias baked into the grp<mr> plane's GROUP-row bytes —
//! 128 for bias128 vpdpbusd perms (w^0x80, −128·Σx acc-init correction), 0 otherwise. Reference
//! body = the unbiased grp4 pair, declining in lockstep so plane bytes and kernels never disagree.
def q8q8_wbias_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).wbias

//! The kgroup companion (slice J): k-bytes per row per interleave group — 8 for smmla perms
//! (row-pair × 8-k MMA operands), 4 for every vector-dot perm. Reference body = the kg4 grp4
//! pair, declining in lockstep so plane byte order and kernels never disagree.
def q8q8_kgroup_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).kgroup

//! The tokstep companion (slice I): tokens one stamped tile call covers — 16·nrsplit for amx int8
//! perms (TMUL macro is square in tile units), 32 for amx bf16, 4 for every vector perm; the batch wrapper walks
//! its (token, row-group) space off it. Reference body = the 4-token contract.
def q8q8_tokstep_gen() : int => 4

//! The tile-config companion (slice K I1): a raw-tile stamp (int8 latch=1, every bf16 perm) carries
//! no per-call ldtilecfg/tilerelease, so the batch wrapper calls this once per dispatch chunk to load
//! the stamp's static TMUL palette. Reference body — and every other stamp — is a no-op.
def q8q8_amx_cfg_gen() : void {}

//! The tile-form companion: 0 = the int8 plane and Q8 activations; N = the bf16 TMUL leg over a
//! bf16 panel of N row groups (the kq families' contract). Reference body = the plane form.
def q8q8_tileform_gen() : int => 0

def q8q8_panel_gen(wg : int8 const?; sg : float const?; mr, nb, n, ngr : int64; var dst : uint16?) : void {
    unsafe {
        for (gi in range64(ngr)) {
            var pg = dst + gi * 16l * n
            let w = wg + gi * mr * n
            let s = sg + gi * mr * nb
            for (r in range64(16l)) {
                for (k in range64(n)) {
                    let v = float(w[(k / 4l) * mr * 4l + r * 4l + (k & 3l)]) * s[(k / 32l) * mr + r]
                    pg[(k / 32l) * 512l + ((k % 32l) / 2l) * 32l + r * 2l + (k & 1l)] = bf16_bits(v)
                }
            }
        }
    }
}

def q8q8_panel_s16_gen(wg : int8 const?; sg : uint16 const?; mr, nb, n, ngr : int64; var dst : uint16?) : void {
    unsafe {
        for (gi in range64(ngr)) {
            var pg = dst + gi * 16l * n
            let w = wg + gi * mr * n
            let s = sg + gi * mr * nb
            for (r in range64(16l)) {
                for (k in range64(n)) {
                    let v = float(w[(k / 4l) * mr * 4l + r * 4l + (k & 3l)]) * f16_to_f32(uint(s[(k / 32l) * mr + r]))
                    pg[(k / 32l) * 512l + ((k % 32l) / 2l) * 32l + r * 2l + (k & 1l)] = bf16_bits(v)
                }
            }
        }
    }
}

//! The witness companion: did the stamped family actually EMIT here? true ⟺ every slot below is
//! generated code. Read at backend SELECTION time only, never [init] (the slice C rule) — a
//! declined stamp keeps x64-gen unavailable (slow NEON fallback) but arm64-gen stays available.
def q8q8_family_live() : bool => false

//! The GEMV companion (nr=1 sub-family, slice D): a rows-range core over rows [rb, re) of one
//! region, no internal dispatch, rb/re multiples of the stamped mr. Reference body = the hand
//! laneq rows walk over grp4, declining in lockstep with the tile and layout.
[hint(unsafe_range_check, noalias = wp, noalias = sp, noalias = xqp, noalias = xsp)]
def q8q8_gemv_gen(var yp : float?; wp : int8 const?; sp : float const?; xqp : int8 const?; xsp : float const?; n, rb, re : int64) : void {
    q8q8_gemv_ref(yp, wp, sp, xqp, xsp, n, rb, re)
}

//! the grp4 laneq dot over either scale plane - f32 group scales, or the binary16 ones of the wscale_f16 rail
def private q8q8_dot4(wg : int8 const?; sg : float const?; xq : int8 const?; xs : float const?; n : int64) : float4 => dot_q8q8_laneq4(wg, sg, xq, xs, n)
def private q8q8_dot4(wg : int8 const?; sg : uint16 const?; xq : int8 const?; xs : float const?; n : int64) : float4 => dot_q8q8_laneq4_f16s(wg, sg, xq, xs, n)

//! The q8 GEMV reference body over either scale plane: the hand laneq rows walk over grp4
[hint(unsafe_range_check)]
def private q8q8_gemv_ref(var yp : float?; wp : int8 const?; sp : auto(ST) const?; xqp : int8 const?; xsp : float const?; n, rb, re : int64) {
    let nb = n / 32l
    unsafe {
        for (g in range64(rb / 4l, re / 4l)) {
            let f = q8q8_dot4(wp + g * 4l * n, sp + g * 4l * nb, xqp, xsp, n)
            yp[g * 4l + 0l] = f.x
            yp[g * 4l + 1l] = f.y
            yp[g * 4l + 2l] = f.z
            yp[g * 4l + 3l] = f.w
        }
    }
}

//! The mx4 GEMV companion (slice E): the MXFP4·Q8 twin of q8q8_gemv_gen, rows [rb, re) of one
//! region off the grp<mr>-interleaved nibble/exponent planes (repack_mx4_grp — SAME mr as Q8).
//! Reference body = the hand laneq mx4 rows walk over grp4, declining in lockstep.
[hint(unsafe_range_check, noalias = wn, noalias = we, noalias = xqp, noalias = xsp)]
def mx4q8_gemv_gen(var yp : float?; wn : uint8 const?; we : uint8 const?; xqp : int8 const?; xsp : float const?; n, rb, re : int64) : void {
    let nrow = n / 2l
    let nbb = n / 32l
    var lut : int8[16]
    mxfp4_fill_lut(lut)
    unsafe {
        let lutp = addr(lut[0])
        for (g in range64(rb / 4l, re / 4l)) {
            let f = dot_mx4q8_laneq4(lutp, wn + g * 4l * nrow, we + g * 4l * nbb, xqp, xsp, n)
            yp[g * 4l + 0l] = f.x
            yp[g * 4l + 1l] = f.y
            yp[g * 4l + 2l] = f.z
            yp[g * 4l + 3l] = f.w
        }
    }
}

//! The mx4 TILE companion (mx4 batch family): 4 tokens x mr rows per call off the grp<mr>-
//! interleaved nibble/exponent planes — mx4q8_gemv_gen's batch twin, dequanting each weight
//! block-group once and reusing it across the 4 activation rows. Ignores xbsp (mx4 never biased).
[unused_argument(xbsp), hint(unsafe_range_check, noalias = wn, noalias = we, noalias = xqp, noalias = xsp, noalias = xbsp)]
def mx4q8_tile_gen(var yp : float?; wn : uint8 const?; we : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    let nb = n / 32l
    var lut : int8[16]
    mxfp4_fill_lut(lut)
    unsafe {
        let lutp = addr(lut[0])
        for (t in range64(4l)) {
            let f = dot_mx4q8_laneq4(lutp, wn, we, xqp + (t0 + t) * n, xsp + (t0 + t) * nb, n)
            let r = g * 4l
            yp[(t0 + t) * d + r + 0l] = f.x
            yp[(t0 + t) * d + r + 1l] = f.y
            yp[(t0 + t) * d + r + 2l] = f.z
            yp[(t0 + t) * d + r + 3l] = f.w
        }
    }
}

//! One row's dot off the grp<mr> K-quant planes, scalar — the kq stubs' reference body (runs
//! only when the stamp declined) and the tests' repack oracle; bit-exact vs the portable disk
//! dots. Activations are Q8_K-form: xsp per-superblock scale, xbsp per-16 quant sums.
[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#kq-subblock-planes")]
def kq_grp_row_dot(fmt : int64; kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float {
    var acc = 0.0
    let nsb = n / 256l
    let qsb = fmt == 4l ? 128l : (fmt == 5l ? 160l : 192l)
    let ssb = fmt == 6l ? 18l : 20l
    unsafe {
        for (sbi in range64(nsb)) {
            let qb = sbi * qsb * mr
            let sb = sbi * ssb * mr
            var isum = 0   // superblock-wide Σ sc·dot (k4/k5: sc·(ilo+ihi); k6: sc0·ilo + sc1·ihi)
            var bsum = 0   // superblock-wide Σ mn·Σa32 (k4/k5) / Σ sc·Σa16 (k6: the -32 offset term)
            for (blk in range64(8l)) {
                let b = sbi * 8l + blk
                var ilo = 0
                var ihi = 0
                for (j in range64(4l)) {
                    let hb = fmt == 5l ? int(kqg[qb + 128l * mr + (blk * 4l + j) * mr + r]) : 0
                    let sj = uint(2l * j)
                    for (t in range64(4l)) {
                        let nib = uint(kqg[qb + ((blk * 4l + j) * mr + r) * 4l + t])
                        var qlo = int(nib & 15u)
                        var qhi = int(nib >> 4u)
                        if (fmt == 5l) {
                            qlo |= ((hb >> int(t)) & 1) << 4
                            qhi |= ((hb >> int(4l + t)) & 1) << 4
                        } elif (fmt == 6l) {
                            let hbase = qb + 128l * mr + blk * 2l * mr * 4l
                            let h0 = uint(kqg[hbase + r * 4l + t])
                            let h1 = uint(kqg[hbase + (mr + r) * 4l + t])
                            qlo |= int(((h0 >> sj) & 3u) << 4u)
                            qhi |= int(((h1 >> sj) & 3u) << 4u)
                        }
                        ilo += qlo * int(xqp[b * 32l + j * 4l + t])
                        ihi += qhi * int(xqp[b * 32l + 16l + j * 4l + t])
                    }
                }
                if (fmt == 6l) {
                    let s0 = int(int8(ksg[sb + 2l * blk * mr + r]))
                    let s1 = int(int8(ksg[sb + (2l * blk + 1l) * mr + r]))
                    isum += s0 * ilo + s1 * ihi
                    bsum += s0 * xbsp[b * 2l] + s1 * xbsp[b * 2l + 1l]
                } else {
                    let sc = int(ksg[sb + 4l * mr + blk * mr + r])
                    let mn = int(ksg[sb + 12l * mr + blk * mr + r])
                    isum += sc * (ilo + ihi)
                    bsum += mn * (xbsp[b * 2l] + xbsp[b * 2l + 1l])
                }
            }
            if (fmt == 6l) {
                let dk6 = f16_to_f32(uint(ksg[sb + 16l * mr + 2l * r]) | (uint(ksg[sb + 16l * mr + 2l * r + 1l]) << 8u))
                acc += float(isum - 32 * bsum) * (dk6 * xsp[sbi])
            } else {
                let dd = f16_to_f32(uint(ksg[sb + 2l * r]) | (uint(ksg[sb + 2l * r + 1l]) << 8u))
                let dm = f16_to_f32(uint(ksg[sb + 2l * mr + 2l * r]) | (uint(ksg[sb + 2l * mr + 2l * r + 1l]) << 8u))
                let d8 = xsp[sbi]
                acc += float(isum) * (dd * d8)
                acc -= float(bsum) * (dm * d8)
            }
        }
    }
    return acc
}

//! The per-format K-quant layout companions: plane interleave (mr) each format's stamped kernels
//! read. Each format tunes separately and takes its own winner's mr — k5/k6 tiles prefer grp4
//! while q8 crowns grp8 (M1, 2026-07-12). Reference bodies = grp4, declining in lockstep.
def k4q8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def k5q8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def k6q8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def q40q8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def nv4q8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

//! The kq families' amx companions (the amx_bf16 leg): tileform = the operand form (0 = quant planes +
//! Q8_K; N = a bf16 panel of N groups + bf16 activations, a tile call covering amx_bf16_tile_tokens()),
//! amx_cfg = the per-chunk LDTILECFG, witness = the XTILEDATA grant.
def amx_bf16_tile_tokens() : int64 => 32l

def k4q8_tileform_gen() : int => 0

def k4q8_amx_cfg_gen() : void {}

def k4q8_witness_gen() : bool => false

def k5q8_tileform_gen() : int => 0

def k5q8_amx_cfg_gen() : void {}

def k5q8_witness_gen() : bool => false

def k6q8_tileform_gen() : int => 0

def k6q8_amx_cfg_gen() : void {}

def k6q8_witness_gen() : bool => false

def q40q8_tileform_gen() : int => 0

def q40q8_amx_cfg_gen() : void {}

def q40q8_witness_gen() : bool => false

def q40q8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(40, kqg, ksg, mr, nsb, n, ngr, dst)
}

def nv4q8_tileform_gen() : int => 0

def nv4q8_amx_cfg_gen() : void {}

def nv4q8_witness_gen() : bool => false

def nv4q8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(49, kqg, ksg, mr, nsb, n, ngr, dst)
}

def iq4xsq8_tileform_gen() : int => 0

def iq4xsq8_amx_cfg_gen() : void {}

def iq4xsq8_witness_gen() : bool => false

def iq4xsq8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(44, kqg, ksg, mr, nsb, n, ngr, dst)
}

def iq3s4q8_tileform_gen() : int => 0

def iq3s4q8_amx_cfg_gen() : void {}

def iq3s4q8_witness_gen() : bool => false

def iq3s4q8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(35, kqg, ksg, mr, nsb, n, ngr, dst)
}

def k3q8_tileform_gen() : int => 0

def k3q8_amx_cfg_gen() : void {}

def k3q8_witness_gen() : bool => false

def k3q8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(3, kqg, ksg, mr, nsb, n, ngr, dst)
}

def iq3sq8_tileform_gen() : int => 0

def iq3sq8_amx_cfg_gen() : void {}

def iq3sq8_witness_gen() : bool => false

def iq3sq8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(33, kqg, ksg, mr, nsb, n, ngr, dst)
}

def iq3xxsq8_tileform_gen() : int => 0

def iq3xxsq8_amx_cfg_gen() : void {}

def iq3xxsq8_witness_gen() : bool => false

def iq3xxsq8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(34, kqg, ksg, mr, nsb, n, ngr, dst)
}

def iq4nlq8_tileform_gen() : int => 0

def iq4nlq8_amx_cfg_gen() : void {}

def iq4nlq8_witness_gen() : bool => false

def iq4nlq8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(45, kqg, ksg, mr, nsb, n, ngr, dst)
}

def k2q8_tileform_gen() : int => 0

def k2q8_amx_cfg_gen() : void {}

def k2q8_witness_gen() : bool => false

def k2q8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(2, kqg, ksg, mr, nsb, n, ngr, dst)
}

def tq2q8_tileform_gen() : int => 0

def tq2q8_amx_cfg_gen() : void {}

def tq2q8_witness_gen() : bool => false

def tq2q8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(22, kqg, ksg, mr, nsb, n, ngr, dst)
}

def tq1q8_tileform_gen() : int => 0

def tq1q8_amx_cfg_gen() : void {}

def tq1q8_witness_gen() : bool => false

def tq1q8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(21, kqg, ksg, mr, nsb, n, ngr, dst)
}

def iq2sq8_tileform_gen() : int => 0

def iq2sq8_amx_cfg_gen() : void {}

def iq2sq8_witness_gen() : bool => false

def iq2sq8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(23, kqg, ksg, mr, nsb, n, ngr, dst)
}

def iq2xsq8_tileform_gen() : int => 0

def iq2xsq8_amx_cfg_gen() : void {}

def iq2xsq8_witness_gen() : bool => false

def iq2xsq8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(24, kqg, ksg, mr, nsb, n, ngr, dst)
}

def iq2xxsq8_tileform_gen() : int => 0

def iq2xxsq8_amx_cfg_gen() : void {}

def iq2xxsq8_witness_gen() : bool => false

def iq2xxsq8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(25, kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_tileform(_f : KqTag_q8) : int => 0
def private kq_tileform(_f : KqTag_q51) : int => 0
def private kq_tileform(_f : KqTag_iq4nl32) : int => 0
def private kq_tileform(_f : KqTag_q4032) : int => 0
def private kq_tileform(_f : KqTag_q5032) : int => 0
def private kq_tileform(_f : KqTag_mx4) : int => 0
def private kq_tileform(_f : KqTag_k4) : int => k4q8_tileform_gen()
def private kq_tileform(_f : KqTag_k5) : int => k5q8_tileform_gen()
def private kq_tileform(_f : KqTag_k6) : int => k6q8_tileform_gen()
def private kq_tileform(_f : KqTag_q40) : int => q40q8_tileform_gen()
def private kq_tileform(_f : KqTag_nv4) : int => nv4q8_tileform_gen()
def private kq_tileform(_f : KqTag_iq4xs) : int => iq4xsq8_tileform_gen()
def private kq_tileform(_f : KqTag_iq3s4) : int => iq3s4q8_tileform_gen()
def private kq_tileform(_f : KqTag_k3) : int => k3q8_tileform_gen()
def private kq_tileform(_f : KqTag_iq3s) : int => iq3sq8_tileform_gen()
def private kq_tileform(_f : KqTag_iq3xxs) : int => iq3xxsq8_tileform_gen()
def private kq_tileform(_f : KqTag_iq4nl) : int => iq4nlq8_tileform_gen()
def private kq_tileform(_f : KqTag_k2) : int => k2q8_tileform_gen()
def private kq_tileform(_f : KqTag_tq2) : int => tq2q8_tileform_gen()
def private kq_tileform(_f : KqTag_tq1) : int => tq1q8_tileform_gen()
def private kq_tileform(_f : KqTag_iq2s) : int => iq2sq8_tileform_gen()
def private kq_tileform(_f : KqTag_iq2xs) : int => iq2xsq8_tileform_gen()
def private kq_tileform(_f : KqTag_iq2xxs) : int => iq2xxsq8_tileform_gen()

//! the operand form the format's stamped tile reads: 0 = quant planes, N = a bf16 panel of N row groups
def kq_tileform_of(fmt : int) : int {   // nolint:STYLE037 - the stamp's ladder, one arm per KqFmt member
    var form = 0
    let kf = kq_fmt_of_id(fmt, "kq_tileform_of")
    kq_fmt_stamp(kf) $(F) {
        form = kq_tileform(F)
    }
    return form
}

def private kq_amx_arm(_f : KqTag_q8) {}

def private kq_amx_arm(_f : KqTag_q51) {}

def private kq_amx_arm(_f : KqTag_iq4nl32) {}

def private kq_amx_arm(_f : KqTag_q4032) {}

def private kq_amx_arm(_f : KqTag_q5032) {}

def private kq_amx_arm(_f : KqTag_mx4) {}

def private kq_amx_arm(_f : KqTag_k4) {
    k4q8_witness_gen()
    k4q8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_k5) {
    k5q8_witness_gen()
    k5q8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_k6) {
    k6q8_witness_gen()
    k6q8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_q40) {
    q40q8_witness_gen()
    q40q8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_nv4) {
    nv4q8_witness_gen()
    nv4q8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_iq4xs) {
    iq4xsq8_witness_gen()
    iq4xsq8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_iq3s4) {
    iq3s4q8_witness_gen()
    iq3s4q8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_k3) {
    k3q8_witness_gen()
    k3q8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_iq3s) {
    iq3sq8_witness_gen()
    iq3sq8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_iq3xxs) {
    iq3xxsq8_witness_gen()
    iq3xxsq8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_iq4nl) {
    iq4nlq8_witness_gen()
    iq4nlq8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_k2) {
    k2q8_witness_gen()
    k2q8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_tq2) {
    tq2q8_witness_gen()
    tq2q8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_tq1) {
    tq1q8_witness_gen()
    tq1q8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_iq2s) {
    iq2sq8_witness_gen()
    iq2sq8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_iq2xs) {
    iq2xsq8_witness_gen()
    iq2xsq8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_iq2xxs) {
    iq2xxsq8_witness_gen()
    iq2xxsq8_amx_cfg_gen()
}

//! one row of a superblock family's group in the tile stubs' reference form: the packed-plane dot for the formats `kq_reads_packed_planes` names, the byte-panel dot for the rest
def private kq_ref_row_dot(fmt : int; kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xq : int8 const?; xs : float const?; xbs : int const?; n : int64) : float {
    if (fmt == 4) {
        return kq_grp_row_dot(4l, kqg, ksg, r, mr, xq, xs, xbs, n)
    } elif (fmt == 40) {
        return q40_grp_row_dot(kqg, ksg, r, mr, xq, xs, xbs, n)
    } elif (fmt == 49) {
        return nv4_grp_row_dot(kqg, ksg, r, mr, xq, xs, xbs, n)
    } elif (fmt == 44) {
        return iq4xs_grp_row_dot(kqg, ksg, r, mr, xq, xs, xbs, n)
    } elif (fmt == 35) {
        return iq3s4_grp_row_dot(kqg, ksg, r, mr, xq, xs, xbs, n)
    } elif (fmt == 3) {
        return k3_grp_row_dot(kqg, ksg, r, mr, xq, xs, xbs, n)
    } elif (fmt == 45) {
        return iq4nl_grp_row_dot(kqg, ksg, r, mr, xq, xs, xbs, n)
    } elif (fmt == 2) {
        return k2_grp_row_dot(kqg, ksg, r, mr, xq, xs, xbs, n)
    } elif (fmt == 22) {
        return tq2_grp_row_dot(kqg, ksg, r, mr, xq, xs, xbs, n)
    } elif (fmt == 21) {
        return tq1_grp_dot(kqg, ksg, r, mr, xq, xs, xbs, n)
    } elif (kq_is_grid1(fmt)) {
        return kq_grp_row_dot_b(24l, kqg, ksg, r, mr, xq, xs, xbs, n) * IQ1_DELTA
    }
    return kq_grp_row_dot_b(int64(fmt), kqg, ksg, r, mr, xq, xs, xbs, n)
}

def private kq_tile_ref(fmt : int; var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) {
    let mr = kq_layout_of(fmt)
    unsafe {
        for (t in range64(4l)) {
            for (r in range64(mr)) {
                yp[(t0 + t) * d + g * mr + r] = kq_ref_row_dot(fmt, kqg, ksg, r, mr, xqp + (t0 + t) * n, xsp + (t0 + t) * (n / 256l), xbsp + (t0 + t) * (n / 16l), n)
            }
        }
    }
}

//! the tile4 stubs read the packed group, or the byte-expanded group where the family's tile reads a byte panel (kq_reads_packed_planes)
def k4q8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(4, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def k5q8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(5, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def k6q8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(6, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def q40q8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(40, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def nv4q8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(49, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def iq4xsq8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(44, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def iq3s4q8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(35, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def k3q8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(3, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def iq3sq8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(33, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def iq3xxsq8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(34, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def iq4nlq8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(45, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def k2q8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(2, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def tq2q8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(22, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def tq1q8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(21, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def iq2sq8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(23, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def iq2xsq8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(24, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def iq2xxsq8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(25, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def k4q8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(4, kqg, ksg, mr, nsb, n, ngr, dst)
}

def k5q8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(5, kqg, ksg, mr, nsb, n, ngr, dst)
}

def k6q8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(6, kqg, ksg, mr, nsb, n, ngr, dst)
}

def iq4xsq8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def iq3s4q8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def k3q8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def iq3sq8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def iq3xxsq8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def iq4nlq8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def k2q8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def tq2q8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def tq1q8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def iq2sq8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def iq2xsq8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def iq2xxsq8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

// the KernelBackend.kq_layout slot form of kq_layout_of (registered on both gen backends)
def private kq_layout_fmt_gen(fmt : int) : int => int(kq_layout_of(fmt))

//! The stamped plane interleave for a runtime-dispatched format (the fmt-branched wrappers
//! below take fmt as a value).
def kq_layout_of(fmt : int) : int64 {
    if (fmt == 13) {
        return int64(iq1sq8_layout_gen())
    }
    if (fmt == 16) {
        return int64(iq1mq8_layout_gen())
    }
    if (fmt == 4) {
        return int64(k4q8_layout_gen())
    }
    if (fmt == 5) {
        return int64(k5q8_layout_gen())
    }
    if (fmt == 40) {
        return int64(q40q8_layout_gen())
    }
    if (fmt == 49) {
        return int64(nv4q8_layout_gen())
    }
    if (fmt == 44) {
        return int64(iq4xsq8_layout_gen())
    }
    if (fmt == 35) {
        return int64(iq3s4q8_layout_gen())
    }
    if (fmt == 3) {
        return int64(k3q8_layout_gen())
    }
    if (fmt == 33) {
        return int64(iq3sq8_layout_gen())
    }
    if (fmt == 34) {
        return int64(iq3xxsq8_layout_gen())
    }
    if (fmt == 45) {
        return int64(iq4nlq8_layout_gen())
    }
    if (fmt == 2) {
        return int64(k2q8_layout_gen())
    }
    if (fmt == 22) {
        return int64(tq2q8_layout_gen())
    }
    if (fmt == 21) {
        return int64(tq1q8_layout_gen())
    }
    if (fmt == 23) {
        return int64(iq2sq8_layout_gen())
    }
    if (fmt == 24) {
        return int64(iq2xsq8_layout_gen())
    }
    if (fmt == 25) {
        return int64(iq2xxsq8_layout_gen())
    }
    return int64(k6q8_layout_gen())
}

//! The stamped witness of a runtime-dispatched format: true where the family's generators emitted
//! on this target, false where its stubs declined and the reference bodies run (kq_layout_of's twin).
def kq_witness_of(fmt : int) : bool {
    if (fmt == 4) return k4q8_witness_gen()
    if (fmt == 5) return k5q8_witness_gen()
    if (fmt == 6) return k6q8_witness_gen()
    if (fmt == 40) return q40q8_witness_gen()
    if (fmt == 49) return nv4q8_witness_gen()
    if (fmt == 44) return iq4xsq8_witness_gen()
    if (fmt == 35) return iq3s4q8_witness_gen()
    if (fmt == 3) return k3q8_witness_gen()
    if (fmt == 33) return iq3sq8_witness_gen()
    if (fmt == 34) return iq3xxsq8_witness_gen()
    if (fmt == 45) return iq4nlq8_witness_gen()
    if (fmt == 2) return k2q8_witness_gen()
    if (fmt == 22) return tq2q8_witness_gen()
    if (fmt == 21) return tq1q8_witness_gen()
    if (fmt == 23) return iq2sq8_witness_gen()
    if (fmt == 24) return iq2xsq8_witness_gen()
    if (fmt == 25) return iq2xxsq8_witness_gen()
    if (fmt == 13) return iq1sq8_witness_gen()
    if (fmt == 16) return iq1mq8_witness_gen()
    return false
}

//! One row's dot off the grp<mr> q40 planes, scalar — the q40 stubs' reference body and the
//! tests' repack oracle (kq_grp_row_dot's q40 sibling; quant plane IS the k4 tiling, only the
//! scale plane differs). Same float fold order as the q40 dot_kq.
def q40_grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float {
    var acc = 0.0
    let nsb = n / 256l
    unsafe {
        for (sbi in range64(nsb)) {
            let qb = sbi * 128l * mr
            let sb = sbi * 16l * mr
            var facc = 0.0
            for (blk in range64(8l)) {
                let b = sbi * 8l + blk
                var ilo = 0
                var ihi = 0
                for (j in range64(4l)) {
                    for (t in range64(4l)) {
                        let nib = uint(kqg[qb + ((blk * 4l + j) * mr + r) * 4l + t])
                        ilo += int(nib & 15u) * int(xqp[b * 32l + j * 4l + t])
                        ihi += int(nib >> 4u) * int(xqp[b * 32l + 16l + j * 4l + t])
                    }
                }
                let isub = ilo + ihi - 8 * (xbsp[b * 2l] + xbsp[b * 2l + 1l])
                let d = f16_to_f32(uint(ksg[sb + blk * 2l * mr + 2l * r]) | (uint(ksg[sb + blk * 2l * mr + 2l * r + 1l]) << 8u))
                facc += float(isub) * d
            }
            acc += facc * xsp[sbi]
        }
    }
    return acc
}

//! the nv4 stubs' reference body and the tests' repack oracle, in the nv4 dot_kq's float fold order
[unused_argument(xbsp)]
def nv4_grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float {
    let lut = mx4_lut()
    var acc = 0.0
    let nsb = n / 256l
    unsafe {
        for (sbi in range64(nsb)) {
            let qb = sbi * 128l * mr
            let sb = sbi * 16l * mr
            var facc = 0.0
            for (blk in range64(8l)) {
                let b = sbi * 8l + blk
                var ilo = 0
                var ihi = 0
                for (j in range64(4l)) {
                    for (t in range64(4l)) {
                        let nib = int(kqg[qb + ((blk * 4l + j) * mr + r) * 4l + t])
                        ilo += int(lut[nib & 15]) * int(xqp[b * 32l + j * 4l + t])
                        ihi += int(lut[nib >> 4]) * int(xqp[b * 32l + 16l + j * 4l + t])
                    }
                }
                let so = sb + blk * 2l * mr + 2l * r
                facc += float(ilo) * ue4m3_half_f32(uint(ksg[so])) + float(ihi) * ue4m3_half_f32(uint(ksg[so + 1l]))
            }
            acc += facc * xsp[sbi]
        }
    }
    return acc
}

//! One row's dot off the grp<mr> iq4xs planes, scalar — the iq4xs stubs' reference body and the
//! repack oracle: per 32-block idot = sum IQ4NL_LUT[q] * x, folded sum sc·idot over the
//! superblock (sc = the row's signed int8 sub-scale), then * (d * xs). No bsum term.
[unused_argument(xbsp)]
def iq4xs_grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float => lut_grp_row_dot(kqg, ksg, r, mr, xqp, xsp, n, iq4nl_lut())

//! iq3s4's grp row dot: iq4xs's walk over the iq3s4 codebook - the iq3s4 stubs' reference body and the tests' repack oracle.
[unused_argument(xbsp)]
def iq3s4_grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float => lut_grp_row_dot(kqg, ksg, r, mr, xqp, xsp, n, iq3s4_lut())

//! The LUT-plane grp row dot iq4xs and iq3s4 share: per 32-block idot = sum lut[q] * x (exact int), folded
//! as sum sc_blk * idot_blk over the superblock, then * (d * xs); no bsum term.
def private lut_grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; n : int64; lut : int8[16]) : float {
    var acc = 0.0
    let nsb = n / 256l
    unsafe {
        for (sbi in range64(nsb)) {
            let qb = sbi * 128l * mr
            let sb = sbi * 20l * mr
            let d = f16_to_f32(uint(ksg[sb + 2l * r]) | (uint(ksg[sb + 2l * r + 1l]) << 8u))
            var isum = 0
            for (blk in range64(8l)) {
                let b = sbi * 8l + blk
                var idot = 0
                for (j in range64(4l)) {
                    for (t in range64(4l)) {
                        let nib = int(kqg[qb + ((blk * 4l + j) * mr + r) * 4l + t])
                        idot += int(lut[nib & 15]) * int(xqp[b * 32l + j * 4l + t])
                        idot += int(lut[nib >> 4]) * int(xqp[b * 32l + 16l + j * 4l + t])
                    }
                }
                let u = int(ksg[sb + 4l * mr + blk * mr + r])
                isum += (u < 128 ? u : u - 256) * idot
            }
            acc += float(isum) * (d * xsp[sbi])
        }
    }
    return acc
}

//! One row's dot off the grp<mr> k3 planes, scalar — the k3 stubs' reference body and the repack
//! oracle: k6's fold (per-16 signed sub-scales, the -4 offset through the activation sums) over
//! the 2-bit lane + hmask compose. Same float fold order as the k3 dot_kq.
def k3_grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float {
    var acc = 0.0
    let nsb = n / 256l
    unsafe {
        for (sbi in range64(nsb)) {
            let qb = sbi * 96l * mr
            let sb = sbi * 18l * mr
            var isum = 0
            var bsum = 0
            for (blk in range64(8l)) {
                let b = sbi * 8l + blk
                var ilo = 0
                var ihi = 0
                for (l4 in range64(8l)) {
                    for (t in range64(4l)) {
                        let q2 = (int(kqg[qb + ((blk * 2l + l4 / 4l) * mr + r) * 4l + t]) >> int((l4 % 4l) * 2l)) & 3
                        let hb = (int(kqg[qb + 64l * mr + (blk * mr + r) * 4l + t]) >> int(l4)) & 1
                        let q = q2 | (hb << 2)
                        if (l4 < 4l) {
                            ilo += q * int(xqp[b * 32l + l4 * 4l + t])
                        } else {
                            ihi += q * int(xqp[b * 32l + l4 * 4l + t])
                        }
                    }
                }
                let s0 = int(int8(ksg[sb + 2l * blk * mr + r]))
                let s1 = int(int8(ksg[sb + (2l * blk + 1l) * mr + r]))
                isum += s0 * ilo + s1 * ihi
                bsum += s0 * xbsp[b * 2l] + s1 * xbsp[b * 2l + 1l]
            }
            let dk = f16_to_f32(uint(ksg[sb + 16l * mr + 2l * r]) | (uint(ksg[sb + 16l * mr + 2l * r + 1l]) << 8u))
            acc += float(isum - 4 * bsum) * (dk * xsp[sbi])
        }
    }
    return acc
}

//! One row's dot off the grp<mr> iq3s planes, scalar — the iq3s stubs' reference body and the
//! repack oracle: the 26-column layout's per-block grid gather + sign flip, sub-scale (1 + 2s)
//! per block, no activation-sum term. Same integer regroup and float fold as the iq3s dot_kq.
[unused_argument(xbsp)]
def iq3s_grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float {
    var acc = 0.0
    let nsb = n / 256l
    let grid = iq3s_grid()
    unsafe {
        for (sbi in range64(nsb)) {
            let qb = sbi * 104l * mr
            let sb = sbi * 20l * mr
            var isum = 0
            for (blk in range64(8l)) {
                let hp = 64l + blk
                let qh = int(kqg[qb + ((hp / 4l) * mr + r) * 4l + hp % 4l])
                var ib = 0
                for (l in range64(4l)) {
                    let sp = 72l + blk * 4l + l
                    let sgn = int(kqg[qb + ((sp / 4l) * mr + r) * 4l + sp % 4l])
                    let q1p = blk * 8l + 2l * l
                    let q2p = q1p + 1l
                    let g1 = grid[int(kqg[qb + ((q1p / 4l) * mr + r) * 4l + q1p % 4l]) | ((qh << int(8l - 2l * l)) & 256)]
                    let g2 = grid[int(kqg[qb + ((q2p / 4l) * mr + r) * 4l + q2p % 4l]) | ((qh << int(7l - 2l * l)) & 256)]
                    ib += grid_octet_dot(g1, g2, sgn, xqp, (sbi * 8l + blk) * 32l + l * 8l)
                }
                isum += int(int8(ksg[sb + 4l * mr + blk * mr + r])) * ib
            }
            let dk = f16_to_f32(uint(ksg[sb + 2l * r]) | (uint(ksg[sb + 2l * r + 1l]) << 8u))
            acc += float(isum) * (dk * xsp[sbi])
        }
    }
    return acc
}

//! The grp row dot family, one overload per superblock format: one row's scalar dot off the format's grp<mr> planes -
//! the GEMV reference bodies', the tuner gate's and the harness runners' one row dot.
def grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; _f : KqTag_k4) : float => kq_grp_row_dot(4l, kqg, ksg, r, mr, xqp, xsp, xbsp, n)
def grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; _f : KqTag_k5) : float => kq_grp_row_dot(5l, kqg, ksg, r, mr, xqp, xsp, xbsp, n)
def grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; _f : KqTag_k6) : float => kq_grp_row_dot(6l, kqg, ksg, r, mr, xqp, xsp, xbsp, n)
def grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; _f : KqTag_q40) : float => q40_grp_row_dot(kqg, ksg, r, mr, xqp, xsp, xbsp, n)
def grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; _f : KqTag_nv4) : float => nv4_grp_row_dot(kqg, ksg, r, mr, xqp, xsp, xbsp, n)
def grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; _f : KqTag_iq4xs) : float => iq4xs_grp_row_dot(kqg, ksg, r, mr, xqp, xsp, xbsp, n)
def grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; _f : KqTag_iq3s4) : float => iq3s4_grp_row_dot(kqg, ksg, r, mr, xqp, xsp, xbsp, n)
def grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; _f : KqTag_k3) : float => k3_grp_row_dot(kqg, ksg, r, mr, xqp, xsp, xbsp, n)
def grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; _f : KqTag_iq3s) : float => iq3s_grp_row_dot(kqg, ksg, r, mr, xqp, xsp, xbsp, n)
def grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; _f : KqTag_iq3xxs) : float => iq3xxs_grp_row_dot(kqg, ksg, r, mr, xqp, xsp, xbsp, n)
def grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; _f : KqTag_iq4nl) : float => iq4nl_grp_row_dot(kqg, ksg, r, mr, xqp, xsp, xbsp, n)
def grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; _f : KqTag_k2) : float => k2_grp_row_dot(kqg, ksg, r, mr, xqp, xsp, xbsp, n)
def grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; _f : KqTag_tq2) : float => tq2_grp_row_dot(kqg, ksg, r, mr, xqp, xsp, xbsp, n)
def grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; _f : KqTag_tq1) : float => tq1_grp_dot(kqg, ksg, r, mr, xqp, xsp, xbsp, n)
def grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; _f : KqTag_iq2s) : float => iq2s_grp_row_dot(kqg, ksg, r, mr, xqp, xsp, xbsp, n)
def grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; _f : KqTag_iq2xs) : float => iq2xs_grp_row_dot(kqg, ksg, r, mr, xqp, xsp, xbsp, n)
def grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; _f : KqTag_iq2xxs) : float => iq2xxs_grp_row_dot(kqg, ksg, r, mr, xqp, xsp, xbsp, n)

//! the 1-bit members' group row r: each superblock decoded to a one-row panel, then the tile reference's panel dot
def grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; f : KqTag_iq1s) : float => grid1_grp_row_dot(kqg, ksg, r, mr, xqp, xsp, xbsp, n, KqFmt.iq1s, f)
def grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; f : KqTag_iq1m) : float => grid1_grp_row_dot(kqg, ksg, r, mr, xqp, xsp, xbsp, n, KqFmt.iq1m, f)

def private grid1_grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; fmt : KqFmt; f : auto(TT)) : float {
    let qsb = kq_qsb(fmt)
    let ssb = kq_ssb(fmt)
    let nsb = n / KQ_SB_ELEMS
    var panel : uint8[int(KQ_SB_ELEMS + IQ2XS_SSB)]
    var acc = 0.0
    unsafe {
        for (sbi in range64(nsb)) {
            unpack_grid1_panel(kqg + (r * nsb + sbi) * qsb, ksg + (r * nsb + sbi) * ssb, addr(panel[0]), 1l, 1l, qsb, ssb, f)
            acc += kq_grp_row_dot_b(24l, addr(panel[0]), addr(panel[KQ_SB_ELEMS]), 0l, 1l, xqp + sbi * KQ_SB_ELEMS, xsp + sbi, xbsp + sbi * (KQ_SB_ELEMS / Q8K_SUM_ELEMS), KQ_SB_ELEMS)
        }
    }
    return acc * IQ1_DELTA
}

//! The superblock GEMV reference body: rows [rb, re) of one plane-region pair off the format's grp<mr> planes (`qsb` / `ssb`
//! bytes a superblock), each row the format's grp row dot.
[hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def private kq_gemv_ref(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re, mr, qsb, ssb : int64; f : auto(TT)) {
    let nsb = n / 256l
    unsafe {
        for (i in range64(rb, re)) {
            let g = i / mr
            yp[i] = grp_row_dot(kqp + g * mr * nsb * qsb, ksp + g * mr * nsb * ssb, i % mr, mr, xqp, xsp, xbsp, n, f)
        }
    }
}

//! The K-quant GEMV kernels (kq stage 4): rows [rb, re) of one plane-region pair off the grp<mr>
//! kq planes (each format's OWN layout companion). Reference bodies = kq_gemv_ref,
//! declining in lockstep. Not `private`: they ARE the kq_rows_* slots.
[hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k4q8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(k4q8_layout_gen()), K4_QSB, K4_SSB, KqTag_k4())
}

[hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k5q8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(k5q8_layout_gen()), K5_QSB, K5_SSB, KqTag_k5())
}

[hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k6q8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(k6q8_layout_gen()), K6_QSB, K6_SSB, KqTag_k6())
}

[hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q40q8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(q40q8_layout_gen()), Q40_QSB, Q40_SSB, KqTag_q40())
}

// The kq tune grids (one [tune] family per format): kstep pinned 1, ONE seat per ISA tier —
// mr4/nrsplit clones pruned (no box ever crowned one outside noise; the race exists only where
// an ISA unlock changes the kernel). bias128/smmla/amx rows absent — kq planes are natively unsigned.

//! The K-quant TILE kernels (kq batch family): 4 tokens x mr rows per call — kqg is the group's
//! QUANT panel (k4 the packed grp<mr> plane; k5/k6 a BYTE-EXPANDED scratch unpacked once per
//! (group, token-block)). One call is bit-exact vs 4 per-token GEMVs over the same weights.
[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 1, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "k4q8_gemv_gen", gen = "dasllama_gemm_gen::k4_gemv"),
 tune_companion(fn = "k4q8_layout_gen", gen = "dasllama_gemm_gen::q8q8_layout"),
 tune_companion(fn = "k4q8_tileform_gen", gen = "dasllama_gemm_gen::kq_tileform"),
 tune_companion(fn = "k4q8_amx_cfg_gen", gen = "dasllama_gemm_gen::kq_amx_cfg"),
 tune_companion(fn = "k4q8_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune_companion(fn = "k4q8_panel_gen", gen = "dasllama_gemm_gen::k4_panel"),
 tune_companion(fn = "k4q8_tile4_gen", gen = "dasllama_gemm_gen::k4_tile4"),
 tune(gen = "dasllama_gemm_gen::k4_tile",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k4q8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(4, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 1, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "k5q8_gemv_gen", gen = "dasllama_gemm_gen::k5_gemv"),
 tune_companion(fn = "k5q8_layout_gen", gen = "dasllama_gemm_gen::q8q8_layout"),
 tune_companion(fn = "k5q8_tileform_gen", gen = "dasllama_gemm_gen::kq_tileform"),
 tune_companion(fn = "k5q8_amx_cfg_gen", gen = "dasllama_gemm_gen::kq_amx_cfg"),
 tune_companion(fn = "k5q8_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune_companion(fn = "k5q8_panel_gen", gen = "dasllama_gemm_gen::k5_panel"),
 tune_companion(fn = "k5q8_tile4_gen", gen = "dasllama_gemm_gen::k5_tile4"),
 tune(gen = "dasllama_gemm_gen::k5_tile",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k5q8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(5, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 1, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "k6q8_gemv_gen", gen = "dasllama_gemm_gen::k6_gemv"),
 tune_companion(fn = "k6q8_layout_gen", gen = "dasllama_gemm_gen::q8q8_layout"),
 tune_companion(fn = "k6q8_tileform_gen", gen = "dasllama_gemm_gen::kq_tileform"),
 tune_companion(fn = "k6q8_amx_cfg_gen", gen = "dasllama_gemm_gen::kq_amx_cfg"),
 tune_companion(fn = "k6q8_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune_companion(fn = "k6q8_panel_gen", gen = "dasllama_gemm_gen::k6_panel"),
 tune_companion(fn = "k6q8_tile4_gen", gen = "dasllama_gemm_gen::k6_tile4"),
 tune(gen = "dasllama_gemm_gen::k6_tile",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k6q8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(6, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 1, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "q40q8_gemv_gen", gen = "dasllama_gemm_gen::q40_gemv"),
 tune_companion(fn = "q40q8_layout_gen", gen = "dasllama_gemm_gen::q8q8_layout"),
 tune_companion(fn = "q40q8_tileform_gen", gen = "dasllama_gemm_gen::kq_tileform"),
 tune_companion(fn = "q40q8_amx_cfg_gen", gen = "dasllama_gemm_gen::kq_amx_cfg"),
 tune_companion(fn = "q40q8_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune_companion(fn = "q40q8_panel_gen", gen = "dasllama_gemm_gen::q40_panel"),
 tune_companion(fn = "q40q8_tile4_gen", gen = "dasllama_gemm_gen::q40_tile4"),
 tune(gen = "dasllama_gemm_gen::q40_tile",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q40q8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(40, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def nv4q8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(nv4q8_layout_gen()), NV4_QSB, NV4_SSB, KqTag_nv4())
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 1, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "nv4q8_gemv_gen", gen = "dasllama_gemm_gen::nv4_gemv"),
 tune_companion(fn = "nv4q8_layout_gen", gen = "dasllama_gemm_gen::q8q8_layout"),
 tune_companion(fn = "nv4q8_tileform_gen", gen = "dasllama_gemm_gen::kq_tileform"),
 tune_companion(fn = "nv4q8_amx_cfg_gen", gen = "dasllama_gemm_gen::kq_amx_cfg"),
 tune_companion(fn = "nv4q8_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune_companion(fn = "nv4q8_panel_gen", gen = "dasllama_gemm_gen::nv4_panel"),
 tune_companion(fn = "nv4q8_tile4_gen", gen = "dasllama_gemm_gen::nv4_tile4"),
 tune(gen = "dasllama_gemm_gen::nv4_tile",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def nv4q8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(49, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq4xsq8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(iq4xsq8_layout_gen()), IQ4XS_QSB, IQ4XS_SSB, KqTag_iq4xs())
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "iq4xsq8_gemv_gen", gen = "dasllama_gemm_gen::iq4xs_gemv"),
 tune_companion(fn = "iq4xsq8_layout_gen", gen = "dasllama_gemm_gen::q8q8_layout"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 1, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "iq4xsq8_tileform_gen", gen = "dasllama_gemm_gen::kq_tileform"),
 tune_companion(fn = "iq4xsq8_amx_cfg_gen", gen = "dasllama_gemm_gen::kq_amx_cfg"),
 tune_companion(fn = "iq4xsq8_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune_companion(fn = "iq4xsq8_panel_gen", gen = "dasllama_gemm_gen::iq4xs_panel"),
 tune_companion(fn = "iq4xsq8_tile4_gen", gen = "dasllama_gemm_gen::iq4xs_tile4"),
 tune(gen = "dasllama_gemm_gen::iq4xs_tile",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq4xsq8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(44, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq3s4q8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(iq3s4q8_layout_gen()), IQ4XS_QSB, IQ4XS_SSB, KqTag_iq3s4())
}

//! iq3s4's tile: iq4xs's grid over the iq3s4 codebook (the served form of an IQ3_S expert stack on the CPU rail).
[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "iq3s4q8_gemv_gen", gen = "dasllama_gemm_gen::iq3s4_gemv"),
 tune_companion(fn = "iq3s4q8_layout_gen", gen = "dasllama_gemm_gen::q8q8_layout"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 1, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "iq3s4q8_tileform_gen", gen = "dasllama_gemm_gen::kq_tileform"),
 tune_companion(fn = "iq3s4q8_amx_cfg_gen", gen = "dasllama_gemm_gen::kq_amx_cfg"),
 tune_companion(fn = "iq3s4q8_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune_companion(fn = "iq3s4q8_panel_gen", gen = "dasllama_gemm_gen::iq3s4_panel"),
 tune_companion(fn = "iq3s4q8_tile4_gen", gen = "dasllama_gemm_gen::iq3s4_tile4"),
 tune(gen = "dasllama_gemm_gen::iq3s4_tile",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq3s4q8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(35, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k3q8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(k3q8_layout_gen()), K3_QSB, K3_SSB, KqTag_k3())
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "k3q8_gemv_gen", gen = "dasllama_gemm_gen::k3_gemv"),
 tune_companion(fn = "k3q8_layout_gen", gen = "dasllama_gemm_gen::q8q8_layout"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 1, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "k3q8_tileform_gen", gen = "dasllama_gemm_gen::kq_tileform"),
 tune_companion(fn = "k3q8_amx_cfg_gen", gen = "dasllama_gemm_gen::kq_amx_cfg"),
 tune_companion(fn = "k3q8_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune_companion(fn = "k3q8_panel_gen", gen = "dasllama_gemm_gen::k3_panel"),
 tune_companion(fn = "k3q8_tile4_gen", gen = "dasllama_gemm_gen::k3_tile4"),
 tune(gen = "dasllama_gemm_gen::k3_tile",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k3q8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(3, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq3sq8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(iq3sq8_layout_gen()), IQ3S_QSB, IQ3S_SSB, KqTag_iq3s())
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, grid = "vbmi", requires = "avx512vnni,avx512bw,avx512vbmi"),
 tune_companion(fn = "iq3sq8_gemv_gen", gen = "dasllama_gemm_gen::iq3s_gemv"),
 tune_companion(fn = "iq3sq8_layout_gen", gen = "dasllama_gemm_gen::q8q8_layout"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 1, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "iq3sq8_tileform_gen", gen = "dasllama_gemm_gen::kq_tileform"),
 tune_companion(fn = "iq3sq8_amx_cfg_gen", gen = "dasllama_gemm_gen::kq_amx_cfg"),
 tune_companion(fn = "iq3sq8_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune_companion(fn = "iq3sq8_panel_gen", gen = "dasllama_gemm_gen::iq3s_panel"),
 tune_companion(fn = "iq3sq8_tile4_gen", gen = "dasllama_gemm_gen::iq3s_tile4"),
 tune(gen = "dasllama_gemm_gen::iq3s_tile",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq3sq8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(33, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

//! One row's dot off the grp<mr> iq3xxs planes, scalar — the iq3xxs stubs' reference body and
//! the tile oracle. d_halved x (2ls + 1) per block, signs off the aux 7-bit ksigns indices,
//! no activation-sum term. Same integer regroup and float fold as the iq3xxs dot_kq.
[unused_argument(xbsp), hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq3xxs_grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float {
    var acc = 0.0
    let nsb = n / 256l
    let grid = iq3xxs_grid()
    let signs = ksigns_iq2xs()
    unsafe {
        for (sbi in range64(nsb)) {
            let qb = sbi * 96l * mr
            let sb = sbi * 20l * mr
            var isum = 0
            for (blk in range64(8l)) {
                var aux = 0u
                for (t in range64(4l)) {
                    let ap = 64l + blk * 4l + t
                    aux |= uint(kqg[qb + ((ap / 4l) * mr + r) * 4l + ap % 4l]) << uint(8l * t)
                }
                var ib = 0
                for (l in range64(4l)) {
                    let sgn = int(signs[int((aux >> uint(7l * l)) & 127u)])
                    let q1p = blk * 8l + 2l * l
                    let q2p = q1p + 1l
                    let g1 = grid[int(kqg[qb + ((q1p / 4l) * mr + r) * 4l + q1p % 4l])]
                    let g2 = grid[int(kqg[qb + ((q2p / 4l) * mr + r) * 4l + q2p % 4l])]
                    ib += grid_octet_dot(g1, g2, sgn, xqp, (sbi * 8l + blk) * 32l + l * 8l)
                }
                isum += int(int8(ksg[sb + 4l * mr + blk * mr + r])) * ib
            }
            let dk = f16_to_f32(uint(ksg[sb + 2l * r]) | (uint(ksg[sb + 2l * r + 1l]) << 8u))
            acc += float(isum) * (dk * xsp[sbi])
        }
    }
    return acc
}

[hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq3xxsq8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(iq3xxsq8_layout_gen()), IQ3XXS_QSB, IQ3XXS_SSB, KqTag_iq3xxs())
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, grid = "vbmi", requires = "avx512vnni,avx512bw,avx512vbmi"),
 tune_companion(fn = "iq3xxsq8_gemv_gen", gen = "dasllama_gemm_gen::iq3xxs_gemv"),
 tune_companion(fn = "iq3xxsq8_layout_gen", gen = "dasllama_gemm_gen::q8q8_layout"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 1, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "iq3xxsq8_tileform_gen", gen = "dasllama_gemm_gen::kq_tileform"),
 tune_companion(fn = "iq3xxsq8_amx_cfg_gen", gen = "dasllama_gemm_gen::kq_amx_cfg"),
 tune_companion(fn = "iq3xxsq8_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune_companion(fn = "iq3xxsq8_panel_gen", gen = "dasllama_gemm_gen::iq3xxs_panel"),
 tune_companion(fn = "iq3xxsq8_tile4_gen", gen = "dasllama_gemm_gen::iq3xxs_tile4"),
 tune(gen = "dasllama_gemm_gen::iq3xxs_tile",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq3xxsq8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(34, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

//! One row's dot off the grp<mr> iq4nl planes, scalar - q40's walk with the codebook and no
//! bsum term (the LUT values carry no offset). The iq4nl stubs' reference body and tile oracle.
[unused_argument(xbsp), hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq4nl_grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float {
    var acc = 0.0
    let nsb = n / 256l
    let lut = iq4nl_lut()
    unsafe {
        for (sbi in range64(nsb)) {
            let qb = sbi * 128l * mr
            let sb = sbi * 16l * mr
            var facc = 0.0
            for (blk in range64(8l)) {
                let b = sbi * 8l + blk
                var idot = 0
                for (j in range64(4l)) {
                    for (t in range64(4l)) {
                        let nib = uint(kqg[qb + ((blk * 4l + j) * mr + r) * 4l + t])
                        idot += int(lut[int(nib & 15u)]) * int(xqp[b * 32l + j * 4l + t])
                        idot += int(lut[int(nib >> 4u)]) * int(xqp[b * 32l + 16l + j * 4l + t])
                    }
                }
                let d = f16_to_f32(uint(ksg[sb + blk * 2l * mr + 2l * r]) | (uint(ksg[sb + blk * 2l * mr + 2l * r + 1l]) << 8u))
                facc += float(idot) * d
            }
            acc += facc * xsp[sbi]
        }
    }
    return acc
}

[hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq4nlq8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(iq4nlq8_layout_gen()), Q40_QSB, Q40_SSB, KqTag_iq4nl())
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "iq4nlq8_gemv_gen", gen = "dasllama_gemm_gen::iq4nl_gemv"),
 tune_companion(fn = "iq4nlq8_layout_gen", gen = "dasllama_gemm_gen::q8q8_layout"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 1, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "iq4nlq8_tileform_gen", gen = "dasllama_gemm_gen::kq_tileform"),
 tune_companion(fn = "iq4nlq8_amx_cfg_gen", gen = "dasllama_gemm_gen::kq_amx_cfg"),
 tune_companion(fn = "iq4nlq8_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune_companion(fn = "iq4nlq8_panel_gen", gen = "dasllama_gemm_gen::iq4nl_panel"),
 tune_companion(fn = "iq4nlq8_tile4_gen", gen = "dasllama_gemm_gen::iq4nl_tile4"),
 tune(gen = "dasllama_gemm_gen::iq4nl_tile",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq4nlq8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(45, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

//! One row's dot off the grp<mr> k2 planes, scalar - the k2 stubs' reference body and the
//! repack oracle: the k4/k5 fold (per-16 nibble sc/min pairs, the min term through the
//! activation sums) over the in-place 2-bit lanes. Same float fold order as the k2 dot_kq.
def k2_grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float =>
    k2l_grp_row_dot(kqg, ksg, r, mr, xqp, xsp, xbsp, n, K2_SSB, KqTag_k2())

//! One row's dot off the grp<mr> tq2 planes, scalar - the tq2 stubs' reference and the repack oracle, in the tq2 dot_kq's float order
def tq2_grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float =>
    k2l_grp_row_dot(kqg, ksg, r, mr, xqp, xsp, xbsp, n, TQ2_SSB, KqTag_tq2())

//! The 2-bit lattice's grp<mr> row dot k2 and tq2 share, over the member's `k2l_grp_*` reads and `k2l_fold`.
def private k2l_grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, ssb : int64; tag : auto(TT)) : float {
    var acc = 0.0
    let nsb = n / 256l
    unsafe {
        for (sbi in range64(nsb)) {
            let qb = sbi * 64l * mr
            let sb = sbi * ssb * mr
            var isum = 0
            var bsum = 0
            for (g in range64(16l)) {
                let scb = k2l_grp_pair(ksg, sb, g, r, mr, tag)
                let base = (g / 8l) * 8l + (g % 2l) * 4l
                let sh = int(((g % 8l) / 2l) * 2l)
                var ig = 0
                for (c4 in range64(4l)) {
                    for (t in range64(4l)) {
                        let q = (int(kqg[qb + ((base + c4) * mr + r) * 4l + t]) >> sh) & 3
                        ig += q * int(xqp[sbi * 256l + g * 16l + c4 * 4l + t])
                    }
                }
                isum += (scb & 15) * ig
                bsum += (scb >> 4) * xbsp[sbi * 16l + g]
            }
            let dmh = k2l_grp_head(ksg, sb, r, mr, tag)
            acc = k2l_fold(acc, isum, bsum, dmh.x, dmh.y, xsp[sbi], tag)
        }
    }
    return acc
}

[hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k2q8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    let mr = int64(k2q8_layout_gen())
    let nsb = n / 256l
    unsafe {
        for (i in range64(rb, re)) {
            let g = i / mr
            yp[i] = k2_grp_row_dot(kqp + g * mr * nsb * K2_QSB, ksp + g * mr * nsb * K2_SSB, i % mr, mr, xqp, xsp, xbsp, n)
        }
    }
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "k2q8_gemv_gen", gen = "dasllama_gemm_gen::k2_gemv"),
 tune_companion(fn = "k2q8_layout_gen", gen = "dasllama_gemm_gen::q8q8_layout"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 1, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "k2q8_tileform_gen", gen = "dasllama_gemm_gen::kq_tileform"),
 tune_companion(fn = "k2q8_amx_cfg_gen", gen = "dasllama_gemm_gen::kq_amx_cfg"),
 tune_companion(fn = "k2q8_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune_companion(fn = "k2q8_panel_gen", gen = "dasllama_gemm_gen::k2_panel"),
 tune_companion(fn = "k2q8_tile4_gen", gen = "dasllama_gemm_gen::k2_tile4"),
 tune(gen = "dasllama_gemm_gen::k2_tile",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k2q8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(2, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def tq2q8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(tq2q8_layout_gen()), TQ2_QSB, TQ2_SSB, KqTag_tq2())
}

//! tq2's tile: k2's grid - TQ2_0 is k2's block under sub-scale 1 and min 1, so the k2 emitter body serves it under constants
[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "tq2q8_gemv_gen", gen = "dasllama_gemm_gen::tq2_gemv"),
 tune_companion(fn = "tq2q8_layout_gen", gen = "dasllama_gemm_gen::q8q8_layout"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 1, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "tq2q8_tileform_gen", gen = "dasllama_gemm_gen::kq_tileform"),
 tune_companion(fn = "tq2q8_amx_cfg_gen", gen = "dasllama_gemm_gen::kq_amx_cfg"),
 tune_companion(fn = "tq2q8_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune_companion(fn = "tq2q8_panel_gen", gen = "dasllama_gemm_gen::tq2_panel"),
 tune_companion(fn = "tq2q8_tile4_gen", gen = "dasllama_gemm_gen::tq2_tile4"),
 tune(gen = "dasllama_gemm_gen::tq2_tile",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def tq2q8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(22, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def tq1q8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(tq1q8_layout_gen()), TQ1_QSB, TQ1_SSB, KqTag_tq1())
}

//! the tq1 tile: the tq2 grid over the tq1 columns' trits; the x64 rows race the digit extraction's three spellings (`trit`)
[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, trit = "mulhi", requires = "avx2"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, trit = "shuf", requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, trit = "mulhi", requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, trit = "shuf", requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, trit = "mulhi", requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, trit = "shuf", requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "tq1q8_gemv_gen", gen = "dasllama_gemm_gen::tq1_gemv"),
 tune_companion(fn = "tq1q8_layout_gen", gen = "dasllama_gemm_gen::q8q8_layout"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 1, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "tq1q8_tileform_gen", gen = "dasllama_gemm_gen::kq_tileform"),
 tune_companion(fn = "tq1q8_amx_cfg_gen", gen = "dasllama_gemm_gen::kq_amx_cfg"),
 tune_companion(fn = "tq1q8_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune_companion(fn = "tq1q8_panel_gen", gen = "dasllama_gemm_gen::tq1_panel"),
 tune_companion(fn = "tq1q8_tile4_gen", gen = "dasllama_gemm_gen::tq1_tile4"),
 tune(gen = "dasllama_gemm_gen::tq1_tile",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def tq1q8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(21, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

//! One row's dot off the grp<mr> iq2s planes, scalar - the iq2s stubs' reference body and the
//! repack oracle: the 18-column layout's per-block grid gather + sign flip, per-16 strips
//! (1 + 2s) on the eighth-ed d, no activation-sum term. Same fold order as the iq2s dot_kq.
[unused_argument(xbsp)]
def iq2s_grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float {
    var acc = 0.0
    let nsb = n / 256l
    let grid = iq2s_grid2()
    unsafe {
        for (sbi in range64(nsb)) {
            let qb = sbi * 72l * mr
            let sb = sbi * 20l * mr
            var isum = 0
            for (b in range64(8l)) {
                let hp = 64l + b
                let qh = int(kqg[qb + ((hp / 4l) * mr + r) * 4l + hp % 4l])
                for (l in range64(4l)) {
                    let sp = 32l + b * 4l + l
                    let sgn = int(kqg[qb + ((sp / 4l) * mr + r) * 4l + sp % 4l])
                    let ip = b * 4l + l
                    let idx = int(kqg[qb + ((ip / 4l) * mr + r) * 4l + ip % 4l]) | ((qh << int(8l - 2l * l)) & 0x300)
                    let g1 = grid[idx * 2]
                    let g2 = grid[idx * 2 + 1]
                    let ig = grid_octet_dot(g1, g2, sgn, xqp, (sbi * 8l + b) * 32l + l * 8l)
                    isum += int(ksg[sb + 4l * mr + (2l * b + l / 2l) * mr + r]) * ig
                }
            }
            let dk = f16_to_f32(uint(ksg[sb + 2l * r]) | (uint(ksg[sb + 2l * r + 1l]) << 8u))
            acc += float(isum) * (dk * xsp[sbi])
        }
    }
    return acc
}

[hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq2sq8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(iq2sq8_layout_gen()), IQ2S_QSB, IQ2S_SSB, KqTag_iq2s())
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, grid = "vbmi", requires = "avx512vnni,avx512bw,avx512vbmi"),
 tune_companion(fn = "iq2sq8_gemv_gen", gen = "dasllama_gemm_gen::iq2s_gemv"),
 tune_companion(fn = "iq2sq8_layout_gen", gen = "dasllama_gemm_gen::q8q8_layout"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 1, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "iq2sq8_tileform_gen", gen = "dasllama_gemm_gen::kq_tileform"),
 tune_companion(fn = "iq2sq8_amx_cfg_gen", gen = "dasllama_gemm_gen::kq_amx_cfg"),
 tune_companion(fn = "iq2sq8_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune_companion(fn = "iq2sq8_panel_gen", gen = "dasllama_gemm_gen::iq2s_panel"),
 tune_companion(fn = "iq2sq8_tile4_gen", gen = "dasllama_gemm_gen::iq2s_tile4"),
 tune(gen = "dasllama_gemm_gen::iq2s_tile",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq2sq8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(23, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

//! One row's dot off the grp<mr> iq2xs planes, scalar - the iq2xs stubs' reference body and
//! the repack oracle: per u16 qs word the 9-bit grid gather + ksigns sign flip, per-16 strips
//! (1 + 2s) on the eighth-ed d, no activation-sum term. Same fold order as the iq2xs dot_kq.
[unused_argument(xbsp)]
def iq2xs_grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float {
    var acc = 0.0
    let nsb = n / 256l
    let grid = iq2xs_grid2()
    let ksgn = ksigns_iq2xs()
    unsafe {
        for (sbi in range64(nsb)) {
            let qb = sbi * 64l * mr
            let sb = sbi * 20l * mr
            var isum = 0
            for (b in range64(8l)) {
                for (l in range64(4l)) {
                    let lp = (b * 4l + l) * 2l
                    let w16 = uint(kqg[qb + ((lp / 4l) * mr + r) * 4l + lp % 4l]) | (uint(kqg[qb + ((lp / 4l) * mr + r) * 4l + lp % 4l + 1l]) << 8u)
                    let sgn = int(ksgn[int(w16 >> 9u)])
                    let idx = int(w16 & 511u)
                    let g1 = grid[idx * 2]
                    let g2 = grid[idx * 2 + 1]
                    let ig = grid_octet_dot(g1, g2, sgn, xqp, (sbi * 8l + b) * 32l + l * 8l)
                    isum += int(ksg[sb + 4l * mr + (2l * b + l / 2l) * mr + r]) * ig
                }
            }
            let dk = f16_to_f32(uint(ksg[sb + 2l * r]) | (uint(ksg[sb + 2l * r + 1l]) << 8u))
            acc += float(isum) * (dk * xsp[sbi])
        }
    }
    return acc
}

[hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq2xsq8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(iq2xsq8_layout_gen()), IQ2XS_QSB, IQ2XS_SSB, KqTag_iq2xs())
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, grid = "vbmi", requires = "avx512vnni,avx512bw,avx512vbmi"),
 tune_companion(fn = "iq2xsq8_gemv_gen", gen = "dasllama_gemm_gen::iq2xs_gemv"),
 tune_companion(fn = "iq2xsq8_layout_gen", gen = "dasllama_gemm_gen::q8q8_layout"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 1, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "iq2xsq8_tileform_gen", gen = "dasllama_gemm_gen::kq_tileform"),
 tune_companion(fn = "iq2xsq8_amx_cfg_gen", gen = "dasllama_gemm_gen::kq_amx_cfg"),
 tune_companion(fn = "iq2xsq8_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune_companion(fn = "iq2xsq8_panel_gen", gen = "dasllama_gemm_gen::iq2xs_panel"),
 tune_companion(fn = "iq2xsq8_tile4_gen", gen = "dasllama_gemm_gen::iq2xs_tile4"),
 tune(gen = "dasllama_gemm_gen::iq2xs_tile",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq2xsq8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(24, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}


//! One row's dot off the grp<mr> iq2xxs planes, scalar - the iq2xxs stubs' reference body and
//! the repack oracle: column 2b carries block b's grid bytes, column 2b+1 its aux32 (ksigns +
//! per-32 scale, mirrored into the strip row). Same fold order as the iq2xxs dot_kq.
[unused_argument(xbsp)]
def iq2xxs_grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float {
    var acc = 0.0
    let nsb = n / 256l
    let grid = iq2xxs_grid2()
    let ksgn = ksigns_iq2xs()
    unsafe {
        for (sbi in range64(nsb)) {
            let qb = sbi * 64l * mr
            let sb = sbi * 20l * mr
            var isum = 0
            for (b in range64(8l)) {
                let ac = (2l * b + 1l) * mr + r
                let aux = uint(kqg[qb + ac * 4l]) | (uint(kqg[qb + ac * 4l + 1l]) << 8u) | (uint(kqg[qb + ac * 4l + 2l]) << 16u) | (uint(kqg[qb + ac * 4l + 3l]) << 24u)
                let gc = (2l * b) * mr + r
                var ibb = 0
                for (l in range64(4l)) {
                    let sgn = int(ksgn[int((aux >> uint(7l * l)) & 127u)])
                    let idx = int(kqg[qb + gc * 4l + l])
                    let g1 = grid[idx * 2]
                    let g2 = grid[idx * 2 + 1]
                    ibb += grid_octet_dot(g1, g2, sgn, xqp, (sbi * 8l + b) * 32l + l * 8l)
                }
                isum += int(ksg[sb + 4l * mr + b * mr + r]) * ibb
            }
            let dk = f16_to_f32(uint(ksg[sb + 2l * r]) | (uint(ksg[sb + 2l * r + 1l]) << 8u))
            acc += float(isum) * (dk * xsp[sbi])
        }
    }
    return acc
}

[hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq2xxsq8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(iq2xxsq8_layout_gen()), IQ2XXS_QSB, IQ2XXS_SSB, KqTag_iq2xxs())
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, grid = "vbmi", requires = "avx512vnni,avx512bw,avx512vbmi"),
 tune_companion(fn = "iq2xxsq8_gemv_gen", gen = "dasllama_gemm_gen::iq2xxs_gemv"),
 tune_companion(fn = "iq2xxsq8_layout_gen", gen = "dasllama_gemm_gen::q8q8_layout"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 1, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "iq2xxsq8_tileform_gen", gen = "dasllama_gemm_gen::kq_tileform"),
 tune_companion(fn = "iq2xxsq8_amx_cfg_gen", gen = "dasllama_gemm_gen::kq_amx_cfg"),
 tune_companion(fn = "iq2xxsq8_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune_companion(fn = "iq2xxsq8_panel_gen", gen = "dasllama_gemm_gen::iq2xxs_panel"),
 tune_companion(fn = "iq2xxsq8_tile4_gen", gen = "dasllama_gemm_gen::iq2xxs_tile4"),
 tune(gen = "dasllama_gemm_gen::iq2xxs_tile",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq2xxsq8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(25, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

//! The f16-scale GEMV companion (wscale_f16 rail): q8q8_gemv_gen's twin over the raw binary16
//! group-scale plane. Same rows-range contract; the generated body differs only in the scale
//! fold's widen (fcvtl/vcvtph2ps). Not `private`: it IS the mm_rows_s16 slot.
[hint(unsafe_range_check, noalias = wp, noalias = sp, noalias = xqp, noalias = xsp)]
def q8q8_gemv_s16_gen(var yp : float?; wp : int8 const?; sp : uint16 const?; xqp : int8 const?; xsp : float const?; n, rb, re : int64) : void {
    q8q8_gemv_ref(yp, wp, sp, xqp, xsp, n, rb, re)
}

//! the row-major families' witness companions: the reference body reads false, a stamped perm's true
def q8q8_rm_witness_gen() : bool => false

def iq4nl32q8_rm_witness_gen() : bool => false

def q4032q8_rm_witness_gen() : bool => false

def q51q8_rm_witness_gen() : bool => false

def q5032q8_rm_witness_gen() : bool => false

def mx4q8_rm_witness_gen() : bool => false

def k4q8_rm_witness_gen() : bool => false

def k5q8_rm_witness_gen() : bool => false

def k6q8_rm_witness_gen() : bool => false

def k3q8_rm_witness_gen() : bool => false

def k2q8_rm_witness_gen() : bool => false

def tq2q8_rm_witness_gen() : bool => false

def tq1q8_rm_witness_gen() : bool => false

def q40q8_rm_witness_gen() : bool => false

def nv4q8_rm_witness_gen() : bool => false

def iq4nlq8_rm_witness_gen() : bool => false

def iq4xsq8_rm_witness_gen() : bool => false

def iq3s4q8_rm_witness_gen() : bool => false

def iq3sq8_rm_witness_gen() : bool => false

def iq3xxsq8_rm_witness_gen() : bool => false

def iq2sq8_rm_witness_gen() : bool => false

def iq2xsq8_rm_witness_gen() : bool => false

def iq2xxsq8_rm_witness_gen() : bool => false

def mlx4q8_rm_witness_gen() : bool => false

def mlx8q8_rm_witness_gen() : bool => false

def mlx4bq8_rm_witness_gen() : bool => false

def mlx8bq8_rm_witness_gen() : bool => false

def mlx6bq8_rm_witness_gen() : bool => false

//! the four-token tile of the row-major q8 kernel (the q8q8_rm_gemv_gen family's companion): token t's row at yp + t * d
[hint(unsafe_range_check, noalias = wp, noalias = sp, noalias = xqp, noalias = xsp)]
def q8q8_rm_tile4_gen(var yp : float?; wp : int8 const?; sp : uint16 const?; xqp : int8 const?; xsp : float const?; n, d : int64) : void {
    let nb = n / 32l
    for (t in range64(4l)) {
        for (r in range64(d)) {
            unsafe {
                yp[t * d + r] = dot_q8q8_f16s(wp + r * n, sp + r * nb, xqp + t * n, xsp + t * nb, n)
            }
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "q8q8_rm_tile4_gen", gen = "dasllama_gemm_gen::q8q8_rm_tile4"),
 tune_companion(fn = "q8q8_rm_witness_gen", gen = "dasllama_gemm_gen::q8q8_witness"),
 tune(gen = "dasllama_gemm_gen::q8q8_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = wp, noalias = sp, noalias = xqp, noalias = xsp)]
def q8q8_rm_gemv_gen(var yp : float?; wp : int8 const?; sp : uint16 const?; xqp : int8 const?; xsp : float const?; n, rb, re : int64) : void {
    let nb = n / 32l
    for (r in range64(rb, re)) {
        unsafe {
            yp[r] = dot_q8q8_f16s(wp + r * n, sp + r * nb, xqp, xsp, n)
        }
    }
}

//! the row-major per-32 and MXFP4 kernels over the DEVICE planes (the disk order): the 9-argument kq rows contract, the sums plane unread
[unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq4nl32q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    let nb = n / 32l
    for (t in range64(4l)) {
        for (r in range64(d)) {
            unsafe {
                yp[t * d + r] = dot_iq4nl32q8_scalar(qp + r * nb * IQ4NL32_QB, sp + r * nb * IQ4NL32_SB, xqp + t * n, xsp + t * nb, n)
            }
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "iq4nl32q8_rm_tile4_gen", gen = "dasllama_gemm_gen::iq4nl32_rm_tile4"),
 tune_companion(fn = "iq4nl32q8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::iq4nl32_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq4nl32q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    let nb = n / 32l
    for (r in range64(rb, re)) {
        unsafe {
            yp[r] = dot_iq4nl32q8_scalar(qp + r * nb * IQ4NL32_QB, sp + r * nb * IQ4NL32_SB, xqp, xsp, n)
        }
    }
}

[unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q4032q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    let nb = n / 32l
    for (t in range64(4l)) {
        for (r in range64(d)) {
            unsafe {
                yp[t * d + r] = dot_q4032q8_scalar(qp + r * nb * Q4032_QB, sp + r * nb * IQ4NL32_SB, xqp + t * n, xsp + t * nb, n)
            }
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "q4032q8_rm_tile4_gen", gen = "dasllama_gemm_gen::q4032_rm_tile4"),
 tune_companion(fn = "q4032q8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::q4032_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q4032q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    let nb = n / 32l
    for (r in range64(rb, re)) {
        unsafe {
            yp[r] = dot_q4032q8_scalar(qp + r * nb * Q4032_QB, sp + r * nb * IQ4NL32_SB, xqp, xsp, n)
        }
    }
}

[unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q51q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    let nb = n / 32l
    for (t in range64(4l)) {
        for (r in range64(d)) {
            unsafe {
                yp[t * d + r] = dot_q51q8_scalar(qp + r * nb * Q51_QPB, sp + r * nb * Q51_SPB, xqp + t * n, xsp + t * nb, n)
            }
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "q51q8_rm_tile4_gen", gen = "dasllama_gemm_gen::q51_rm_tile4"),
 tune_companion(fn = "q51q8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::q51_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q51q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    let nb = n / 32l
    for (r in range64(rb, re)) {
        unsafe {
            yp[r] = dot_q51q8_scalar(qp + r * nb * Q51_QPB, sp + r * nb * Q51_SPB, xqp, xsp, n)
        }
    }
}

[unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q5032q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    let nb = n / 32l
    for (t in range64(4l)) {
        for (r in range64(d)) {
            unsafe {
                yp[t * d + r] = dot_q5032q8_scalar(qp + r * nb * Q5032_QB, sp + r * nb * Q5032_SB, xqp + t * n, xsp + t * nb, n)
            }
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "q5032q8_rm_tile4_gen", gen = "dasllama_gemm_gen::q5032_rm_tile4"),
 tune_companion(fn = "q5032q8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::q5032_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q5032q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    let nb = n / 32l
    for (r in range64(rb, re)) {
        unsafe {
            yp[r] = dot_q5032q8_scalar(qp + r * nb * Q5032_QB, sp + r * nb * Q5032_SB, xqp, xsp, n)
        }
    }
}

[unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def mx4q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    let nb = n / 32l
    var lut = mx4_lut()
    for (t in range64(4l)) {
        for (r in range64(d)) {
            unsafe {
                yp[t * d + r] = dot_mx4q8_scalar(addr(lut[0]), qp + r * nb * MX4_QB, sp + r * nb * MX4_SB, xqp + t * n, xsp + t * nb, n)
            }
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "mx4q8_rm_tile4_gen", gen = "dasllama_gemm_gen::mx4_rm_tile4"),
 tune_companion(fn = "mx4q8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::mx4_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def mx4q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    let nb = n / 32l
    var lut = mx4_lut()
    for (r in range64(rb, re)) {
        unsafe {
            yp[r] = dot_mx4q8_scalar(addr(lut[0]), qp + r * nb * MX4_QB, sp + r * nb * MX4_SB, xqp, xsp, n)
        }
    }
}

//! the affine row-major families' reference rows over the disk-order planes (the device layout: no repack interleaves an
//! affine plane): rows [rb, re) against activation row `xqp`, a row's `dot_mlxq8_scalar`
[hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp)]
def private mlx_rm_rows_ref(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; n, rb, re : int64; f : auto(TT)) {
    let nb = n / 32l
    for (r in range64(rb, re)) {
        unsafe {
            yp[r] = dot_mlxq8_scalar(qp + r * nb * b32_qb(f), sp + r * nb * MLX_SB, xqp, xsp, n, f)
        }
    }
}

//! the affine four-token tile's reference: token t's rows at yp + t * d, each `mlx_rm_rows_ref` over activation row t
def private mlx_rm_tile4_ref(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; n, d : int64; f : auto(TT)) {
    let nb = n / 32l
    for (t in range64(4l)) {
        unsafe {
            mlx_rm_rows_ref(yp + t * d, qp, sp, xqp + t * n, xsp + t * nb, n, 0l, d, f)
        }
    }
}

[unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def mlx4q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    mlx_rm_tile4_ref(yp, qp, sp, xqp, xsp, n, d, KqTag_mlx4())
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "mlx4q8_rm_tile4_gen", gen = "dasllama_gemm_gen::mlx4_rm_tile4"),
 tune_companion(fn = "mlx4q8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::mlx4_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def mlx4q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    mlx_rm_rows_ref(yp, qp, sp, xqp, xsp, n, rb, re, KqTag_mlx4())
}

[unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def mlx8q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    mlx_rm_tile4_ref(yp, qp, sp, xqp, xsp, n, d, KqTag_mlx8())
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "mlx8q8_rm_tile4_gen", gen = "dasllama_gemm_gen::mlx8_rm_tile4"),
 tune_companion(fn = "mlx8q8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::mlx8_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def mlx8q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    mlx_rm_rows_ref(yp, qp, sp, xqp, xsp, n, rb, re, KqTag_mlx8())
}

[unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def mlx4bq8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    mlx_rm_tile4_ref(yp, qp, sp, xqp, xsp, n, d, KqTag_mlx4b())
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "mlx4bq8_rm_tile4_gen", gen = "dasllama_gemm_gen::mlx4b_rm_tile4"),
 tune_companion(fn = "mlx4bq8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::mlx4b_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def mlx4bq8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    mlx_rm_rows_ref(yp, qp, sp, xqp, xsp, n, rb, re, KqTag_mlx4b())
}

[unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def mlx8bq8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    mlx_rm_tile4_ref(yp, qp, sp, xqp, xsp, n, d, KqTag_mlx8b())
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "mlx8bq8_rm_tile4_gen", gen = "dasllama_gemm_gen::mlx8b_rm_tile4"),
 tune_companion(fn = "mlx8bq8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::mlx8b_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def mlx8bq8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    mlx_rm_rows_ref(yp, qp, sp, xqp, xsp, n, rb, re, KqTag_mlx8b())
}

[unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def mlx6bq8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    mlx_rm_tile4_ref(yp, qp, sp, xqp, xsp, n, d, KqTag_mlx6b())
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "mlx6bq8_rm_tile4_gen", gen = "dasllama_gemm_gen::mlx6b_rm_tile4"),
 tune_companion(fn = "mlx6bq8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::mlx6b_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def mlx6bq8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    mlx_rm_rows_ref(yp, qp, sp, xqp, xsp, n, rb, re, KqTag_mlx6b())
}

//! a low-bit row-major family's reference rows over the disk-order planes (no repack interleaves a group's shared d): rows
//! [rb, re) against activation row `xqp`, a row's `dot_lowbit_q8_scalar`
[hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp)]
def private lowbit_rm_rows_ref(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; n, rb, re : int64; f : auto(TT)) {
    let nb = n / KQ_B32_ELEMS
    let srow = b32_sbytes(nb, f)
    for (r in range64(rb, re)) {
        unsafe {
            yp[r] = dot_lowbit_q8_scalar(qp + r * nb * b32_qb(f), sp + r * srow, xqp, xsp, n, f)
        }
    }
}

//! ... and its four-token tile: every row against each of four activation rows
[hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp)]
def private lowbit_rm_tile4_ref(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; n, d : int64; f : auto(TT)) {
    let nb = n / KQ_B32_ELEMS
    for (t in range64(4l)) {
        unsafe {
            lowbit_rm_rows_ref(yp + t * d, qp, sp, xqp + t * n, xsp + t * nb, n, 0l, d, f)
        }
    }
}

[unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q20q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    lowbit_rm_tile4_ref(yp, qp, sp, xqp, xsp, n, d, KqTag_q20())
}

def q20q8_rm_witness_gen() : bool => false

[tune_perm(dot = "maddubs", width = 256, mr = 8, lev = "u", spread = "shift", requires = "avx2"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, lev = "u", spread = "shuf", requires = "avx2"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, lev = "s", spread = "shift", requires = "avx2"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, lev = "s", spread = "shuf", requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, lev = "u", spread = "shift", requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, lev = "u", spread = "shuf", requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, lev = "s", spread = "shift", requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, lev = "s", spread = "shuf", requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "u", spread = "shift", requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "u", spread = "shuf", requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "u", spread = "mshift", requires = "avx512vnni,avx512bw,avx512vbmi"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "s", spread = "shift", requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "s", spread = "shuf", requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "s", spread = "mshift", requires = "avx512vnni,avx512bw,avx512vbmi"),
 tune_perm(mr = 4, lev = "s", spread = "shift", requires = "neon"),
 tune_perm(mr = 4, lev = "s", spread = "shuf", requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, lev = "u", spread = "shift", accs = 1, requires = "avx2"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, lev = "u", spread = "shuf", accs = 1, requires = "avx2"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, lev = "s", spread = "shift", accs = 1, requires = "avx2"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, lev = "s", spread = "shuf", accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, lev = "u", spread = "shift", accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, lev = "u", spread = "shuf", accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, lev = "s", spread = "shift", accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, lev = "s", spread = "shuf", accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "u", spread = "shift", accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "u", spread = "shuf", accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "u", spread = "mshift", accs = 1, requires = "avx512vnni,avx512bw,avx512vbmi"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "s", spread = "shift", accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "s", spread = "shuf", accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "s", spread = "mshift", accs = 1, requires = "avx512vnni,avx512bw,avx512vbmi"),
 tune_perm(mr = 4, lev = "s", spread = "shift", accs = 1, requires = "neon"),
 tune_perm(mr = 4, lev = "s", spread = "shuf", accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, lev = "u", spread = "shift", accs = 2, requires = "avx2"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, lev = "u", spread = "shuf", accs = 2, requires = "avx2"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, lev = "s", spread = "shift", accs = 2, requires = "avx2"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, lev = "s", spread = "shuf", accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, lev = "u", spread = "shift", accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, lev = "u", spread = "shuf", accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, lev = "s", spread = "shift", accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, lev = "s", spread = "shuf", accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "u", spread = "shift", accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "u", spread = "shuf", accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "u", spread = "mshift", accs = 2, requires = "avx512vnni,avx512bw,avx512vbmi"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "s", spread = "shift", accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "s", spread = "shuf", accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "s", spread = "mshift", accs = 2, requires = "avx512vnni,avx512bw,avx512vbmi"),
 tune_perm(mr = 4, lev = "s", spread = "shift", accs = 2, requires = "neon"),
 tune_perm(mr = 4, lev = "s", spread = "shuf", accs = 2, requires = "neon"),
 tune_perm(mr = 4, lev = "s", spread = "plane", requires = "neon"),
 tune_companion(fn = "q20q8_rm_tile4_gen", gen = "dasllama_gemm_gen::q20_rm_tile4"),
 tune_companion(fn = "q20q8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::q20_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16_lev_u_spread_mshift;dot_vpdpbusd_width512_mr16_lev_u_spread_shuf;dot_vpdpbusd_width256_mr8_lev_u_spread_shuf;dot_maddubs_width256_mr8_lev_u_spread_shuf;mr4_lev_s_spread_shuf"),
 unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q20q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    lowbit_rm_rows_ref(yp, qp, sp, xqp, xsp, n, rb, re, KqTag_q20())
}

[unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q10q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    lowbit_rm_tile4_ref(yp, qp, sp, xqp, xsp, n, d, KqTag_q10())
}

def q10q8_rm_witness_gen() : bool => false

[tune_perm(dot = "maddubs", width = 256, mr = 8, lev = "u", spread = "shuf", requires = "avx2"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, lev = "s", spread = "shuf", requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, lev = "u", spread = "shuf", requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, lev = "s", spread = "shuf", requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, lev = "u", spread = "mask", requires = "avx512vnni,avx512bw,avx512vl"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, lev = "s", spread = "mask", requires = "avx512vnni,avx512bw,avx512vl"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "u", spread = "shuf", requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "s", spread = "shuf", requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "u", spread = "mask", requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "s", spread = "mask", requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, lev = "u", spread = "shuf", requires = "neon"),
 tune_perm(mr = 4, lev = "s", spread = "shuf", requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, lev = "u", spread = "shuf", accs = 1, requires = "avx2"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, lev = "s", spread = "shuf", accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, lev = "u", spread = "shuf", accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, lev = "s", spread = "shuf", accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, lev = "u", spread = "mask", accs = 1, requires = "avx512vnni,avx512bw,avx512vl"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, lev = "s", spread = "mask", accs = 1, requires = "avx512vnni,avx512bw,avx512vl"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "u", spread = "shuf", accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "s", spread = "shuf", accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "u", spread = "mask", accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "s", spread = "mask", accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, lev = "u", spread = "shuf", accs = 1, requires = "neon"),
 tune_perm(mr = 4, lev = "s", spread = "shuf", accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, lev = "u", spread = "shuf", accs = 2, requires = "avx2"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, lev = "s", spread = "shuf", accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, lev = "u", spread = "shuf", accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, lev = "s", spread = "shuf", accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, lev = "u", spread = "mask", accs = 2, requires = "avx512vnni,avx512bw,avx512vl"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, lev = "s", spread = "mask", accs = 2, requires = "avx512vnni,avx512bw,avx512vl"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "u", spread = "shuf", accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "s", spread = "shuf", accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "u", spread = "mask", accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "s", spread = "mask", accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, lev = "u", spread = "shuf", accs = 2, requires = "neon"),
 tune_perm(mr = 4, lev = "s", spread = "shuf", accs = 2, requires = "neon"),
 tune_perm(mr = 4, lev = "s", spread = "plane", requires = "neon"),
 tune_companion(fn = "q10q8_rm_tile4_gen", gen = "dasllama_gemm_gen::q10_rm_tile4"),
 tune_companion(fn = "q10q8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::q10_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16_lev_s_spread_shuf_accs1;dot_vpdpbusd_width256_mr8_lev_s_spread_shuf;dot_maddubs_width256_mr8_lev_s_spread_shuf;mr4_lev_s_spread_shuf"),
 unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q10q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    lowbit_rm_rows_ref(yp, qp, sp, xqp, xsp, n, rb, re, KqTag_q10())
}

//! the row-major K-quant kernels' reference: a row's dot over the DEVICE planes decoded a weight at a time - the k / k+16
//! nibble pairing a block (nv4: the file's k / k+8, its sub-scales the unit's last quad), the fifth and high bits off the qh bytes, the 2-bit
//! lanes off their byte fields, the decoded scale row (d, dmin, the sub-scales and mins; a codebook row's two words) - under the Q8_K activation
def private rm_kq_dev_row(f : KqFmt; q : uint8 const?; s : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n : int64) : float { // nolint:STYLE037 - one decode ladder a format family
    let qsb = kq_dev_qsb(f)
    let ssb = kq_dev_ssb(f)
    let nv4 = f == KqFmt.nv4
    let lutv = f == KqFmt.q40 ? q40_lut() : (f == KqFmt.iq3s4 ? iq3s4_lut() : (nv4 ? mx4_lut() : iq4nl_lut()))
    let lut = f == KqFmt.q40 || f == KqFmt.iq4nl || f == KqFmt.iq4xs || f == KqFmt.iq3s4 || nv4
    let two_word = f == KqFmt.iq4xs || f == KqFmt.iq3s4
    let per_block_d = f == KqFmt.q40 || f == KqFmt.iq4nl
    var acc = 0.0
    unsafe {
        for (sb in range64(n / 256l)) {
            let qp = q + sb * qsb
            let sp = s + sb * ssb
            let xp = xq + sb * 256l
            let bp = xbs + sb * 16l
            var w0 = 0u
            var w1 = 0u
            var d = 0.0
            var dmin = 0.0
            var site = 1.0
            if (nv4) {
                site = uint_bits_to_float(uint(sp[0]) | (uint(sp[1]) << 8u) | (uint(sp[2]) << 16u) | (uint(sp[3]) << 24u))
            } elif (two_word) {
                w0 = uint(sp[0]) | (uint(sp[1]) << 8u) | (uint(sp[2]) << 16u) | (uint(sp[3]) << 24u)
                w1 = uint(sp[4]) | (uint(sp[5]) << 8u) | (uint(sp[6]) << 16u) | (uint(sp[7]) << 24u)
                d = f16_to_f32(w0 & 0xFFFFu)
            } elif (f == KqFmt.k6 || f == KqFmt.k3) {
                d = f16_to_f32(uint(sp[16]) | (uint(sp[17]) << 8u))
            } elif (f == KqFmt.tq2 || f == KqFmt.tq1) {
                d = f16_to_f32(u16_le(sp, 0l))
                dmin = d
            } elif (!per_block_d) {
                d = f16_to_f32(uint(sp[0]) | (uint(sp[1]) << 8u))
                dmin = f16_to_f32(uint(sp[2]) | (uint(sp[3]) << 8u))
            }
            var isum = 0
            var bsum = 0
            var fblk = 0.0
            for (j in range64(8l)) {
                var sc_lo = 0
                var sc_hi = 0
                var mn_lo = 0
                var mn_hi = 0
                var bd = 0.0
                var bd_hi = 0.0
                if (nv4) {
                    bd = ue4m3_half_f32(uint(qp[NV4_QSB + 2l * j])) * site
                    bd_hi = ue4m3_half_f32(uint(qp[NV4_QSB + 2l * j + 1l])) * site
                } elif (f == KqFmt.k4 || f == KqFmt.k5) {
                    sc_lo = int(sp[4l + j])
                    sc_hi = sc_lo
                    mn_lo = int(sp[12l + j])
                    mn_hi = mn_lo
                } elif (f == KqFmt.k6 || f == KqFmt.k3) {
                    sc_lo = int(int8(sp[2l * j]))
                    sc_hi = int(int8(sp[2l * j + 1l]))
                } elif (f == KqFmt.tq2 || f == KqFmt.tq1) {
                    sc_lo = TQ2_K2_PAIR & 15
                    sc_hi = sc_lo
                    mn_lo = TQ2_K2_PAIR >> 4
                    mn_hi = mn_lo
                } elif (f == KqFmt.k2) {
                    let p0 = int(sp[4l + 2l * j])
                    let p1 = int(sp[5l + 2l * j])
                    sc_lo = p0 & 15
                    mn_lo = p0 >> 4
                    sc_hi = p1 & 15
                    mn_hi = p1 >> 4
                } elif (f == KqFmt.iq4xs) {
                    sc_lo = int(((w1 >> uint(4l * j)) & 15u) | (((w0 >> uint(16l + 2l * j)) & 3u) << 4u)) - 32
                    sc_hi = sc_lo
                } elif (f == KqFmt.iq3s4) {
                    sc_lo = 1 + 2 * int((w1 >> uint(4l * j)) & 15u)
                    sc_hi = sc_lo
                } else {
                    bd = f16_to_f32(uint(sp[2l * j]) | (uint(sp[2l * j + 1l]) << 8u))
                }
                var dot_lo = 0
                var dot_hi = 0
                for (i in range64(32l)) {
                    var code = 0
                    if (f == KqFmt.k6) {
                        let nb = int(qp[16l * j + i % 16l])
                        code = (i < 16l ? nb & 15 : nb >> 4) | (((int(qp[128l + (j / 4l) * 32l + i]) >> int(2l * (j % 4l))) & 3) << 4)
                    } elif (f == KqFmt.k3) {
                        code = ((int(qp[(j / 4l) * 32l + i]) >> int(2l * (j % 4l))) & 3) | (((int(qp[64l + i]) >> int(j)) & 1) << 2)
                    } elif (f == KqFmt.k2 || f == KqFmt.tq2) {
                        code = (int(qp[(j / 4l) * 32l + i]) >> int(2l * (j % 4l))) & 3
                    } elif (f == KqFmt.tq1) {
                        let ct = tq1_dword_trit(int((32l * j + i) / 4l))
                        code = tq1_trit(qp[int64(ct.x) * 4l + i % 4l], ct.y)
                    } elif (nv4) {
                        let nb = int(qp[16l * j + (i / 16l) * 8l + i % 8l])
                        code = i % 16l < 8l ? nb & 15 : nb >> 4
                    } else {
                        let nb = int(qp[16l * j + i % 16l])
                        code = i < 16l ? nb & 15 : nb >> 4
                        if (f == KqFmt.k5) {
                            code |= ((int(qp[128l + 4l * j + (i % 16l) / 4l]) >> int((i % 16l) % 4l + (i < 16l ? 0l : 4l))) & 1) << 4
                        }
                    }
                    let w = lut ? int(lutv[code]) : (f == KqFmt.k6 ? code - 32 : (f == KqFmt.k3 ? code - 4 : code))
                    let x = int(xp[32l * j + i])
                    if (i < 16l) {
                        dot_lo += w * x
                    } else {
                        dot_hi += w * x
                    }
                }
                if (per_block_d) {
                    fblk += bd * float(dot_lo + dot_hi)
                } elif (nv4) {
                    fblk += float(dot_lo) * bd + float(dot_hi) * bd_hi
                } else {
                    isum += sc_lo * dot_lo + sc_hi * dot_hi
                    bsum += mn_lo * bp[2l * j] + mn_hi * bp[2l * j + 1l]
                }
            }
            let x8 = xs[sb]
            if (per_block_d || nv4) {
                acc += fblk * x8
            } else {
                acc += float(isum) * (d * x8) - float(bsum) * (dmin * x8)
            }
        }
    }
    return acc
}

//! a word at byte `o` of a device plane
def private rm_u32(p : uint8 const?; o : int64) : uint {
    unsafe {
        return uint(p[o]) | (uint(p[o + 1l]) << 8u) | (uint(p[o + 2l]) << 16u) | (uint(p[o + 3l]) << 24u)
    }
}

//! `src`'s words into `grid` - a format's grid table, the per-call copy a worker-run reference reads (no heap)
def private rm_copy_words(src : auto; var grid : uint[2048]) {
    for (i in range(length(src))) {
        grid[i] = src[i]
    }
}

//! the row-major grid kernels' reference: a row's dot over the DEVICE planes decoded a weight at a time - the block's
//! grid indices, its magnitudes off the format's grid, its signs off its own sign bytes or the ksigns rows of its 7-bit
//! codes, the sub-scales 1 + 2 x the two-word row's fields or the per-16 strips after d - under the Q8_K activation
def private rm_grid_dev_row(f : KqFmt; q : uint8 const?; s : uint8 const?; xq : int8 const?; xs : float const?; n : int64) : float {
    let qsb = kq_dev_qsb(f)
    let ssb = kq_dev_ssb(f)
    let iq3 = f == KqFmt.iq3s || f == KqFmt.iq3xxs
    let two_word = kq_two_word_row(f)
    var grid : uint[2048]
    if (f == KqFmt.iq3s) {
        rm_copy_words(iq3s_grid(), grid)
    } elif (f == KqFmt.iq3xxs) {
        rm_copy_words(iq3xxs_grid(), grid)
    } elif (f == KqFmt.iq2s) {
        rm_copy_words(iq2s_grid2(), grid)
    } elif (f == KqFmt.iq2xs) {
        rm_copy_words(iq2xs_grid2(), grid)
    } else {
        rm_copy_words(iq2xxs_grid2(), grid)
    }
    let ksigns = ksigns_iq2xs()
    var acc = 0.0
    unsafe {
        for (sb in range64(n / 256l)) {
            let qp = q + sb * qsb
            let sp = s + sb * ssb
            let xp = xq + sb * 256l
            let d = f16_to_f32(uint(sp[0]) | (uint(sp[1]) << 8u))
            let w1 = rm_u32(sp, 4l)
            var isum = 0
            for (j in range64(8l)) {
                var sc_lo = 0
                var sc_hi = 0
                if (two_word) {
                    sc_lo = 1 + 2 * int((w1 >> uint(4l * j)) & 15u)
                    sc_hi = sc_lo
                } else {
                    sc_lo = int(sp[4l + 2l * j])
                    sc_hi = int(sp[5l + 2l * j])
                }
                var dot_lo = 0
                var dot_hi = 0
                for (i in range64(32l)) {
                    let grid_entry = iq3 ? i / 4l : i / 8l
                    let sign_byte = i / 8l
                    var idx = 0
                    var sbyte = 0
                    if (f == KqFmt.iq3s) {
                        idx = int(qp[8l * j + grid_entry]) | (((int(qp[64l + j]) >> int(grid_entry)) & 1) << 8)
                        sbyte = int(qp[72l + 4l * j + sign_byte])
                    } elif (f == KqFmt.iq3xxs) {
                        idx = int(qp[8l * j + grid_entry])
                        sbyte = int(ksigns[int((rm_u32(qp, 64l + 4l * j) >> uint(7l * sign_byte)) & 127u)])
                    } elif (f == KqFmt.iq2s) {
                        idx = int(qp[4l * j + grid_entry]) | (((int(qp[64l + j]) >> int(2l * grid_entry)) & 3) << 8)
                        sbyte = int(qp[32l + 4l * j + sign_byte])
                    } elif (f == KqFmt.iq2xs) {
                        let w16 = int(qp[8l * j + 2l * grid_entry]) | (int(qp[8l * j + 2l * grid_entry + 1l]) << 8)
                        idx = w16 & 511
                        sbyte = int(ksigns[w16 >> 9])
                    } else {
                        idx = int(qp[8l * j + grid_entry])
                        sbyte = int(ksigns[int((rm_u32(qp, 8l * j + 4l) >> uint(7l * sign_byte)) & 127u)])
                    }
                    let word = iq3 ? grid[idx] : grid[2 * idx + int(i % 8l) / 4]
                    let mag = int((word >> uint(8l * (i % 4l))) & 255u)
                    let w = ((sbyte >> int(i % 8l)) & 1) != 0 ? -mag : mag
                    let x = int(xp[32l * j + i])
                    if (i < 16l) {
                        dot_lo += w * x
                    } else {
                        dot_hi += w * x
                    }
                }
                isum += sc_lo * dot_lo + sc_hi * dot_hi
            }
            acc += float(isum) * (d * xs[sb])
        }
    }
    return acc
}

//! the stubs' body: every row of the range through the device-plane reference
def private rm_kq_rows_ref(f : KqFmt; var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) {
    let nsb = n / 256l
    let qsb = kq_dev_qsb(f)
    let ssb = kq_dev_ssb(f)
    let grid = f == KqFmt.iq3s || f == KqFmt.iq3xxs || f == KqFmt.iq2s || f == KqFmt.iq2xs || f == KqFmt.iq2xxs
    for (r in range64(rb, re)) {
        unsafe {
            if (grid) {
                yp[r] = rm_grid_dev_row(f, qp + r * nsb * qsb, sp + r * nsb * ssb, xqp, xsp, n)
            } else {
                yp[r] = rm_kq_dev_row(f, qp + r * nsb * qsb, sp + r * nsb * ssb, xqp, xsp, xbsp, n)
            }
        }
    }
}

//! the row-major K-quant kernels over the DEVICE planes, one [tune] family a format: the 9-argument kq rows contract under the Q8_K activation
[hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k4q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.k4, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "k4q8_rm_tile4_gen", gen = "dasllama_gemm_gen::k4_rm_tile4"),
 tune_companion(fn = "k4q8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::k4_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k4q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.k4, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k5q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.k5, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "k5q8_rm_tile4_gen", gen = "dasllama_gemm_gen::k5_rm_tile4"),
 tune_companion(fn = "k5q8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::k5_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k5q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.k5, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k6q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.k6, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "k6q8_rm_tile4_gen", gen = "dasllama_gemm_gen::k6_rm_tile4"),
 tune_companion(fn = "k6q8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::k6_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k6q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.k6, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k3q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.k3, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "k3q8_rm_tile4_gen", gen = "dasllama_gemm_gen::k3_rm_tile4"),
 tune_companion(fn = "k3q8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::k3_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k3q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.k3, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k2q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.k2, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "k2q8_rm_tile4_gen", gen = "dasllama_gemm_gen::k2_rm_tile4"),
 tune_companion(fn = "k2q8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::k2_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k2q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.k2, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def tq2q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.tq2, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "tq2q8_rm_tile4_gen", gen = "dasllama_gemm_gen::tq2_rm_tile4"),
 tune_companion(fn = "tq2q8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::tq2_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def tq2q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.tq2, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def tq1q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.tq1, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "tq1q8_rm_tile4_gen", gen = "dasllama_gemm_gen::tq1_rm_tile4"),
 tune_companion(fn = "tq1q8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::tq1_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def tq1q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.tq1, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q40q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.q40, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "q40q8_rm_tile4_gen", gen = "dasllama_gemm_gen::q40_rm_tile4"),
 tune_companion(fn = "q40q8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::q40_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q40q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.q40, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def nv4q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.nv4, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "nv4q8_rm_tile4_gen", gen = "dasllama_gemm_gen::nv4_rm_tile4"),
 tune_companion(fn = "nv4q8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::nv4_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def nv4q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.nv4, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq4nlq8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.iq4nl, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "iq4nlq8_rm_tile4_gen", gen = "dasllama_gemm_gen::iq4nl_rm_tile4"),
 tune_companion(fn = "iq4nlq8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::iq4nl_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq4nlq8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.iq4nl, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq4xsq8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.iq4xs, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "iq4xsq8_rm_tile4_gen", gen = "dasllama_gemm_gen::iq4xs_rm_tile4"),
 tune_companion(fn = "iq4xsq8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::iq4xs_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq4xsq8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.iq4xs, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq3s4q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.iq3s4, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "iq3s4q8_rm_tile4_gen", gen = "dasllama_gemm_gen::iq3s4_rm_tile4"),
 tune_companion(fn = "iq3s4q8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::iq3s4_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq3s4q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.iq3s4, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq3sq8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.iq3s, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "iq3sq8_rm_tile4_gen", gen = "dasllama_gemm_gen::iq3s_rm_tile4"),
 tune_companion(fn = "iq3sq8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::iq3s_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq3sq8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.iq3s, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq3xxsq8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.iq3xxs, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "iq3xxsq8_rm_tile4_gen", gen = "dasllama_gemm_gen::iq3xxs_rm_tile4"),
 tune_companion(fn = "iq3xxsq8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::iq3xxs_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq3xxsq8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.iq3xxs, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq2sq8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.iq2s, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "iq2sq8_rm_tile4_gen", gen = "dasllama_gemm_gen::iq2s_rm_tile4"),
 tune_companion(fn = "iq2sq8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::iq2s_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq2sq8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.iq2s, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq2xsq8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.iq2xs, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "iq2xsq8_rm_tile4_gen", gen = "dasllama_gemm_gen::iq2xs_rm_tile4"),
 tune_companion(fn = "iq2xsq8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::iq2xs_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq2xsq8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.iq2xs, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq2xxsq8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.iq2xxs, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "iq2xxsq8_rm_tile4_gen", gen = "dasllama_gemm_gen::iq2xxs_rm_tile4"),
 tune_companion(fn = "iq2xxsq8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::iq2xxs_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq2xxsq8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.iq2xxs, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

//! the 1-bit members' row-major reference rows: their device planes ARE their disk-order planes, so a row is the portable
//! `dot_kq` - rows [rb, re) against activation row `xqp`
[hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def private grid1_rm_rows_ref(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; fmt : KqFmt; f : auto(TT)) {
    let nsb = n / KQ_SB_ELEMS
    let qrow = nsb * kq_qsb(fmt)
    let srow = nsb * kq_ssb(fmt)
    for (r in range64(rb, re)) {
        unsafe {
            yp[r] = dot_kq(qp + r * qrow, sp + r * srow, xqp, xsp, xbsp, n, f)
        }
    }
}

//! ... and its four-token tile: every row against each of four activation rows at a row's stride
def private grid1_rm_tile4_ref(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64; fmt : KqFmt; f : auto(TT)) {
    for (t in range64(4l)) {
        unsafe {
            grid1_rm_rows_ref(yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / KQ_SB_ELEMS), xbsp + t * (n / Q8K_SUM_ELEMS), n, 0l, d, fmt, f)
        }
    }
}

//! The panel a superblock tile reads for the group at (`kqg`, `ksg`), written to `dst`; returns the scale plane the tile reads beside it
def unpack_kq_tile_panel(fmt : int64; kqg, ksg : uint8 const?; var dst : uint8?; mr, nsb : int64) : uint8 const? {
    if (fmt == 13l) {
        iq1sq8_unpack_gen(kqg, ksg, dst, mr, nsb)
    } elif (fmt == 16l) {
        iq1mq8_unpack_gen(kqg, ksg, dst, mr, nsb)
    } else {
        unpack_kq_panel_grp(fmt, kqg, dst, mr, nsb)
        return ksg
    }
    unsafe {
        return reinterpret<uint8 const?>(dst + mr * nsb * KQ_SB_ELEMS)
    }
}

def iq1sq8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def iq1sq8_tileform_gen() : int => 0

def iq1sq8_amx_cfg_gen() : void {}

def iq1sq8_witness_gen() : bool => false

def iq1sq8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(13, kqg, ksg, mr, nsb, n, ngr, dst)
}

//! the iq1s tile panel decode, a group of `mr` rows: `unpack_grid1_panel` (`dasllama_gemm_gen::grid1_unpack_gen` emits it)
[hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = dst)]
def iq1sq8_unpack_gen(kqg : uint8 const?; ksg : uint8 const?; var dst : uint8?; mr, nsb : int64) : void {
    unpack_grid1_panel(kqg, ksg, dst, mr, nsb, IQ1S_QSB, IQ1S_SSB, KqTag_iq1s())
}

def iq1sq8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(13, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq1sq8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(iq1sq8_layout_gen()), IQ1S_QSB, IQ1S_SSB, KqTag_iq1s())
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "iq1sq8_gemv_gen", gen = "dasllama_gemm_gen::iq1s_gemv"),
 tune_companion(fn = "iq1sq8_layout_gen", gen = "dasllama_gemm_gen::q8q8_layout"),
 tune_companion(fn = "iq1sq8_tileform_gen", gen = "dasllama_gemm_gen::kq_tileform"),
 tune_companion(fn = "iq1sq8_amx_cfg_gen", gen = "dasllama_gemm_gen::kq_amx_cfg"),
 tune_companion(fn = "iq1sq8_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune_companion(fn = "iq1sq8_panel_gen", gen = "dasllama_gemm_gen::iq1s_panel"),
 tune_companion(fn = "iq1sq8_tile4_gen", gen = "dasllama_gemm_gen::iq1s_tile4"),
 tune_companion(fn = "iq1sq8_unpack_gen", gen = "dasllama_gemm_gen::iq1s_unpack"),
 tune(gen = "dasllama_gemm_gen::iq1s_tile",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq1sq8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(13, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def iq1mq8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def iq1mq8_tileform_gen() : int => 0

def iq1mq8_amx_cfg_gen() : void {}

def iq1mq8_witness_gen() : bool => false

def iq1mq8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(16, kqg, ksg, mr, nsb, n, ngr, dst)
}

//! the iq1m tile panel decode, a group of `mr` rows: `unpack_grid1_panel` (`dasllama_gemm_gen::grid1_unpack_gen` emits it)
[hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = dst)]
def iq1mq8_unpack_gen(kqg : uint8 const?; ksg : uint8 const?; var dst : uint8?; mr, nsb : int64) : void {
    unpack_grid1_panel(kqg, ksg, dst, mr, nsb, IQ1M_QSB, IQ1M_SSB, KqTag_iq1m())
}

def iq1mq8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(16, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq1mq8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(iq1mq8_layout_gen()), IQ1M_QSB, IQ1M_SSB, KqTag_iq1m())
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "iq1mq8_gemv_gen", gen = "dasllama_gemm_gen::iq1m_gemv"),
 tune_companion(fn = "iq1mq8_layout_gen", gen = "dasllama_gemm_gen::q8q8_layout"),
 tune_companion(fn = "iq1mq8_tileform_gen", gen = "dasllama_gemm_gen::kq_tileform"),
 tune_companion(fn = "iq1mq8_amx_cfg_gen", gen = "dasllama_gemm_gen::kq_amx_cfg"),
 tune_companion(fn = "iq1mq8_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune_companion(fn = "iq1mq8_panel_gen", gen = "dasllama_gemm_gen::iq1m_panel"),
 tune_companion(fn = "iq1mq8_tile4_gen", gen = "dasllama_gemm_gen::iq1m_tile4"),
 tune_companion(fn = "iq1mq8_unpack_gen", gen = "dasllama_gemm_gen::iq1m_unpack"),
 tune(gen = "dasllama_gemm_gen::iq1m_tile",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq1mq8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(16, yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq1sq8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    grid1_rm_tile4_ref(yp, qp, sp, xqp, xsp, xbsp, n, d, KqFmt.iq1s, KqTag_iq1s())
}

def iq1sq8_rm_witness_gen() : bool => false

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "iq1sq8_rm_tile4_gen", gen = "dasllama_gemm_gen::iq1s_rm_tile4"),
 tune_companion(fn = "iq1sq8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::iq1s_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq1sq8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    grid1_rm_rows_ref(yp, qp, sp, xqp, xsp, xbsp, n, rb, re, KqFmt.iq1s, KqTag_iq1s())
}

[hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq1mq8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    grid1_rm_tile4_ref(yp, qp, sp, xqp, xsp, xbsp, n, d, KqFmt.iq1m, KqTag_iq1m())
}

def iq1mq8_rm_witness_gen() : bool => false

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "iq1mq8_rm_tile4_gen", gen = "dasllama_gemm_gen::iq1m_rm_tile4"),
 tune_companion(fn = "iq1mq8_rm_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::iq1m_rm_gemv",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq1mq8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    grid1_rm_rows_ref(yp, qp, sp, xqp, xsp, xbsp, n, rb, re, KqFmt.iq1m, KqTag_iq1m())
}

//! The f16-scale tile companion: q8q8_tile_gen's twin over the binary16 group-scale plane — same
//! 4-token contract, same stamped perm (bias128/amx/smmla included), only the scale-fold load
//! differs. Not `private`: called from inside the lifted parallel_for worker lambdas.
[unused_argument(xbsp), hint(unsafe_range_check, noalias = wg, noalias = sg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q8q8_tile_s16_gen(var yp : float?; wg : int8 const?; sg : uint16 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    q8q8_tile_ref(yp, wg, sg, xqp, xsp, n, d, g, t0)
}

//! q8q8_tile4_gen's twin over the binary16 scale plane: the same stamped perm, only the scale-fold load differs
[unused_argument(xbsp), hint(unsafe_range_check, noalias = wg, noalias = sg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q8q8_tile4_s16_gen(var yp : float?; wg : int8 const?; sg : uint16 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    q8q8_tile_ref(yp, wg, sg, xqp, xsp, n, d, g, t0)
}

//! The q8 tile reference body over either scale plane: 4 single-token laneq4 dots
def private q8q8_tile_ref(var yp : float?; wg : int8 const?; sg : auto(ST) const?; xqp : int8 const?; xsp : float const?; n, d, g, t0 : int64) {
    let nb = n / 32l
    unsafe {
        for (t in range64(4l)) {
            let f = q8q8_dot4(wg, sg, xqp + (t0 + t) * n, xsp + (t0 + t) * nb, n)
            let r = g * 4l
            yp[(t0 + t) * d + r + 0l] = f.x
            yp[(t0 + t) * d + r + 1l] = f.y
            yp[(t0 + t) * d + r + 2l] = f.z
            yp[(t0 + t) * d + r + 3l] = f.w
        }
    }
}

//! the stamped perm's 4-token vector tile over the int8 plane, never the bf16 panel; under a vector stamp it is the tile itself.
//! `xbsp` is the bias sums: null on an unbiased stamp, the biased lattice's accumulator init otherwise
[unused_argument(xbsp), hint(unsafe_range_check, noalias = wg, noalias = sg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q8q8_tile4_gen(var yp : float?; wg : int8 const?; sg : float const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    q8q8_tile_ref(yp, wg, sg, xqp, xsp, n, d, g, t0)
}

//! The generated tile: mr interleaved rows x 4 tokens (the q8q8_repack_type(mr) layout). Reference
//! body = 4 single-token laneq4 dots, runs on interp/AOT/non-arm64 JIT/generator-declined; ignores
//! xbsp unless a biased stamp reads it. dot=/width= rows are the x64 legs (slice F), one grid per ISA.
[tune_perm(kstep = 2, requires = "neon"), tune_perm(suffix = "mr8_budget", mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, kstep = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, kstep = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, kstep = 2, gkstep = 2, bias = 128, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, kstep = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, kstep = 2, gkstep = 2, bias = 128, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, kstep = 2, gkstep = 2, bias = 128, prefetch = 2048, requires = "avx512vnni,avx512bw"),   // the crown with a 2 KB software prefetch on the gemv stream (lab row)
 tune_perm(dot = "vpdpbssd", width = 256, mr = 8, kstep = 2, requires = "avxvnniint8"),
 tune_perm(dot = "smmla", mr = 4, kstep = 2, requires = "i8mm"), tune_perm(dot = "smmla", mr = 4, kstep = 2, nrsplit = 2, requires = "i8mm"),
 tune_perm(dot = "smmla", mr = 8, kstep = 2, nrsplit = 2, requires = "i8mm"), tune_perm(dot = "smmla", mr = 8, kstep = 4, nrsplit = 2, requires = "i8mm"),
 tune_perm(dot = "smmla", mr = 8, kstep = 2, nrsplit = 2, gkstep = 2, requires = "i8mm"),
 tune_perm(dot = "amx_int8", width = 512, mr = 16, kstep = 1, nrsplit = 1, requires = "amx-int8"),
 tune_perm(dot = "amx_int8", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-int8"),
 tune_perm(dot = "amx_int8", width = 512, mr = 16, kstep = 1, nrsplit = 2, gkstep = 2, requires = "amx-int8"),
 tune_perm(dot = "amx_int8", width = 512, mr = 16, kstep = 1, nrsplit = 2, pipe = 1, requires = "amx-int8"),
 tune_perm(dot = "amx_int8", width = 512, mr = 16, kstep = 1, nrsplit = 2, latch = 1, requires = "amx-int8"),
 tune_perm(dot = "amx_int8", width = 512, mr = 16, kstep = 1, nrsplit = 2, bias = 128, requires = "amx-int8"),
 tune_perm(dot = "amx_int8", width = 512, mr = 16, kstep = 1, nrsplit = 2, pipe = 1, latch = 1, requires = "amx-int8"),
 tune_perm(dot = "amx_int8", width = 512, mr = 16, kstep = 1, nrsplit = 2, pipe = 1, bias = 128, requires = "amx-int8"),
 tune_perm(dot = "amx_int8", width = 512, mr = 16, kstep = 1, nrsplit = 2, latch = 1, bias = 128, requires = "amx-int8"),
 tune_perm(dot = "amx_int8", width = 512, mr = 16, kstep = 1, nrsplit = 2, pipe = 1, latch = 1, bias = 128, requires = "amx-int8"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 1, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "q8q8_layout_gen", gen = "dasllama_gemm_gen::q8q8_layout"),
 tune_companion(fn = "q8q8_wbias_gen", gen = "dasllama_gemm_gen::q8q8_wbias"),
 tune_companion(fn = "q8q8_kgroup_gen", gen = "dasllama_gemm_gen::q8q8_kgroup"),
 tune_companion(fn = "q8q8_tokstep_gen", gen = "dasllama_gemm_gen::q8q8_tokstep"),
 tune_companion(fn = "q8q8_amx_cfg_gen", gen = "dasllama_gemm_gen::q8q8_amx_cfg"),
 tune_companion(fn = "q8q8_tileform_gen", gen = "dasllama_gemm_gen::kq_tileform"),
 tune_companion(fn = "q8q8_panel_gen", gen = "dasllama_gemm_gen::q8_panel"),
 tune_companion(fn = "q8q8_panel_s16_gen", gen = "dasllama_gemm_gen::q8_panel_s16"),
 tune_companion(fn = "q8q8_gemv_gen", gen = "dasllama_gemm_gen::q8q8_gemv"),
 tune_companion(fn = "q8q8_tile_s16_gen", gen = "dasllama_gemm_gen::q8q8_tile_s16"),
 tune_companion(fn = "q8q8_gemv_s16_gen", gen = "dasllama_gemm_gen::q8q8_gemv_s16"),
 tune_companion(fn = "q8q8_tile4_gen", gen = "dasllama_gemm_gen::q8q8_tile4"),
 tune_companion(fn = "q8q8_tile4_s16_gen", gen = "dasllama_gemm_gen::q8q8_tile4_s16"),
 tune_companion(fn = "mx4q8_gemv_gen", gen = "dasllama_gemm_gen::mx4_gemv"),
 tune_companion(fn = "mx4q8_tile_gen", gen = "dasllama_gemm_gen::mx4_tile"),
 tune_companion(fn = "q8q8_family_live", gen = "dasllama_gemm_gen::q8q8_witness"),
 tune(gen = "dasllama_gemm_gen::q8q8_tile",
      fallback = "dot_vpdpbusd_width512_mr16_kstep2_gkstep2_bias128;dot_vpdpbusd_width256_mr8_kstep2_gkstep2_bias128;dot_maddubs_width256_mr8_kstep2;kstep2"), unused_argument(xbsp),
 hint(unsafe_range_check, noalias = wg, noalias = sg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q8q8_tile_gen(var yp : float?; wg : int8 const?; sg : float const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    q8q8_tile_ref(yp, wg, sg, xqp, xsp, n, d, g, t0)
}


// the backend repack slot — STAMPED companions only, NO math globals: the eager loader fans
// these across pool lanes whose contexts can't read math's globals (the div0 of 2026-07-28);
// cross-box bakes use the _bake twins via math's selectors, inline on the converter main thread
def private repack_q8q8_gen(var wp : int8?; var sp : uint8?; swp : int8 const?; ssp : uint8 const?; swidth, n, d : int64) {
    repack_q8q8_planes(wp, sp, swidth, n, d, int64(q8q8_layout_gen()), int64(q8q8_wbias_gen()), int64(q8q8_kgroup_gen()), swp, ssp)
}

// the cross-box bake twin: the TARGET's numbers via math's override getters (main thread only)
def private repack_q8q8_bake(var wp : int8?; var sp : uint8?; swp : int8 const?; ssp : uint8 const?; swidth, n, d : int64) {
    repack_q8q8_planes(wp, sp, swidth, n, d, active_q8_layout_mr(), active_q8_wbias(), active_q8_kgroup(), swp, ssp)
}


// the backend mx4 repack slot: same layout companion as the Q8 repack — planes and weights
// interleave at the ONE stamped mr. Stamped only; bake twin below (see repack_q8q8_gen).
def private repack_mx4_gen(var np : uint8?; var ep : uint8?; snp, sep : uint8 const?; n, d : int64) {
    repack_kq_grp(KqFmt.mx4, np, ep, n, d, int64(q8q8_layout_gen()), snp, sep)
}

def private repack_mx4_bake(var np : uint8?; var ep : uint8?; snp, sep : uint8 const?; n, d : int64) {
    repack_kq_grp(KqFmt.mx4, np, ep, n, d, active_q8_layout_mr(), snp, sep)
}

// ===== the q51 family (tile + GEMV; q51 does NOT ride the Q8 mr — its layout companion
// stamps from the tile family's own grid, both platforms) =====

//! The q51 layout companion: the grp interleave the stamped q51 rows core reads. Reference
//! body = 1 (grp1 IS the disk order byte-for-byte), so a declined stamp keeps the verbatim
//! planes and the scalar walk coherent.
def q51q8_layout_gen() : int => 1


// the backend q51 repack slot: stamped only; set_bake_b32_repack
// registers the bake twin below (see repack_q8q8_gen — lanes cannot
// read math's globals)
def private repack_q51_gen(var qp : uint8?; var sp : uint8?; sqp, ssp : uint8 const?; n, d : int64) {
    repack_kq_grp(KqFmt.q51, qp, sp, n, d, int64(q51q8_layout_gen()), sqp, ssp)
}

def private repack_q51_bake(var qp : uint8?; var sp : uint8?; sqp, ssp : uint8 const?; n, d : int64) {
    repack_kq_grp(KqFmt.q51, qp, sp, n, d, active_b32_layout_mr(KqFmt.q51), sqp, ssp)
}

//! One row's dot off the grp<mr> q51 planes, scalar — the q51 stub's reference body and the
//! tests' repack oracle. Exact integer sums, same per-block float fold order as
//! dot_q51q8_scalar; asum comes from the caller's per-32 activation sums (xbsp).
def q51_grp_row_dot(qg : uint8 const?; sg : uint8 const?; r, mr : int64; xqp : int8 const?;
                    xsp : float const?; xbsp : int const?; n : int64) : float => b5_grp_row_dot(
    qg, sg, r, mr, xqp, xsp, xbsp, n, KqTag_q51())

//! one row's dot off a 5-bit per-32 format's grp<mr> planes (q51's
//! interleave: nibble dwords, qh at 16·mr) under its level and fold;
//! `xbsp` read only where the fold takes the sums (`b32g_bsum`)
def private b5_grp_row_dot(qg : uint8 const?; sg : uint8 const?; r, mr : int64; xqp : int8 const?;
                           xsp : float const?; xbsp : int const?; n : int64; f : auto(TT)) : float {
    let nb = n / KQ_B32_ELEMS
    var acc = 0.0
    unsafe {
        for (bi in range64(nb)) {
            let qb = bi * b32_qb(f) * mr
            let qh = b5_qh(qg + qb + B32_NIB_BYTES * mr + r * B5_QH_BYTES)
            var isum = 0
            for (j in range64(B32_NIB_BYTES)) {
                let b = int(qg[qb + (j / 4l) * 4l * mr + r * 4l + j % 4l])
                let h0 = (int(qh >> uint(j)) & 1) << 4
                let h1 = (int(qh >> uint(j + B32_NIB_BYTES)) & 1) << 4
                let xb = bi * KQ_B32_ELEMS + j
                isum += (b5_level((b & 15) | h0, f) * int(xqp[xb])
                    + b5_level((b >> 4) | h1, f) * int(xqp[xb + B32_NIB_BYTES]))
            }
            let asum = b32g_bsum(f) ? xbsp[bi] : 0
            acc += b5_fold(sg + b32_soff(bi * mr + r, f), isum, asum, f) * xsp[bi]
        }
    }
    return acc
}

//! The q51 GEMV kernel: rows [rb, re) of one plane-region pair off the grp<mr> q51 planes.
//! xbsp = per-32 activation quant sums (the min-term's asum — the drivers precompute them).
//! Companion of the q51 tile family below (same perm stamps both, the kq pattern).
[hint(unsafe_range_check, noalias = qgp, noalias = sgp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q51q8_gemv_gen(var yp : float?; qgp : uint8 const?; sgp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    let mr = int64(q51q8_layout_gen())
    let nb = n / 32l
    unsafe {
        for (i in range64(rb, re)) {
            let g = i / mr
            yp[i] = q51_grp_row_dot(qgp + g * mr * nb * 20l, sgp + g * mr * nb * 4l, i % mr, mr, xqp, xsp, xbsp, n)
        }
    }
}

//! The q51 TILE kernel (the family anchor): 4 tokens x mr rows per call off the group's packed
//! grp<mr> plane pair — the kq tile contract with the 32-weight block unit (Q8_0-form
//! activations: per-32 xs and per-32 asum planes). Bit-exact vs 4 per-token GEMVs.
[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "q51q8_gemv_gen", gen = "dasllama_gemm_gen::q51_gemv"),
 tune_companion(fn = "q51q8_layout_gen", gen = "dasllama_gemm_gen::q8q8_layout"),
 tune(gen = "dasllama_gemm_gen::q51_tile",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = qgp, noalias = sgp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q51q8_tile_gen(var yp : float?; qgp : uint8 const?; sgp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    let mr = int64(q51q8_layout_gen())
    unsafe {
        for (t in range64(4l)) {
            for (r in range64(mr)) {
                yp[(t0 + t) * d + g * mr + r] = q51_grp_row_dot(qgp, sgp, r, mr, xqp + (t0 + t) * n, xsp + (t0 + t) * (n / 32l), xbsp + (t0 + t) * (n / 32l), n)
            }
        }
    }
}

// ===== the iq4nl32 family (tile + GEMV; the q51 shape over the per-32 IQ4_NL planes - 16 nibble
// bytes + one f16 d a block, the codebook decode, no min term) =====

//! The iq4nl32 layout companion: reference body = 1 (grp1 IS the disk order), the q51 rule.
def iq4nl32q8_layout_gen() : int => 1

def private repack_iq4nl32_gen(var qp : uint8?; var sp : uint8?; sqp, ssp : uint8 const?; n, d : int64) {
    repack_kq_grp(KqFmt.iq4nl32, qp, sp, n, d, int64(iq4nl32q8_layout_gen()), sqp, ssp)
}

def private repack_iq4nl32_bake(var qp : uint8?; var sp : uint8?; sqp, ssp : uint8 const?; n, d : int64) {
    repack_kq_grp(KqFmt.iq4nl32, qp, sp, n, d, active_b32_layout_mr(KqFmt.iq4nl32), sqp, ssp)
}

//! One row's dot off the grp<mr> iq4nl32 planes, scalar — the iq4nl32 stub's reference body and the
//! tests' repack oracle. Exact integer sums over the codebook levels, dot_iq4nl32q8_scalar's per-block fold.
def iq4nl32_grp_row_dot(qg : uint8 const?; sg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; n : int64) : float => nl32_grp_row_dot(qg, sg, r, mr, xqp, xsp, n, iq4nl_lut())

//! q4032's twin of `iq4nl32_grp_row_dot`: the same planes under the linear q - 8 code
def q4032_grp_row_dot(qg : uint8 const?; sg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; n : int64) : float => nl32_grp_row_dot(qg, sg, r, mr, xqp, xsp, n, q40_lut())

//! one row's dot off the grp<mr> planes of a per-32 codebook format (16 nibble bytes, one f16 d a block) under `lut`
def private nl32_grp_row_dot(qg : uint8 const?; sg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; n : int64; lut : int8[16]) : float {
    let nb = n / 32l
    var f = 0.0
    unsafe {
        for (bi in range64(nb)) {
            let qb = bi * IQ4NL32_QB * mr
            var isum = 0
            for (j in range64(16l)) {
                let b = int(qg[qb + (j / 4l) * 4l * mr + r * 4l + j % 4l])
                isum += int(lut[b & 15]) * int(xqp[bi * 32l + j]) + int(lut[b >> 4]) * int(xqp[bi * 32l + j + 16l])
            }
            let sb = bi * IQ4NL32_SB * mr + r * IQ4NL32_SB
            let d = f16_to_f32(uint(sg[sb]) | (uint(sg[sb + 1l]) << 8u))
            f += d * float(isum) * xsp[bi]
        }
    }
    return f
}

//! The iq4nl32 GEMV kernel: rows [rb, re) of one plane-region pair off the grp<mr> planes; `xbsp` rides the
//! shared per-32 GEMV contract and is unread (the codebook is signed, so no activation sum enters).
[hint(unsafe_range_check, noalias = qgp, noalias = sgp, noalias = xqp, noalias = xsp, noalias = xbsp), unused_argument(xbsp)]
def iq4nl32q8_gemv_gen(var yp : float?; qgp : uint8 const?; sgp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    let mr = int64(iq4nl32q8_layout_gen())
    let nb = n / 32l
    unsafe {
        for (i in range64(rb, re)) {
            let g = i / mr
            yp[i] = iq4nl32_grp_row_dot(qgp + g * mr * nb * IQ4NL32_QB, sgp + g * mr * nb * IQ4NL32_SB, i % mr, mr, xqp, xsp, n)
        }
    }
}

//! The iq4nl32 TILE kernel (the family anchor): 4 tokens x mr rows per call off the group's packed
//! grp<mr> plane pair — q51's contract over the codebook planes. Bit-exact vs 4 per-token GEMVs.
[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "iq4nl32q8_gemv_gen", gen = "dasllama_gemm_gen::iq4nl32_gemv"),
 tune_companion(fn = "iq4nl32q8_layout_gen", gen = "dasllama_gemm_gen::q8q8_layout"),
 tune(gen = "dasllama_gemm_gen::iq4nl32_tile",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = qgp, noalias = sgp, noalias = xqp, noalias = xsp, noalias = xbsp), unused_argument(xbsp)]
def iq4nl32q8_tile_gen(var yp : float?; qgp : uint8 const?; sgp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    let mr = int64(iq4nl32q8_layout_gen())
    unsafe {
        for (t in range64(4l)) {
            for (r in range64(mr)) {
                yp[(t0 + t) * d + g * mr + r] = iq4nl32_grp_row_dot(qgp, sgp, r, mr, xqp + (t0 + t) * n, xsp + (t0 + t) * (n / 32l), n)
            }
        }
    }
}

//! The q4032 layout companion: reference body = 1 (grp1 IS the disk order), the q51 rule.
def q4032q8_layout_gen() : int => 1

def private repack_q4032_gen(var qp : uint8?; var sp : uint8?; sqp, ssp : uint8 const?; n, d : int64) {
    repack_kq_grp(KqFmt.q4032, qp, sp, n, d, int64(q4032q8_layout_gen()), sqp, ssp)
}

def private repack_q4032_bake(var qp : uint8?; var sp : uint8?; sqp, ssp : uint8 const?; n, d : int64) {
    repack_kq_grp(KqFmt.q4032, qp, sp, n, d, active_b32_layout_mr(KqFmt.q4032), sqp, ssp)
}

//! The q4032 GEMV kernel: iq4nl32's contract over the linear code; `xbsp` unread
[hint(unsafe_range_check, noalias = qgp, noalias = sgp, noalias = xqp, noalias = xsp, noalias = xbsp), unused_argument(xbsp)]
def q4032q8_gemv_gen(var yp : float?; qgp : uint8 const?; sgp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    let mr = int64(q4032q8_layout_gen())
    let nb = n / 32l
    unsafe {
        for (i in range64(rb, re)) {
            let g = i / mr
            yp[i] = q4032_grp_row_dot(qgp + g * mr * nb * Q4032_QB, sgp + g * mr * nb * Q4032_SB, i % mr, mr, xqp, xsp, n)
        }
    }
}

//! The q4032 TILE kernel (the family anchor): iq4nl32's permutations and fallback, 4 tokens x mr rows a call off the
//! group's packed grp<mr> plane pair. Bit-exact vs 4 per-token GEMVs.
[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "q4032q8_gemv_gen", gen = "dasllama_gemm_gen::q4032_gemv"),
 tune_companion(fn = "q4032q8_layout_gen", gen = "dasllama_gemm_gen::q8q8_layout"),
 tune(gen = "dasllama_gemm_gen::q4032_tile",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = qgp, noalias = sgp, noalias = xqp, noalias = xsp, noalias = xbsp), unused_argument(xbsp)]
def q4032q8_tile_gen(var yp : float?; qgp : uint8 const?; sgp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    let mr = int64(q4032q8_layout_gen())
    unsafe {
        for (t in range64(4l)) {
            for (r in range64(mr)) {
                yp[(t0 + t) * d + g * mr + r] = q4032_grp_row_dot(qgp, sgp, r, mr, xqp + (t0 + t) * n, xsp + (t0 + t) * (n / 32l), n)
            }
        }
    }
}

//! The q5032 layout companion: reference body = 1 (grp1 IS the disk order), the q51 rule.
def q5032q8_layout_gen() : int => 1

def private repack_q5032_gen(var qp : uint8?; var sp : uint8?; sqp, ssp : uint8 const?; n, d : int64) {
    repack_kq_grp(KqFmt.q5032, qp, sp, n, d, int64(q5032q8_layout_gen()), sqp, ssp)
}

def private repack_q5032_bake(var qp : uint8?; var sp : uint8?; sqp, ssp : uint8 const?; n, d : int64) {
    repack_kq_grp(KqFmt.q5032, qp, sp, n, d, active_b32_layout_mr(KqFmt.q5032), sqp, ssp)
}

//! One row's dot off the grp<mr> q5032 planes, scalar — the q5032 stub's reference body and the tests' repack oracle: q51's
//! quant interleave (nibble dwords, then the qh section at 16·mr), iq4nl32's 2-byte d interleave, dot_q5032q8_scalar's fold.
def q5032_grp_row_dot(qg : uint8 const?; sg : uint8 const?; r, mr : int64; xqp : int8 const?;
                      xsp : float const?; n : int64) : float => b5_grp_row_dot(
    qg, sg, r, mr, xqp, xsp, null, n, KqTag_q5032())

//! The q5032 GEMV kernel: rows [rb, re) of one plane-region pair off the grp<mr> planes; `xbsp` rides the shared per-32 GEMV
//! contract and is unread (the q - 16 level is signed, so no activation sum enters).
[hint(unsafe_range_check, noalias = qgp, noalias = sgp, noalias = xqp, noalias = xsp, noalias = xbsp), unused_argument(xbsp)]
def q5032q8_gemv_gen(var yp : float?; qgp : uint8 const?; sgp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    let mr = int64(q5032q8_layout_gen())
    let nb = n / 32l
    unsafe {
        for (i in range64(rb, re)) {
            let g = i / mr
            yp[i] = q5032_grp_row_dot(qgp + g * mr * nb * Q5032_QB, sgp + g * mr * nb * Q5032_SB, i % mr, mr, xqp, xsp, n)
        }
    }
}

//! The q5032 TILE kernel (the family anchor): q51's permutations and fallback, 4 tokens x mr rows a call off the group's
//! packed grp<mr> plane pair. Bit-exact vs 4 per-token GEMVs.
[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "q5032q8_gemv_gen", gen = "dasllama_gemm_gen::q5032_gemv"),
 tune_companion(fn = "q5032q8_layout_gen", gen = "dasllama_gemm_gen::q8q8_layout"),
 tune(gen = "dasllama_gemm_gen::q5032_tile",
      fallback = "dot_vpdpbusd_width512_mr16;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = qgp, noalias = sgp, noalias = xqp, noalias = xsp, noalias = xbsp), unused_argument(xbsp)]
def q5032q8_tile_gen(var yp : float?; qgp : uint8 const?; sgp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    let mr = int64(q5032q8_layout_gen())
    unsafe {
        for (t in range64(4l)) {
            for (r in range64(mr)) {
                yp[(t0 + t) * d + g * mr + r] = q5032_grp_row_dot(qgp, sgp, r, mr, xqp + (t0 + t) * n, xsp + (t0 + t) * (n / 32l), n)
            }
        }
    }
}

// The tag picks the strides, the layout companion, the tile and GEMV stamps, the scalar tail dot,
// and whether the fold reads the per-32 activation sums; the walks are written once.

def private b32g_layout(_f : KqTag_q51) : int64 => int64(q51q8_layout_gen())
def private b32g_layout(_f : KqTag_iq4nl32) : int64 => int64(iq4nl32q8_layout_gen())
def private b32g_bsum(_f : KqTag_q51) : bool => true
def private b32g_bsum(_f : KqTag_iq4nl32) : bool => false

def private b32g_tile(var yp : float?; qg : uint8 const?; sg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_q51) {
    q51q8_tile_gen(yp, qg, sg, xqp, xsp, xbsp, n, d, g, tk)
}
def private b32g_tile(var yp : float?; qg : uint8 const?; sg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq4nl32) {
    iq4nl32q8_tile_gen(yp, qg, sg, xqp, xsp, xbsp, n, d, g, tk)
}
def private b32g_gemv(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_q51) {
    q51q8_gemv_gen(yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}
def private b32g_gemv(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_iq4nl32) {
    iq4nl32q8_gemv_gen(yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}
def private b32g_scalar(wq : uint8 const?; ws : uint8 const?; xq : int8 const?; xs : float const?; n : int64; _f : KqTag_q51) : float => dot_q51q8_scalar(wq, ws, xq, xs, n)
def private b32g_scalar(wq : uint8 const?; ws : uint8 const?; xq : int8 const?; xs : float const?; n : int64; _f : KqTag_iq4nl32) : float => dot_iq4nl32q8_scalar(wq, ws, xq, xs, n)
def private b32g_layout(_f : KqTag_q4032) : int64 => int64(q4032q8_layout_gen())
def private b32g_bsum(_f : KqTag_q4032) : bool => false
def private b32g_tile(var yp : float?; qg : uint8 const?; sg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_q4032) {
    q4032q8_tile_gen(yp, qg, sg, xqp, xsp, xbsp, n, d, g, tk)
}
def private b32g_gemv(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_q4032) {
    q4032q8_gemv_gen(yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}
def private b32g_scalar(wq : uint8 const?; ws : uint8 const?; xq : int8 const?; xs : float const?; n : int64; _f : KqTag_q4032) : float => dot_q4032q8_scalar(wq, ws, xq, xs, n)
def private b32g_layout(_f : KqTag_q5032) : int64 => int64(q5032q8_layout_gen())
def private b32g_bsum(_f : KqTag_q5032) : bool => false
def private b32g_tile(var yp : float?; qg : uint8 const?; sg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_q5032) {
    q5032q8_tile_gen(yp, qg, sg, xqp, xsp, xbsp, n, d, g, tk)
}
def private b32g_gemv(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_q5032) {
    q5032q8_gemv_gen(yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}
def private b32g_scalar(wq : uint8 const?; ws : uint8 const?; xq : int8 const?; xs : float const?; n : int64; _f : KqTag_q5032) : float => dot_q5032q8_scalar(wq, ws, xq, xs, n)
[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#q20-device-layout-walk")]
def private b32g_layout(_f : KqTag_q20 | KqTag_q10) : int64 => int64(q8q8_layout_gen())
def private b32g_bsum(_f : KqTag_q20 | KqTag_q10) : bool => false

//! the eight levels of elements [8 i, 8 i + 8) of a low-bit row as one word's bytes, element 8 i the low byte
def private lowbit_levels8(wq : uint8 const?; i : int64; _f : KqTag_q10) : uint64 {
    let x = (uint64(unsafe(wq[i])) * 0x0101010101010101ul) & 0x8040201008040201ul
    let set = ((x + 0x7f7f7f7f7f7f7f7ful) >> 7ul) & 0x0101010101010101ul
    return 0xfffffffffffffffful ^ (set * 0xfeul)
}
def private lowbit_levels8(wq : uint8 const?; i : int64; _f : KqTag_q20) : uint64 {
    unsafe {
        var x = uint64(wq[2l * i]) | (uint64(wq[2l * i + 1l]) << 32ul)
        x = (x | (x << 12ul)) & 0x000f000f000f000ful
        x = (x | (x << 6ul)) & 0x0303030303030303ul
        return (x + 0x7f7f7f7f7f7f7f7ful) ^ 0x8080808080808080ul
    }
}

//! word `w`'s bytes at elements [e, e + 8) of row `r` of a grp<mr> q8 plane, `kgroup` bytes a row a column
def private put_grp_levels8(var dst : uint8?; w : uint64; e, r, mr, kgroup : int64) {
    unsafe {
        if (kgroup == 8l) {
            *reinterpret<uint64?>(dst + (e / 8l * mr + r) * 8l) = w
        } elif (kgroup == 4l) {
            let c = (e / 4l * mr + r) * 4l
            *reinterpret<uint?>(dst + c) = uint(w & 0xfffffffful)
            *reinterpret<uint?>(dst + c + mr * 4l) = uint(w >> 32ul)
        } else {
            for (k in range64(8l)) {
                let ek = e + k
                dst[(ek / kgroup * mr + r) * kgroup + ek % kgroup] = uint8((w >> uint64(k * 8l)) & 0xfful)
            }
        }
    }
}

//! the bytes of a low-bit walk group's panel: `mr` rows' levels as the q8 tile's plane, then their binary16 scales a block
def private b32g_panel_bytes(n, mr : int64; _f : KqTag_q20 | KqTag_q10) : int64 => mr * n + mr * (n / KQ_B32_ELEMS) * 2l
def private b32g_panel_bytes(_n, _mr : int64; _f : KqTag_q51 | KqTag_iq4nl32 | KqTag_q4032 | KqTag_q5032) : int64 => 0l

//! the planes a walk group's tile reads: a low-bit group (`mr` disk-order rows at `qg` / `sg`) decoded into panel `scp` as
//! the stamped q8 repack lays a group out - int8 levels `kgroup` bytes a row a column under the stamp's bias (128: the byte's
//! top bit), a block's binary16 scale bits a row after them; a packed group's own planes
[hint(unsafe_range_check, noalias = qg, noalias = sg, noalias = scp)]
def private b32g_panel(qg, sg : uint8 const?; var scp : uint8?; n, mr : int64; f : KqTag_q20 | KqTag_q10) : tuple<q : uint8 const?; s : uint8 const?> {
    let nb = n / KQ_B32_ELEMS
    let qrow = nb * b32_qb(f)
    let srow = b32_sbytes(nb, f)
    let kgroup = int64(q8q8_kgroup_gen())
    let flip = uint64(q8q8_wbias_gen() & 255) * 0x0101010101010101ul
    unsafe {
        var sd = reinterpret<uint16?>(scp + mr * n)
        for (r in range64(mr)) {
            let wq = qg + r * qrow
            let ws = sg + r * srow
            for (i in range64(n / 8l)) {
                put_grp_levels8(scp, lowbit_levels8(wq, i, f) ^ flip, i * 8l, r, mr, kgroup)
            }
            for (bi in range64(nb)) {
                sd[bi * mr + r] = uint16(u16_le(ws + b32_soff(bi, f), 0l))
            }
        }
        return (q = reinterpret<uint8 const?>(scp), s = reinterpret<uint8 const?>(sd))
    }
}
[unused_argument(scp, n, mr, f)]
def private b32g_panel(qg, sg : uint8 const?; var scp : uint8?; n, mr : int64; f : KqTag_q51 | KqTag_iq4nl32 | KqTag_q4032 | KqTag_q5032) : tuple<q : uint8 const?; s : uint8 const?> =>
    (q = qg, s = sg)

//! the q8 tile's bias sums over token rows [0, ntok) where a low-bit panel feeds a biased stamp
def private b32g_bias_sums(xqp : int8 const?; n, ntok : int64; _f : KqTag_q20 | KqTag_q10) : int const? => q8q8_bias_sums(xqp, n, ntok, int64(q8q8_wbias_gen()))
[unused_argument(xqp, n, ntok)]
def private b32g_bias_sums(xqp : int8 const?; n, ntok : int64; _f : KqTag_q51 | KqTag_iq4nl32 | KqTag_q4032 | KqTag_q5032) : int const? => null

//! a low-bit walk group's four tokens: the stamped q8 tile over the group's panel (`b32g_panel`), its four-token vector tile
//! under a stamp whose tile steps wider
def private b32g_tile(var yp : float?; qg : uint8 const?; sg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_q20 | KqTag_q10) {
    unsafe {
        let wg = reinterpret<int8 const?>(qg)
        let sc = reinterpret<uint16 const?>(sg)
        if (q8q8_tokstep_gen() != 4) {
            q8q8_tile4_s16_gen(yp, wg, sc, xqp, xsp, xbsp, n, d, g, tk)
        } else {
            q8q8_tile_s16_gen(yp, wg, sc, xqp, xsp, xbsp, n, d, g, tk)
        }
    }
}
[unused_argument(xbsp)]
def private b32g_gemv(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; f : KqTag_q20 | KqTag_q10) {
    rm_gemv_gen(yp, qp, sp, xqp, xsp, null, n, rb, re, f)
}
def private b32g_scalar(wq : uint8 const?; ws : uint8 const?; xq : int8 const?; xs : float const?; n : int64; f : KqTag_q20 | KqTag_q10) : float => dot_lowbit_q8_scalar(wq, ws, xq, xs, n, f)


//! the per-32 activation sums of token rows [row0, row0 + cnt) into `bsp` (row-major, nb a row) - the q51 fold's asum plane
def private b32g_fill_bsums(var bsp : int?; xqp : int8 const?; n, nb, row0, cnt : int64) {
    unsafe {
        for (tk in range64(row0, row0 + cnt)) {
            for (bi in range64(nb)) {
                var s = 0
                for (j in range64(32l)) {
                    s += int(xqp[tk * n + bi * 32l + j])
                }
                bsp[tk * nb + bi] = s
            }
        }
    }
}

// groupn slot (arm64-gen / x64-gen): region-contiguous rows-core spans off the grp<mr> planes;
// per-region per-32 activation sums precomputed once where the fold reads them, row tails
// (d % mr) disk-order via the portable scalar dot
def private b32g_groupn(var yp : float?; wq : uint8 const?; ws : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; n, d : int64; f : auto(TT)) {
    let nb = n / 32l
    let qb = b32_qb(f)
    let mr = b32g_layout(f)
    let ng = d / mr
    var myp = yp
    var bs : array<int>
    if (b32g_bsum(f)) {
        bs |> resize(nregions * nb)
    }
    unsafe {
        var bsp : int? = null
        if (b32g_bsum(f)) {
            bsp = addr(bs[0])
            for (r in range64(nregions)) {
                let xoff = offs[r * 2l + 1l]
                for (bi in range64(nb)) {
                    var s = 0
                    for (j in range64(32l)) {
                        s += int(xqp[xoff + bi * 32l + j])
                    }
                    bsp[r * nb + bi] = s
                }
            }
        }
        maybe_parallel_for(0, int(nregions * ng), matmul_chunks_gemv(int(nregions * ng * mr), get_q8_batch_chunks_per_job(), n * d * nregions)) $(gb, ge) {
            unsafe {
                var gg = int64(gb)
                while (gg < int64(ge)) {
                    let r = gg / ng
                    let gLocal = gg % ng
                    let gEnd = min(int64(ge) - r * ng, ng)
                    let woff = offs[r * 2l]
                    let xoff = offs[r * 2l + 1l]
                    b32g_gemv(myp + r * d, wq + (woff / 32l) * qb, ws + b32_soff(woff / 32l, f),
                              xqp + xoff, xsp + xoff / 32l, bsp != null ? bsp + r * nb : null, n, gLocal * mr, gEnd * mr, f)
                    gg = r * ng + gEnd
                }
            }
        }
        for (r in range64(nregions)) {   // row tails (d % mr): disk-order scalar dot per region
            let woff = offs[r * 2l]
            let xoff = offs[r * 2l + 1l]
            for (i in range64(ng * mr, d)) {
                myp[r * d + i] = b32g_scalar(wq + (woff / 32l + i * nb) * qb, ws + b32_soff(woff / 32l + i * nb, f),
                                             xqp + xoff, xsp + xoff / 32l, n, f)
            }
        }
    }
    delete bs
}

def private q51q8_groupn_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; n, d : int64) {
    b32g_groupn(yp, wq, ws, offs, nregions, xqp, xsp, n, d, KqTag_q51())
}

def private iq4nl32q8_groupn_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; n, d : int64) {
    b32g_groupn(yp, wq, ws, offs, nregions, xqp, xsp, n, d, KqTag_iq4nl32())
}

def private q4032q8_groupn_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; n, d : int64) {
    b32g_groupn(yp, wq, ws, offs, nregions, xqp, xsp, n, d, KqTag_q4032())
}

def private q5032q8_groupn_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; n, d : int64) {
    b32g_groupn(yp, wq, ws, offs, nregions, xqp, xsp, n, d, KqTag_q5032())
}

def private q20q8_groupn_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; n, d : int64) {
    b32g_groupn(yp, wq, ws, offs, nregions, xqp, xsp, n, d, KqTag_q20())
}

def private q10q8_groupn_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; n, d : int64) {
    b32g_groupn(yp, wq, ws, offs, nregions, xqp, xsp, n, d, KqTag_q10())
}

let private B32_ROWS_BSUMS = 1024   //! the block sums a rows call holds on its stack: an activation row of 32768 elements

//! rows [rb, re) of a per-32 plane against one Q8_0-form activation row - the fused chains' core: the member's GEMV over
//! its own plane layout, rb and re whole row groups; the activation's block sums filled here where the fold reads them
def private b32g_rows(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; n, rb, re : int64; f : auto(TT)) {
    if (!b32g_bsum(f)) {
        b32g_gemv(yp, qp, sp, xqp, xsp, null, n, rb, re, f)
        return
    }
    let nb = n / 32l
    panic("dasLLAMA: a per-32 rows call's block sums outgrow its stack scratch") if (nb > int64(B32_ROWS_BSUMS))
    var bs : int[B32_ROWS_BSUMS]
    unsafe {
        b32g_fill_bsums(addr(bs[0]), xqp, n, nb, 0l, 1l)
        b32g_gemv(yp, qp, sp, xqp, xsp, addr<int const?>(bs[0]), n, rb, re, f)
    }
}

[hot_path]
def private q51q8_rows_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; _xbsp : int const?; n, rb, re : int64) {
    b32g_rows(yp, qp, sp, xqp, xsp, n, rb, re, KqTag_q51())
}

[hot_path]
def private iq4nl32q8_rows_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; _xbsp : int const?; n, rb, re : int64) {
    b32g_rows(yp, qp, sp, xqp, xsp, n, rb, re, KqTag_iq4nl32())
}

[hot_path]
def private q4032q8_rows_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; _xbsp : int const?; n, rb, re : int64) {
    b32g_rows(yp, qp, sp, xqp, xsp, n, rb, re, KqTag_q4032())
}

[hot_path]
def private q5032q8_rows_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; _xbsp : int const?; n, rb, re : int64) {
    b32g_rows(yp, qp, sp, xqp, xsp, n, rb, re, KqTag_q5032())
}

[hot_path]
def private q20q8_rows_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; _xbsp : int const?; n, rb, re : int64) {
    b32g_rows(yp, qp, sp, xqp, xsp, n, rb, re, KqTag_q20())
}

[hot_path]
def private q10q8_rows_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; _xbsp : int const?; n, rb, re : int64) {
    b32g_rows(yp, qp, sp, xqp, xsp, n, rb, re, KqTag_q10())
}



//! kq_grp_row_dot's twin over a BYTE-EXPANDED panel (unpack_kq_panel_grp's output) - bit-exact
//! against the packed-plane dot. fmt picks the scale form only: 5 = u8 sc/mn + d/dmin, 6 = signed
//! per-16 sub-scales + d, 33/34 = per-32 (1 + 2s) + d, 23 = per-16 UNSIGNED strips + d/8; no bsum for 33/34/23.
def kq_grp_row_dot_b(fmt : int64; kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float {
    var acc = 0.0
    let nsb = n / 256l
    let ssb = fmt == 6l ? 18l : 20l
    unsafe {
        for (sbi in range64(nsb)) {
            let qb = sbi * 256l * mr
            let sb = sbi * ssb * mr
            var isum = 0
            var bsum = 0
            for (blk in range64(8l)) {
                let b = sbi * 8l + blk
                var ilo = 0
                var ihi = 0
                for (j in range64(4l)) {
                    for (t in range64(4l)) {
                        let qlo = fmt == 33l || fmt == 34l || fmt == 23l || fmt == 24l || fmt == 25l ? int(int8(kqg[qb + ((blk * 4l + j) * mr + r) * 4l + t])) : int(kqg[qb + ((blk * 4l + j) * mr + r) * 4l + t])
                        let qhi = fmt == 33l || fmt == 34l || fmt == 23l || fmt == 24l || fmt == 25l ? int(int8(kqg[qb + 128l * mr + ((blk * 4l + j) * mr + r) * 4l + t])) : int(kqg[qb + 128l * mr + ((blk * 4l + j) * mr + r) * 4l + t])
                        ilo += qlo * int(xqp[b * 32l + j * 4l + t])
                        ihi += qhi * int(xqp[b * 32l + 16l + j * 4l + t])
                    }
                }
                if (fmt == 33l || fmt == 34l) {
                    let sc = int(int8(ksg[sb + 4l * mr + blk * mr + r]))
                    isum += sc * (ilo + ihi)
                } elif (fmt == 23l || fmt == 24l) {
                    let s0 = int(ksg[sb + 4l * mr + 2l * blk * mr + r])
                    let s1 = int(ksg[sb + 4l * mr + (2l * blk + 1l) * mr + r])
                    isum += s0 * ilo + s1 * ihi
                } elif (fmt == 25l) {
                    let sc = int(ksg[sb + 4l * mr + blk * mr + r])   // per-32 UNSIGNED strip
                    isum += sc * (ilo + ihi)
                } elif (fmt == 6l) {
                    let s0 = int(int8(ksg[sb + 2l * blk * mr + r]))
                    let s1 = int(int8(ksg[sb + (2l * blk + 1l) * mr + r]))
                    isum += s0 * ilo + s1 * ihi
                    bsum += s0 * xbsp[b * 2l] + s1 * xbsp[b * 2l + 1l]
                } else {
                    let sc = int(ksg[sb + 4l * mr + blk * mr + r])
                    let mn = int(ksg[sb + 12l * mr + blk * mr + r])
                    isum += sc * (ilo + ihi)
                    bsum += mn * (xbsp[b * 2l] + xbsp[b * 2l + 1l])
                }
            }
            if (fmt == 33l || fmt == 34l || fmt == 23l || fmt == 24l || fmt == 25l) {
                let di = f16_to_f32(uint(ksg[sb + 2l * r]) | (uint(ksg[sb + 2l * r + 1l]) << 8u))
                acc += float(isum) * (di * xsp[sbi])
            } elif (fmt == 6l) {
                let dk6 = f16_to_f32(uint(ksg[sb + 16l * mr + 2l * r]) | (uint(ksg[sb + 16l * mr + 2l * r + 1l]) << 8u))
                acc += float(isum - 32 * bsum) * (dk6 * xsp[sbi])
            } else {
                let dd = f16_to_f32(uint(ksg[sb + 2l * r]) | (uint(ksg[sb + 2l * r + 1l]) << 8u))
                let dm = f16_to_f32(uint(ksg[sb + 2l * mr + 2l * r]) | (uint(ksg[sb + 2l * mr + 2l * r + 1l]) << 8u))
                let d8 = xsp[sbi]
                acc += float(isum) * (dd * d8)
                acc -= float(bsum) * (dm * d8)
            }
        }
    }
    return acc
}

// the backend kq repack slot: per-format stamped companions only; bake twin below (see
// repack_q8q8_gen — lanes cannot read math's globals)
def private repack_kq_gen(fmt : int; var kq : uint8?; var ks : uint8?; skq, sks : uint8 const?; n, d : int64) {
    repack_kq_grp(kq_fmt_of_id(fmt, "repack_kq_gen"), kq, ks, n, d, kq_layout_of(fmt), skq, sks)
}

def private repack_kq_bake(fmt : int; var kq : uint8?; var ks : uint8?; skq, sks : uint8 const?; n, d : int64) {
    repack_kq_grp(kq_fmt_of_id(fmt, "repack_kq_bake"), kq, ks, n, d, active_kq_layout_mr(fmt), skq, sks)
}

//! Generic grp<mr> single-token dot for mr != 4 slots and tails: scalar, correct anywhere, same
//! per-block fold order as the tile. wbias un-biases bias128 planes byte-wise (identity at
//! wbias=0); kgroup selects the plane's k-byte grouping (4 = dword, 8 = smmla row-pair).
def q8q8_token_grp_generic(var yp : float?; wg : int8 const?; sg : float const?; xq : int8 const?; xs : float const?; n, d, col, trow, mr : int64; wbias : int64 = 0l; kgroup : int64 = 4l) {
    let nb = n / 32l
    let wb0 = int(wbias)
    var f : float[32]   // scratch cap = the grid's max stampable mr (busd512 mr32 row)
    for (r in range64(mr)) {
        f[r] = 0.0
    }
    unsafe {
        for (bi in range64(nb)) {
            let wb = bi * mr * 32l
            let xb = bi * 32l
            let xsb = xs[bi]
            for (r in range64(mr)) {
                var acc = 0
                for (kg in range64(8l)) {
                    let wo = (kgroup == 8l
                        ? wb + (kg / 2l) * 8l * mr + r * 8l + (kg % 2l) * 4l
                        : wb + kg * 4l * mr + r * 4l)
                    let xo = xb + kg * 4l
                    acc += int(int8(int(wg[wo + 0l]) + wb0)) * int(xq[xo + 0l])
                    acc += int(int8(int(wg[wo + 1l]) + wb0)) * int(xq[xo + 1l])
                    acc += int(int8(int(wg[wo + 2l]) + wb0)) * int(xq[xo + 2l])
                    acc += int(int8(int(wg[wo + 3l]) + wb0)) * int(xq[xo + 3l])
                }
                f[int(r)] += float(acc) * sg[bi * mr + r] * xsb
            }
        }
        for (r in range64(mr)) {
            yp[trow * d + col + r] = f[int(r)]
        }
    }
}

// One (unit range x token range) cell of the interleaved batch walk (TB blocks outer, groups
// inner): the 1-D arm calls it once with the full token range, the 2-D grid arm once per cell,
// so both arms share one walk and stay byte-identical.
def template q8q8_batch_cell_template(var myp : float ?; wp : int8 const ?; sp : float const ?; xqp : int8 const ?; xsp : float const ?; xbsp : int const ?; n, d, nb, mr, TB : int64; ub, ue : int; tb0, te : int64; below_amx_step : bool) : void {
    unsafe {
        var tb = tb0
        while (tb < te) {
            let tbe = min(tb + TB, te)
            let tb4 = tb + ((tbe - tb) / 4l) * 4l
            for (gi in range(ub, ue)) {
                let g = int64(gi)
                let wgp = wp + g * mr * n
                let sgp = sp + g * mr * nb
                var tk = tb
                while (tk < tb4) {
                    if (below_amx_step) {
                        Q8TILE4(myp, wgp, sgp, xqp, xsp, xbsp, n, d, g, tk)
                    } else {
                        Q8TILE(myp, wgp, sgp, xqp, xsp, xbsp, n, d, g, tk)
                    }
                    tk += 4l
                }
                while (tk < tbe) {
                    Q8GEMV(myp + tk * d, wp, sp, xqp + tk * n, xsp + tk * nb, n, g * mr, (g + 1l) * mr)
                    tk++
                }
            }
            tb += TB
        }
    }
}

[from_template(src = "q8q8_batch_cell_template", Q8TILE = "q8q8_tile_gen", Q8TILE4 = "q8q8_tile4_gen", Q8GEMV = "q8q8_gemv_gen")]
def private q8q8_batch_cell_gen(var myp : float?; wp : int8 const?; sp : float const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, nb, mr, TB : int64; ub, ue : int; tb0, te : int64; below_amx_step : bool) {}

[from_template(src = "q8q8_batch_cell_template", Q8TILE = "q8q8_tile_s16_gen", Q8TILE4 = "q8q8_tile4_s16_gen", Q8GEMV = "q8q8_gemv_s16_gen")]
def private q8q8_batch_cell_s16_gen(var myp : float?; wp : int8 const?; sp : uint16 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, nb, mr, TB : int64; ub, ue : int; tb0, te : int64; below_amx_step : bool) {}

//! One bf16 walk over row groups [ub, ue) and tokens [tb0, tend) in blocks of `tb` tokens: a whole tile unit of `ngr` groups builds its panel once a block (`panel`) and runs the tile `ts` tokens at a time (`tile`);
//! a block's token tail and a group tail short of the unit go four tokens at a time to the vector tile (`tile4`, one group a call), then a token at a time to the rows core (`rows`, over `gn` groups).
def bf16_walk(ub, ue, ngr, tb0, tend, tb, ts : int64; panel : block<(g : int64) : void>;
              tile : block<(g, tk : int64) : void>; tile4 : block<(g, tk : int64) : void>;
              rows : block<(g, gn, tk : int64) : void>) {
    var t0 = tb0
    while (t0 < tend) {
        let tbe = min(t0 + tb, tend)
        let tbs = t0 + ((tbe - t0) / ts) * ts
        var g = ub
        while (g < ue) {
            let gn = min(ngr, ue - g)
            var tk = t0
            if (tk < tbs && gn == ngr) {
                invoke(panel, g)
                while (tk < tbs) {
                    invoke(tile, g, tk)
                    tk += ts
                }
            }
            while (tk + 4l <= tbe) {
                for (gi in range64(g, g + gn)) {
                    invoke(tile4, gi, tk)
                }
                tk += 4l
            }
            while (tk < tbe) {
                invoke(rows, g, gn, tk)
                tk++
            }
            g += gn
        }
        t0 += tb
    }
}

//! the tile units `ng` row groups make at `form` groups a unit, the last one short where `form` does not divide `ng`
def bf16_units(ng, form : int64) : int => int((ng + form - 1l) / form)

//! the first row group of tile unit `u`, `ng` for the unit past the last
def bf16_unit_group(u : int; form, ng : int64) : int => int(min(int64(u) * form, ng))

def template q8q8_batch_cell_bf16_template(var myp : float ?; wp : int8 const ?; sp : float const ?; xqp : int8 const ?; xsp : float const ?; xbsp : int const ?; xbp : uint8 const ?; n, d, nb, mr, TB : int64; ub, ue : int; tb0, tend, ngr : int64; var pp : uint16 ?) : void {
    q8q8_family_live()
    q8q8_amx_cfg_gen()
    unsafe {
        bf16_walk(int64(ub), int64(ue), ngr, tb0, tend, TB, int64(q8q8_tokstep_gen()), $(g : int64) {
            Q8PANEL(wp + g * mr * n, sp + g * mr * nb, mr, nb, n, ngr, pp)
        }, $(g, tk : int64) {
            Q8TILE(myp, reinterpret<int8 const?>(pp), sp + g * mr * nb, reinterpret<int8 const?>(xbp), xsp, null, n, d, g, tk)
        }, $(g, tk : int64) {
            Q8TILE4(myp, wp + g * mr * n, sp + g * mr * nb, xqp, xsp, xbsp, n, d, g, tk)
        }, $(g, gn, tk : int64) {
            Q8GEMV(myp + tk * d, wp, sp, xqp + tk * n, xsp + tk * nb, n, g * mr, (g + gn) * mr)
        })
    }
}

[from_template(src = "q8q8_batch_cell_bf16_template", Q8PANEL = "q8q8_panel_gen", Q8TILE = "q8q8_tile_gen", Q8TILE4 = "q8q8_tile4_gen", Q8GEMV = "q8q8_gemv_gen")]
def private q8q8_batch_cell_bf16(var myp : float?; wp : int8 const?; sp : float const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; xbp : uint8 const?; n, d, nb, mr, TB : int64; ub, ue : int; tb0, tend, ngr : int64; var pp : uint16?) {}

[from_template(src = "q8q8_batch_cell_bf16_template", Q8PANEL = "q8q8_panel_s16_gen", Q8TILE = "q8q8_tile_s16_gen", Q8TILE4 = "q8q8_tile4_s16_gen", Q8GEMV = "q8q8_gemv_s16_gen")]
def private q8q8_batch_cell_bf16_s16(var myp : float?; wp : int8 const?; sp : uint16 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; xbp : uint8 const?; n, d, nb, mr, TB : int64; ub, ue : int; tb0, tend, ngr : int64; var pp : uint16?) {}

// One (unit range x token range) cell of the amx-shaped walk (slice K I2 — the ts!=4 twin of
// q8q8_batch_cell_gen). Interior token cells are whole-macro; a ragged tail rides ONE overlapped
// macro (idempotent), inside the cell: a cell spans a tile step or more, the kernel's below_amx_step sends the rest to the vector walk.
def template q8q8_batch_amx_cell_template(var myp : float ?; wp : int8 const ?; sp : float const ?; xqp : int8 const ?; xsp : float const ?; xbsp : int const ?; n, d, nb, mr, TBa, ts, gs : int64; ub, ue : int; tb0, te : int64) : void {
    unsafe {
        var tb = tb0
        while (tb < te) {
            let tbe = min(tb + TBa, te)
            let tbS = tb + ((tbe - tb) / ts) * ts
            for (ui in range(ub, ue)) {
                let gg = int64(ui) * gs
                let wgp = wp + gg * mr * n
                let sgp = sp + gg * mr * nb
                var tk = tb
                while (tk < tbS) {
                    Q8TILE(myp, wgp, sgp, xqp, xsp, xbsp, n, d, gg, tk)
                    tk += ts
                }
                if (tk < tbe) {
                    Q8TILE(myp, wgp, sgp, xqp, xsp, xbsp, n, d, gg, tbe - ts)
                }
            }
            tb += TBa
        }
    }
}

[from_template(src = "q8q8_batch_amx_cell_template", Q8TILE = "q8q8_tile_gen")]
def private q8q8_batch_amx_cell_gen(var myp : float?; wp : int8 const?; sp : float const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, nb, mr, TBa, ts, gs : int64; ub, ue : int; tb0, te : int64) {}

[from_template(src = "q8q8_batch_amx_cell_template", Q8TILE = "q8q8_tile_s16_gen")]
def private q8q8_batch_amx_cell_s16_gen(var myp : float?; wp : int8 const?; sp : uint16 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, nb, mr, TBa, ts, gs : int64; ub, ue : int; tb0, te : int64) {}

// The interleaved batch GEMM. Token-blocked: TB tokens outer, groups inner, so the TB×n
// activation slice stays L2-resident (effective_token_block clamps TB to the per-box L2 budget —
// above ~L2/n it spills and prefill cliffs). Strides come off the layout/tokstep companions.
def template q8q8_batch_kernel_gen_template(var yp : float ?; wp : int8 const ?; sp : float const ?; xqp : int8 const ?; xsp : float const ?; n, d, ntok : int64) : void {
    let nb = n / 32l
    let mr = int64(q8q8_layout_gen())
    let wbias = int64(q8q8_wbias_gen())
    let ng = d / mr
    var myp = yp
    let TB = effective_token_block(g_q8_token_block, n)
    let xbsp = q8q8_bias_sums(xqp, n, ntok, wbias)
    let ts = int64(q8q8_tokstep_gen())   // tokens per tile call (4; 16/32 on amx stamps)
    let form = int64(q8q8_tileform_gen())
    let below_amx_step = ts != 4l && ntok < ts
    if (form > 0l && !below_amx_step) {
        let xbp = xbf16_build(xqp, xsp, n, ntok, 32l)
        let TBb = bf16_token_block()
        let nu = bf16_units(ng, form)
        let chunks = min(matmul_chunks(int(ng * mr), get_q8_batch_chunks_per_job(), n * d * ntok), nu)
        var panels = walk_panels(bf16_panel_bytes(n, form))
        var pbase = panels.base
        let pstride = panels.stride
        maybe_parallel_for_indexed(0, nu, chunks) $(slot, ub, ue) {
            unsafe {
                Q8CELLBF16(myp, wp, sp, xqp, xsp, xbsp, xbp, n, d, nb, mr, TBb, bf16_unit_group(ub, form, ng), bf16_unit_group(ue, form, ng), 0l, ntok, form, reinterpret<uint16?>(pbase + int64(slot) * pstride))
            }
        }
    } elif (ts != 4l && !below_amx_step) {
        // amx-shaped walk (slice I): one tile call covers ts tokens x gs row-groups; a ragged tail rides one overlapped macro (idempotent).
        let gs = ts / 16l                // row-groups per call — amx macros are square in tile units
        let ngu = ng / gs
        let TBa = max(TB, ts)
        let grid = matmul_grid(int(ngu), gs * mr, get_q8_batch_chunks_per_job(), n * d * ntok, ntok, int(ts))
        if (grid.y <= 1) {
            maybe_parallel_for(0, int(ngu), grid.x) $(ub, ue) {
                q8q8_amx_cfg_gen()      // latch stamps: load the TMUL palette on this worker
                Q8AMXCELL(myp, wp, sp, xqp, xsp, xbsp, n, d, nb, mr, TBa, ts, gs, ub, ue, 0l, ntok)
            }
        } else {
            // 2-D grid on the amx walk (slice K I2 — 18 macro units for 48 lanes was 2x starved vs 1-D): one claim per (unit x token) cell, rows-fastest decode.
            let ntile = ntok / ts
            let cells = grid.x * grid.y
            maybe_parallel_for(0, cells, cells) $(cb, ce) {
                q8q8_amx_cfg_gen()      // latch stamps: load the TMUL palette on this worker
                for (ci in range(cb, ce)) {
                    let ri = ci % grid.x
                    let ti = ci / grid.x
                    let ub = int(int64(ri) * ngu / int64(grid.x))
                    let ue = int(int64(ri + 1) * ngu / int64(grid.x))
                    let ctb = int64(ti) * ntile / int64(grid.y) * ts
                    let cte = ti == grid.y - 1 ? ntok : int64(ti + 1) * ntile / int64(grid.y) * ts
                    Q8AMXCELL(myp, wp, sp, xqp, xsp, xbsp, n, d, nb, mr, TBa, ts, gs, ub, ue, ctb, cte)
                }
            }
        }
        if (ngu * gs < ng) {
            // leftover row-groups (ng % gs, 16- but not 32-multiple dims): vector rows-core per token
            unsafe {
                for (tk in range64(ntok)) {
                    Q8GEMV(myp + tk * d, wp, sp, xqp + tk * n, xsp + tk * nb, n, ngu * gs * mr, ng * mr)
                }
            }
        }
    } else {
        let grid = matmul_grid(int(ng), mr, get_q8_batch_chunks_per_job(), n * d * ntok, ntok, 4)
        if (grid.y <= 1) {
            maybe_parallel_for(0, int(ng), grid.x) $(rb, re) {
                Q8CELL(myp, wp, sp, xqp, xsp, xbsp, n, d, nb, mr, TB, rb, re, 0l, ntok, below_amx_step)
            }
        } else {
            // 2-D grid (matmul_grid engaged): rows-fastest decode so concurrent workers share a token block's activation slice in LLC while streaming disjoint weight rows.
            let ntile = ntok / 4l
            let cells = grid.x * grid.y
            maybe_parallel_for(0, cells, cells) $(cb, ce) {
                for (ci in range(cb, ce)) {
                    let ri = ci % grid.x
                    let ti = ci / grid.x
                    let ub = int(int64(ri) * ng / int64(grid.x))
                    let ue = int(int64(ri + 1) * ng / int64(grid.x))
                    let ctb = int64(ti) * ntile / int64(grid.y) * 4l
                    let cte = ti == grid.y - 1 ? ntok : int64(ti + 1) * ntile / int64(grid.y) * 4l
                    Q8CELL(myp, wp, sp, xqp, xsp, xbsp, n, d, nb, mr, TB, ub, ue, ctb, cte, below_amx_step)
                }
            }
        }
    }
    unsafe {
        for (i in range64(ng * mr, d)) {   // row tails (d % mr) stay row-major in the repack
            let wrow = wp + i * n
            let srow = sp + i * nb
            for (tk in range64(ntok)) {
                myp[tk * d + i] = Q8DOT(wrow, srow, xqp + tk * n, xsp + tk * nb, n)
            }
        }
    }
}

[hot_path, from_template(src = "q8q8_batch_kernel_gen_template", Q8CELLBF16 = "q8q8_batch_cell_bf16", Q8AMXCELL = "q8q8_batch_amx_cell_gen", Q8CELL = "q8q8_batch_cell_gen", Q8GEMV = "q8q8_gemv_gen", Q8DOT = "dot_q8q8_idot4x4")]
def private q8q8_batch_kernel_neon_laneq_gen(var yp : float?; wp : int8 const?; sp : float const?; xqp : int8 const?; xsp : float const?; n, d, ntok : int64) {}

[hot_path, from_template(src = "q8q8_batch_kernel_gen_template", Q8CELLBF16 = "q8q8_batch_cell_bf16_s16", Q8AMXCELL = "q8q8_batch_amx_cell_s16_gen", Q8CELL = "q8q8_batch_cell_s16_gen", Q8GEMV = "q8q8_gemv_s16_gen", Q8DOT = "dot_q8q8_f16s")]
def private q8q8_batch_kernel_s16_gen(var yp : float?; wp : int8 const?; sp : uint16 const?; xqp : int8 const?; xsp : float const?; n, d, ntok : int64) {}

// mm slot: the hand laneq dispatch shape with the group walk handed to the generated rows core —
// ONE core call per chunk. Strides come off the layout companion, so the same wrapper serves
// both stamped layouts; the row tail (d % mr) stays row-major and rides the tail dot.
def template q8q8_kernel_gen_template(var yp : float ?; wp : int8 const ?; sp : float const ?; xqp : int8 const ?; xsp : float const ?; n, d : int64) : void {
    let nb = n / 32l
    let mr = int64(q8q8_layout_gen())
    let ng = d / mr
    var myp = yp
    maybe_parallel_for(0, int(ng), matmul_chunks_gemv(int(ng * mr), get_q8_batch_chunks_per_job(), n * d)) $(rb, re) {
        Q8GEMV(myp, wp, sp, xqp, xsp, n, int64(rb) * mr, int64(re) * mr)
    }
    unsafe {
        for (i in range64(ng * mr, d)) {
            myp[i] = Q8DOT(wp + i * n, sp + i * nb, xqp, xsp, n)
        }
    }
}

// group3: the hand laneq fused walk (one dispatch over the three regions' combined group
// space), each worker chunk split at region boundaries into at most three rows-core calls
def template q8q8_group3_gen_template(var y0p : float ?; var y1p : float ?; var y2p : float ?; wp : int8 const ?; sp : float const ?;
                                      woff0, woff1, woff2 : int64; xqp : int8 const ?; xsp : float const ?; n, d0, d1, d2 : int64) : void {
    let nb = n / 32l
    let mr = int64(q8q8_layout_gen())
    let ng0 = d0 / mr
    let ng1 = d1 / mr
    let ng2 = d2 / mr
    let ngtot = int(ng0 + ng1 + ng2)
    var w0 = y0p
    var w1 = y1p
    var w2 = y2p
    // oversplit only under team dispatch — same trade as the hand laneq group3
    maybe_parallel_for(0, ngtot, matmul_chunks_gemv(ngtot * int(mr), get_jobque_team_mode() ? get_q8_batch_chunks_per_job() : 1, n * (d0 + d1 + d2))) $(rb, re) {
        unsafe {
            let b0 = int64(rb)
            let e0 = min(int64(re), ng0)
            if (b0 < e0) {
                Q8GEMV(w0, wp + woff0, sp + woff0 / 32l, xqp, xsp, n, b0 * mr, e0 * mr)
            }
            let b1 = max(int64(rb) - ng0, 0l)
            let e1 = min(int64(re) - ng0, ng1)
            if (b1 < e1) {
                Q8GEMV(w1, wp + woff1, sp + woff1 / 32l, xqp, xsp, n, b1 * mr, e1 * mr)
            }
            let b2 = max(int64(rb) - ng0 - ng1, 0l)
            let e2 = min(int64(re) - ng0 - ng1, ng2)
            if (b2 < e2) {
                Q8GEMV(w2, wp + woff2, sp + woff2 / 32l, xqp, xsp, n, b2 * mr, e2 * mr)
            }
        }
    }
    unsafe {
        for (i in range64(ng0 * mr, d0)) {
            w0[i] = Q8DOT(wp + woff0 + i * n, sp + woff0 / 32l + i * nb, xqp, xsp, n)
        }
        for (i in range64(ng1 * mr, d1)) {
            w1[i] = Q8DOT(wp + woff1 + i * n, sp + woff1 / 32l + i * nb, xqp, xsp, n)
        }
        for (i in range64(ng2 * mr, d2)) {
            w2[i] = Q8DOT(wp + woff2 + i * n, sp + woff2 / 32l + i * nb, xqp, xsp, n)
        }
    }
}

// groupn: the hand laneq fused walk over the (region x group) space; each worker chunk runs
// region-contiguous rows-core spans + the bias post-add over the same span (an extra y pass,
// trivial next to the dots)
def template q8q8_groupn_gen_template(var yp : float ?; wp : int8 const ?; sp : float const ?; offs : int64 const ?; nregions : int64; xqp : int8 const ?; xsp : float const ?; bp : float const ?; boffs : int64 const ?; n, d : int64) : void {
    let nb = n / 32l
    let mr = int64(q8q8_layout_gen())
    let ng = d / mr
    var myp = yp
    maybe_parallel_for(0, int(nregions * ng), matmul_chunks_gemv(int(nregions * ng * mr), get_q8_batch_chunks_per_job(), n * d * nregions)) $(gb, ge) {
        unsafe {
            var gg = int64(gb)
            while (gg < int64(ge)) {
                let r = gg / ng
                let gLocal = gg % ng
                let gEnd = min(int64(ge) - r * ng, ng)
                let woff = offs[r * 2l]
                let xoff = offs[r * 2l + 1l]
                Q8GEMV(myp + r * d, wp + woff, sp + woff / 32l, xqp + xoff, xsp + xoff / 32l, n, gLocal * mr, gEnd * mr)
                if (bp != null) {
                    for (i in range64(gLocal * mr, gEnd * mr)) {
                        myp[r * d + i] += bp[boffs[r] + i]
                    }
                }
                gg = r * ng + gEnd
            }
        }
    }
    unsafe {
        for (r in range64(nregions)) {   // row tails (d % mr): row-major per region
            let woff = offs[r * 2l]
            let xoff = offs[r * 2l + 1l]
            for (i in range64(ng * mr, d)) {
                var v = Q8DOT(wp + woff + i * n, sp + woff / 32l + i * nb, xqp + xoff, xsp + xoff / 32l, n)
                if (bp != null) {
                    v += bp[boffs[r] + i]
                }
                myp[r * d + i] = v
            }
        }
    }
}

[from_template(src = "q8q8_kernel_gen_template", Q8GEMV = "q8q8_gemv_gen", Q8DOT = "dot_q8q8_idot4x4")]
def private q8q8_kernel_gen(var yp : float?; wp : int8 const?; sp : float const?; xqp : int8 const?; xsp : float const?; n, d : int64) {}

[from_template(src = "q8q8_group3_gen_template", Q8GEMV = "q8q8_gemv_gen", Q8DOT = "dot_q8q8_idot4x4")]
def private q8q8_group3_gen(var y0p : float?; var y1p : float?; var y2p : float?; wp : int8 const?; sp : float const?;
                            woff0, woff1, woff2 : int64; xqp : int8 const?; xsp : float const?; n, d0, d1, d2 : int64) {}

[from_template(src = "q8q8_groupn_gen_template", Q8GEMV = "q8q8_gemv_gen", Q8DOT = "dot_q8q8_idot4x4")]
def private q8q8_groupn_gen(var yp : float?; wp : int8 const?; sp : float const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; bp : float const?; boffs : int64 const?; n, d : int64) {}

[from_template(src = "q8q8_kernel_gen_template", Q8GEMV = "q8q8_gemv_s16_gen", Q8DOT = "dot_q8q8_f16s")]
def private q8q8_kernel_s16_gen(var yp : float?; wp : int8 const?; sp : uint16 const?; xqp : int8 const?; xsp : float const?; n, d : int64) {}

[from_template(src = "q8q8_group3_gen_template", Q8GEMV = "q8q8_gemv_s16_gen", Q8DOT = "dot_q8q8_f16s")]
def private q8q8_group3_s16_gen(var y0p : float?; var y1p : float?; var y2p : float?; wp : int8 const?; sp : uint16 const?;
                                woff0, woff1, woff2 : int64; xqp : int8 const?; xsp : float const?; n, d0, d1, d2 : int64) {}

[from_template(src = "q8q8_groupn_gen_template", Q8GEMV = "q8q8_gemv_s16_gen", Q8DOT = "dot_q8q8_f16s")]
def private q8q8_groupn_s16_gen(var yp : float?; wp : int8 const?; sp : uint16 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; bp : float const?; boffs : int64 const?; n, d : int64) {}

// mm_mx4 slot: the mx4 twin of q8q8_kernel_gen — group chunks handed to the generated mx4
// rows core, row tail (d % mr) row-major via dot_mx4q8 (tail planes stay row-major in the
// repack)
def private mx4q8_kernel_gen(var yp : float?; wn : uint8 const?; we : uint8 const?; xqp : int8 const?; xsp : float const?; n, d : int64) {
    let nrow = n / 2l
    let nbb = n / 32l
    let mr = int64(q8q8_layout_gen())
    let ng = d / mr
    var myp = yp
    var lut : int8[16]
    mxfp4_fill_lut(lut)
    unsafe {
        let lutp = addr(lut[0])   // frame outlives the join, so workers read a live pointer
        maybe_parallel_for(0, int(ng), matmul_chunks_gemv(int(ng * mr), get_q8_batch_chunks_per_job(), n * d)) $(rb, re) {
            mx4q8_gemv_gen(myp, wn, we, xqp, xsp, n, int64(rb) * mr, int64(re) * mr)
        }
        for (i in range64(ng * mr, d)) {
            myp[i] = dot_mx4q8(lutp, wn + i * nrow, we + i * nbb, xqp, xsp, n)
        }
    }
}

// groupn_mx4: the mx4 twin of q8q8_groupn_gen — region-contiguous rows-core spans + bias
// post-add, row tails row-major per region
def private mx4q8_groupn_gen(var yp : float?; wn : uint8 const?; we : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; bp : float const?; boffs : int64 const?; n, d : int64) {
    let nrow = n / 2l
    let nbb = n / 32l
    let mr = int64(q8q8_layout_gen())
    let ng = d / mr
    var myp = yp
    var lut : int8[16]
    mxfp4_fill_lut(lut)
    unsafe {
        let lutp = addr(lut[0])   // frame outlives the join, so workers read a live pointer
        maybe_parallel_for(0, int(nregions * ng), matmul_chunks_gemv(int(nregions * ng * mr), get_q8_batch_chunks_per_job(), n * d * nregions)) $(gb, ge) {
            unsafe {
                var gg = int64(gb)
                while (gg < int64(ge)) {
                    let r = gg / ng
                    let gLocal = gg % ng
                    let gEnd = min(int64(ge) - r * ng, ng)
                    let woff = offs[r * 2l]
                    let xoff = offs[r * 2l + 1l]
                    mx4q8_gemv_gen(myp + r * d, wn + woff / 2l, we + woff / 32l, xqp + xoff, xsp + xoff / 32l, n, gLocal * mr, gEnd * mr)
                    if (bp != null) {
                        for (i in range64(gLocal * mr, gEnd * mr)) {
                            myp[r * d + i] += bp[boffs[r] + i]
                        }
                    }
                    gg = r * ng + gEnd
                }
            }
        }
        for (r in range64(nregions)) {   // row tails (d % mr): row-major dot per region
            let woff = offs[r * 2l]
            let xoff = offs[r * 2l + 1l]
            for (i in range64(ng * mr, d)) {
                var v = dot_mx4q8(lutp, wn + woff / 2l + i * nrow, we + woff / 32l + i * nbb, xqp + xoff, xsp + xoff / 32l, n)
                if (bp != null) {
                    v += bp[boffs[r] + i]
                }
                myp[r * d + i] = v
            }
        }
    }
}

// One (group range x token range) cell of the mx4 batch walk: TB token blocks outer, groups
// inner, 4-token tile calls + per-token rows-core tails (ts pinned 4 — no amx tokstep here).
// The tile dequants each block-group once per 4 tokens straight off the planes.
def private mx4q8_batch_cell_gen(var myp : float?; wn : uint8 const?; we : uint8 const?; xqp : int8 const?; xsp : float const?; n, d, nb, mr, TB : int64; ub, ue : int; tb0, tend : int64) {
    unsafe {
        var tb = tb0
        while (tb < tend) {
            let tbe = min(tb + TB, tend)
            let tb4 = tb + ((tbe - tb) / 4l) * 4l
            for (gi in range(ub, ue)) {
                let g = int64(gi)
                let wng = wn + g * mr * (n / 2l)
                let weg = we + g * mr * nb
                var tk = tb
                while (tk < tb4) {
                    mx4q8_tile_gen(myp, wng, weg, xqp, xsp, null, n, d, g, tk)
                    tk += 4l
                }
                while (tk < tbe) {   // token tail (< 4): the rows core, one position
                    mx4q8_gemv_gen(myp + tk * d, wn, we, xqp + tk * n, xsp + tk * nb, n, g * mr, (g + 1l) * mr)
                    tk++
                }
            }
            tb += TB
        }
    }
}

// mx4_batch slot: batched MXFP4·Q8 GEMM straight off the interleaved planes — group chunks
// parallel, cell walk above per chunk. No expansion scratch: retires expand_mx4_region_q8 (the
// 3·d·n Q8 DRAM round-trip was 87% of gpt-oss x64 prefill wall).
def private mx4q8_batch_kernel_gen(var yp : float?; wn : uint8 const?; we : uint8 const?; xqp : int8 const?; xsp : float const?; n, d, ntok : int64) {
    let nb = n / 32l
    let nrow = n / 2l
    let mr = int64(q8q8_layout_gen())
    let ng = d / mr
    var myp = yp
    let TB = effective_token_block(g_q8_token_block, n)
    var lut : int8[16]
    mxfp4_fill_lut(lut)
    unsafe {
        let lutp = addr(lut[0])   // frame outlives the join, so workers read a live pointer
        maybe_parallel_for(0, int(ng), matmul_chunks(int(ng * mr), get_q8_batch_chunks_per_job(), n * d * ntok)) $(ub, ue) {
            mx4q8_batch_cell_gen(myp, wn, we, xqp, xsp, n, d, nb, mr, TB, ub, ue, 0l, ntok)
        }
        for (tk in range64(ntok)) {   // row tails (d % mr): row-major per token
            for (i in range64(ng * mr, d)) {
                myp[tk * d + i] = dot_mx4q8(lutp, wn + i * nrow, we + i * nb, xqp + tk * n, xsp + tk * nb, n)
            }
        }
    }
}

// mx4_batch_groupn slot: the fused MoE prefill form — ONE dispatch
// runs every touched expert's batched GEMM through the SAME batch cell walk; bias post-adds over
// the span by the worker that owns it (bit-identical to add-at-store).
def private mx4q8_batch_groupn_gen(var yp : float?; wn : uint8 const?; we : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; bp : float const?; boffs : int64 const?; n, d : int64) {
    let nb = n / 32l
    let nrow = n / 2l
    let mr = int64(q8q8_layout_gen())
    let ng = d / mr
    var myp = yp
    let TB = effective_token_block(g_q8_token_block, n)
    var lut : int8[16]
    mxfp4_fill_lut(lut)
    unsafe {
        let lutp = addr(lut[0])   // frame outlives the join, so workers read a live pointer
        maybe_parallel_for(0, int(nregions * ng), matmul_chunks_gemv(int(nregions * ng * mr), get_q8_batch_chunks_per_job(), n * d * nregions)) $(gb, ge) {
            unsafe {
                var gg = int64(gb)
                while (gg < int64(ge)) {
                    let r = gg / ng
                    let gLocal = gg % ng
                    let gEnd = min(int64(ge) - r * ng, ng)
                    let woff = offs[r * 3l]
                    let row0 = offs[r * 3l + 1l]
                    let cnt = offs[r * 3l + 2l]
                    mx4q8_batch_cell_gen(myp, wn + woff / 2l, we + woff / 32l, xqp, xsp, n, d, nb, mr, TB, int(gLocal), int(gEnd), row0, row0 + cnt)
                    if (bp != null) {
                        for (tk in range64(row0, row0 + cnt)) {
                            for (i in range64(gLocal * mr, gEnd * mr)) {
                                myp[tk * d + i] += bp[boffs[r] + i]
                            }
                        }
                    }
                    gg = r * ng + gEnd
                }
            }
        }
        for (r in range64(nregions)) {   // row tails (d % mr): row-major per (region, token)
            let woff = offs[r * 3l]
            let row0 = offs[r * 3l + 1l]
            let cnt = offs[r * 3l + 2l]
            for (tk in range64(row0, row0 + cnt)) {
                for (i in range64(ng * mr, d)) {
                    var v = dot_mx4q8(lutp, wn + woff / 2l + i * nrow, we + woff / 32l + i * nb, xqp + tk * n, xsp + tk * nb, n)
                    if (bp != null) {
                        v += bp[boffs[r] + i]
                    }
                    myp[tk * d + i] = v
                }
            }
        }
    }
}

// mm_kq slot: the K-quant twin of q8q8_kernel_gen/mx4q8_kernel_gen — group chunks handed to
// the stamped kq rows core for the format, row tail (d % mr) row-major via the portable dots
// (tail rows stay disk-order in the repack)
def private kq_kernel_gen(fmt : int; var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) {   // nolint:STYLE037 - the stamp's ladder, one arm per KqFmt member
    let mr = kq_layout_of(fmt)
    let ng = d / mr
    var myp = yp
    let kf = kq_fmt_of_id(fmt, "kq_kernel_gen")
    kq_fmt_stamp(kf) $(F) {
        maybe_parallel_for(0, int(ng), matmul_chunks_gemv(int(ng * mr), get_q8_batch_chunks_per_job(), n * d)) $(rb, re) {
            kq_gemv_gen(myp, kqp, ksp, xqp, xsp, xbsp, n, int64(rb) * mr, int64(re) * mr, F)
        }
        kq_rows_kernel(F, kf, myp, kqp, ksp, xqp, xsp, xbsp, n, ng * mr, d)
    }
}

//! The kq GEMV family, one overload per `KqFmt` member: rows [rb, re) through the format's `<fmt>q8_gemv_gen`, a panic for
//! a format with no superblock GEMV.
def kq_gemv_gen(var _yp : float?; _kqp : uint8 const?; _ksp : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _rb, _re : int64; _f : KqTag_q8) {
    panic("q8 has no kq gemv stamp")
}

def kq_gemv_gen(var _yp : float?; _kqp : uint8 const?; _ksp : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _rb, _re : int64; _f : KqTag_q51) {
    panic("q51 has no kq gemv stamp")
}

def kq_gemv_gen(var _yp : float?; _kqp : uint8 const?; _ksp : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _rb, _re : int64; _f : KqTag_iq4nl32) {
    panic("iq4nl32 has no kq gemv stamp")
}

def kq_gemv_gen(var _yp : float?; _kqp : uint8 const?; _ksp : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _rb, _re : int64; _f : KqTag_q4032) {
    panic("q4032 has no kq gemv stamp")
}

def kq_gemv_gen(var _yp : float?; _kqp : uint8 const?; _ksp : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _rb, _re : int64; _f : KqTag_q5032) {
    panic("q5032 has no kq gemv stamp")
}

def kq_gemv_gen(var _yp : float?; _kqp : uint8 const?; _ksp : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _rb, _re : int64; _f : KqTag_mx4) {
    panic("mx4 has no kq gemv stamp")
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_k4) {
    k4q8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_k5) {
    k5q8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_k6) {
    k6q8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_q40) {
    q40q8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_nv4) {
    nv4q8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

//! the row-major families by tag, the rare rail's and the cells' one dispatch under `kq_fmt_stamp`: rows [rb, re) of a device
//! plane against one activation row (`rm_gemv_gen`), and every row against four token rows at a row's stride (`rm_tile4_gen`);
//! q8's planes are the int8 rows and the f16 scales the other members' byte planes stand in for
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; _xbs : int const?; n, rb, re : int64; _f : KqTag_q8) {
    unsafe {
        q8q8_rm_gemv_gen(yp, reinterpret<int8 const?>(dq), reinterpret<uint16 const?>(ds), xq, xs, n, rb, re)
    }
}

def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; _xbs : int const?; n, d : int64; _f : KqTag_q8) {
    unsafe {
        q8q8_rm_tile4_gen(yp, reinterpret<int8 const?>(dq), reinterpret<uint16 const?>(ds), xq, xs, n, d)
    }
}

def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_k4) => k4q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_k5) => k5q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_k6) => k6q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_q40) => q40q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_q51) => q51q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_iq4xs) => iq4xsq8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_k3) => k3q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_iq3s) => iq3sq8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_iq3xxs) => iq3xxsq8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_iq4nl) => iq4nlq8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_k2) => k2q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_iq2s) => iq2sq8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_iq2xs) => iq2xsq8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_iq2xxs) => iq2xxsq8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_mx4) => mx4q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_iq4nl32) => iq4nl32q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_iq3s4) => iq3s4q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_q4032) => q4032q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_q5032) => q5032q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_nv4) => nv4q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_mlx4) => mlx4q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_mlx8) => mlx8q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_mlx4b) => mlx4bq8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_mlx8b) => mlx8bq8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_mlx6b) => mlx6bq8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_q20) => q20q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_q10) => q10q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_iq1s) => iq1sq8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_iq1m) => iq1mq8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)

def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_tq2) => tq2q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)

def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_tq1) => tq1q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)

def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_k4) => k4q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_k5) => k5q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_k6) => k6q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_q40) => q40q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_q51) => q51q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_iq4xs) => iq4xsq8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_k3) => k3q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_iq3s) => iq3sq8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_iq3xxs) => iq3xxsq8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_iq4nl) => iq4nlq8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_k2) => k2q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_iq2s) => iq2sq8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_iq2xs) => iq2xsq8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_iq2xxs) => iq2xxsq8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_mx4) => mx4q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_iq4nl32) => iq4nl32q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_iq3s4) => iq3s4q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_q4032) => q4032q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_q5032) => q5032q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_nv4) => nv4q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_mlx4) => mlx4q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_mlx8) => mlx8q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_mlx4b) => mlx4bq8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_mlx8b) => mlx8bq8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_mlx6b) => mlx6bq8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_q20) => q20q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_q10) => q10q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_iq1s) => iq1sq8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_iq1m) => iq1mq8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_tq2) => tq2q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)

def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_tq1) => tq1q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_iq4xs) {
    iq4xsq8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}
def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_iq3s4) {
    iq3s4q8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_k3) {
    k3q8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_iq3s) {
    iq3sq8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_iq3xxs) {
    iq3xxsq8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_iq4nl) {
    iq4nlq8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_k2) {
    k2q8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_tq2) {
    tq2q8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_tq1) {
    tq1q8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_iq2s) {
    iq2sq8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_iq2xs) {
    iq2xsq8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_iq2xxs) {
    iq2xxsq8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

[arch(at = "../ARCHITECTURE_ENGINE_FORMATS_IQ1.md#iq1-grp-cpu")]
def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; f : KqTag_iq1s | KqTag_iq1m) {
    rm_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, f)
}

//! The kq 4-token tile family, one overload per `KqFmt` member: mr-group `g` at token `tk` through the format's
//! `<fmt>q8_tile_gen`, a panic for a format with no superblock tile.
def kq_tile_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_q8) {
    panic("q8 has no kq tile stamp")
}

def kq_tile_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_q51) {
    panic("q51 has no kq tile stamp")
}

def kq_tile_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_iq4nl32) {
    panic("iq4nl32 has no kq tile stamp")
}

def kq_tile_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_q4032) {
    panic("q4032 has no kq tile stamp")
}

def kq_tile_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_q5032) {
    panic("q5032 has no kq tile stamp")
}

def kq_tile_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_mx4) {
    panic("mx4 has no kq tile stamp")
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_k4) {
    k4q8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_k5) {
    k5q8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_k6) {
    k6q8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_q40) {
    q40q8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_nv4) {
    nv4q8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq4xs) {
    iq4xsq8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}
def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq3s4) {
    iq3s4q8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_k3) {
    k3q8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq3s) {
    iq3sq8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq3xxs) {
    iq3xxsq8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq4nl) {
    iq4nlq8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_k2) {
    k2q8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_tq2) {
    tq2q8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_tq1) {
    tq1q8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq2s) {
    iq2sq8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq2xs) {
    iq2xsq8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq2xxs) {
    iq2xxsq8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq1s) {
    iq1sq8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq1m) {
    iq1mq8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_q8) {
    panic("q8 has no kq tile4 stamp")
}

def private kq_tile4_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_q51) {
    panic("q51 has no kq tile4 stamp")
}

def private kq_tile4_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_iq4nl32) {
    panic("iq4nl32 has no kq tile4 stamp")
}

def private kq_tile4_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_q4032) {
    panic("q4032 has no kq tile4 stamp")
}

def private kq_tile4_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_q5032) {
    panic("q5032 has no kq tile4 stamp")
}

def private kq_tile4_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_mx4) {
    panic("mx4 has no kq tile4 stamp")
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_k4) {
    k4q8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_k5) {
    k5q8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_k6) {
    k6q8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_q40) {
    q40q8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_nv4) {
    nv4q8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq4xs) {
    iq4xsq8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq3s4) {
    iq3s4q8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_k3) {
    k3q8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq3s) {
    iq3sq8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq3xxs) {
    iq3xxsq8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq4nl) {
    iq4nlq8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_k2) {
    k2q8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_tq2) {
    tq2q8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_tq1) {
    tq1q8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq2s) {
    iq2sq8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq2xs) {
    iq2xsq8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq2xxs) {
    iq2xxsq8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq1s) {
    iq1sq8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}
def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq1m) {
    iq1mq8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

//! bf16 round-to-nearest-even of an f32 bit pattern; the operands are finite products, a NaN payload is not preserved
def bf16_bits(f : float) : uint16 {
    let u = unsafe(reinterpret<uint>(f))
    return uint16((u + 0x7FFFu + ((u >> 16u) & 1u)) >> 16u)
}

//! the 64-byte boundary at or after a bf16 plane pointer; the plane carries 32 spare elements for it
def bf16_align64(var p : uint16?) : uint16? => unsafe(p + ((32l - (int64(intptr(p) >> 1ul) & 31l)) & 31l))

var private @scratch @exact_size g_kq_xbf16 : array<uint16>
var private @scratch @exact_size g_walk_panel : array<uint8>
var private @scratch @exact_size g_walk_bsum : array<int>

//! the batch walk's panels in the calling context's scratch - one of `bytes` per dispatch slot, each on a cache line with a line to spare; slot s starts at `base + s * stride`
def private walk_panels(bytes : int64) : tuple<base : uint8?; stride : int64> {
    let stride = round_up(bytes, 64l) + 64l
    g_walk_panel |> overwrite_resize(stride * int64(get_dispatch_slot_bound()) + 64l)
    unsafe {
        var p = addr(g_walk_panel[0])
        p += int64((64ul - (intptr(p) & 63ul)) & 63ul)
        return (base = p, stride = stride)
    }
}

//! the q8 walk's bias sums in the calling context's scratch: -128 times each 32-block's activation sum, `n / 32` a token; null where the stamped plane carries no bias
def private q8q8_bias_sums(xqp : int8 const?; n, ntok, wbias : int64) : int const? {
    return null if (wbias == 0l)
    let nb = n / Q8_BLOCK_ELEMS
    g_walk_bsum |> overwrite_resize(ntok * nb)
    unsafe {
        var bsp = addr(g_walk_bsum[0])
        for (t in range64(ntok)) {
            let xrow = xqp + t * n
            for (bi in range64(nb)) {
                var s = 0
                let xb = bi * Q8_BLOCK_ELEMS
                for (j in range64(Q8_BLOCK_ELEMS)) {
                    s += int(xrow[xb + j])
                }
                bsp[t * nb + bi] = -128 * s
            }
        }
        return bsp
    }
}

//! one bf16 panel of `ngr` row groups, in bytes
def private bf16_panel_bytes(n, ngr : int64) : int64 => ngr * 16l * n * 2l

//! the panel a superblock format's walk decodes into: the bf16 panel under a bf16 tile form, the byte panel where the tile reads unpacked quants, none where it reads the packed planes
def kq_walk_panel_bytes(fmt : int; n, mr : int64) : int64 {
    let form = int64(kq_tileform_of(fmt))
    return bf16_panel_bytes(n, form) if (form > 0l)
    return 0l if (kq_reads_packed_planes(int64(fmt)))
    return mr * (n / KQ_SB_ELEMS) * KQ_SB_ELEMS + (kq_is_grid1(fmt) ? grid1_scale_panel_bytes(mr, n / KQ_SB_ELEMS) : 0l)
}

def private x_as_float(v : int8) : float => float(v)
def private x_as_float(v : float) : float => v

//! the activation plane as bf16 bits in the 64-aligned scratch: token t's element i is `x[t * n + i]`
//! times its block scale `xsp[t * nblk + i / bsz]`, or the element itself under a null `xsp`
def xbf16_build(xqp : auto const?; xsp : float const?; n, ntok, bsz : int64) : uint8 const? {
    let nblk = n / bsz
    g_kq_xbf16 |> overwrite_resize(ntok * n + 32l)
    unsafe {
        var hx = bf16_align64(addr(g_kq_xbf16[0]))
        let jobs = is_job_que_available() ? int(min(ntok, 16l)) : 1
        maybe_parallel_for(0, int(ntok), jobs) $(tb, te) {
            unsafe {
                for (t in range(tb, te)) {
                    let xrow = xqp + int64(t) * n
                    let srow = xsp + int64(t) * nblk
                    var hrow = hx + int64(t) * n
                    for (bi in range64(nblk)) {
                        let s = xsp == null ? 1.0 : srow[bi]
                        for (i in range64(bi * bsz, bi * bsz + bsz)) {
                            hrow[i] = bf16_bits(x_as_float(xrow[i]) * s)
                        }
                    }
                }
            }
        }
        return reinterpret<uint8 const?>(hx)
    }
}

def private kq_panel_gen(_kqg : uint8 const?; _ksg : uint8 const?; _mr, _nsb, _n, _ngr : int64; var _dst : uint16?; _f : KqTag_q8) {
    panic("q8 has no kq bf16 panel")
}

def private kq_panel_gen(_kqg : uint8 const?; _ksg : uint8 const?; _mr, _nsb, _n, _ngr : int64; var _dst : uint16?; _f : KqTag_q51) {
    panic("q51 has no bf16 panel")
}

def private kq_panel_gen(_kqg : uint8 const?; _ksg : uint8 const?; _mr, _nsb, _n, _ngr : int64; var _dst : uint16?; _f : KqTag_iq4nl32) {
    panic("iq4nl32 has no bf16 panel")
}

def private kq_panel_gen(_kqg : uint8 const?; _ksg : uint8 const?; _mr, _nsb, _n, _ngr : int64; var _dst : uint16?; _f : KqTag_q4032) {
    panic("q4032 has no bf16 panel")
}

def private kq_panel_gen(_kqg : uint8 const?; _ksg : uint8 const?; _mr, _nsb, _n, _ngr : int64; var _dst : uint16?; _f : KqTag_q5032) {
    panic("q5032 has no bf16 panel")
}

def private kq_panel_gen(_kqg : uint8 const?; _ksg : uint8 const?; _mr, _nsb, _n, _ngr : int64; var _dst : uint16?; _f : KqTag_mx4) {
    panic("mx4 has no bf16 panel")
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_k4) {
    k4q8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_k5) {
    k5q8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_k6) {
    k6q8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_q40) {
    q40q8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_nv4) {
    nv4q8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_iq4xs) {
    iq4xsq8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_iq3s4) {
    iq3s4q8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_k3) {
    k3q8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_iq3s) {
    iq3sq8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_iq3xxs) {
    iq3xxsq8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_iq4nl) {
    iq4nlq8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_k2) {
    k2q8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_tq2) {
    tq2q8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_tq1) {
    tq1q8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_iq2s) {
    iq2sq8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_iq2xs) {
    iq2xsq8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_iq2xxs) {
    iq2xxsq8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

typedef KqTileGenFn = function<(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; d : int64; g : int64; t0 : int64) : void>
typedef KqPanelGenFn = function<(kqg : uint8 const?; ksg : uint8 const?; mr : int64; nsb : int64; n : int64; ngr : int64; var dst : uint16?) : void>
typedef KqRmTile4GenFn = function<(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; d : int64) : void>

//! One kq format's [tune] family registries - each `<fn>_variants()`, the reference row first, one row per stamped perm
//! under DAS_TUNE_MODE=tune/test. A tile walk covers the formats whose tile rows are non-empty (q8, the per-32 formats and
//! mx4 carry their own tile families); the rm gemv and tile4 rows are stamped for every format but q8 (its own rows type).
struct KqRegistries {
    tile : array<tuple<string; KqTileGenFn>>
    tile4 : array<tuple<string; KqTileGenFn>>
    gemv : array<tuple<string; MatmulKqRowsFn>>
    layout : array<tuple<string; function<() : int>>>
    tileform : array<tuple<string; function<() : int>>>
    amx_cfg : array<tuple<string; function<() : void>>>
    witness : array<tuple<string; function<() : bool>>>
    panel : array<tuple<string; KqPanelGenFn>>
    rm_gemv : array<tuple<string; MatmulKqRowsFn>>
    rm_tile4 : array<tuple<string; KqRmTile4GenFn>>
    rm_witness : array<tuple<string; function<() : bool>>>
}

//! a format's registries by its member: the stamp resolves the member's `kq_registries` overload at compile time
def kq_registries_of(kf : KqFmt) : KqRegistries {   // nolint:STYLE037 - kq_fmt_stamp's generated arms, one a format
    var regs : KqRegistries
    kq_fmt_stamp(kf) $(F) {
        regs <- kq_registries(F) // nolint:PERF030 - fresh; one format arm
    }
    return <- regs
}

//! the members whose registries pass `keep`, in KqFmt order - the one walk every family census reads
def kq_family_fmts(keep : block<(regs : KqRegistries) : bool>) : array<KqFmt> {
    var fmts : array<KqFmt>
    for (kf in type<KqFmt>) {
        var regs <- kq_registries_of(kf)
        if (invoke(keep, regs)) {
            fmts |> push(kf)
        }
        delete regs
    }
    return <- fmts
}

//! the formats with a row-major [tune] family: every member with rm rows, then q8 (its rows ride `q8q8_rm_gemv_gen_variants`)
def rm_family_fmts() : array<KqFmt> {
    var fmts <- kq_family_fmts() $(regs : KqRegistries) => !empty(regs.rm_gemv)
    fmts |> push(KqFmt.q8)
    return <- fmts
}

def kq_registries(_f : KqTag_q8) : KqRegistries => <- KqRegistries()

def kq_registries(_f : KqTag_q51) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(rm_gemv <- q51q8_rm_gemv_gen_variants(), rm_tile4 <- q51q8_rm_tile4_gen_variants(), rm_witness <- q51q8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

def kq_registries(_f : KqTag_iq4nl32) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(rm_gemv <- iq4nl32q8_rm_gemv_gen_variants(), rm_tile4 <- iq4nl32q8_rm_tile4_gen_variants(), rm_witness <- iq4nl32q8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

def kq_registries(_f : KqTag_q4032) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(rm_gemv <- q4032q8_rm_gemv_gen_variants(), rm_tile4 <- q4032q8_rm_tile4_gen_variants(), rm_witness <- q4032q8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

//! the affine members' registries: the row-major family alone - their dense planes serve on the portable per-32 kernels,
//! and no kq-lattice or panel stamp exists for them
def kq_registries(_f : KqTag_mlx4) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(rm_gemv <- mlx4q8_rm_gemv_gen_variants(), rm_tile4 <- mlx4q8_rm_tile4_gen_variants(), rm_witness <- mlx4q8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

def kq_registries(_f : KqTag_mlx8) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(rm_gemv <- mlx8q8_rm_gemv_gen_variants(), rm_tile4 <- mlx8q8_rm_tile4_gen_variants(), rm_witness <- mlx8q8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

def kq_registries(_f : KqTag_mlx4b) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(rm_gemv <- mlx4bq8_rm_gemv_gen_variants(), rm_tile4 <- mlx4bq8_rm_tile4_gen_variants(), rm_witness <- mlx4bq8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

def kq_registries(_f : KqTag_mlx8b) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(rm_gemv <- mlx8bq8_rm_gemv_gen_variants(), rm_tile4 <- mlx8bq8_rm_tile4_gen_variants(), rm_witness <- mlx8bq8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

def kq_registries(_f : KqTag_mlx6b) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(rm_gemv <- mlx6bq8_rm_gemv_gen_variants(), rm_tile4 <- mlx6bq8_rm_tile4_gen_variants(), rm_witness <- mlx6bq8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

//! q20's registries: the row-major family alone, as the affine members' - its planes serve on the portable per-32 kernels
def kq_registries(_f : KqTag_q20) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(rm_gemv <- q20q8_rm_gemv_gen_variants(), rm_tile4 <- q20q8_rm_tile4_gen_variants(), rm_witness <- q20q8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

//! q10's registries: the row-major family alone, as q20's
def kq_registries(_f : KqTag_q10) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(rm_gemv <- q10q8_rm_gemv_gen_variants(), rm_tile4 <- q10q8_rm_tile4_gen_variants(), rm_witness <- q10q8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

//! the 1-bit members' registries: the grp tile family over a decoded panel and the row-major family over the device planes
def kq_registries(_f : KqTag_iq1s) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(tile <- iq1sq8_tile_gen_variants(), tile4 <- iq1sq8_tile4_gen_variants(), gemv <- iq1sq8_gemv_gen_variants(),
            layout <- iq1sq8_layout_gen_variants(), tileform <- iq1sq8_tileform_gen_variants(), amx_cfg <- iq1sq8_amx_cfg_gen_variants(),
            witness <- iq1sq8_witness_gen_variants(), panel <- iq1sq8_panel_gen_variants(),
            rm_gemv <- iq1sq8_rm_gemv_gen_variants(), rm_tile4 <- iq1sq8_rm_tile4_gen_variants(), rm_witness <- iq1sq8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

def kq_registries(_f : KqTag_iq1m) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(tile <- iq1mq8_tile_gen_variants(), tile4 <- iq1mq8_tile4_gen_variants(), gemv <- iq1mq8_gemv_gen_variants(),
            layout <- iq1mq8_layout_gen_variants(), tileform <- iq1mq8_tileform_gen_variants(), amx_cfg <- iq1mq8_amx_cfg_gen_variants(),
            witness <- iq1mq8_witness_gen_variants(), panel <- iq1mq8_panel_gen_variants(),
            rm_gemv <- iq1mq8_rm_gemv_gen_variants(), rm_tile4 <- iq1mq8_rm_tile4_gen_variants(), rm_witness <- iq1mq8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

def private kq_tileform(_f : KqTag_mlx4 | KqTag_mlx8 | KqTag_mlx4b | KqTag_mlx8b | KqTag_mlx6b | KqTag_q20 | KqTag_q10) : int => 0
def private kq_amx_arm(_f : KqTag_mlx4 | KqTag_mlx8 | KqTag_mlx4b | KqTag_mlx8b | KqTag_mlx6b | KqTag_q20 | KqTag_q10) {}
def private kq_tileform(_f : KqTag_iq1s) : int => iq1sq8_tileform_gen()
def private kq_amx_arm(_f : KqTag_iq1s) {
    iq1sq8_witness_gen()
    iq1sq8_amx_cfg_gen()
}
def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_iq1s) {
    iq1sq8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}
def private kq_tileform(_f : KqTag_iq1m) : int => iq1mq8_tileform_gen()
def private kq_amx_arm(_f : KqTag_iq1m) {
    iq1mq8_witness_gen()
    iq1mq8_amx_cfg_gen()
}
def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_iq1m) {
    iq1mq8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}
def kq_gemv_gen(var _yp : float?; _kqp : uint8 const?; _ksp : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _rb, _re : int64; _f : KqTag_mlx4 | KqTag_mlx8 | KqTag_mlx4b | KqTag_mlx8b | KqTag_mlx6b | KqTag_q20 | KqTag_q10) {
    panic("an affine or low-bit member has no kq gemv stamp")
}
def kq_tile_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_mlx4 | KqTag_mlx8 | KqTag_mlx4b | KqTag_mlx8b | KqTag_mlx6b | KqTag_q20 | KqTag_q10) {
    panic("an affine or low-bit member has no kq tile stamp")
}
def private kq_tile4_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_mlx4 | KqTag_mlx8 | KqTag_mlx4b | KqTag_mlx8b | KqTag_mlx6b | KqTag_q20 | KqTag_q10) {
    panic("an affine or low-bit member has no kq tile4 stamp")
}
def private kq_panel_gen(_kqg : uint8 const?; _ksg : uint8 const?; _mr, _nsb, _n, _ngr : int64; var _dst : uint16?; _f : KqTag_mlx4 | KqTag_mlx8 | KqTag_mlx4b | KqTag_mlx8b | KqTag_mlx6b | KqTag_q20 | KqTag_q10) {
    panic("an affine or low-bit member has no bf16 panel")
}

def kq_registries(_f : KqTag_q5032) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(rm_gemv <- q5032q8_rm_gemv_gen_variants(), rm_tile4 <- q5032q8_rm_tile4_gen_variants(), rm_witness <- q5032q8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

def kq_registries(_f : KqTag_mx4) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(rm_gemv <- mx4q8_rm_gemv_gen_variants(), rm_tile4 <- mx4q8_rm_tile4_gen_variants(), rm_witness <- mx4q8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

def kq_registries(_f : KqTag_k4) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(tile <- k4q8_tile_gen_variants(), tile4 <- k4q8_tile4_gen_variants(), gemv <- k4q8_gemv_gen_variants(),
            layout <- k4q8_layout_gen_variants(), tileform <- k4q8_tileform_gen_variants(), amx_cfg <- k4q8_amx_cfg_gen_variants(),
            witness <- k4q8_witness_gen_variants(), panel <- k4q8_panel_gen_variants(),
            rm_gemv <- k4q8_rm_gemv_gen_variants(), rm_tile4 <- k4q8_rm_tile4_gen_variants(), rm_witness <- k4q8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

def kq_registries(_f : KqTag_k5) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(tile <- k5q8_tile_gen_variants(), tile4 <- k5q8_tile4_gen_variants(), gemv <- k5q8_gemv_gen_variants(),
            layout <- k5q8_layout_gen_variants(), tileform <- k5q8_tileform_gen_variants(), amx_cfg <- k5q8_amx_cfg_gen_variants(),
            witness <- k5q8_witness_gen_variants(), panel <- k5q8_panel_gen_variants(),
            rm_gemv <- k5q8_rm_gemv_gen_variants(), rm_tile4 <- k5q8_rm_tile4_gen_variants(), rm_witness <- k5q8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

def kq_registries(_f : KqTag_k6) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(tile <- k6q8_tile_gen_variants(), tile4 <- k6q8_tile4_gen_variants(), gemv <- k6q8_gemv_gen_variants(),
            layout <- k6q8_layout_gen_variants(), tileform <- k6q8_tileform_gen_variants(), amx_cfg <- k6q8_amx_cfg_gen_variants(),
            witness <- k6q8_witness_gen_variants(), panel <- k6q8_panel_gen_variants(),
            rm_gemv <- k6q8_rm_gemv_gen_variants(), rm_tile4 <- k6q8_rm_tile4_gen_variants(), rm_witness <- k6q8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

def kq_registries(_f : KqTag_q40) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(tile <- q40q8_tile_gen_variants(), tile4 <- q40q8_tile4_gen_variants(), gemv <- q40q8_gemv_gen_variants(),
            layout <- q40q8_layout_gen_variants(), tileform <- q40q8_tileform_gen_variants(), amx_cfg <- q40q8_amx_cfg_gen_variants(),
            witness <- q40q8_witness_gen_variants(), panel <- q40q8_panel_gen_variants(),
            rm_gemv <- q40q8_rm_gemv_gen_variants(), rm_tile4 <- q40q8_rm_tile4_gen_variants(), rm_witness <- q40q8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

def kq_registries(_f : KqTag_iq4xs) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(tile <- iq4xsq8_tile_gen_variants(), tile4 <- iq4xsq8_tile4_gen_variants(), gemv <- iq4xsq8_gemv_gen_variants(),
            layout <- iq4xsq8_layout_gen_variants(), tileform <- iq4xsq8_tileform_gen_variants(), amx_cfg <- iq4xsq8_amx_cfg_gen_variants(),
            witness <- iq4xsq8_witness_gen_variants(), panel <- iq4xsq8_panel_gen_variants(),
            rm_gemv <- iq4xsq8_rm_gemv_gen_variants(), rm_tile4 <- iq4xsq8_rm_tile4_gen_variants(), rm_witness <- iq4xsq8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

def kq_registries(_f : KqTag_iq3s4) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(tile <- iq3s4q8_tile_gen_variants(), tile4 <- iq3s4q8_tile4_gen_variants(), gemv <- iq3s4q8_gemv_gen_variants(),
            layout <- iq3s4q8_layout_gen_variants(), tileform <- iq3s4q8_tileform_gen_variants(), amx_cfg <- iq3s4q8_amx_cfg_gen_variants(),
            witness <- iq3s4q8_witness_gen_variants(), panel <- iq3s4q8_panel_gen_variants(),
            rm_gemv <- iq3s4q8_rm_gemv_gen_variants(), rm_tile4 <- iq3s4q8_rm_tile4_gen_variants(), rm_witness <- iq3s4q8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

def kq_registries(_f : KqTag_nv4) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(tile <- nv4q8_tile_gen_variants(), tile4 <- nv4q8_tile4_gen_variants(), gemv <- nv4q8_gemv_gen_variants(),
            layout <- nv4q8_layout_gen_variants(), tileform <- nv4q8_tileform_gen_variants(), amx_cfg <- nv4q8_amx_cfg_gen_variants(),
            witness <- nv4q8_witness_gen_variants(), panel <- nv4q8_panel_gen_variants(),
            rm_gemv <- nv4q8_rm_gemv_gen_variants(), rm_tile4 <- nv4q8_rm_tile4_gen_variants(), rm_witness <- nv4q8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

def kq_registries(_f : KqTag_k3) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(tile <- k3q8_tile_gen_variants(), tile4 <- k3q8_tile4_gen_variants(), gemv <- k3q8_gemv_gen_variants(),
            layout <- k3q8_layout_gen_variants(), tileform <- k3q8_tileform_gen_variants(), amx_cfg <- k3q8_amx_cfg_gen_variants(),
            witness <- k3q8_witness_gen_variants(), panel <- k3q8_panel_gen_variants(),
            rm_gemv <- k3q8_rm_gemv_gen_variants(), rm_tile4 <- k3q8_rm_tile4_gen_variants(), rm_witness <- k3q8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

def kq_registries(_f : KqTag_iq3s) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(tile <- iq3sq8_tile_gen_variants(), tile4 <- iq3sq8_tile4_gen_variants(), gemv <- iq3sq8_gemv_gen_variants(),
            layout <- iq3sq8_layout_gen_variants(), tileform <- iq3sq8_tileform_gen_variants(), amx_cfg <- iq3sq8_amx_cfg_gen_variants(),
            witness <- iq3sq8_witness_gen_variants(), panel <- iq3sq8_panel_gen_variants(),
            rm_gemv <- iq3sq8_rm_gemv_gen_variants(), rm_tile4 <- iq3sq8_rm_tile4_gen_variants(), rm_witness <- iq3sq8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

def kq_registries(_f : KqTag_iq3xxs) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(tile <- iq3xxsq8_tile_gen_variants(), tile4 <- iq3xxsq8_tile4_gen_variants(), gemv <- iq3xxsq8_gemv_gen_variants(),
            layout <- iq3xxsq8_layout_gen_variants(), tileform <- iq3xxsq8_tileform_gen_variants(), amx_cfg <- iq3xxsq8_amx_cfg_gen_variants(),
            witness <- iq3xxsq8_witness_gen_variants(), panel <- iq3xxsq8_panel_gen_variants(),
            rm_gemv <- iq3xxsq8_rm_gemv_gen_variants(), rm_tile4 <- iq3xxsq8_rm_tile4_gen_variants(), rm_witness <- iq3xxsq8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

def kq_registries(_f : KqTag_iq4nl) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(tile <- iq4nlq8_tile_gen_variants(), tile4 <- iq4nlq8_tile4_gen_variants(), gemv <- iq4nlq8_gemv_gen_variants(),
            layout <- iq4nlq8_layout_gen_variants(), tileform <- iq4nlq8_tileform_gen_variants(), amx_cfg <- iq4nlq8_amx_cfg_gen_variants(),
            witness <- iq4nlq8_witness_gen_variants(), panel <- iq4nlq8_panel_gen_variants(),
            rm_gemv <- iq4nlq8_rm_gemv_gen_variants(), rm_tile4 <- iq4nlq8_rm_tile4_gen_variants(), rm_witness <- iq4nlq8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

def kq_registries(_f : KqTag_k2) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(tile <- k2q8_tile_gen_variants(), tile4 <- k2q8_tile4_gen_variants(), gemv <- k2q8_gemv_gen_variants(),
            layout <- k2q8_layout_gen_variants(), tileform <- k2q8_tileform_gen_variants(), amx_cfg <- k2q8_amx_cfg_gen_variants(),
            witness <- k2q8_witness_gen_variants(), panel <- k2q8_panel_gen_variants(),
            rm_gemv <- k2q8_rm_gemv_gen_variants(), rm_tile4 <- k2q8_rm_tile4_gen_variants(), rm_witness <- k2q8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

def kq_registries(_f : KqTag_tq2) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(tile <- tq2q8_tile_gen_variants(), tile4 <- tq2q8_tile4_gen_variants(), gemv <- tq2q8_gemv_gen_variants(),
            layout <- tq2q8_layout_gen_variants(), tileform <- tq2q8_tileform_gen_variants(), amx_cfg <- tq2q8_amx_cfg_gen_variants(),
            witness <- tq2q8_witness_gen_variants(), panel <- tq2q8_panel_gen_variants(),
            rm_gemv <- tq2q8_rm_gemv_gen_variants(), rm_tile4 <- tq2q8_rm_tile4_gen_variants(), rm_witness <- tq2q8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

def kq_registries(_f : KqTag_tq1) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(tile <- tq1q8_tile_gen_variants(), tile4 <- tq1q8_tile4_gen_variants(), gemv <- tq1q8_gemv_gen_variants(),
            layout <- tq1q8_layout_gen_variants(), tileform <- tq1q8_tileform_gen_variants(), amx_cfg <- tq1q8_amx_cfg_gen_variants(),
            witness <- tq1q8_witness_gen_variants(), panel <- tq1q8_panel_gen_variants(),
            rm_gemv <- tq1q8_rm_gemv_gen_variants(), rm_tile4 <- tq1q8_rm_tile4_gen_variants(), rm_witness <- tq1q8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

def kq_registries(_f : KqTag_iq2s) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(tile <- iq2sq8_tile_gen_variants(), tile4 <- iq2sq8_tile4_gen_variants(), gemv <- iq2sq8_gemv_gen_variants(),
            layout <- iq2sq8_layout_gen_variants(), tileform <- iq2sq8_tileform_gen_variants(), amx_cfg <- iq2sq8_amx_cfg_gen_variants(),
            witness <- iq2sq8_witness_gen_variants(), panel <- iq2sq8_panel_gen_variants(),
            rm_gemv <- iq2sq8_rm_gemv_gen_variants(), rm_tile4 <- iq2sq8_rm_tile4_gen_variants(), rm_witness <- iq2sq8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

def kq_registries(_f : KqTag_iq2xs) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(tile <- iq2xsq8_tile_gen_variants(), tile4 <- iq2xsq8_tile4_gen_variants(), gemv <- iq2xsq8_gemv_gen_variants(),
            layout <- iq2xsq8_layout_gen_variants(), tileform <- iq2xsq8_tileform_gen_variants(), amx_cfg <- iq2xsq8_amx_cfg_gen_variants(),
            witness <- iq2xsq8_witness_gen_variants(), panel <- iq2xsq8_panel_gen_variants(),
            rm_gemv <- iq2xsq8_rm_gemv_gen_variants(), rm_tile4 <- iq2xsq8_rm_tile4_gen_variants(), rm_witness <- iq2xsq8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

def kq_registries(_f : KqTag_iq2xxs) : KqRegistries {
    static_if (typeinfo module_exists(llvm_tune)) {
        return <- KqRegistries(tile <- iq2xxsq8_tile_gen_variants(), tile4 <- iq2xxsq8_tile4_gen_variants(), gemv <- iq2xxsq8_gemv_gen_variants(),
            layout <- iq2xxsq8_layout_gen_variants(), tileform <- iq2xxsq8_tileform_gen_variants(), amx_cfg <- iq2xxsq8_amx_cfg_gen_variants(),
            witness <- iq2xxsq8_witness_gen_variants(), panel <- iq2xxsq8_panel_gen_variants(),
            rm_gemv <- iq2xxsq8_rm_gemv_gen_variants(), rm_tile4 <- iq2xxsq8_rm_tile4_gen_variants(), rm_witness <- iq2xxsq8_rm_witness_gen_variants())
    } else {
        return <- KqRegistries()
    }
}

//! the format's stamped panel companion over grp16 planes, for a caller holding the format as a run-time id
def kq_panel_bf16(fmt : int; kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) {   // nolint:STYLE037 - the stamp's ladder, one arm per KqFmt member
    let kf = kq_fmt_of_id(fmt, "kq_panel_bf16")
    kq_fmt_stamp(kf) $(F) {
        kq_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst, F)
    }
}

//! the panel's reference body, the row dequant scattered into the pair layout: no walk runs it - a bf16 stamp emits its panel, and under any other stamp the tile form is 0 and the walk builds none
[cold_path]
def kq_panel_rows_bf16(fmt : int; kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) {
    let qsb = kq_qsb(fmt)
    let ssb = kq_ssb(fmt)
    var @exact_size rowf : array<float>
    rowf |> reserve(n)
    rowf |> resize(n)
    unsafe {
        var rp = addr(rowf[0])
        for (gi in range64(ngr)) {
            var pg = dst + gi * 16l * n
            for (r in range64(16l)) {
                dequant_kq_row_grp(int64(fmt), kqg + gi * mr * nsb * qsb, ksg + gi * mr * nsb * ssb, r, mr, n, rp)
                for (k in range64(n)) {
                    pg[(k / 32l) * 512l + ((k % 32l) / 2l) * 32l + r * 2l + (k & 1l)] = bf16_bits(rp[k])
                }
            }
        }
    }
    delete rowf
}

def private kq_batch_cell_bf16(fmt : int; var myp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; xbp : uint8 const?; n, d, mr, TB : int64; ub, ue : int; tb0, tend : int64; ngr : int64; var pp : uint16?) {   // nolint:STYLE037 - the stamp's ladder, one arm per KqFmt member
    let nsb = n / 256l
    let qsb = kq_qsb(fmt)
    let ssb = kq_ssb(fmt)
    let nb16 = n / 16l
    let packed = kq_reads_packed_planes(int64(fmt))
    let kf = kq_fmt_of_id(fmt, "kq_batch_cell_bf16")
    kq_fmt_stamp(kf) $(F) {
        kq_amx_arm(F)
        unsafe {
            bf16_walk(int64(ub), int64(ue), ngr, tb0, tend, TB, amx_bf16_tile_tokens(), $(g : int64) {
                kq_panel_gen(kqp + g * mr * nsb * qsb, ksp + g * mr * nsb * ssb, mr, nsb, n, ngr, pp, F)
            }, $(g, tk : int64) {
                kq_tile_gen(myp, reinterpret<uint8 const?>(pp), ksp + g * mr * nsb * ssb, reinterpret<int8 const?>(xbp), xsp, xbsp, n, d, g, tk, F)
            }, $(g, tk : int64) {
                let kqg = kqp + g * mr * nsb * qsb
                if (packed) {
                    kq_tile4_gen(myp, kqg, ksp + g * mr * nsb * ssb, xqp, xsp, xbsp, n, d, g, tk, F)
                } else {   // the tile block is done with the slot's panel by now, so it is the scratch
                    unpack_kq_panel_grp(int64(fmt), kqg, reinterpret<uint8?>(pp), mr, nsb)
                    kq_tile4_gen(myp, reinterpret<uint8 const?>(pp), ksp + g * mr * nsb * ssb, xqp, xsp, xbsp, n, d, g, tk, F)
                }
            }, $(g, gn, tk : int64) {
                kq_gemv_gen(myp + tk * d, kqp, ksp, xqp + tk * n, xsp + tk * nsb, xbsp + tk * nb16, n, g * mr, (g + gn) * mr, F)
            })
        }
    }
}

//! one (group range x token range) cell of the superblock walk; `scp` is this dispatch slot's panel (`kq_walk_panel_bytes`)
def private kq_batch_cell_gen(fmt : int; var myp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; xbp : uint8 const?; n, d, mr, TB : int64; ub, ue : int; tb0, tend : int64; below_amx_step : bool; var scp : uint8?) { // nolint:STYLE037 — kq_fmt_stamp's generated arms, one a format
    let form = kq_tileform_of(fmt)
    if (form > 0 && !below_amx_step) {
        kq_batch_cell_bf16(fmt, myp, kqp, ksp, xqp, xsp, xbsp, xbp, n, d, mr, TB, ub, ue, tb0, tend, int64(form), unsafe(reinterpret<uint16?>(scp)))
        return
    }
    let nsb = n / 256l
    let qsb = kq_qsb(fmt)
    let ssb = kq_ssb(fmt)
    let nb16 = n / 16l
    let packed = kq_reads_packed_planes(int64(fmt))
    let kf = kq_fmt_of_id(fmt, "kq_batch_cell_gen")
    kq_fmt_stamp(kf) $(F) {
        unsafe {
            var tb = tb0
            while (tb < tend) {
                let tbe = min(tb + TB, tend)
                let tb4 = tb + ((tbe - tb) / 4l) * 4l
                for (gi in range(ub, ue)) {
                    let g = int64(gi)
                    let kqg = kqp + g * mr * nsb * qsb
                    let ksg = ksp + g * mr * nsb * ssb
                    var tk = tb
                    var kssrc = ksg
                    if (tk < tb4 && !packed) {
                        kssrc = unpack_kq_tile_panel(int64(fmt), kqg, ksg, scp, mr, nsb)
                    }
                    let kqsrc = packed ? kqg : reinterpret<uint8 const?>(scp)   // a panel format's tile reads the byte-expanded panel
                    while (tk < tb4) {
                        if (below_amx_step) {
                            kq_tile4_gen(myp, kqsrc, kssrc, xqp, xsp, xbsp, n, d, g, tk, F)
                        } else {
                            kq_tile_gen(myp, kqsrc, kssrc, xqp, xsp, xbsp, n, d, g, tk, F)
                        }
                        tk += 4l
                    }
                    while (tk < tbe) {   // token tail (< 4): the rows core, one position
                        kq_gemv_gen(myp + tk * d, kqp, ksp, xqp + tk * n, xsp + tk * (n / 256l), xbsp + tk * nb16, n, g * mr, (g + 1l) * mr, F)
                        tk++
                    }
                }
                tb += TB
            }
        }
    }
}

// ===== the bf16-weight batch family: a native bf16 plane (a tower's or the gemma-E projection's) against
// f32 activations, through the AMX bf16 tile - the activations rounded to bf16 first

//! the vector contract's reference values: no tile form, four tokens a call
def bf16w_tokstep_gen() : int => 4
def bf16w_tileform_gen() : int => 0
def bf16w_amx_cfg_gen() : void {}
def bf16w_witness_gen() : bool => false

[tune_perm(mr = 16),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 1, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "bf16w_tokstep_gen", gen = "dasllama_gemm_gen::q8q8_tokstep"),
 tune_companion(fn = "bf16w_tileform_gen", gen = "dasllama_gemm_gen::kq_tileform"),
 tune_companion(fn = "bf16w_amx_cfg_gen", gen = "dasllama_gemm_gen::kq_amx_cfg"),
 tune_companion(fn = "bf16w_witness_gen", gen = "dasllama_gemm_gen::kq_witness"),
 tune(gen = "dasllama_gemm_gen::bf16w_tile", fallback = "mr16"),
 hint(unsafe_range_check, noalias = yp, noalias = panel, noalias = xb), unused_argument(_sp, _xs, _xbs)]
def bf16w_tile_gen(var yp : float?; panel : uint8 const?; _sp : float const?; xb : int8 const?; _xs : float const?; _xbs : int const?; n, d, g, t0 : int64) : void {
    // the reference: group g's sixteen rows by four tokens from t0, every product the widened bf16 pair
    unsafe {
        let pw = reinterpret<uint16 const?>(panel)
        let xw = reinterpret<uint16 const?>(xb)
        for (c in range64(16l)) {
            for (t in range64(4l)) {
                var acc = 0.0
                let xrow = xw + (t0 + t) * n
                for (kp in range64(n / 2l)) {
                    let w0 = reinterpret<float>(uint(pw[kp * 32l + c * 2l]) << 16u)
                    let w1 = reinterpret<float>(uint(pw[kp * 32l + c * 2l + 1l]) << 16u)
                    acc = mad(w0, reinterpret<float>(uint(xrow[2l * kp]) << 16u), acc)
                    acc = mad(w1, reinterpret<float>(uint(xrow[2l * kp + 1l]) << 16u), acc)
                }
                yp[(t0 + t) * d + g * 16l + c] = acc
            }
        }
    }
}

var private @scratch @exact_size g_bf16w_xr : array<float>

//! an f32 activation plane rounded to bf16 for the tile, and in `xr` the same rounded values widened
//! back to f32 for the walk's tails, so every product of one call sees one rounding
def xbf16_build_f32(xp : float const?; n, ntok : int64; var xr : float?&) : uint8 const? {
    let hx = xbf16_build(xp, null, n, ntok, n)
    g_bf16w_xr |> overwrite_resize(ntok * n)
    unsafe {
        var rp = addr(g_bf16w_xr[0])
        widen_bf16(rp, reinterpret<uint16 const?>(hx), ntok * n)
        xr = rp
    }
    return hx
}

//! `groups` sixteen-row groups from row g0 * 16 of a bf16 plane as the tile's k-pair rows: group gi's
//! row c holds weights (2kp, 2kp + 1) at halfword gi * 16n + kp * 32 + 2c - one uint32 move a pair
def bf16w_panel_build(wp : uint16 const?; n, g0, groups : int64; var dst : uint16?) {
    unsafe {
        let n2 = n / 2l
        for (gi in range64(groups)) {
            var dst32 = reinterpret<uint?>(dst + gi * 16l * n)
            for (c in range64(16l)) {
                let src32 = reinterpret<uint const?>(wp + ((g0 + gi) * 16l + c) * n)
                for (kp in range64(n2)) {
                    dst32[kp * 16l + c] = src32[kp]
                }
            }
        }
    }
}

//! whether `bf16w_batch` takes the shape on this box: a stamped tile form, a witnessed AMX bf16 unit,
//! n of whole 32s, d of a tile or more, ntok of a `tokstep` block or more
def bf16w_batch_serves(n, d, ntok : int64) : bool {
    let form = int64(bf16w_tileform_gen())
    if (form <= 0l || n % 32l != 0l || d < 16l || !bf16w_witness_gen()) return false
    return ntok >= int64(bf16w_tokstep_gen())
}

//! the bf16-weight batch GEMM through the stamped tile family, units of `tileform` groups over whole
//! `tokstep` blocks, every tail through the widen walk over the same bf16-rounded activations; false
//! where the family declines or the shape is off its lattice (n % 32, d under 16, ntok under a tile)
[hot_path, arch(at = "../ARCHITECTURE_CPU_KERNELS_TILES.md#bf16-weight-tile-family")]
def bf16w_batch(var yp : float?; wp : uint16 const?; xp : float const?; n, d, ntok : int64) : bool {
    if (!bf16w_batch_serves(n, d, ntok)) return false
    let form = int64(bf16w_tileform_gen())
    let ts = int64(bf16w_tokstep_gen())
    let ng = d / 16l
    let nu = bf16_units(ng, form)
    var xr : float?
    let xb = xbf16_build_f32(xp, n, ntok, xr)
    let xrc = unsafe(reinterpret<float const?>(xr))
    var panels = walk_panels(form * 16l * n * 2l)
    var pbase = panels.base
    let pstride = panels.stride
    let chunks = matmul_chunks(int(ng * 16l), get_q8_batch_chunks_per_job(), n * d * ntok)
    var myp = yp
    maybe_parallel_for_indexed(0, nu, min(chunks, nu)) $(slot, ub, ue) {
        bf16w_amx_cfg_gen()
        unsafe {
            var pp = reinterpret<uint16?>(pbase + int64(slot) * pstride)
            bf16w_walk(myp, wp, xrc, n, d, int64(bf16_unit_group(ub, form, ng)), int64(bf16_unit_group(ue, form, ng)), form, ntok, ts, pp) $(g, tk : int64) {
                bf16w_tile_gen(myp, reinterpret<uint8 const?>(pp), null, reinterpret<int8 const?>(xb), null, null, n, d, g, tk)
            }
        }
    }
    if (ng * 16l < d) {
        batch_tile_block(yp, wp, xrc, n, d, ng * 16l, d, 0l, ntok, ntok)
    }
    return true
}

//! the family's walk over row groups [g0, g1) and every token, one lane: the shared bf16 walk with the
//! family's panel, the tile the caller names, and the widen walk over the rounded activations `xrc` for
//! the token tail (four tokens a group) and the group tail short of a unit (a token at a time)
def bf16w_walk(var yp : float?; wp : uint16 const?; xrc : float const?; n, d, g0, g1, form, ntok, ts : int64; var pp : uint16?; tile : block<(g, tk : int64) : void>) {
    bf16_walk(g0, g1, form, 0l, ntok, ntok, ts, $(g : int64) {
        bf16w_panel_build(wp, n, g, form, pp)
    }, tile, $(g, tk : int64) {
        batch_tile_block(yp, wp, xrc, n, d, g * 16l, (g + 1l) * 16l, tk, tk + 4l, 4l)
    }, $(g, gn, tk : int64) {
        batch_tile_block(yp, wp, xrc, n, d, g * 16l, (g + gn) * 16l, tk, tk + 1l, 1l)
    })
}

//! the witness companions of the 16-bit rows families: true where the stamped kernel emitted
def k4x16_witness_gen() : bool => false
def k5x16_witness_gen() : bool => false
def k6x16_witness_gen() : bool => false
def q8x16_witness_gen() : bool => false

//! quant `l` of 32-element sub-block `j` of a superblock's quant bytes `qb`: a Q4_K nibble
def private k45_quant(qb : uint8 const?; j, l : int64; _f : KqTag_k4) : int {
    unsafe {
        return (int(qb[(j / 2l) * 32l + l]) >> (int(j & 1l) * 4)) & 15
    }
}

//! the Q5_K quant: the nibble, and bit `j` of byte `l` past the 128 nibble bytes as its fifth bit
def private k45_quant(qb : uint8 const?; j, l : int64; _f : KqTag_k5) : int {
    unsafe {
        return ((int(qb[(j / 2l) * 32l + l]) >> (int(j & 1l) * 4)) & 15) | (((int(qb[K4_QSB + l]) >> int(j)) & 1) << 4)
    }
}

//! the reference of the two families over a Q4_K scale block (`k4x16_rows_gen`, `k5x16_rows_gen`), `f` the format's
//! tag and `qsb` its quant bytes a superblock: `dot_kq`'s arithmetic over the widened image
def private k45x16_rows_ref(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; x16 : int16 const?; xsp : float const?; xb16 : int16 const?;
                            n, d, ntok, rb, re, qsb : int64; f : auto(TT)) {
    let nsb = n / KQ_SB_ELEMS
    let nb = n / Q8_BLOCK_ELEMS
    unsafe {
        for (i in range64(rb, re)) {
            let kqrow = kqp + i * nsb * qsb
            let ksrow = ksp + i * nsb * K4_SSB
            for (t in range64(ntok)) {
                let xr = x16 + t * n
                let xbr = xb16 + t * nb
                var acc = 0.0
                for (sb in range64(nsb)) {
                    let kso = sb * K4_SSB
                    let dd = f16_to_f32(uint(ksrow[kso]) | (uint(ksrow[kso + 1l]) << 8u))
                    let dm = f16_to_f32(uint(ksrow[kso + 2l]) | (uint(ksrow[kso + 3l]) << 8u))
                    var isum = 0
                    var bsum = 0
                    for (j in range64(8l)) {
                        let s = k4_sc_mn(ksrow + kso + 4l, j)
                        var dot = 0
                        for (l in range64(32l)) {
                            dot += k45_quant(kqrow + sb * qsb, j, l, f) * int(xr[sb * 256l + j * 32l + l])
                        }
                        isum += s.x * dot
                        bsum += s.y * int(xbr[sb * 8l + j])
                    }
                    let d8 = xsp[t * nsb + sb]
                    acc += float(isum) * (dd * d8)
                    acc -= float(bsum) * (dm * d8)
                }
                yp[t * d + i] = acc
            }
        }
    }
}

[tune_perm(nt = 4, requires = "simd128|f16c,simd128|!avx2"), tune_perm(nt = 2, requires = "simd128|f16c,simd128|!avx2"), tune_perm(nt = 1, requires = "simd128|f16c,simd128|!avx2"),
 tune_companion(fn = "k4x16_witness_gen", gen = "dasllama_gemm_gen::x16_witness"),
 tune(gen = "dasllama_gemm_gen::k4_x16rows", fallback = "nt4"),
 hint(unsafe_range_check, noalias = yp, noalias = kqp, noalias = ksp, noalias = x16, noalias = xsp, noalias = xb16), unused_argument(_scratch)]
def k4x16_rows_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; x16 : int16 const?; xsp : float const?; xb16 : int16 const?; var _scratch : uint8?; n, d, ntok, rb, re : int64) : void {
    //! Rows [rb, re) of a disk-order Q4_K plane against `ntok` tokens of a 16-bit activation image (`x16` the Q8_K quants
    //! widened, `xb16` their 32-element sums, `xsp` the superblock scales): token t's row i lands at `yp[t * d + i]`, by
    //! `dot_kq`'s k4 arithmetic.
    k45x16_rows_ref(yp, kqp, ksp, x16, xsp, xb16, n, d, ntok, rb, re, K4_QSB, KqTag_k4())
}

//! `k4x16_rows_gen`'s Q5_K twin, by `dot_kq`'s k5 arithmetic: the same scale block, a five-bit quant
[tune_perm(nt = 4, requires = "simd128|f16c,simd128|!avx2"), tune_perm(nt = 2, requires = "simd128|f16c,simd128|!avx2"), tune_perm(nt = 1, requires = "simd128|f16c,simd128|!avx2"),
 tune_companion(fn = "k5x16_witness_gen", gen = "dasllama_gemm_gen::x16_witness"),
 tune(gen = "dasllama_gemm_gen::k5_x16rows", fallback = "nt4"),
 hint(unsafe_range_check, noalias = yp, noalias = kqp, noalias = ksp, noalias = x16, noalias = xsp, noalias = xb16), unused_argument(_scratch)]
def k5x16_rows_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; x16 : int16 const?; xsp : float const?; xb16 : int16 const?; var _scratch : uint8?; n, d, ntok, rb, re : int64) : void {
    k45x16_rows_ref(yp, kqp, ksp, x16, xsp, xb16, n, d, ntok, rb, re, K5_QSB, KqTag_k5())
}

[tune_perm(nt = 4, requires = "simd128|f16c,simd128|!avx2"), tune_perm(nt = 2, requires = "simd128|f16c,simd128|!avx2"), tune_perm(nt = 1, requires = "simd128|f16c,simd128|!avx2"),
 tune_companion(fn = "k6x16_witness_gen", gen = "dasllama_gemm_gen::x16_witness"),
 tune(gen = "dasllama_gemm_gen::k6_x16rows", fallback = "nt4"),
 hint(unsafe_range_check, noalias = yp, noalias = kqp, noalias = ksp, noalias = x16, noalias = xsp), unused_argument(_xb16, _scratch)]
def k6x16_rows_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; x16 : int16 const?; xsp : float const?; _xb16 : int16 const?; var _scratch : uint8?; n, d, ntok, rb, re : int64) : void {
    //! `k4x16_rows_gen`'s Q6_K twin, by `dot_kq`'s k6 arithmetic: sixteen signed scales a superblock over 16-element
    //! sub-blocks, the quant's -32 folded into the weight, so the 32-element sums `_xb16` go unread
    let nsb = n / KQ_SB_ELEMS
    unsafe {
        for (i in range64(rb, re)) {
            let kqrow = kqp + i * nsb * K6_QSB
            let ksrow = ksp + i * nsb * K6_SSB
            for (t in range64(ntok)) {
                let xr = x16 + t * n
                var acc = 0.0
                for (sb in range64(nsb)) {
                    let qb = kqrow + sb * K6_QSB
                    let kso = sb * K6_SSB
                    let dd = f16_to_f32(uint(ksrow[kso + 16l]) | (uint(ksrow[kso + 17l]) << 8u))
                    var isum = 0
                    for (j in range64(16l)) {
                        let half = j / 8l
                        let g = (j & 7l) / 2l
                        let part = j & 1l
                        let ql = qb + half * 64l + (g & 1l) * 32l + part * 16l
                        let qh = qb + 128l + half * 32l + part * 16l
                        let sh = g < 2l ? 0 : 4
                        let hb = int(g) * 2
                        var dot = 0
                        for (l in range64(16l)) {
                            let q = ((int(ql[l]) >> sh) & 15) | (((int(qh[l]) >> hb) & 3) << 4)
                            dot += (q - 32) * int(xr[sb * 256l + j * 16l + l])
                        }
                        let u = int(ksrow[kso + j])
                        isum += (u < 128 ? u : u - 256) * dot
                    }
                    acc += float(isum) * (dd * xsp[t * nsb + sb])
                }
                yp[t * d + i] = acc
            }
        }
    }
}

var private @scratch @exact_size g_x16_x : array<int16>
var private @scratch @exact_size g_x16_xb : array<int16>

//! `count` activation quants widened to int16 in the calling context's scratch, element for element
def private x16_image(xqp : int8 const?; count : int64) : int16 const? {
    g_x16_x |> overwrite_resize(count)
    unsafe {
        var x16 = addr(g_x16_x[0])
        for (i in range64(count)) {
            x16[i] = int16(xqp[i])
        }
        return reinterpret<int16 const?>(x16)
    }
}

typedef Kqx16RowsFn = function<(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; x16 : int16 const?; xsp : float const?; xb16 : int16 const?; var scratch : uint8?; n, d, ntok, rb, re : int64) : void>

//! `rows`: `kqx16_batch` passes the stamped row, a tuner each seat
[hot_path, arch(at = "../ARCHITECTURE_CPU_KERNELS.md#x16-rows")]
def kqx16_batch_with(rows : Kqx16RowsFn; var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, ntok : int64) {
    let nb = n / Q8_BLOCK_ELEMS
    let x16 = x16_image(xqp, ntok * n)
    g_x16_xb |> overwrite_resize(ntok * nb)
    unsafe {
        var xb16 = addr(g_x16_xb[0])
        for (b in range64(ntok * nb)) {
            xb16[b] = int16(xbsp[b * 2l] + xbsp[b * 2l + 1l])
        }
        var panels = walk_panels(x16_row_scratch_bytes(n))
        var pbase = panels.base
        let pstride = panels.stride
        var myp = yp
        let xb16c = reinterpret<int16 const?>(xb16)
        let chunks = ntok == 1l ? matmul_chunks_gemv(int(d), 1, n * d) : matmul_chunks(int(d), 1, n * d * ntok)
        maybe_parallel_for_indexed(0, int(d), chunks) $(slot, rb, re) {
            unsafe {
                invoke(rows, myp, kqp, ksp, x16, xsp, xb16c, pbase + int64(slot) * pstride, n, d, ntok, int64(rb), int64(re))
            }
        }
    }
}

//! `rows` where its kernel emitted, else null
def private kqx16_emitted(emits : bool; rows : Kqx16RowsFn) : Kqx16RowsFn {
    let none : Kqx16RowsFn
    return emits ? rows : none
}

//! the stamped 16-bit rows kernel of a format: null where the format has none or it did not emit
def private kqx16_stamped(_f : KqTag_k4) : Kqx16RowsFn => kqx16_emitted(k4x16_witness_gen(), @@k4x16_rows_gen)

def private kqx16_stamped(_f : KqTag_k5) : Kqx16RowsFn => kqx16_emitted(k5x16_witness_gen(), @@k5x16_rows_gen)

def private kqx16_stamped(_f : KqTag_k6) : Kqx16RowsFn => kqx16_emitted(k6x16_witness_gen(), @@k6x16_rows_gen)

def private kqx16_stamped(_f : auto(TT)) : Kqx16RowsFn {
    let none : Kqx16RowsFn
    return none
}

def private kqx16_stamped_of(fmt : KqFmt) : Kqx16RowsFn {   // nolint:STYLE037 - kq_fmt_stamp's generated arms, one a format
    var rows : Kqx16RowsFn
    kq_fmt_stamp(fmt) $(F) {
        rows = kqx16_stamped(F)
    }
    return rows
}

[hot_path]
def kqx16_batch(fmt : KqFmt; var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, ntok : int64) : bool {
    //! the generated tier's take on the disk-order kq GEMM (`set_kq_gemm_gen`): Q4_K, Q5_K and Q6_K through their
    //! stamped 16-bit rows kernels; false where the format has none or the row is not whole superblocks
    let rows = kqx16_stamped_of(fmt)
    if (rows == null || n % KQ_SB_ELEMS != 0l) return false
    kqx16_batch_with(rows, yp, kqp, ksp, xqp, xsp, xbsp, n, d, ntok)
    return true
}

//! the q8 rows reference over a 16-bit activation image: a 32-block's products summed into four lanes by weight
//! pair - lane l takes pairs l, l + 4, l + 8 and l + 12 - each lane scaled into its float lane, the four summed in order
def private q8x16_rows_ref(var yp : float?; wp : int8 const?; sp : auto(ST); x16 : int16 const?; xsp : float const?; n, d, ntok, rb, re : int64) {
    let nb = n / Q8_BLOCK_ELEMS
    unsafe {
        for (i in range64(rb, re)) {
            let wrow = wp + i * n
            let srow = sp + i * nb
            for (t in range64(ntok)) {
                let xr = x16 + t * n
                var f : float[4]
                for (bi in range64(nb)) {
                    let s = wscale(srow, bi) * xsp[t * nb + bi]
                    for (l in range64(4l)) {
                        var a = 0
                        for (p in range64(4l)) {
                            let k = bi * Q8_BLOCK_ELEMS + p * 8l + l * 2l
                            a += int(wrow[k]) * int(xr[k]) + int(wrow[k + 1l]) * int(xr[k + 1l])
                        }
                        f[l] += float(a) * s
                    }
                }
                yp[t * d + i] = f[0] + f[1] + f[2] + f[3]
            }
        }
    }
}

//! the f16-scale twin of `q8x16_rows_gen`, its companion: the same row over a `uint16` scale plane
[hint(unsafe_range_check, noalias = yp, noalias = wp, noalias = sp, noalias = x16, noalias = xsp)]
def q8x16_rows_s16_gen(var yp : float?; wp : int8 const?; sp : uint16 const?; x16 : int16 const?; xsp : float const?; n, d, ntok, rb, re : int64) : void {
    q8x16_rows_ref(yp, wp, sp, x16, xsp, n, d, ntok, rb, re)
}

[tune_perm(nt = 4, requires = "simd128|f16c,simd128|!avx2"), tune_perm(nt = 2, requires = "simd128|f16c,simd128|!avx2"), tune_perm(nt = 1, requires = "simd128|f16c,simd128|!avx2"),
 tune_companion(fn = "q8x16_rows_s16_gen", gen = "dasllama_gemm_gen::q8x16_rows"),
 tune_companion(fn = "q8x16_witness_gen", gen = "dasllama_gemm_gen::x16_witness"),
 tune(gen = "dasllama_gemm_gen::q8x16_rows", fallback = "nt4"),
 hint(unsafe_range_check, noalias = yp, noalias = wp, noalias = sp, noalias = x16, noalias = xsp)]
def q8x16_rows_gen(var yp : float?; wp : int8 const?; sp : float const?; x16 : int16 const?; xsp : float const?; n, d, ntok, rb, re : int64) : void {
    //! Rows [rb, re) of a Q8_0 plane against `ntok` tokens of a 16-bit activation image (`x16` the quants widened,
    //! `xsp` their block scales); token t's row i at `yp[t * d + i]`.
    q8x16_rows_ref(yp, wp, sp, x16, xsp, n, d, ntok, rb, re)
}

typedef Q8x16RowsFn = function<(var yp : float?; wp : int8 const?; sp : float const?; x16 : int16 const?; xsp : float const?; n, d, ntok, rb, re : int64) : void>
typedef Q8x16RowsFnS16 = function<(var yp : float?; wp : int8 const?; sp : uint16 const?; x16 : int16 const?; xsp : float const?; n, d, ntok, rb, re : int64) : void>

//! the stamped row that serves a scale plane of this type
def private q8x16_stamped(_sp : float const?) : Q8x16RowsFn => @@q8x16_rows_gen
def private q8x16_stamped(_sp : uint16 const?) : Q8x16RowsFnS16 => @@q8x16_rows_s16_gen

//! `rows`: the batch slots pass the stamped row, a tuner each seat
[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#x16-rows")]
def q8x16_batch_with(rows : auto(FN); var yp : float?; wp : int8 const?; sp : auto(ST); xqp : int8 const?; xsp : float const?; n, d, ntok : int64) {
    let x16 = x16_image(xqp, ntok * n)
    var myp = yp
    maybe_parallel_for(0, int(d), matmul_chunks(int(d), get_q8_batch_chunks_per_job(), n * d * ntok)) $(rb, re) {
        invoke(rows, myp, wp, sp, x16, xsp, n, d, ntok, int64(rb), int64(re))
    }
}

//! the generated tier's take on the portable q8 batch GEMM (`set_q8_batch_gen`), either scale plane; false where
//! the kernel did not emit or the row is not whole 32-blocks
def private q8x16_batch_any(var yp : float?; wp : int8 const?; sp : auto(ST); xqp : int8 const?; xsp : float const?; n, d, ntok : int64) : bool {
    if (n % Q8_BLOCK_ELEMS != 0l || !q8x16_witness_gen()) return false
    q8x16_batch_with(q8x16_stamped(sp), yp, wp, sp, xqp, xsp, n, d, ntok)
    return true
}

[hot_path, arch(at = "../ARCHITECTURE_CPU_KERNELS.md#x16-rows")]
def q8x16_batch(var yp : float?; wp : int8 const?; sp : float const?; xqp : int8 const?; xsp : float const?; n, d, ntok : int64) : bool =>
    q8x16_batch_any(yp, wp, sp, xqp, xsp, n, d, ntok)

[hot_path, arch(at = "../ARCHITECTURE_CPU_KERNELS.md#x16-rows")]
def q8x16_batch_s16(var yp : float?; wp : int8 const?; sp : uint16 const?; xqp : int8 const?; xsp : float const?; n, d, ntok : int64) : bool =>
    q8x16_batch_any(yp, wp, sp, xqp, xsp, n, d, ntok)

//! The batch GEMM over an f16 weight plane [d x n]: Y [ntok x d] token-major. Each lane widens a four-row group of the
//! plane into its walk panel and runs the f32 tile and the f32 `dot` over it, so every output is the f32 batch walk's over
//! the widened plane - the widen is exact - and the plane is read at half the bytes.
[hot_path, arch(at = "../ARCHITECTURE_CPU_KERNELS_TILES.md#f32-batch-tile-lattice")]
def matmul_f16_batch(var yp : float?; wp : uint16 const?; xp : float const?; n, d, ntok : int64) {
    let row_tiles = int((d + 3l) / 4l)
    let rch = matmul_chunks(row_tiles, get_q8_batch_chunks_per_job(), n * d * ntok)
    let fit = min(get_q8_l2_budget(), get_f32_batch_x_block()) / max(n * 4l, 1l)
    let x_block_tok = clamp((fit / 4l) * 4l, 4l, max(ntok, 4l))
    var panels = walk_panels(4l * n * 4l)
    var pbase = panels.base
    let pstride = panels.stride
    var myp = yp
    maybe_parallel_for_indexed(0, row_tiles, rch) $(slot, rb, re) {
        unsafe {
            f16_tile_block(myp, wp, xp, n, d, int64(rb) * 4l, min(int64(re) * 4l, d), ntok, x_block_tok, reinterpret<float?>(pbase + int64(slot) * pstride))
        }
    }
}

//! rows [r0, r1) by every token in token blocks of `x_block_tok`, one lane: per block, each four-row group widened into
//! `pan` once, then the f32 tile over whole four-token tiles and the f32 `dot` over the tails
[hint(noalias = yp, noalias = wp, noalias = xp, noalias = pan)]
def private f16_tile_block(var yp : float?; wp : uint16 const?; xp : float const?; n, d, r0, r1, ntok, x_block_tok : int64; var pan : float?) {
    var tbeg = 0l
    while (tbeg < ntok) {
        let tend = min(tbeg + x_block_tok, ntok)
        let t4 = tbeg + ((tend - tbeg) / 4l) * 4l
        var i = r0
        while (i < r1) {
            let g = min(4l, r1 - i)
            unsafe {
                cvt_f16_to_f32(pan, wp + i * n, g * n)
                let tiled = g == 4l ? t4 : tbeg
                var tk = tbeg
                while (tk < tiled) {
                    f32_batch_tile(yp + tk * d + i, pan, xp + tk * n, n, d)
                    tk += 4l
                }
                for (q in range64(g)) {
                    for (t in range64(tiled, tend)) {
                        yp[t * d + i + q] = dot(pan + q * n, xp + t * n, n)
                    }
                }
            }
            i += 4l
        }
        tbeg = tend
    }
}

//! the bf16 walk's token block: the knob or the floor, whichever is larger, in whole tiles and under no L2 clamp - the walk builds a row group's panel once per block, so a block the clamp cuts pays a second panel and a token tail
def bf16_token_block() : int64 {
    let ts = amx_bf16_tile_tokens()
    return (max(g_q8_token_block, bf16_token_block_floor()) / ts) * ts
}

//! the token block a superblock format's batch walk runs at row length `n`
def kq_token_block(fmt : int; n : int64) : int64 => kq_tileform_of(fmt) > 0 ? bf16_token_block() : effective_token_block(g_q8_token_block, n)

// kq_batch slot: batched K-quant GEMM over the repacked planes — group chunks parallel, the
// cell walk above per chunk, row tails (d % mr) disk-order per token via the portable dots
[hot_path]
def private kq_batch_kernel_gen(fmt : int; var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, ntok : int64) { // nolint:STYLE037 — one batch walk with its bf16-tile and below-step arms; splitting it would hide the walk's single shape
    let mr = kq_layout_of(fmt)
    let ng = d / mr
    var myp = yp
    let TB = kq_token_block(fmt, n)
    let form = int64(kq_tileform_of(fmt))
    let below_amx_step = form > 0l && ntok < amx_bf16_tile_tokens()
    let xbp = form > 0l && !below_amx_step ? xbf16_build(xqp, xsp, n, ntok, 256l) : unsafe(reinterpret<uint8 const?>(null))
    // GEMM shaper, not GEMV: a batch row-unit is ntok dots, so the GEMV wave-cancel formula doesn't apply.
    let chunks = matmul_chunks(int(ng * mr), get_q8_batch_chunks_per_job(), n * d * ntok)
    var panels = walk_panels(kq_walk_panel_bytes(fmt, n, mr))
    var pbase = panels.base
    let pstride = panels.stride
    if (form > 0l && !below_amx_step) {
        let nu = bf16_units(ng, form)
        maybe_parallel_for_indexed(0, nu, min(chunks, nu)) $(slot, ub, ue) {
            unsafe {
                kq_batch_cell_gen(fmt, myp, kqp, ksp, xqp, xsp, xbsp, xbp, n, d, mr, TB, bf16_unit_group(ub, form, ng), bf16_unit_group(ue, form, ng), 0l, ntok, false, pbase + int64(slot) * pstride)
            }
        }
    } else {
        maybe_parallel_for_indexed(0, int(ng), chunks) $(slot, ub, ue) {
            unsafe {
                kq_batch_cell_gen(fmt, myp, kqp, ksp, xqp, xsp, xbsp, xbp, n, d, mr, TB, ub, ue, 0l, ntok, below_amx_step, pbase + int64(slot) * pstride)
            }
        }
    }
    let kf = kq_fmt_of_id(fmt, "kq_batch_kernel_gen")
    kq_fmt_stamp(kf) $(F) {
        kq_rows_batch_kernel(F, kf, myp, kqp, ksp, xqp, xsp, xbsp, n, d, ntok, ng * mr, d)   // row tails (d % mr): disk-order
    }
}

//! one expert's batched kq GEMM over `ntok` contiguous activation rows on the calling lane, y token-major; `tb` (kq_token_block) and `panel` (kq_walk_panel_bytes, null for a packed format) taken in the main context
def kq_expert_batch_core(fmt : int; var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, ntok, tb : int64; var panel : uint8?) {   // nolint:STYLE037 — one dispatch ladder a format
    let mr = kq_layout_of(fmt)
    let ng = d / mr
    let form = int64(kq_tileform_of(fmt))
    let t4 = (ntok / 4l) * 4l
    if (t4 > 0l) {
        kq_batch_cell_gen(fmt, yp, kqp, ksp, xqp, xsp, xbsp, null, n, d, mr, tb, 0, int(ng), 0l, t4, form > 0l, panel)
    }
    let kf = kq_fmt_of_id(fmt, "kq_expert_batch_core")
    kq_fmt_stamp(kf) $(F) {
        unsafe {
            for (tk in range64(t4, ntok)) {
                kq_gemv_gen(yp + tk * d, kqp, ksp, xqp + tk * n, xsp + tk * (n / 256l), xbsp + tk * (n / 16l), n, 0l, ng * mr, F)
            }
            kq_rows_batch_kernel(F, kf, yp, kqp, ksp, xqp, xsp, xbsp, n, d, ntok, ng * mr, d)
        }
    }
}

// kq_batch_groupn slot: fused MoE prefill form — ONE dispatch runs every touched expert's
// batched GEMM through the SAME batch cell walk the per-expert tile uses, so it is bit-exact
// vs a per-region loop of kq_batch_kernel_gen.
[hot_path]
def private kq_batch_groupn_gen(fmt : int; var yp : float?; kqp : uint8 const?; ksp : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) { // nolint:STYLE037 — the grouped twin of kq_batch_kernel_gen, one walk over regions x groups plus the row tails
    let qsb = kq_qsb(fmt)
    let ssb = kq_ssb(fmt)
    let mr = kq_layout_of(fmt)
    let ng = d / mr
    let nb16 = n / 16l
    var myp = yp
    let TB = kq_token_block(fmt, n)
    var ntokAll = 0l
    unsafe {
        for (r in range64(nregions)) {
            ntokAll = max(ntokAll, offs[r * 3l + 1l] + offs[r * 3l + 2l])
        }
    }
    let bf16 = kq_tileform_of(fmt) > 0
    let xbp = bf16 ? xbf16_build(xqp, xsp, n, ntokAll, 256l) : unsafe(reinterpret<uint8 const?>(null))
    var panels = walk_panels(kq_walk_panel_bytes(fmt, n, mr))
    var pbase = panels.base
    let pstride = panels.stride
    maybe_parallel_for_indexed(0, int(nregions * ng), matmul_chunks_gemv(int(nregions * ng * mr), get_q8_batch_chunks_per_job(), n * d * nregions)) $(slot, gb, ge) {
        unsafe {
            var gg = int64(gb)
            while (gg < int64(ge)) {
                let r = gg / ng
                let gLocal = gg % ng
                let gEnd = min(int64(ge) - r * ng, ng)
                let sb = offs[r * 3l] / 256l
                let row0 = offs[r * 3l + 1l]
                let cnt = offs[r * 3l + 2l]
                kq_batch_cell_gen(fmt, myp, kqp + sb * qsb, ksp + sb * ssb, xqp, xsp, xbsp, xbp, n, d, mr, TB, int(gLocal), int(gEnd), row0, row0 + cnt, bf16 && cnt < amx_bf16_tile_tokens(), pbase + int64(slot) * pstride)
                gg = r * ng + gEnd
            }
        }
    }
    let kf = kq_fmt_of_id(fmt, "kq_batch_groupn_gen")
    kq_fmt_stamp(kf) $(F) {
        unsafe {
            for (r in range64(nregions)) {   // row tails (d % mr): disk-order per (region, token)
                let sb = offs[r * 3l] / 256l
                let row0 = offs[r * 3l + 1l]
                let cnt = offs[r * 3l + 2l]
                kq_rows_batch_kernel(F, kf, myp + row0 * d, kqp + sb * qsb, ksp + sb * ssb, xqp + row0 * n, xsp + row0 * (n / 256l), xbsp + row0 * nb16, n, d, cnt, ng * mr, d)
            }
        }
    }
}

// One (group range x token range) cell of the per-32 batch walk — kq_batch_cell_gen's shape over
// the packed grp<mr> planes (the tile decodes in register), or over a low-bit group's panel in `scp`
// (`b32g_panel_bytes`, this dispatch slot's), decoded once a token block.
def private b32g_batch_cell(var myp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, mr, TB : int64; ub, ue : int; tb0, tend : int64; var scp : uint8?; f : auto(TT)) {
    let nb = n / 32l
    let qb = b32_qb(f)
    let srowb = b32_sbytes(nb, f)
    unsafe {
        var tb = tb0
        while (tb < tend) {
            let tbe = min(tb + TB, tend)
            let tb4 = tb + ((tbe - tb) / 4l) * 4l
            for (gi in range(ub, ue)) {
                let g = int64(gi)
                let qg = qp + g * mr * nb * qb
                let sg = sp + g * mr * srowb
                var tk = tb
                if (tk < tb4) {
                    let planes = b32g_panel(qg, sg, scp, n, mr, f)
                    while (tk < tb4) {
                        b32g_tile(myp, planes.q, planes.s, xqp, xsp, xbsp, n, d, g, tk, f)
                        tk += 4l
                    }
                }
                while (tk < tbe) {   // token tail (< 4): the rows core, one position
                    b32g_gemv(myp + tk * d, qp, sp, xqp + tk * n, xsp + tk * nb, xbsp != null ? xbsp + tk * nb : null, n, g * mr, (g + 1l) * mr, f)
                    tk++
                }
            }
            tb += TB
        }
    }
}

//! every dispatch slot's panel for a walk of `f` (`walk_panels`), none where the tile reads the packed planes
def private b32g_walk_panels(n, mr : int64; f : auto(TT)) : tuple<base : uint8?; stride : int64> {
    let bytes = b32g_panel_bytes(n, mr, f)
    return walk_panels(bytes) if (bytes > 0l)
    return (base = null, stride = 0l)
}

// batch slot: batched per-32 GEMM over the grp planes — group chunks parallel, the cell walk
// per chunk, row tails (d % mr) disk-order per token. The per-32 asum plane is computed once
// per token row here where the fold reads it (the slot signature carries no bsums).
def private b32g_batch(var yp : float?; wq : uint8 const?; ws : uint8 const?; xqp : int8 const?; xsp : float const?; n, d, ntok : int64; f : auto(TT)) {
    let nb = n / 32l
    let qb = b32_qb(f)
    let srowb = b32_sbytes(nb, f)
    let mr = b32g_layout(f)
    let ng = d / mr
    var myp = yp
    var bs : array<int>
    if (b32g_bsum(f)) {
        bs |> resize(ntok * nb)
    }
    unsafe {
        var bsp = b32g_bias_sums(xqp, n, ntok, f)
        if (b32g_bsum(f)) {
            var sums = addr(bs[0])
            b32g_fill_bsums(sums, xqp, n, nb, 0l, ntok)
            bsp = sums
        }
        let TB = effective_token_block(g_q8_token_block, n)
        var panels = b32g_walk_panels(n, mr, f)
        var pbase = panels.base
        let pstride = panels.stride
        maybe_parallel_for_indexed(0, int(ng), matmul_chunks(int(ng * mr), get_q8_batch_chunks_per_job(), n * d * ntok)) $(slot, ub, ue) {
            unsafe {
                b32g_batch_cell(myp, wq, ws, xqp, xsp, bsp, n, d, mr, TB, ub, ue, 0l, ntok, pbase + int64(slot) * pstride, f)
            }
        }
        for (tk in range64(ntok)) {   // row tails (d % mr): disk-order scalar per token
            for (i in range64(ng * mr, d)) {
                myp[tk * d + i] = b32g_scalar(wq + i * nb * qb, ws + i * srowb, xqp + tk * n, xsp + tk * nb, n, f)
            }
        }
    }
    delete bs
}

def private b32g_expert_batch_core(var yp : float?; wq : uint8 const?; ws : uint8 const?; xqp : int8 const?; xsp : float const?; n, d, ntok, tb : int64; var bsums : int?; f : auto(TT)) {
    let nb = n / 32l
    let qb = b32_qb(f)
    let srowb = b32_sbytes(nb, f)
    let mr = b32g_layout(f)
    let ng = d / mr
    unsafe {
        var bsp : int? = null
        if (b32g_bsum(f)) {
            bsp = bsums
            b32g_fill_bsums(bsp, xqp, n, nb, 0l, ntok)
        }
        let t4 = (ntok / 4l) * 4l
        if (t4 > 0l) {
            b32g_batch_cell(yp, wq, ws, xqp, xsp, bsp, n, d, mr, tb, 0, int(ng), 0l, t4, null, f)
        }
        for (tk in range64(t4, ntok)) {
            b32g_gemv(yp + tk * d, wq, ws, xqp + tk * n, xsp + tk * nb, bsp != null ? bsp + tk * nb : null, n, 0l, ng * mr, f)
        }
        for (tk in range64(ntok)) {
            for (i in range64(ng * mr, d)) {
                yp[tk * d + i] = b32g_scalar(wq + i * nb * qb, ws + i * srowb, xqp + tk * n, xsp + tk * nb, n, f)
            }
        }
    }
}

//! the ints of block-sum scratch `b32_expert_batch_core` needs for `ntok` rows of `n` (0 where the format's dot carries none)
def b32_expert_bsum_ints(f : KqFmt; n, ntok : int64) : int64 => f == KqFmt.q51 ? ntok * (n / 32l) : 0l

//! one expert's batched per-32 GEMM over `ntok` contiguous activation rows on the calling lane, y token-major; `tb` = effective_token_block(get_q8_token_block(), n), taken in the main context
def b32_expert_batch_core(f : KqFmt; var yp : float?; wq : uint8 const?; ws : uint8 const?; xqp : int8 const?; xsp : float const?; n, d, ntok, tb : int64; var bsums : int?) {
    if (f == KqFmt.q51) {
        b32g_expert_batch_core(yp, wq, ws, xqp, xsp, n, d, ntok, tb, bsums, KqTag_q51())
    } elif (f == KqFmt.iq4nl32) {
        b32g_expert_batch_core(yp, wq, ws, xqp, xsp, n, d, ntok, tb, bsums, KqTag_iq4nl32())
    } elif (f == KqFmt.q4032) {
        b32g_expert_batch_core(yp, wq, ws, xqp, xsp, n, d, ntok, tb, bsums, KqTag_q4032())
    } elif (f == KqFmt.q5032) {
        b32g_expert_batch_core(yp, wq, ws, xqp, xsp, n, d, ntok, tb, bsums, KqTag_q5032())
    } else {
        panic("b32_expert_batch_core: '{f}' is not a per-32 format")
    }
}

// batch_groupn slot: fused MoE prefill form — ONE dispatch runs every touched expert's
// batched GEMM through the SAME cell walk, bit-exact vs a per-region loop of the batch slot.
// Regions partition the token-row image, so the asum plane fills once per row.
def private b32g_batch_groupn(var yp : float?; wq : uint8 const?; ws : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; n, d : int64; f : auto(TT)) {
    let nb = n / 32l
    let qb = b32_qb(f)
    let srowb = b32_sbytes(nb, f)
    let mr = b32g_layout(f)
    let ng = d / mr
    var myp = yp
    var maxRow = 0l
    unsafe {
        for (r in range64(nregions)) {
            maxRow = max(maxRow, offs[r * 3l + 1l] + offs[r * 3l + 2l])
        }
    }
    var bs : array<int>
    if (b32g_bsum(f)) {
        bs |> resize(maxRow * nb)
    }
    unsafe {
        var bsp = b32g_bias_sums(xqp, n, maxRow, f)
        if (b32g_bsum(f)) {
            var sums = addr(bs[0])
            for (r in range64(nregions)) {
                b32g_fill_bsums(sums, xqp, n, nb, offs[r * 3l + 1l], offs[r * 3l + 2l])
            }
            bsp = sums
        }
        let TB = effective_token_block(g_q8_token_block, n)
        var panels = b32g_walk_panels(n, mr, f)
        var pbase = panels.base
        let pstride = panels.stride
        maybe_parallel_for_indexed(0, int(nregions * ng), matmul_chunks_gemv(int(nregions * ng * mr), get_q8_batch_chunks_per_job(), n * d * nregions)) $(slot, gb, ge) {
            unsafe {
                var gg = int64(gb)
                while (gg < int64(ge)) {
                    let r = gg / ng
                    let gLocal = gg % ng
                    let gEnd = min(int64(ge) - r * ng, ng)
                    let b0 = offs[r * 3l] / 32l
                    let row0 = offs[r * 3l + 1l]
                    let cnt = offs[r * 3l + 2l]
                    b32g_batch_cell(myp, wq + b0 * qb, ws + b32_soff(b0, f), xqp, xsp, bsp, n, d, mr, TB, int(gLocal), int(gEnd), row0, row0 + cnt, pbase + int64(slot) * pstride, f)
                    gg = r * ng + gEnd
                }
            }
        }
        for (r in range64(nregions)) {   // row tails (d % mr): disk-order scalar per (region, token)
            let b0 = offs[r * 3l] / 32l
            let row0 = offs[r * 3l + 1l]
            let cnt = offs[r * 3l + 2l]
            for (tk in range64(row0, row0 + cnt)) {
                for (i in range64(ng * mr, d)) {
                    myp[tk * d + i] = b32g_scalar(wq + (b0 + i * nb) * qb, ws + b32_soff(b0, f) + i * srowb, xqp + tk * n, xsp + tk * nb, n, f)
                }
            }
        }
    }
    delete bs
}

def private q51q8_batch_kernel_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?; xqp : int8 const?; xsp : float const?; n, d, ntok : int64) {
    b32g_batch(yp, wq, ws, xqp, xsp, n, d, ntok, KqTag_q51())
}

def private q51q8_batch_groupn_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; n, d : int64) {
    b32g_batch_groupn(yp, wq, ws, offs, nregions, xqp, xsp, n, d, KqTag_q51())
}

def private iq4nl32q8_batch_kernel_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?; xqp : int8 const?; xsp : float const?; n, d, ntok : int64) {
    b32g_batch(yp, wq, ws, xqp, xsp, n, d, ntok, KqTag_iq4nl32())
}

def private iq4nl32q8_batch_groupn_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; n, d : int64) {
    b32g_batch_groupn(yp, wq, ws, offs, nregions, xqp, xsp, n, d, KqTag_iq4nl32())
}

def private q4032q8_batch_kernel_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?; xqp : int8 const?; xsp : float const?; n, d, ntok : int64) {
    b32g_batch(yp, wq, ws, xqp, xsp, n, d, ntok, KqTag_q4032())
}

def private q4032q8_batch_groupn_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; n, d : int64) {
    b32g_batch_groupn(yp, wq, ws, offs, nregions, xqp, xsp, n, d, KqTag_q4032())
}

def private q5032q8_batch_kernel_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?; xqp : int8 const?; xsp : float const?; n, d, ntok : int64) {
    b32g_batch(yp, wq, ws, xqp, xsp, n, d, ntok, KqTag_q5032())
}

def private q5032q8_batch_groupn_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; n, d : int64) {
    b32g_batch_groupn(yp, wq, ws, offs, nregions, xqp, xsp, n, d, KqTag_q5032())
}

def private q20q8_batch_kernel_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?; xqp : int8 const?; xsp : float const?; n, d, ntok : int64) {
    b32g_batch(yp, wq, ws, xqp, xsp, n, d, ntok, KqTag_q20())
}

def private q20q8_batch_groupn_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; n, d : int64) {
    b32g_batch_groupn(yp, wq, ws, offs, nregions, xqp, xsp, n, d, KqTag_q20())
}

def private q10q8_batch_kernel_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?; xqp : int8 const?; xsp : float const?; n, d, ntok : int64) {
    b32g_batch(yp, wq, ws, xqp, xsp, n, d, ntok, KqTag_q10())
}

def private q10q8_batch_groupn_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; n, d : int64) {
    b32g_batch_groupn(yp, wq, ws, offs, nregions, xqp, xsp, n, d, KqTag_q10())
}

// kq_groupn slot: region-list kq GEMV, the kq twin of q8q8_groupn_gen — region-contiguous group
// spans through the format's rows core, row tails disk-order per region. Not `private`: the
// groupn bit-exactness gate in test_kquant drives it directly.
def kq_groupn_gen(fmt : int; var yp : float?; kqp : uint8 const?; ksp : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) {   // nolint:STYLE037 - the stamp's ladder, one arm per KqFmt member
    let qsb = kq_qsb(fmt)
    let ssb = kq_ssb(fmt)
    let mr = kq_layout_of(fmt)
    let ng = d / mr
    var myp = yp
    let kf = kq_fmt_of_id(fmt, "kq_groupn_gen")
    kq_fmt_stamp(kf) $(F) {
        maybe_parallel_for(0, int(nregions * ng), matmul_chunks_gemv(int(nregions * ng * mr), get_q8_batch_chunks_per_job(), n * d * nregions)) $(gb, ge) {
            unsafe {
                var gg = int64(gb)
                while (gg < int64(ge)) {
                    let r = gg / ng
                    let gLocal = gg % ng
                    let gEnd = min(int64(ge) - r * ng, ng)
                    let sb = offs[r * 2l] / 256l
                    let xoff = offs[r * 2l + 1l]
                    kq_gemv_gen(myp + r * d, kqp + sb * qsb, ksp + sb * ssb, xqp + xoff, xsp + xoff / 256l, xbsp + xoff / 16l, n, gLocal * mr, gEnd * mr, F)
                    gg = r * ng + gEnd
                }
            }
        }
        unsafe {
            for (r in range64(nregions)) {   // row tails (d % mr): disk-order per region
                let sb = offs[r * 2l] / 256l
                let xoff = offs[r * 2l + 1l]
                kq_rows_kernel(F, kf, myp + r * d, kqp + sb * qsb, ksp + sb * ssb, xqp + xoff, xsp + xoff / 256l, xbsp + xoff / 16l, n, ng * mr, d)
            }
        }
    }
}

[init]
def dasllama_math_gen_register() {
    // the dev-run escape must skip the MINT, not just the measurement gate: without this an
    // untuned box still pays the minutes-long auto-tune before the gate ever runs. The log
    // line is unconditional-when-set — active overrides announce themselves
    if (g_env_bench.allow_untuned) {
        static_if (typeinfo module_exists(llvm_tune)) {
            to_log(LOG_WARNING, "dasLLAMA: DASLLAMA_ALLOW_UNTUNED=1 - tune mint suppressed; untuned kernels run fallback, numbers are not publishable\n")
            tune_suppress_mint("DASLLAMA_ALLOW_UNTUNED=1")
        } else {
            to_log(LOG_WARNING, "dasLLAMA: DASLLAMA_ALLOW_UNTUNED=1 - no tune framework in this build; every kernel runs its reference body, numbers are not publishable\n")
        }
    }
    // the cross-box override's q51 reach: x64-gen keeps disk-order q51 slots, so the generic
    // grp<mr> q51 repack registers here for bakes whose TARGET has grp q51 planes
    set_bake_b32_repack(KqFmt.q51, @@repack_q51_bake)
    set_bake_b32_repack(KqFmt.iq4nl32, @@repack_iq4nl32_bake)
    set_bake_b32_repack(KqFmt.q4032, @@repack_q4032_bake)
    set_bake_b32_repack(KqFmt.q5032, @@repack_q5032_bake)
    set_bake_q8q8_repack(@@repack_q8q8_bake)
    set_bf16_batch_gen(@@bf16w_batch)
    set_kq_gemm_gen(@@kqx16_batch)
    set_q8_batch_gen(@@q8x16_batch, @@q8x16_batch_s16)
    set_bake_mx4_repack(@@repack_mx4_bake)
    set_bake_kq_repack(@@repack_kq_bake)
    // needs_repack keeps this out of auto-select (direct callers stay on arm64-sdot). q8_layout
    // must be evaluated at selection time, not [init] — [init]s run before the JIT installs
    // generated code (the slice C mr8 bug); arm64 needs no availability predicate.
    if (get_target_architecture_name() == "arm64" && jit_enabled()) {
        register_kernel_backend(gen_backend("arm64-gen"))
    }
    // x64 twin: the ONLY x64-specific wiring is the availability predicate — the witness must
    // be true only if the family actually emitted (a declined stamp falls back to slow NEON
    // scalar bodies here). avx2 is the family's minimum tier.
    if (get_target_architecture_name() == "x86_64" && jit_enabled() && cpu_supports("avx2")) {
        var x64 = gen_backend("x64-gen")
        x64.available = @@q8q8_family_live
        register_kernel_backend(x64)
    }
}

//! the generated tier's per-32 slots by int(KqFmt): the `[tune]` sets
def private gen_b32_slots() : B32Slots[KQ_FMT_COUNT] {
    var slots : B32Slots[KQ_FMT_COUNT]
    slots[int(KqFmt.q51)] = B32Slots(batch = @@q51q8_batch_kernel_gen,
        groupn = @@q51q8_groupn_gen, batch_groupn = @@q51q8_batch_groupn_gen,
        repack = @@repack_q51_gen, layout = @@q51q8_layout_gen, rows = @@q51q8_rows_gen)
    slots[int(KqFmt.iq4nl32)] = B32Slots(batch = @@iq4nl32q8_batch_kernel_gen,
        groupn = @@iq4nl32q8_groupn_gen, batch_groupn = @@iq4nl32q8_batch_groupn_gen,
        repack = @@repack_iq4nl32_gen, layout = @@iq4nl32q8_layout_gen, rows = @@iq4nl32q8_rows_gen)
    slots[int(KqFmt.q4032)] = B32Slots(batch = @@q4032q8_batch_kernel_gen,
        groupn = @@q4032q8_groupn_gen, batch_groupn = @@q4032q8_batch_groupn_gen,
        repack = @@repack_q4032_gen, layout = @@q4032q8_layout_gen, rows = @@q4032q8_rows_gen)
    slots[int(KqFmt.q5032)] = B32Slots(batch = @@q5032q8_batch_kernel_gen,
        groupn = @@q5032q8_groupn_gen, batch_groupn = @@q5032q8_batch_groupn_gen,
        repack = @@repack_q5032_gen, layout = @@q5032q8_layout_gen, rows = @@q5032q8_rows_gen)
    slots[int(KqFmt.q20)] = B32Slots(batch = @@q20q8_batch_kernel_gen,
        groupn = @@q20q8_groupn_gen, batch_groupn = @@q20q8_batch_groupn_gen, live = @@q20q8_rm_witness_gen, rows = @@q20q8_rows_gen)
    slots[int(KqFmt.q10)] = B32Slots(batch = @@q10q8_batch_kernel_gen,
        groupn = @@q10q8_groupn_gen, batch_groupn = @@q10q8_batch_groupn_gen, live = @@q10q8_rm_witness_gen, rows = @@q10q8_rows_gen)
    return slots
}

//! The generated tier's slot set, one literal for both ISA registrations (arm64-gen, x64-gen).
def private gen_backend(name : string) : KernelBackend {
    return KernelBackend(name = name, mm = @@q8q8_kernel_gen,
            batch = @@q8q8_batch_kernel_neon_laneq_gen, group3 = @@q8q8_group3_gen,
            repack = @@repack_q8q8_gen,
            mm_mx4 = @@mx4q8_kernel_gen, repack_mx4 = @@repack_mx4_gen,
            mx4_batch = @@mx4q8_batch_kernel_gen, mx4_batch_groupn = @@mx4q8_batch_groupn_gen,
            mx4_native_batch = true,
            groupn = @@q8q8_groupn_gen, groupn_mx4 = @@mx4q8_groupn_gen,
            mm_rows = @@q8q8_gemv_gen, mx4_rows = @@mx4q8_gemv_gen,
            mm_s16 = @@q8q8_kernel_s16_gen, batch_s16 = @@q8q8_batch_kernel_s16_gen,
            group3_s16 = @@q8q8_group3_s16_gen, groupn_s16 = @@q8q8_groupn_s16_gen,
            mm_rows_s16 = @@q8q8_gemv_s16_gen,
            // kq family: its generic-IR unpacks decline in lockstep with the q8 family, so arm64-gen's no-witness stance covers kq too
            mm_kq = @@kq_kernel_gen, repack_kq = @@repack_kq_gen,
            kq_rows_k4 = @@k4q8_gemv_gen, kq_rows_k5 = @@k5q8_gemv_gen,
            kq_rows_k6 = @@k6q8_gemv_gen, kq_rows_q40 = @@q40q8_gemv_gen, kq_rows_iq4xs = @@iq4xsq8_gemv_gen, kq_rows_k3 = @@k3q8_gemv_gen, kq_rows_iq3s = @@iq3sq8_gemv_gen, kq_rows_iq3xxs = @@iq3xxsq8_gemv_gen, kq_rows_iq4nl = @@iq4nlq8_gemv_gen, kq_rows_k2 = @@k2q8_gemv_gen, kq_rows_tq2 = @@tq2q8_gemv_gen, kq_rows_tq1 = @@tq1q8_gemv_gen, kq_rows_iq2s = @@iq2sq8_gemv_gen, kq_rows_iq2xs = @@iq2xsq8_gemv_gen, kq_rows_iq2xxs = @@iq2xxsq8_gemv_gen,
            kq_rows_iq3s4 = @@iq3s4q8_gemv_gen, kq_rows_nv4 = @@nv4q8_gemv_gen,
            kq_rows_iq1s = @@iq1sq8_rm_gemv_gen, kq_rows_iq1m = @@iq1mq8_rm_gemv_gen,
            kq_batch = @@kq_batch_kernel_gen,
            kq_groupn = @@kq_groupn_gen, kq_batch_groupn = @@kq_batch_groupn_gen,
            b32 = gen_b32_slots(),
            needs_repack = true, mx4_expand_interleaved = true, priority = 25,
            q8_layout = @@q8q8_layout_gen, kq_layout = @@kq_layout_fmt_gen, q8_wbias = @@q8q8_wbias_gen,
            q8_kgroup = @@q8q8_kgroup_gen)
}
