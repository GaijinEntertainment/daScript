options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_math_gen_kq_ref shared public
options _function_length = 0   // kernel stub bodies are the domain shape

require dasllama/dasllama_lint public
require dasllama/dasllama_math_default  // the row-major tail dots of the slot walks
require dasllama/dasllama_gpu_math      // ue4m3_half_f32 - the nv4 sub-block scale's one decode
require dasllama/dasllama_repack
require daslib/f16_cvt  // the kq reference bodies widen the f16 (s, o) scale pairs
require daslib/tune public  // PUBLIC so the auto-policy infer pass reaches app roots that require this module
require dasllama/dasllama_gemm_schema
require daslib/jobque_boost public
require dasllama/dasllama_math_gen_base

//! One row's dot off the grp<mr> K-quant planes, scalar — the kq stubs' reference body (runs
//! where no perm stamps) and the tests' repack oracle; bit-exact vs the portable disk
//! dots. Activations are Q8_K-form: xsp per-superblock scale, xbsp per-16 quant sums.
[unsafe_deref, arch(at = "../ARCHITECTURE_CPU_KERNELS.md#kq-subblock-planes")]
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

[unsafe_deref]
def kq_tile_ref(fmt : int; mr : int64; var yp : float?; kqg : uint8 const?; ksg : uint8 const?;
                xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) {
    unsafe {
        for (t in range64(4l)) {
            for (r in range64(mr)) {
                yp[(t0 + t) * d + g * mr + r] = kq_ref_row_dot(fmt, kqg, ksg, r, mr, xqp + (t0 + t) * n, xsp + (t0 + t) * (n / 256l), xbsp + (t0 + t) * (n / 16l), n)
            }
        }
    }
}

//! One row's dot off the grp<mr> q40 planes, scalar — the q40 stubs' reference body and the
//! tests' repack oracle (kq_grp_row_dot's q40 sibling; quant plane IS the k4 tiling, only the
//! scale plane differs). Same float fold order as the q40 dot_kq.
[unsafe_deref]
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
[unsafe_deref, unused_argument(xbsp)]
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
[unsafe_deref]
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
[unsafe_deref]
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
[unsafe_deref, unused_argument(xbsp)]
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
[unsafe_deref, hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def kq_gemv_ref(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?;
                xsp : float const?; xbsp : int const?; n, rb, re, mr, qsb, ssb : int64; f : auto(TT)) {
    let nsb = n / 256l
    unsafe {
        for (i in range64(rb, re)) {
            let g = i / mr
            yp[i] = grp_row_dot(kqp + g * mr * nsb * qsb, ksp + g * mr * nsb * ssb, i % mr, mr, xqp, xsp, xbsp, n, f)
        }
    }
}

//! One row's dot off the grp<mr> iq3xxs planes, scalar — the iq3xxs stubs' reference body and
//! the tile oracle. d_halved x (2ls + 1) per block, signs off the aux 7-bit ksigns indices,
//! no activation-sum term. Same integer regroup and float fold as the iq3xxs dot_kq.
[unsafe_deref, unused_argument(xbsp), hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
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

//! One row's dot off the grp<mr> iq4nl planes, scalar - q40's walk with the codebook and no
//! bsum term (the LUT values carry no offset). The iq4nl stubs' reference body and tile oracle.
[unsafe_deref, unused_argument(xbsp), hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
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

//! One row's dot off the grp<mr> k2 planes, scalar - the k2 stubs' reference body and the
//! repack oracle: the k4/k5 fold (per-16 nibble sc/min pairs, the min term through the
//! activation sums) over the in-place 2-bit lanes. Same float fold order as the k2 dot_kq.
def k2_grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float =>
    k2l_grp_row_dot(kqg, ksg, r, mr, xqp, xsp, xbsp, n, K2_SSB, KqTag_k2())

//! One row's dot off the grp<mr> tq2 planes, scalar - the tq2 stubs' reference and the repack oracle, in the tq2 dot_kq's float order
def tq2_grp_row_dot(kqg : uint8 const?; ksg : uint8 const?; r, mr : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float =>
    k2l_grp_row_dot(kqg, ksg, r, mr, xqp, xsp, xbsp, n, TQ2_SSB, KqTag_tq2())

//! The 2-bit lattice's grp<mr> row dot k2 and tq2 share, over the member's `k2l_grp_*` reads and `k2l_fold`.
[unsafe_deref]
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

//! One row's dot off the grp<mr> iq2s planes, scalar - the iq2s stubs' reference body and the
//! repack oracle: the 18-column layout's per-block grid gather + sign flip, per-16 strips
//! (1 + 2s) on the eighth-ed d, no activation-sum term. Same fold order as the iq2s dot_kq.
[unsafe_deref, unused_argument(xbsp)]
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

//! One row's dot off the grp<mr> iq2xs planes, scalar - the iq2xs stubs' reference body and
//! the repack oracle: per u16 qs word the 9-bit grid gather + ksigns sign flip, per-16 strips
//! (1 + 2s) on the eighth-ed d, no activation-sum term. Same fold order as the iq2xs dot_kq.
[unsafe_deref, unused_argument(xbsp)]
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

//! One row's dot off the grp<mr> iq2xxs planes, scalar - the iq2xxs stubs' reference body and
//! the repack oracle: column 2b carries block b's grid bytes, column 2b+1 its aux32 (ksigns +
//! per-32 scale, mirrored into the strip row). Same fold order as the iq2xxs dot_kq.
[unsafe_deref, unused_argument(xbsp)]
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

//! kq_grp_row_dot's twin over a BYTE-EXPANDED panel (unpack_kq_panel_grp's output) - bit-exact
//! against the packed-plane dot. fmt picks the scale form only: 5 = u8 sc/mn + d/dmin, 6 = signed
//! per-16 sub-scales + d, 33/34 = per-32 (1 + 2s) + d, 23 = per-16 UNSIGNED strips + d/8; no bsum for 33/34/23.
[unsafe_deref]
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

//! the panel's reference body, the row dequant scattered into the pair layout: no walk runs it - a bf16 stamp runs its panel template, and under any other stamp the tile form is 0 and the walk builds none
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
