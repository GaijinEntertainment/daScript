options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_math_gen_b32 shared public
options _function_length = 0   // kernel stub bodies are the domain shape

require dasllama/dasllama_lint public
require dasllama/dasllama_math
require dasllama/dasllama_math_default  // the row-major tail dots of the slot walks
require dasllama/dasllama_repack  // the grp<mr> repack family + kq panel unpack (pure transforms; the _gen/_bake twins below feed them numbers)
require daslib/f16_cvt
require daslib/tune public  // [tune]/[tune_perm]/[tune_companion]; PUBLIC so the auto-policy infer pass reaches app roots that require this module
require dasllama/dasllama_tune_scope  // nolint:STYLE029,LINT019 — an ORDER dependency, not a symbol use: the dasllama [tune_scope] must be on the AST before this module's [tune] kernels pick their perms
require dasllama/dasllama_gemm_schema
require dasllama/dasllama_gemm_tile_grp  // nolint:STYLE030 — its `def template` bodies are named by this module's [tune] rows (`src=`), not by a symbol
require dasllama/dasllama_convert
require daslib/jobque_boost public
require dasllama/dasllama_par
require dasllama/dasllama_math_gen_base
require dasllama/dasllama_math_gen_q8
require dasllama/dasllama_math_gen_rows_kq

// The per-32 block formats' [tune] families (q51, iq4nl32, q4032, q5032, q20, q10): tile, GEMV and
// layout companion, each stamped from its own grid, and the slots over them.

//! The q51 layout companion: the grp interleave the stamped q51 rows core reads. Reference
//! body = 1 (grp1 IS the disk order byte-for-byte), so a stub with no stamp keeps the verbatim
//! planes and the scalar walk coherent.
def q51q8_layout_gen() : int => 1

// the backend q51 repack slot: stamped only (see repack_q8q8_gen -
// lanes cannot read math's globals); dasllama_math_gen registers the
// bake twin below
def repack_q51_gen(var qp : uint8?; var sp : uint8?; sqp, ssp : uint8 const?; n, d : int64) {
    repack_kq_grp(KqFmt.q51, qp, sp, n, d, int64(q51q8_layout_gen()), sqp, ssp)
}

def repack_q51_bake(var qp : uint8?; var sp : uint8?; sqp, ssp : uint8 const?; n, d : int64) {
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
[unsafe_deref]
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
[unsafe_deref, hint(unsafe_range_check, noalias = qgp, noalias = sgp, noalias = xqp, noalias = xsp, noalias = xbsp)]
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
[unsafe_deref, tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "q51q8_gemv_gen", src = "b32g_gemv_template", bind = "fmt=q51"),
 tune_companion(fn = "q51q8_layout_gen", src = "grp_layout_template"),
 tune(src = "b32g_tile_template", bind = "fmt=q51", fallback = "dot_vpdpbusd_width512_mr16;dot_maddubs_width256_mr8;mr8"),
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

def repack_iq4nl32_gen(var qp : uint8?; var sp : uint8?; sqp, ssp : uint8 const?; n, d : int64) {
    repack_kq_grp(KqFmt.iq4nl32, qp, sp, n, d, int64(iq4nl32q8_layout_gen()), sqp, ssp)
}

def repack_iq4nl32_bake(var qp : uint8?; var sp : uint8?; sqp, ssp : uint8 const?; n, d : int64) {
    repack_kq_grp(KqFmt.iq4nl32, qp, sp, n, d, active_b32_layout_mr(KqFmt.iq4nl32), sqp, ssp)
}

//! One row's dot off the grp<mr> iq4nl32 planes, scalar — the iq4nl32 stub's reference body and the
//! tests' repack oracle. Exact integer sums over the codebook levels, dot_iq4nl32q8_scalar's per-block fold.
def iq4nl32_grp_row_dot(qg : uint8 const?; sg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; n : int64) : float => nl32_grp_row_dot(qg, sg, r, mr, xqp, xsp, n, iq4nl_lut())

//! q4032's twin of `iq4nl32_grp_row_dot`: the same planes under the linear q - 8 code
def q4032_grp_row_dot(qg : uint8 const?; sg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; n : int64) : float => nl32_grp_row_dot(qg, sg, r, mr, xqp, xsp, n, q40_lut())

//! one row's dot off the grp<mr> planes of a per-32 codebook format (16 nibble bytes, one f16 d a block) under `lut`
[unsafe_deref]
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
[unsafe_deref, hint(unsafe_range_check, noalias = qgp, noalias = sgp, noalias = xqp, noalias = xsp, noalias = xbsp), unused_argument(xbsp)]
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
[unsafe_deref, tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "iq4nl32q8_gemv_gen", src = "b32g_gemv_template", bind = "fmt=iq4nl32"),
 tune_companion(fn = "iq4nl32q8_layout_gen", src = "grp_layout_template"),
 tune(src = "b32g_tile_template", bind = "fmt=iq4nl32", fallback = "dot_vpdpbusd_width512_mr16;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = qgp, noalias = sgp, noalias = xqp, noalias = xsp, noalias = xbsp),
 unused_argument(xbsp)]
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

def repack_q4032_gen(var qp : uint8?; var sp : uint8?; sqp, ssp : uint8 const?; n, d : int64) {
    repack_kq_grp(KqFmt.q4032, qp, sp, n, d, int64(q4032q8_layout_gen()), sqp, ssp)
}

def repack_q4032_bake(var qp : uint8?; var sp : uint8?; sqp, ssp : uint8 const?; n, d : int64) {
    repack_kq_grp(KqFmt.q4032, qp, sp, n, d, active_b32_layout_mr(KqFmt.q4032), sqp, ssp)
}

//! The q4032 GEMV kernel: iq4nl32's contract over the linear code; `xbsp` unread
[unsafe_deref, hint(unsafe_range_check, noalias = qgp, noalias = sgp, noalias = xqp, noalias = xsp, noalias = xbsp), unused_argument(xbsp)]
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
[unsafe_deref, tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "q4032q8_gemv_gen", src = "b32g_gemv_template", bind = "fmt=q4032"),
 tune_companion(fn = "q4032q8_layout_gen", src = "grp_layout_template"),
 tune(src = "b32g_tile_template", bind = "fmt=q4032",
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

def repack_q5032_gen(var qp : uint8?; var sp : uint8?; sqp, ssp : uint8 const?; n, d : int64) {
    repack_kq_grp(KqFmt.q5032, qp, sp, n, d, int64(q5032q8_layout_gen()), sqp, ssp)
}

def repack_q5032_bake(var qp : uint8?; var sp : uint8?; sqp, ssp : uint8 const?; n, d : int64) {
    repack_kq_grp(KqFmt.q5032, qp, sp, n, d, active_b32_layout_mr(KqFmt.q5032), sqp, ssp)
}

//! One row's dot off the grp<mr> q5032 planes, scalar — the q5032 stub's reference body and the tests' repack oracle: q51's
//! quant interleave (nibble dwords, then the qh section at 16·mr), iq4nl32's 2-byte d interleave, dot_q5032q8_scalar's fold.
def q5032_grp_row_dot(qg : uint8 const?; sg : uint8 const?; r, mr : int64; xqp : int8 const?;
                      xsp : float const?; n : int64) : float => b5_grp_row_dot(
    qg, sg, r, mr, xqp, xsp, null, n, KqTag_q5032())

//! The q5032 GEMV kernel: rows [rb, re) of one plane-region pair off the grp<mr> planes; `xbsp` rides the shared per-32 GEMV
//! contract and is unread (the q - 16 level is signed, so no activation sum enters).
[unsafe_deref, hint(unsafe_range_check, noalias = qgp, noalias = sgp, noalias = xqp, noalias = xsp, noalias = xbsp), unused_argument(xbsp)]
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
[unsafe_deref, tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "q5032q8_gemv_gen", src = "b32g_gemv_template", bind = "fmt=q5032"),
 tune_companion(fn = "q5032q8_layout_gen", src = "grp_layout_template"),
 tune(src = "b32g_tile_template", bind = "fmt=q5032",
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
[unsafe_deref]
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
[unsafe_deref, hint(unsafe_range_check, noalias = qg, noalias = sg, noalias = scp)]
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
[unsafe_deref]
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
[unsafe_deref]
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

def q51q8_groupn_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?; offs : int64 const?;
                     nregions : int64; xqp : int8 const?; xsp : float const?; n, d : int64) {
    b32g_groupn(yp, wq, ws, offs, nregions, xqp, xsp, n, d, KqTag_q51())
}

def iq4nl32q8_groupn_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?;
                         offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; n, d : int64) {
    b32g_groupn(yp, wq, ws, offs, nregions, xqp, xsp, n, d, KqTag_iq4nl32())
}

def q4032q8_groupn_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?; offs : int64 const?;
                       nregions : int64; xqp : int8 const?; xsp : float const?; n, d : int64) {
    b32g_groupn(yp, wq, ws, offs, nregions, xqp, xsp, n, d, KqTag_q4032())
}

def q5032q8_groupn_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?; offs : int64 const?;
                       nregions : int64; xqp : int8 const?; xsp : float const?; n, d : int64) {
    b32g_groupn(yp, wq, ws, offs, nregions, xqp, xsp, n, d, KqTag_q5032())
}

def q20q8_groupn_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?; offs : int64 const?;
                     nregions : int64; xqp : int8 const?; xsp : float const?; n, d : int64) {
    b32g_groupn(yp, wq, ws, offs, nregions, xqp, xsp, n, d, KqTag_q20())
}

def q10q8_groupn_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?; offs : int64 const?;
                     nregions : int64; xqp : int8 const?; xsp : float const?; n, d : int64) {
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
def q51q8_rows_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?;
                   xsp : float const?; _xbsp : int const?; n, rb, re : int64) {
    b32g_rows(yp, qp, sp, xqp, xsp, n, rb, re, KqTag_q51())
}

[hot_path]
def iq4nl32q8_rows_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?;
                       xsp : float const?; _xbsp : int const?; n, rb, re : int64) {
    b32g_rows(yp, qp, sp, xqp, xsp, n, rb, re, KqTag_iq4nl32())
}

[hot_path]
def q4032q8_rows_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?;
                     xsp : float const?; _xbsp : int const?; n, rb, re : int64) {
    b32g_rows(yp, qp, sp, xqp, xsp, n, rb, re, KqTag_q4032())
}

[hot_path]
def q5032q8_rows_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?;
                     xsp : float const?; _xbsp : int const?; n, rb, re : int64) {
    b32g_rows(yp, qp, sp, xqp, xsp, n, rb, re, KqTag_q5032())
}

[hot_path]
def q20q8_rows_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?;
                   xsp : float const?; _xbsp : int const?; n, rb, re : int64) {
    b32g_rows(yp, qp, sp, xqp, xsp, n, rb, re, KqTag_q20())
}

[hot_path]
def q10q8_rows_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?;
                   xsp : float const?; _xbsp : int const?; n, rb, re : int64) {
    b32g_rows(yp, qp, sp, xqp, xsp, n, rb, re, KqTag_q10())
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

[unsafe_deref]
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
[unsafe_deref]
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

def q51q8_batch_kernel_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?;
                           xqp : int8 const?; xsp : float const?; n, d, ntok : int64) {
    b32g_batch(yp, wq, ws, xqp, xsp, n, d, ntok, KqTag_q51())
}

def q51q8_batch_groupn_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?;
                           offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; n, d : int64) {
    b32g_batch_groupn(yp, wq, ws, offs, nregions, xqp, xsp, n, d, KqTag_q51())
}

def iq4nl32q8_batch_kernel_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?;
                               xqp : int8 const?; xsp : float const?; n, d, ntok : int64) {
    b32g_batch(yp, wq, ws, xqp, xsp, n, d, ntok, KqTag_iq4nl32())
}

def iq4nl32q8_batch_groupn_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?;
                               offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; n, d : int64) {
    b32g_batch_groupn(yp, wq, ws, offs, nregions, xqp, xsp, n, d, KqTag_iq4nl32())
}

def q4032q8_batch_kernel_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?;
                             xqp : int8 const?; xsp : float const?; n, d, ntok : int64) {
    b32g_batch(yp, wq, ws, xqp, xsp, n, d, ntok, KqTag_q4032())
}

def q4032q8_batch_groupn_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?;
                             offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; n, d : int64) {
    b32g_batch_groupn(yp, wq, ws, offs, nregions, xqp, xsp, n, d, KqTag_q4032())
}

def q5032q8_batch_kernel_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?;
                             xqp : int8 const?; xsp : float const?; n, d, ntok : int64) {
    b32g_batch(yp, wq, ws, xqp, xsp, n, d, ntok, KqTag_q5032())
}

def q5032q8_batch_groupn_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?;
                             offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; n, d : int64) {
    b32g_batch_groupn(yp, wq, ws, offs, nregions, xqp, xsp, n, d, KqTag_q5032())
}

def q20q8_batch_kernel_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?;
                           xqp : int8 const?; xsp : float const?; n, d, ntok : int64) {
    b32g_batch(yp, wq, ws, xqp, xsp, n, d, ntok, KqTag_q20())
}

def q20q8_batch_groupn_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?;
                           offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; n, d : int64) {
    b32g_batch_groupn(yp, wq, ws, offs, nregions, xqp, xsp, n, d, KqTag_q20())
}

def q10q8_batch_kernel_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?;
                           xqp : int8 const?; xsp : float const?; n, d, ntok : int64) {
    b32g_batch(yp, wq, ws, xqp, xsp, n, d, ntok, KqTag_q10())
}

def q10q8_batch_groupn_gen(var yp : float?; wq : uint8 const?; ws : uint8 const?;
                           offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; n, d : int64) {
    b32g_batch_groupn(yp, wq, ws, offs, nregions, xqp, xsp, n, d, KqTag_q10())
}
