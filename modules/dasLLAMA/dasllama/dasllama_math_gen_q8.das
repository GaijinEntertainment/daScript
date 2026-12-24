options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_math_gen_q8 shared public
options _function_length = 0   // kernel stub bodies are the domain shape

require dasllama/dasllama_lint public
require dasllama/dasllama_math
require dasllama/dasllama_math_aarch64_neon
require dasllama/dasllama_math_default  // the row-major tail dots of the slot walks
require dasllama/dasllama_tune  // [from_template]: the slot walks stamped per scale plane
require dasllama/dasllama_repack  // the grp<mr> repack family + kq panel unpack (pure transforms; the _gen/_bake twins below feed them numbers)
require daslib/f16_cvt
require daslib/tune public  // [tune]/[tune_perm]/[tune_companion]; PUBLIC so the auto-policy infer pass reaches app roots that require this module
require dasllama/dasllama_tune_scope  // nolint:STYLE029,LINT019 — an ORDER dependency, not a symbol use: the dasllama [tune_scope] must be on the AST before this module's [tune] kernels pick their perms
require dasllama/dasllama_gemm_schema
require dasllama/dasllama_gemm_tile_grp  // nolint:STYLE030 — its `def template` bodies are named by this module's [tune] rows (`src=`), not by a symbol
require dasllama/dasllama_gemm_tile_sb  // nolint:STYLE030 — its `def template` bodies are named by this module's [tune] rows (`src=`), not by a symbol
require dasllama/dasllama_gemm_panel_bf16  // nolint:STYLE030 — its `def template` bodies are named by this module's [tune] rows (`src=`), not by a symbol
require dasllama/dasllama_gemm_tile_amx  // nolint:STYLE030 - its `def template` bodies are named by `src=` rows
require daslib/jobque_boost public
require dasllama/dasllama_par
require dasllama/dasllama_math_gen_base

//! The layout companion (six-function stamp): the repack interleave (mr) the stamped tile reads.
//! Reference body = the reference tile's grp4; a perm whose `requires=` fails keeps the grp4
//! reference pair on both sides.
def q8q8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

//! The wbias companion (slice H): additive bias baked into the grp<mr> plane's GROUP-row bytes —
//! 128 for bias128 vpdpbusd perms (w^0x80, −128·Σx acc-init correction), 0 otherwise. Reference
//! body = the unbiased grp4 pair, declining in lockstep so plane bytes and kernels never disagree.
def q8q8_wbias_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).wbias

//! The kgroup companion: k-bytes per row per interleave group — 4 on every perm. Reference body = the kg4 grp4
//! pair, declining in lockstep so plane byte order and kernels never disagree.
def q8q8_kgroup_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).kgroup

//! The tokstep companion: tokens one stamped tile call covers — 32 for amx bf16, 4 for every vector perm; the batch wrapper walks
//! its (token, row-group) space off it. Reference body = the 4-token contract.
def q8q8_tokstep_gen() : int => 4

//! The tile-config companion: the amx bf16 stamp carries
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

//! The witness companion: did the family stamp here? true ⟺ every slot below is
//! stamped code. Read at backend SELECTION time only, never [init] — a
//! stub with no stamp keeps x64-gen unavailable (slow NEON fallback) but arm64-gen stays available.
[hint(cold)]
def q8q8_family_live() : bool => false

//! The GEMV companion (nr=1 sub-family, slice D): a rows-range core over rows [rb, re) of one
//! region, no internal dispatch, rb/re multiples of the stamped mr. Reference body = the hand
//! laneq rows walk over grp4, declining in lockstep with the tile and layout.
[unsafe_deref, hint(unsafe_range_check, noalias = wp, noalias = sp, noalias = xqp, noalias = xsp)]
def q8q8_gemv_gen(var yp : float?; wp : int8 const?; sp : float const?; xqp : int8 const?; xsp : float const?; n, rb, re : int64) : void {
    q8q8_gemv_ref(yp, wp, sp, xqp, xsp, n, rb, re)
}

//! the grp4 laneq dot over either scale plane - f32 group scales, or the binary16 ones of the wscale_f16 rail
def private q8q8_dot4(wg : int8 const?; sg : float const?; xq : int8 const?; xs : float const?; n : int64) : float4 => dot_q8q8_laneq4(wg, sg, xq, xs, n)
def private q8q8_dot4(wg : int8 const?; sg : uint16 const?; xq : int8 const?; xs : float const?; n : int64) : float4 => dot_q8q8_laneq4_f16s(wg, sg, xq, xs, n)

//! The q8 GEMV reference body over either scale plane: the hand laneq rows walk over grp4
[unsafe_deref, hint(unsafe_range_check)]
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
[unsafe_deref, hint(unsafe_range_check, noalias = wn, noalias = we, noalias = xqp, noalias = xsp)]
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
[unsafe_deref, unused_argument(xbsp), hint(unsafe_range_check, noalias = wn, noalias = we, noalias = xqp, noalias = xsp, noalias = xbsp)]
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

//! The f16-scale GEMV companion (wscale_f16 rail): q8q8_gemv_gen's twin over the raw binary16
//! group-scale plane. Same rows-range contract; the stamped body differs only in the scale
//! fold's widen (fcvtl/vcvtph2ps). Not `private`: it IS the mm_rows_s16 slot.
[unsafe_deref, hint(unsafe_range_check, noalias = wp, noalias = sp, noalias = xqp, noalias = xsp)]
def q8q8_gemv_s16_gen(var yp : float?; wp : int8 const?; sp : uint16 const?; xqp : int8 const?; xsp : float const?; n, rb, re : int64) : void {
    q8q8_gemv_ref(yp, wp, sp, xqp, xsp, n, rb, re)
}

//! The f16-scale tile companion: q8q8_tile_gen's twin over the binary16 group-scale plane — same
//! 4-token contract, same stamped perm (bias128/amx included), only the scale-fold load
//! differs. Not `private`: called from inside the lifted parallel_for worker lambdas.
[unsafe_deref, unused_argument(xbsp), hint(unsafe_range_check, noalias = wg, noalias = sg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q8q8_tile_s16_gen(var yp : float?; wg : int8 const?; sg : uint16 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    q8q8_tile_ref(yp, wg, sg, xqp, xsp, n, d, g, t0)
}

//! q8q8_tile4_gen's twin over the binary16 scale plane: the same stamped perm, only the scale-fold load differs
[unsafe_deref, unused_argument(xbsp), hint(unsafe_range_check, noalias = wg, noalias = sg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q8q8_tile4_s16_gen(var yp : float?; wg : int8 const?; sg : uint16 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    q8q8_tile_ref(yp, wg, sg, xqp, xsp, n, d, g, t0)
}

//! The q8 tile reference body over either scale plane: 4 single-token laneq4 dots
[unsafe_deref]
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
[unsafe_deref, unused_argument(xbsp), hint(unsafe_range_check, noalias = wg, noalias = sg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q8q8_tile4_gen(var yp : float?; wg : int8 const?; sg : float const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    q8q8_tile_ref(yp, wg, sg, xqp, xsp, n, d, g, t0)
}

//! The stamped tile: mr interleaved rows x 4 tokens (the q8q8_repack_type(mr) layout). Reference
//! body = 4 single-token laneq4 dots, runs on interp/AOT and where no perm stamps; ignores
//! xbsp unless a biased stamp reads it. dot=/width= rows are the x64 legs (slice F), one grid per ISA.
[tune_perm(kstep = 2, requires = "neon"),
 tune_perm(suffix = "mr8_budget", mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, kstep = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, kstep = 2, gkstep = 2, bias = 128, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "q8q8_layout_gen", src = "grp_layout_template"),
 tune_companion(fn = "q8q8_wbias_gen", src = "q8q8_wbias_template"),
 tune_companion(fn = "q8q8_kgroup_gen", src = "q8q8_kgroup_template"),
 tune_companion(fn = "q8q8_tokstep_gen", src = "amx_tokstep_template"),
 tune_companion(fn = "q8q8_amx_cfg_gen", src = "amx_cfg_template"),
 tune_companion(fn = "q8q8_tileform_gen", src = "sbg_tileform_template"),
 tune_companion(fn = "q8q8_panel_gen", src = "q8q8_panel_template"),
 tune_companion(fn = "q8q8_panel_s16_gen", src = "q8q8_panel_template"),
 tune_companion(fn = "q8q8_gemv_gen", src = "q8q8_gemv_template"),
 tune_companion(fn = "q8q8_tile_s16_gen", src = "q8q8_tile_template"),
 tune_companion(fn = "q8q8_gemv_s16_gen", src = "q8q8_gemv_template"),
 tune_companion(fn = "q8q8_tile4_gen", src = "q8q8_tile_template", bind = "form=tile4"),
 tune_companion(fn = "q8q8_tile4_s16_gen", src = "q8q8_tile_template", bind = "form=tile4"),
 tune_companion(fn = "mx4q8_gemv_gen", src = "mx4q8_gemv_template"),
 tune_companion(fn = "mx4q8_tile_gen", src = "mx4q8_tile_template"),
 tune_companion(fn = "q8q8_family_live", src = "amx_witness_template"),
 tune(src = "q8q8_tile_template", fallback = "dot_vpdpbusd_width512_mr16_kstep2_gkstep2_bias128;dot_maddubs_width256_mr8_kstep2;kstep2"),
 unused_argument(xbsp),
 hint(unsafe_range_check, noalias = wg, noalias = sg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q8q8_tile_gen(var yp : float?; wg : int8 const?; sg : float const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    q8q8_tile_ref(yp, wg, sg, xqp, xsp, n, d, g, t0)
}

// the backend repack slot — STAMPED companions only, NO math globals: the eager loader fans
// these across pool lanes whose contexts can't read math's globals (the div0 of 2026-07-28);
// cross-box bakes use the _bake twins via math's selectors, inline on the converter main thread
def repack_q8q8_gen(var wp : int8?; var sp : uint8?; swp : int8 const?; ssp : uint8 const?;
                    swidth, n, d : int64) {
    repack_q8q8_planes(wp, sp, swidth, n, d, int64(q8q8_layout_gen()), int64(q8q8_wbias_gen()), int64(q8q8_kgroup_gen()), swp, ssp)
}

// the cross-box bake twin: the TARGET's numbers via math's override getters (main thread only)
def repack_q8q8_bake(var wp : int8?; var sp : uint8?; swp : int8 const?; ssp : uint8 const?;
                     swidth, n, d : int64) {
    repack_q8q8_planes(wp, sp, swidth, n, d, active_q8_layout_mr(), active_q8_wbias(), active_q8_kgroup(), swp, ssp)
}

// the backend mx4 repack slot: same layout companion as the Q8 repack — planes and weights
// interleave at the ONE stamped mr. Stamped only; bake twin below (see repack_q8q8_gen).
def repack_mx4_gen(var np : uint8?; var ep : uint8?; snp, sep : uint8 const?; n, d : int64) {
    repack_kq_grp(KqFmt.mx4, np, ep, n, d, int64(q8q8_layout_gen()), snp, sep)
}

def repack_mx4_bake(var np : uint8?; var ep : uint8?; snp, sep : uint8 const?; n, d : int64) {
    repack_kq_grp(KqFmt.mx4, np, ep, n, d, active_q8_layout_mr(), snp, sep)
}

//! Generic grp<mr> single-token dot for mr != 4 slots and tails: scalar, correct anywhere, same
//! per-block fold order as the tile. wbias un-biases bias128 planes byte-wise (identity at
//! wbias=0); kgroup selects the plane's k-byte grouping (4 = dword, 8 = the row-pair form no stamp lays).
[unsafe_deref]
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

[unsafe_deref, from_template(src = "q8q8_batch_cell_template", Q8TILE = "q8q8_tile_gen", Q8TILE4 = "q8q8_tile4_gen", Q8GEMV = "q8q8_gemv_gen")]
def private q8q8_batch_cell_gen(var myp : float?; wp : int8 const?; sp : float const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, nb, mr, TB : int64; ub, ue : int; tb0, te : int64; below_amx_step : bool) {}

[unsafe_deref, from_template(src = "q8q8_batch_cell_template", Q8TILE = "q8q8_tile_s16_gen", Q8TILE4 = "q8q8_tile4_s16_gen", Q8GEMV = "q8q8_gemv_s16_gen")]
def private q8q8_batch_cell_s16_gen(var myp : float?; wp : int8 const?; sp : uint16 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, nb, mr, TB : int64; ub, ue : int; tb0, te : int64; below_amx_step : bool) {}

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

[unsafe_deref, from_template(src = "q8q8_batch_cell_bf16_template", Q8PANEL = "q8q8_panel_gen", Q8TILE = "q8q8_tile_gen", Q8TILE4 = "q8q8_tile4_gen", Q8GEMV = "q8q8_gemv_gen")]
def private q8q8_batch_cell_bf16(var myp : float?; wp : int8 const?; sp : float const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; xbp : uint8 const?; n, d, nb, mr, TB : int64; ub, ue : int; tb0, tend, ngr : int64; var pp : uint16?) {}

[unsafe_deref, from_template(src = "q8q8_batch_cell_bf16_template", Q8PANEL = "q8q8_panel_s16_gen", Q8TILE = "q8q8_tile_s16_gen", Q8TILE4 = "q8q8_tile4_s16_gen", Q8GEMV = "q8q8_gemv_s16_gen")]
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

[unsafe_deref, from_template(src = "q8q8_batch_amx_cell_template", Q8TILE = "q8q8_tile_gen")]
def private q8q8_batch_amx_cell_gen(var myp : float?; wp : int8 const?; sp : float const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, nb, mr, TBa, ts, gs : int64; ub, ue : int; tb0, te : int64) {}

[unsafe_deref, from_template(src = "q8q8_batch_amx_cell_template", Q8TILE = "q8q8_tile_s16_gen")]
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
                q8q8_amx_cfg_gen()      // the amx bf16 stamp: load the TMUL palette on this worker
                Q8AMXCELL(myp, wp, sp, xqp, xsp, xbsp, n, d, nb, mr, TBa, ts, gs, ub, ue, 0l, ntok)
            }
        } else {
            // 2-D grid on the amx walk (slice K I2 — 18 macro units for 48 lanes was 2x starved vs 1-D): one claim per (unit x token) cell, rows-fastest decode.
            let ntile = ntok / ts
            let cells = grid.x * grid.y
            maybe_parallel_for(0, cells, cells) $(cb, ce) {
                q8q8_amx_cfg_gen()      // the amx bf16 stamp: load the TMUL palette on this worker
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

[unsafe_deref, hot_path, from_template(src = "q8q8_batch_kernel_gen_template", Q8CELLBF16 = "q8q8_batch_cell_bf16", Q8AMXCELL = "q8q8_batch_amx_cell_gen", Q8CELL = "q8q8_batch_cell_gen", Q8GEMV = "q8q8_gemv_gen", Q8DOT = "dot_q8q8_idot4x4")]
def q8q8_batch_kernel_neon_laneq_gen(var yp : float?; wp : int8 const?; sp : float const?;
                                     xqp : int8 const?; xsp : float const?; n, d, ntok : int64) {}

[unsafe_deref, hot_path, from_template(src = "q8q8_batch_kernel_gen_template", Q8CELLBF16 = "q8q8_batch_cell_bf16_s16", Q8AMXCELL = "q8q8_batch_amx_cell_s16_gen", Q8CELL = "q8q8_batch_cell_s16_gen", Q8GEMV = "q8q8_gemv_s16_gen", Q8DOT = "dot_q8q8_f16s")]
def q8q8_batch_kernel_s16_gen(var yp : float?; wp : int8 const?; sp : uint16 const?;
                              xqp : int8 const?; xsp : float const?; n, d, ntok : int64) {}

// mm slot: the hand laneq dispatch shape with the group walk handed to the stamped rows core —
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
[unsafe_deref]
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

[unsafe_deref, from_template(src = "q8q8_kernel_gen_template", Q8GEMV = "q8q8_gemv_gen", Q8DOT = "dot_q8q8_idot4x4")]
def q8q8_kernel_gen(var yp : float?; wp : int8 const?; sp : float const?; xqp : int8 const?;
                    xsp : float const?; n, d : int64) {}

[unsafe_deref, from_template(src = "q8q8_group3_gen_template", Q8GEMV = "q8q8_gemv_gen", Q8DOT = "dot_q8q8_idot4x4")]
def q8q8_group3_gen(var y0p : float?; var y1p : float?; var y2p : float?; wp : int8 const?;
                    sp : float const?;
                    woff0, woff1, woff2 : int64; xqp : int8 const?; xsp : float const?; n, d0, d1, d2 : int64) {}

[unsafe_deref, from_template(src = "q8q8_groupn_gen_template", Q8GEMV = "q8q8_gemv_gen", Q8DOT = "dot_q8q8_idot4x4")]
def q8q8_groupn_gen(var yp : float?; wp : int8 const?; sp : float const?; offs : int64 const?;
                    nregions : int64; xqp : int8 const?; xsp : float const?; bp : float const?;
                    boffs : int64 const?; n, d : int64) {}

[unsafe_deref, from_template(src = "q8q8_kernel_gen_template", Q8GEMV = "q8q8_gemv_s16_gen", Q8DOT = "dot_q8q8_f16s")]
def q8q8_kernel_s16_gen(var yp : float?; wp : int8 const?; sp : uint16 const?; xqp : int8 const?;
                        xsp : float const?; n, d : int64) {}

[unsafe_deref, from_template(src = "q8q8_group3_gen_template", Q8GEMV = "q8q8_gemv_s16_gen", Q8DOT = "dot_q8q8_f16s")]
def q8q8_group3_s16_gen(var y0p : float?; var y1p : float?; var y2p : float?; wp : int8 const?;
                        sp : uint16 const?;
                        woff0, woff1, woff2 : int64; xqp : int8 const?; xsp : float const?; n, d0, d1, d2 : int64) {}

[unsafe_deref, from_template(src = "q8q8_groupn_gen_template", Q8GEMV = "q8q8_gemv_s16_gen", Q8DOT = "dot_q8q8_f16s")]
def q8q8_groupn_s16_gen(var yp : float?; wp : int8 const?; sp : uint16 const?;
                        offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?;
                        bp : float const?; boffs : int64 const?; n, d : int64) {}

// mm_mx4 slot: the mx4 twin of q8q8_kernel_gen — group chunks handed to the stamped mx4
// rows core, row tail (d % mr) row-major via dot_mx4q8 (tail planes stay row-major in the
// repack)
def mx4q8_kernel_gen(var yp : float?; wn : uint8 const?; we : uint8 const?; xqp : int8 const?;
                     xsp : float const?; n, d : int64) {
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
[unsafe_deref]
def mx4q8_groupn_gen(var yp : float?; wn : uint8 const?; we : uint8 const?; offs : int64 const?;
                     nregions : int64; xqp : int8 const?; xsp : float const?; bp : float const?;
                     boffs : int64 const?; n, d : int64) {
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
def mx4q8_batch_kernel_gen(var yp : float?; wn : uint8 const?; we : uint8 const?;
                           xqp : int8 const?; xsp : float const?; n, d, ntok : int64) {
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
[unsafe_deref]
def mx4q8_batch_groupn_gen(var yp : float?; wn : uint8 const?; we : uint8 const?;
                           offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?;
                           bp : float const?; boffs : int64 const?; n, d : int64) {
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

var private @scratch @exact_size g_walk_bsum : array<int>

//! the q8 walk's bias sums in the calling context's scratch: -128 times each 32-block's activation sum, `n / 32` a token; null where the stamped plane carries no bias
def q8q8_bias_sums(xqp : int8 const?; n, ntok, wbias : int64) : int const? {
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
