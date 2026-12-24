options gen2
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options _dasllama_internal = true

// THE DISK-ORDER ROW DOTS BESIDE OTHER FORMS OF THE SAME ROW - each shipped `dot_kq` against the form it replaced
// and the forms that lost to it, on one thread, over one row of N elements: Q4_K and Q5_K with a scale / min decode a sub-block
// ("subblock"; on Q4_K over signed nibbles, where the shipped dot takes unsigned ones on x86-64) and Q4_K with
// four-lane sums ("lanes"), NVFP4 with its codes looked up a byte at a time ("bytes") and with a scalar decode a
// sub-block's scale ("scalar"), and five grid formats with every load at a base and an index of its own
// ("indexed"). Every arm runs once a round in one process, reports its best round, and is held bit for bit to the
// shipped dot.
//
//   bin/daslang -jit modules/dasLLAMA/harness/kq_dot_race.das [-- <formats, comma-separated>]

require daslib/strings_boost
require daslib/f16_cvt
require daslib/math_bits
require dasllama/dasllama_kqformat
require dasllama/dasllama_gpu_math   // ue4m3_half_f32 - the scalar decode the NVFP4 arms take
require dasllama/dasllama_math_default
require ../tests/_kq_fixtures.das    // synth_kq_region, build_q8k_acts: the planes and activations the dot cells run on
require _race_fixture

let N = 4096l
let CALLS = 4000
let ROUNDS = 25
let WARMUP = 3

typedef RowDot = function<(kqrow, ksrow : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float>

struct Arm {
    fmt : KqFmt
    name : string
    dot : RowDot
}

//! Q4_K, a sub-block's scale and min decoded inside the dot loop
[unsafe_deref, hint(unsafe_range_check, noalias = kqrow, noalias = ksrow, noalias = xqp, noalias = xsp, noalias = xbsp)]
def private k4_subblock(kqrow, ksrow : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float {
    var acc = 0.0
    let nibble_mask = byte16(15)
    unsafe {
        for (sb in range64(n / 256l)) {
            let kqo = sb * K4_QSB
            let kso = sb * K4_SSB
            let dd = f16_to_f32(uint(ksrow[kso]) | (uint(ksrow[kso + 1l]) << 8u))
            let dm = f16_to_f32(uint(ksrow[kso + 2l]) | (uint(ksrow[kso + 3l]) << 8u))
            var isum = 0
            var bsum = 0
            for (js in range64(4l)) {   // 32 quant bytes: low nibbles = sub-block 2js, high = 2js+1
                let b0 = sb * 8l + 2l * js   // activation 32-block of the low-nibble sub-block
                let qv = reinterpret<byte16 const?>(kqrow + kqo + 32l * js)
                let av = reinterpret<byte16 const?>(xqp + b0 * 32l)
                let q0 = qv[0]
                let q1 = qv[1]
                let ilo = idot(q0 & nibble_mask, av[0]) + idot(q1 & nibble_mask, av[1])
                let ihi = idot((q0 >> 4) & nibble_mask, av[2]) + idot((q1 >> 4) & nibble_mask, av[3])
                let s0 = k4_sc_mn(ksrow + kso + 4l, 2l * js)
                let s1 = k4_sc_mn(ksrow + kso + 4l, 2l * js + 1l)
                isum += s0.x * ilo + s1.x * ihi
                bsum += s0.y * (xbsp[b0 * 2l] + xbsp[b0 * 2l + 1l])
                bsum += s1.y * (xbsp[b0 * 2l + 2l] + xbsp[b0 * 2l + 3l])
            }
            let d8 = xsp[sb]
            acc += float(isum) * (dd * d8)
            acc -= float(bsum) * (dm * d8)
        }
    }
    return acc
}

//! Q4_K, a sub-block's dot kept in four int lanes to the superblock's end
[unsafe_deref, hint(unsafe_range_check, noalias = kqrow, noalias = ksrow, noalias = xqp, noalias = xsp, noalias = xbsp)]
def private k4_lanes(kqrow, ksrow : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float {
    var acc = 0.0
    let nibble_mask = byte16(15)
    unsafe {
        for (sb in range64(n / 256l)) {
            let kso = sb * K4_SSB
            let dd = f16_to_f32(uint(ksrow[kso]) | (uint(ksrow[kso + 1l]) << 8u))
            let dm = f16_to_f32(uint(ksrow[kso + 2l]) | (uint(ksrow[kso + 3l]) << 8u))
            let words = k4_sc_mn_words(ksrow + kso + 4l)
            let qv = reinterpret<byte16 const?>(kqrow + sb * K4_QSB)
            let av = reinterpret<byte16 const?>(xqp + sb * KQ_SB_ELEMS)
            var isum = int4(0)
            var bsum = 0
            for (js in range64(4l)) {
                let q0 = qv[2l * js]
                let q1 = qv[2l * js + 1l]
                let ilo = idot4(idot4(q0 & nibble_mask, av[4l * js]), q1 & nibble_mask, av[4l * js + 1l])
                let ihi = idot4(idot4((q0 >> 4) & nibble_mask, av[4l * js + 2l]), (q1 >> 4) & nibble_mask, av[4l * js + 3l])
                let scs = uint(words.sc >> (uint64(js) * 16ul))
                isum += int4(int(scs & 0x3Fu)) * ilo + int4(int((scs >> 8u) & 0x3Fu)) * ihi
            }
            for (j in range64(8l)) {
                let at = sb * 16l + 2l * j
                bsum += int((words.mn >> (uint64(j) * 8ul)) & 0x3Ful) * (xbsp[at] + xbsp[at + 1l])
            }
            let d8 = xsp[sb]
            acc += float(isum.x + isum.y + isum.z + isum.w) * (dd * d8)
            acc -= float(bsum) * (dm * d8)
        }
    }
    return acc
}

//! Q5_K, a sub-block's scale and min decoded inside the dot loop
[unsafe_deref, hint(unsafe_range_check, noalias = kqrow, noalias = ksrow, noalias = xqp, noalias = xsp, noalias = xbsp)]
def private k5_subblock(kqrow, ksrow : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float {
    var acc = 0.0
    unsafe {
        for (sb in range64(n / 256l)) {
            let kqo = sb * K5_QSB
            let kso = sb * K5_SSB
            let dd = f16_to_f32(uint(ksrow[kso]) | (uint(ksrow[kso + 1l]) << 8u))
            let dm = f16_to_f32(uint(ksrow[kso + 2l]) | (uint(ksrow[kso + 3l]) << 8u))
            let qhb = kqo + K4_QSB   // 32 high-bit bytes; chunk js owns bits 2js (low nibbles) / 2js+1
            var isum = 0
            var bsum = 0
            for (js in range64(4l)) {
                let qb = kqo + 32l * js
                let b0 = sb * 8l + 2l * js
                let ab = b0 * 32l
                let sh = int(js) * 2
                var ilo = 0
                var ihi = 0
                for (l in range64(32l)) {
                    let q = int(kqrow[qb + l])
                    let h = int(kqrow[qhb + l]) >> sh
                    ilo += ((q & 15) | ((h & 1) << 4)) * int(xqp[ab + l])
                    ihi += ((q >> 4) | ((h & 2) << 3)) * int(xqp[ab + 32l + l])
                }
                let s0 = k4_sc_mn(ksrow + kso + 4l, 2l * js)
                let s1 = k4_sc_mn(ksrow + kso + 4l, 2l * js + 1l)
                isum += s0.x * ilo + s1.x * ihi
                bsum += s0.y * (xbsp[b0 * 2l] + xbsp[b0 * 2l + 1l])
                bsum += s1.y * (xbsp[b0 * 2l + 2l] + xbsp[b0 * 2l + 3l])
            }
            let d8 = xsp[sb]
            acc += float(isum) * (dd * d8)
            acc -= float(bsum) * (dm * d8)
        }
    }
    return acc
}

//! NVFP4, the codes looked up a byte at a time
[unsafe_deref, unused_argument(xbsp), hint(unsafe_range_check, noalias = kqrow, noalias = ksrow, noalias = xqp, noalias = xsp, noalias = xbsp)]
def private nv4_bytes(kqrow, ksrow : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float {
    let lut = mx4_lut()
    var acc = 0.0
    unsafe {
        for (sb in range64(n / 256l)) {
            let kqo = sb * NV4_QSB
            let kso = sb * NV4_SSB
            var facc = 0.0
            for (blk in range64(8l)) {
                let qb = kqo + 16l * blk
                let ab = (sb * 8l + blk) * 32l
                var ilo = 0
                var ihi = 0
                for (l in range64(16l)) {
                    let q = int(kqrow[qb + l])
                    ilo += int(lut[q & 15]) * int(xqp[ab + l])
                    ihi += int(lut[q >> 4]) * int(xqp[ab + 16l + l])
                }
                facc += float(ilo) * ue4m3_half_f32(uint(ksrow[kso + 2l * blk])) + float(ihi) * ue4m3_half_f32(uint(ksrow[kso + 2l * blk + 1l]))
            }
            acc += facc * xsp[sb]
        }
    }
    return acc
}

//! NVFP4, the codes by a byte shuffle and a scalar decode a sub-block's scale
[unsafe_deref, unused_argument(xbsp), hint(unsafe_range_check, noalias = kqrow, noalias = ksrow, noalias = xqp, noalias = xsp, noalias = xbsp)]
def private nv4_scalar(kqrow, ksrow : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float {
    let lut = mx4_lut()
    var acc = 0.0
    unsafe {
        let lutv = addr<byte16 const?>(lut[0])[0]
        for (sb in range64(n / 256l)) {
            let qv = reinterpret<ubyte16 const?>(kqrow + sb * NV4_QSB)
            let av = reinterpret<byte16 const?>(xqp + sb * KQ_SB_ELEMS)
            let scb = ksrow + sb * NV4_SSB
            var facc = 0.0
            for (blk in range64(8l)) {
                let nib = qv[blk]
                let ilo = idot(shuffle(lutv, nib), av[2l * blk])
                let ihi = idot(shuffle(lutv, nib >> 4), av[2l * blk + 1l])
                facc += float(ilo) * ue4m3_half_f32(uint(scb[2l * blk])) + float(ihi) * ue4m3_half_f32(uint(scb[2l * blk + 1l]))
            }
            acc += facc * xsp[sb]
        }
    }
    return acc
}

[unsafe_deref, unused_argument(xbsp), hint(unsafe_range_check, noalias = kqrow, noalias = ksrow, noalias = xqp, noalias = xsp, noalias = xbsp)]
def private iq3s_indexed(kqrow, ksrow : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float {
    var acc = 0.0
    let grid = iq3s_grid()
    unsafe {
        for (sb in range64(n / 256l)) {
            let kqo = sb * IQ3S_QSB
            let kso = sb * IQ3S_SSB
            let d = f16_to_f32(uint(ksrow[kso]) | (uint(ksrow[kso + 1l]) << 8u))
            var isum = 0
            for (blk in range64(8l)) {
                let qh = int(kqrow[kqo + IQ3S_QH + blk])
                let ab = (sb * 8l + blk) * 32l
                var ib = 0
                for (l in range64(4l)) {
                    let sgn = int(kqrow[kqo + IQ3S_SIGNS + blk * 4l + l])
                    let g1 = grid[int(kqrow[kqo + blk * 8l + 2l * l]) | ((qh << int(8l - 2l * l)) & 256)]
                    let g2 = grid[int(kqrow[kqo + blk * 8l + 2l * l + 1l]) | ((qh << int(7l - 2l * l)) & 256)]
                    ib += grid_octet_dot(g1, g2, sgn, xqp, ab + l * 8l)
                }
                isum += int(int8(ksrow[kso + 4l + blk])) * ib
            }
            acc += float(isum) * (d * xsp[sb])
        }
    }
    return acc
}

[unsafe_deref, unused_argument(xbsp), hint(unsafe_range_check, noalias = kqrow, noalias = ksrow, noalias = xqp, noalias = xsp, noalias = xbsp)]
def private iq2s_indexed(kqrow, ksrow : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float {
    var acc = 0.0
    let grid = iq2s_grid2()
    unsafe {
        for (sb in range64(n / 256l)) {
            let kqo = sb * IQ2S_QSB
            let kso = sb * IQ2S_SSB
            let d8 = f16_to_f32(uint(ksrow[kso]) | (uint(ksrow[kso + 1l]) << 8u))
            var isum = 0
            for (b in range64(8l)) {
                let qh = int(kqrow[kqo + IQ2S_QH + b])
                let ab = (sb * 8l + b) * 32l
                for (l in range64(4l)) {
                    let sgn = int(kqrow[kqo + IQ2S_SIGNS + b * 4l + l])
                    let idx = int(kqrow[kqo + b * 4l + l]) | ((qh << int(8l - 2l * l)) & 0x300)
                    let g1 = grid[idx * 2]
                    let g2 = grid[idx * 2 + 1]
                    let ig = grid_octet_dot(g1, g2, sgn, xqp, ab + l * 8l)
                    isum += int(ksrow[kso + 4l + 2l * b + l / 2l]) * ig
                }
            }
            acc += float(isum) * (d8 * xsp[sb])
        }
    }
    return acc
}

[unsafe_deref, unused_argument(xbsp), hint(unsafe_range_check, noalias = kqrow, noalias = ksrow, noalias = xqp, noalias = xsp, noalias = xbsp)]
def private iq2xs_indexed(kqrow, ksrow : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float {
    var acc = 0.0
    let grid = iq2xs_grid2()
    let ksg = ksigns_iq2xs()
    unsafe {
        for (sb in range64(n / 256l)) {
            let kqo = sb * IQ2XS_QSB
            let kso = sb * IQ2XS_SSB
            let d8 = f16_to_f32(uint(ksrow[kso]) | (uint(ksrow[kso + 1l]) << 8u))
            var isum = 0
            for (b in range64(8l)) {
                let ab = (sb * 8l + b) * 32l
                for (l in range64(4l)) {
                    let w16 = uint(kqrow[kqo + (b * 4l + l) * 2l]) | (uint(kqrow[kqo + (b * 4l + l) * 2l + 1l]) << 8u)
                    let sgn = int(ksg[int(w16 >> 9u)])
                    let idx = int(w16 & 511u)
                    let g1 = grid[idx * 2]
                    let g2 = grid[idx * 2 + 1]
                    let ig = grid_octet_dot(g1, g2, sgn, xqp, ab + l * 8l)
                    isum += int(ksrow[kso + 4l + 2l * b + l / 2l]) * ig
                }
            }
            acc += float(isum) * (d8 * xsp[sb])
        }
    }
    return acc
}

[unsafe_deref, unused_argument(xbsp), hint(unsafe_range_check, noalias = kqrow, noalias = ksrow, noalias = xqp, noalias = xsp, noalias = xbsp)]
def private iq2xxs_indexed(kqrow, ksrow : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float {
    var acc = 0.0
    let grid = iq2xxs_grid2()
    let signs = ksigns_iq2xs()
    unsafe {
        for (sb in range64(n / 256l)) {
            let kqo = sb * IQ2XXS_QSB
            let kso = sb * IQ2XXS_SSB
            let d8 = f16_to_f32(uint(ksrow[kso]) | (uint(ksrow[kso + 1l]) << 8u))
            var isum = 0
            for (blk in range64(8l)) {
                let aux = uint(kqrow[kqo + blk * 8l + 4l]) | (uint(kqrow[kqo + blk * 8l + 5l]) << 8u) | (uint(kqrow[kqo + blk * 8l + 6l]) << 16u) | (uint(kqrow[kqo + blk * 8l + 7l]) << 24u)
                let ab = (sb * 8l + blk) * 32l
                var ib = 0
                for (l in range64(4l)) {
                    let sgn = int(signs[int((aux >> uint(7l * l)) & 127u)])
                    let idx = int(kqrow[kqo + blk * 8l + l])
                    let g1 = grid[idx * 2]
                    let g2 = grid[idx * 2 + 1]
                    ib += grid_octet_dot(g1, g2, sgn, xqp, ab + l * 8l)
                }
                isum += int(ksrow[kso + 4l + blk]) * ib
            }
            acc += float(isum) * (d8 * xsp[sb])
        }
    }
    return acc
}

[unsafe_deref, unused_argument(xbsp), hint(unsafe_range_check, noalias = kqrow, noalias = ksrow, noalias = xqp, noalias = xsp, noalias = xbsp)]
def private iq3xxs_indexed(kqrow, ksrow : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float {
    var acc = 0.0
    let grid = iq3xxs_grid()
    let signs = ksigns_iq2xs()
    unsafe {
        for (sb in range64(n / 256l)) {
            let kqo = sb * IQ3XXS_QSB
            let kso = sb * IQ3XXS_SSB
            let d = f16_to_f32(uint(ksrow[kso]) | (uint(ksrow[kso + 1l]) << 8u))
            var isum = 0
            for (blk in range64(8l)) {
                let aux = uint(kqrow[kqo + IQ3XXS_AUX + blk * 4l]) | (uint(kqrow[kqo + IQ3XXS_AUX + blk * 4l + 1l]) << 8u) | (uint(kqrow[kqo + IQ3XXS_AUX + blk * 4l + 2l]) << 16u) | (uint(kqrow[kqo + IQ3XXS_AUX + blk * 4l + 3l]) << 24u)
                let ab = (sb * 8l + blk) * 32l
                var ib = 0
                for (l in range64(4l)) {
                    let sgn = int(signs[int((aux >> uint(7l * l)) & 127u)])
                    let g1 = grid[int(kqrow[kqo + blk * 8l + 2l * l])]
                    let g2 = grid[int(kqrow[kqo + blk * 8l + 2l * l + 1l])]
                    ib += grid_octet_dot(g1, g2, sgn, xqp, ab + l * 8l)
                }
                isum += int(int8(ksrow[kso + 4l + blk])) * ib
            }
            acc += float(isum) * (d * xsp[sb])
        }
    }
    return acc
}

def private k4_shipped(kqrow, ksrow : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float => dot_kq(kqrow, ksrow, xqp, xsp, xbsp, n, KqTag_k4())
def private k5_shipped(kqrow, ksrow : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float => dot_kq(kqrow, ksrow, xqp, xsp, xbsp, n, KqTag_k5())
def private nv4_shipped(kqrow, ksrow : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float => dot_kq(kqrow, ksrow, xqp, xsp, xbsp, n, KqTag_nv4())
def private iq3s_shipped(kqrow, ksrow : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float => dot_kq(kqrow, ksrow, xqp, xsp, xbsp, n, KqTag_iq3s())
def private iq2s_shipped(kqrow, ksrow : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float => dot_kq(kqrow, ksrow, xqp, xsp, xbsp, n, KqTag_iq2s())
def private iq2xs_shipped(kqrow, ksrow : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float => dot_kq(kqrow, ksrow, xqp, xsp, xbsp, n, KqTag_iq2xs())
def private iq2xxs_shipped(kqrow, ksrow : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float => dot_kq(kqrow, ksrow, xqp, xsp, xbsp, n, KqTag_iq2xxs())
def private iq3xxs_shipped(kqrow, ksrow : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64) : float => dot_kq(kqrow, ksrow, xqp, xsp, xbsp, n, KqTag_iq3xxs())

let FORMATS <- ["k4", "k5", "nv4", "iq3s", "iq2s", "iq2xs", "iq2xxs", "iq3xxs"]

def private arms_of(fmt : string) : array<Arm> {
    if (fmt == "k4") {
        return <- [Arm(fmt = KqFmt.k4, name = "shipped", dot = @@k4_shipped),
            Arm(fmt = KqFmt.k4, name = "subblock", dot = @@k4_subblock),
            Arm(fmt = KqFmt.k4, name = "lanes", dot = @@k4_lanes)]
    }
    if (fmt == "k5") {
        return <- [Arm(fmt = KqFmt.k5, name = "shipped", dot = @@k5_shipped),
            Arm(fmt = KqFmt.k5, name = "subblock", dot = @@k5_subblock)]
    }
    if (fmt == "nv4") {
        return <- [Arm(fmt = KqFmt.nv4, name = "shipped", dot = @@nv4_shipped),
            Arm(fmt = KqFmt.nv4, name = "bytes", dot = @@nv4_bytes),
            Arm(fmt = KqFmt.nv4, name = "scalar", dot = @@nv4_scalar)]
    }
    if (fmt == "iq3s") {
        return <- [Arm(fmt = KqFmt.iq3s, name = "shipped", dot = @@iq3s_shipped),
            Arm(fmt = KqFmt.iq3s, name = "indexed", dot = @@iq3s_indexed)]
    }
    if (fmt == "iq2s") {
        return <- [Arm(fmt = KqFmt.iq2s, name = "shipped", dot = @@iq2s_shipped),
            Arm(fmt = KqFmt.iq2s, name = "indexed", dot = @@iq2s_indexed)]
    }
    if (fmt == "iq2xs") {
        return <- [Arm(fmt = KqFmt.iq2xs, name = "shipped", dot = @@iq2xs_shipped),
            Arm(fmt = KqFmt.iq2xs, name = "indexed", dot = @@iq2xs_indexed)]
    }
    if (fmt == "iq2xxs") {
        return <- [Arm(fmt = KqFmt.iq2xxs, name = "shipped", dot = @@iq2xxs_shipped),
            Arm(fmt = KqFmt.iq2xxs, name = "indexed", dot = @@iq2xxs_indexed)]
    }
    if (fmt == "iq3xxs") {
        return <- [Arm(fmt = KqFmt.iq3xxs, name = "shipped", dot = @@iq3xxs_shipped),
            Arm(fmt = KqFmt.iq3xxs, name = "indexed", dot = @@iq3xxs_indexed)]
    }
    return <- array<Arm>()
}

//! one format's arms timed in turn; the rows reported, or -1 when an arm's dot is not the shipped one's bits
def private race(fmt : string) : int {
    let arms <- arms_of(fmt)
    var kq, ks : array<uint8>
    synth_kq_region(kq_schema_id(arms[0].fmt), kq, ks, 1l, N, 0x12345u, 0u)
    let x <- build_q8k_acts(1l, N, Wave(a = 1.7, fa = 0.23, b = 0.3, fb = 0.071))
    var got <- [for (_ in arms); 0.0]
    let times <- time_rounds(length(arms), ROUNDS, WARMUP) $(i : int) {
        unsafe {
            for (_ in range(CALLS)) {
                got[i] = invoke(arms[i].dot, addr(kq[0]), addr(ks[0]), addr(x.xq[0]), addr(x.xs[0]), addr(x.xbs[0]), N)
            }
        }
    }
    var bad = false
    for (arm, us, g in arms, times, got) {
        let same = float_bits_to_uint(g) == float_bits_to_uint(got[0])
        let ns = stats(us).best * 1000000.0 / float(CALLS)
        print("{fmt} {arm.name}: {ns} ns a row of {N}, {same ? "bit-exact" : "NOT bit-exact"} vs shipped\n")
        bad ||= !same
    }
    return bad ? -1 : length(arms)
}

[export]
def main() : int {
    if (!jit_enabled()) {
        print("kq_dot_race: run with -jit\n")
        return 1
    }
    let args <- get_command_line_arguments()
    let last = !empty(args) ? args[length(args) - 1] : ""
    let listed = FORMATS |> has_value(split(last, ",")[0]) ? last : ""
    var t : RaceTally
    for (fmt in FORMATS) {
        if (arm_wanted(listed, fmt)) {
            tally(t, race(fmt))
        }
    }
    return race_exit(t, "kq_dot_race")
}
