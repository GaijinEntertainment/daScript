options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_math_gen_x16 shared public
options _function_length = 0   // kernel stub bodies are the domain shape

require dasllama/dasllama_lint public
require dasllama/dasllama_math
require dasllama/dasllama_math_default  // the row-major tail dots of the slot walks
require daslib/f16_cvt
require daslib/tune public  // [tune]/[tune_perm]/[tune_companion]; PUBLIC so the auto-policy infer pass reaches app roots that require this module
require dasllama/dasllama_tune_scope  // nolint:STYLE029,LINT019 — an ORDER dependency, not a symbol use: the dasllama [tune_scope] must be on the AST before this module's [tune] kernels pick their perms
require dasllama/dasllama_gemm_schema
require dasllama/dasllama_gemm_rows_x16  // nolint:STYLE030 — its `def template` bodies are named by this module's [tune] rows (`src=`), not by a symbol
require dasllama/dasllama_gemm_rows_rm  // nolint:STYLE030 — its `def template` bodies are named by this module's [tune] rows (`src=`), not by a symbol
require dasllama/dasllama_gemm_tile_sb  // nolint:STYLE030 — its `def template` bodies are named by this module's [tune] rows (`src=`), not by a symbol
require dasllama/dasllama_gemm_tile_amx
require dasllama/dasllama_convert  // widen_bf16 - the bf16w family's rounded activations widened for its tails
require daslib/jobque_boost public
require dasllama/dasllama_par
require dasllama/dasllama_math_gen_base

// The 16-bit kernels: the bf16-weight batch family, then the k4 / k5 / k6 / q8 rows kernels over
// 16-bit activation rows.

// ===== the bf16-weight batch family: a native bf16 plane (a tower's or the gemma-E projection's) against
// f32 activations, through the AMX bf16 tile - the activations rounded to bf16 first

//! the vector contract's reference values: no tile form, four tokens a call
def bf16w_tokstep_gen() : int => 4
def bf16w_tileform_gen() : int => 0
def bf16w_amx_cfg_gen() : void {}
[hint(cold)]
def bf16w_witness_gen() : bool => false

[tune_perm(mr = 16),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "bf16w_tokstep_gen", src = "amx_tokstep_template"),
 tune_companion(fn = "bf16w_tileform_gen", src = "sbg_tileform_template"),
 tune_companion(fn = "bf16w_amx_cfg_gen", src = "amx_cfg_template"),
 tune_companion(fn = "bf16w_witness_gen", src = "amx_witness_template"),
 tune(src = "bf16w_tile_template", fallback = "mr16"),
 hint(unsafe_range_check, noalias = yp, noalias = panel, noalias = xb),
 unused_argument(_sp, _xs, _xbs)]
def bf16w_tile_gen(var yp : float?; panel : uint8 const?; _sp : float const?; xb : int8 const?; _xs : float const?; _xbs : int const?; n, d, g, t0 : int64) : void {
    bf16_plain_tile(yp, panel, xb, n, d, g, t0)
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

//! the witness companions of the 16-bit rows families: true where the kernel stamped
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
[unsafe_deref]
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

[tune_perm(nt = 4, requires = "simd128|f16c,simd128|!avx2"), tune_perm(nt = 2, requires = "simd128|f16c,simd128|!avx2"),
 tune_companion(fn = "k4x16_witness_gen", src = "rm_witness_template"),
 tune(src = "k4x16_rows_template", fallback = "nt4"),
 hint(unsafe_range_check, noalias = yp, noalias = kqp, noalias = ksp, noalias = x16, noalias = xsp, noalias = xb16), unused_argument(_scratch)]
def k4x16_rows_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; x16 : int16 const?; xsp : float const?; xb16 : int16 const?; var _scratch : uint8?; n, d, ntok, rb, re : int64) : void {
    //! Rows [rb, re) of a disk-order Q4_K plane against `ntok` tokens of a 16-bit activation image (`x16` the Q8_K quants
    //! widened, `xb16` their 32-element sums, `xsp` the superblock scales): token t's row i lands at `yp[t * d + i]`, by
    //! `dot_kq`'s k4 arithmetic.
    k45x16_rows_ref(yp, kqp, ksp, x16, xsp, xb16, n, d, ntok, rb, re, K4_QSB, KqTag_k4())
}

//! `k4x16_rows_gen`'s Q5_K twin, by `dot_kq`'s k5 arithmetic: the same scale block, a five-bit quant
[tune_perm(nt = 4, requires = "simd128|f16c,simd128|!avx2"), tune_perm(nt = 2, requires = "simd128|f16c,simd128|!avx2"),
 tune_companion(fn = "k5x16_witness_gen", src = "rm_witness_template"),
 tune(src = "k5x16_rows_template", fallback = "nt4"),
 hint(unsafe_range_check, noalias = yp, noalias = kqp, noalias = ksp, noalias = x16, noalias = xsp, noalias = xb16), unused_argument(_scratch)]
def k5x16_rows_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; x16 : int16 const?; xsp : float const?; xb16 : int16 const?; var _scratch : uint8?; n, d, ntok, rb, re : int64) : void {
    k45x16_rows_ref(yp, kqp, ksp, x16, xsp, xb16, n, d, ntok, rb, re, K5_QSB, KqTag_k5())
}

[unsafe_deref, tune_perm(nt = 4, requires = "simd128|f16c,simd128|!avx2"), tune_perm(nt = 2, requires = "simd128|f16c,simd128|!avx2"),
 tune_companion(fn = "k6x16_witness_gen", src = "rm_witness_template"),
 tune(src = "k6x16_rows_template", fallback = "nt4"),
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
[unsafe_deref]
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
[unsafe_deref, hot_path, arch(at = "../ARCHITECTURE_CPU_KERNELS.md#x16-rows")]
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

//! `rows` where its kernel stamped, else null
def private kqx16_if_stamped(stamped : bool; rows : Kqx16RowsFn) : Kqx16RowsFn {
    let none : Kqx16RowsFn
    return stamped ? rows : none
}

//! the stamped 16-bit rows kernel of a format: null where the format has none or it did not stamp
def private kqx16_stamped(_f : KqTag_k4) : Kqx16RowsFn => kqx16_if_stamped(k4x16_witness_gen(), @@k4x16_rows_gen)

def private kqx16_stamped(_f : KqTag_k5) : Kqx16RowsFn => kqx16_if_stamped(k5x16_witness_gen(), @@k5x16_rows_gen)

def private kqx16_stamped(_f : KqTag_k6) : Kqx16RowsFn => kqx16_if_stamped(k6x16_witness_gen(), @@k6x16_rows_gen)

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
    //! the stamped tier's take on the disk-order kq GEMM (`set_kq_gemm_gen`): Q4_K, Q5_K and Q6_K through their
    //! stamped 16-bit rows kernels; false where the format has none or the row is not whole superblocks
    let rows = kqx16_stamped_of(fmt)
    if (rows == null || n % KQ_SB_ELEMS != 0l) return false
    kqx16_batch_with(rows, yp, kqp, ksp, xqp, xsp, xbsp, n, d, ntok)
    return true
}

//! the q8 rows reference over a 16-bit activation image: a 32-block's products summed into four lanes by weight
//! pair - lane l takes pairs l, l + 4, l + 8 and l + 12 - each lane scaled into its float lane, the four summed in order
[unsafe_deref]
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
[unsafe_deref, hint(unsafe_range_check, noalias = yp, noalias = wp, noalias = sp, noalias = x16, noalias = xsp)]
def q8x16_rows_s16_gen(var yp : float?; wp : int8 const?; sp : uint16 const?; x16 : int16 const?; xsp : float const?; n, d, ntok, rb, re : int64) : void {
    q8x16_rows_ref(yp, wp, sp, x16, xsp, n, d, ntok, rb, re)
}

[tune_perm(nt = 4, requires = "simd128|f16c,simd128|!avx2"),
 tune_companion(fn = "q8x16_rows_s16_gen", src = "q8x16_rows_template"),
 tune_companion(fn = "q8x16_witness_gen", src = "rm_witness_template"),
 tune(src = "q8x16_rows_template", fallback = "nt4"),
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

//! the stamped tier's take on the portable q8 batch GEMM (`set_q8_batch_gen`), either scale plane; false where
//! the kernel did not stamp or the row is not whole 32-blocks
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
