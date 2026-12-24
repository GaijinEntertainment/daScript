options gen2
options indenting = 4
options _comment_hygiene = true
options _dasllama_internal = true
options _cyclomatic_complexity = 0   // a block's dots are one body with an arm a format and a width
options _function_length = 0   // same

module dasllama_gemm_tile_sb shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_gemm_rows_rm
require dasllama/dasllama_gemm_rows_sb
require dasllama/dasllama_gemm_tile_grp
require dasllama/dasllama_gemm_tile_amx
require dasllama/dasllama_kqformat
require daslib/f16_cvt
require daslib/x64_avx
require math

//! whether `fmt` scales each sixteen of a block on its own
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private tsb_per16(fmt : auto(F)) : bool => (fmt == KqFmt.k6 || fmt == KqFmt.k3 || fmt == KqFmt.k2 || fmt == KqFmt.tq2
    || fmt == KqFmt.tq1)

//! whether `fmt` keeps its weights off a codebook grid: the tile reads them as the signed bytes its wrapper unpacks
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def tsb_grid_fmt(fmt : auto(F)) : bool => (fmt == KqFmt.iq3s || fmt == KqFmt.iq3xxs || fmt == KqFmt.iq2s || fmt == KqFmt.iq2xs
    || fmt == KqFmt.iq2xxs || fmt == KqFmt.iq1s || fmt == KqFmt.iq1m)

//! whether `fmt`'s weights are signed: a nibble through a sixteen-entry table, or a grid format's bytes
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def tsb_signed_fmt(fmt : auto(F)) : bool => (fmt == KqFmt.iq4xs || fmt == KqFmt.iq4nl || fmt == KqFmt.iq3s4 || fmt == KqFmt.nv4
    || tsb_grid_fmt(fmt))

//! whether a signed format scales each sixteen of a block on its own, by an unsigned byte
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private tsb_strip_fmt(fmt : auto(F)) : bool => fmt == KqFmt.iq2s || fmt == KqFmt.iq2xs || fmt == KqFmt.iq1s || fmt == KqFmt.iq1m

//! whether the tile of `fmt` reads a byte a weight, the panel its wrapper unpacks: Q5_K, Q6_K and the grid formats
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def tsb_tile_panel(fmt : auto(F)) : bool => fmt == KqFmt.k5 || fmt == KqFmt.k6 || tsb_grid_fmt(fmt)

//! the bytes a row keeps a superblock's quants in. `panel` is the byte a weight the tile's wrapper unpacks Q5_K,
//! Q6_K and the grid formats into.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def tsb_quant_bytes(fmt : auto(F); panel : bool) : int {
    if (panel) return 256
    if (fmt == KqFmt.k4) return int(K4_QSB)
    if (fmt == KqFmt.q40 || fmt == KqFmt.iq4nl) return int(Q40_QSB)
    if (fmt == KqFmt.iq4xs || fmt == KqFmt.iq3s4) return int(IQ4XS_QSB)
    if (fmt == KqFmt.nv4) return int(NV4_QSB)
    if (fmt == KqFmt.k3) return int(K3_QSB)
    if (fmt == KqFmt.tq1) return int(TQ1_QSB)
    if (fmt == KqFmt.k2) return int(K2_QSB)
    if (fmt == KqFmt.tq2) return int(TQ2_QSB)
    if (fmt == KqFmt.k5) return int(K5_QSB)
    if (fmt == KqFmt.k6) return int(K6_QSB)
    return kq_ladder_unnamed(fmt)
}

//! the bytes a row keeps a superblock's scales in; the 1-bit formats' are the IQ2_XS rows their unpack decodes to
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def tsb_scale_bytes(fmt : auto(F)) : int {
    if (fmt == KqFmt.k6) return int(K6_SSB)
    if (fmt == KqFmt.k3) return int(K3_SSB)
    if (fmt == KqFmt.q40 || fmt == KqFmt.iq4nl) return int(Q40_SSB)
    if (fmt == KqFmt.nv4) return int(NV4_SSB)
    if (fmt == KqFmt.tq2) return int(TQ2_SSB)
    if (fmt == KqFmt.tq1) return int(TQ1_SSB)
    if (fmt == KqFmt.k4) return int(K4_SSB)
    if (fmt == KqFmt.k5) return int(K5_SSB)
    if (fmt == KqFmt.k2) return int(K2_SSB)
    if (fmt == KqFmt.iq4xs) return int(IQ4XS_SSB)
    if (fmt == KqFmt.iq3s || fmt == KqFmt.iq3s4) return int(IQ3S_SSB)
    if (fmt == KqFmt.iq3xxs) return int(IQ3XXS_SSB)
    if (fmt == KqFmt.iq2s) return int(IQ2S_SSB)
    if (fmt == KqFmt.iq2xs || fmt == KqFmt.iq1s || fmt == KqFmt.iq1m) return int(IQ2XS_SSB)
    if (fmt == KqFmt.iq2xxs) return int(IQ2XXS_SSB)
    return kq_ladder_unnamed(fmt)
}

//! a byte a row at `p`, widened to the row's 32-bit lane
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def tsb_row_ints(p : auto(PT) const?; _i : type<auto(VI)>) : VI {
    unsafe {
        static_if (typeinfo sizeof(type<VI>) == 64) {
            return vint16(vload(p, type<ubyte16>))
        } static_elif (typeinfo sizeof(type<VI>) == 32) {
            return reinterpret<vint8>(vuint8(vload(p, type<ubyte8>)))
        } else {
            let word = reinterpret<byte16>(uint4(vload(p, type<uint>), 0u, 0u, 0u))
            return reinterpret<int4>(shuffle(word, ubyte16(0, 4, 4, 4, 1, 4, 4, 4, 2, 4, 4, 4, 3, 4, 4, 4)))
        }
    }
}

//! a signed byte a row at `p`, widened to the row's 32-bit lane; at 128 bits as a signed vector - taken unsigned with its
//! sign put back, the compiler spreads the bytes through a table and shifts each lane twice. Q6_K keeps the unsigned form:
//! under it, not this one, the compiler folds a block's two scale products into the sums and keeps the unpack masks.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def tsb_row_signed(p : auto(PT) const?; _i : type<auto(VI)>) : VI {
    unsafe {
        static_if (typeinfo sizeof(type<VI>) == 16) {
            return vint16(reinterpret<byte16>(uint4(vload(p, type<uint>), 0u, 0u, 0u))).lo.lo
        } else {
            return (tsb_row_ints(p, type<VI>) ^ VI(128)) - VI(128)
        }
    }
}

//! an f16 a row at `p`, widened
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def tsb_halves(p : auto(PT) const?; _f : type<auto(VF)>) : VF {
    var v : VF
    unsafe {
        for (i in range(typeinfo sizeof(type<VF>) / 4)) {
            v[i] = f16_to_f32(uint(vload(p + int64(2 * i), type<uint16>)))
        }
    }
    return v
}

//! where a 128-bit lane reads the bytes of its four rows, a byte over each row's four lanes, off row bytes repeated
//! in every lane: lane `lane` keeps rows 4 lane .. 4 lane + 3
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private tsb_row_picks(lane : auto(LT)) : ubyte16 {
    let a = 4 * lane
    return ubyte16(a, a, a, a, a + 1, a + 1, a + 1, a + 1, a + 2, a + 2, a + 2, a + 2, a + 3, a + 3, a + 3, a + 3)
}

//! a byte a row at `p`, in each of the row's four byte lanes: the bytes are repeated in every 128-bit lane, then one
//! shuffle spreads them
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private tsb_row_bytes(p : auto(PT) const?; _b : type<auto(VB)>; _u : type<auto(VU)>) : VU {
    unsafe {
        static_if (typeinfo sizeof(type<VB>) == 64) {
            let bytes = rm_lanes16(vload(p, type<byte16>), type<VB>)
            return VU(shuffle(bytes, ubyte64(ubyte32(tsb_row_picks(0), tsb_row_picks(1)), ubyte32(tsb_row_picks(2), tsb_row_picks(3)))))
        } static_elif (typeinfo sizeof(type<VB>) == 32) {
            let bytes = rm_lanes16(reinterpret<byte16>(uint4(vload(p, type<uint>), vload(p + 4l, type<uint>), 0u, 0u)), type<VB>)
            return VU(shuffle(bytes, ubyte32(tsb_row_picks(0), tsb_row_picks(1))))
        } else {
            return VU(shuffle(reinterpret<byte16>(uint4(vload(p, type<uint>), 0u, 0u, 0u)), tsb_row_picks(0)))
        }
    }
}

//! Q5_K's fifth bits of a dword group as 0x10 where set: a row keeps a byte a group at `p`, its low four bits the
//! low sixteen's weights and its high four the high sixteen's. At 128 bits a byte multiply brings each lane's bit
//! to the fifth place; wider, where there is none, a compare does.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private tsb_k5_bits(p : auto(PT) const?; half : int; _b : type<auto(VB)>; _u : type<auto(VU)>) : VU {
    static_if (typeinfo sizeof(type<VU>) == 16) {
        let bytes = tsb_row_bytes(p, type<VB>, type<VU>)
        return ((half == 0 ? bytes : (bytes >> 4)) * ubyte16(16, 8, 4, 2, 16, 8, 4, 2, 16, 8, 4, 2, 16, 8, 4, 2)) & VU(16)
    } else {
        let low = ubyte16(1, 2, 4, 8, 1, 2, 4, 8, 1, 2, 4, 8, 1, 2, 4, 8)
        let high = ubyte16(16, 32, 64, 128, 16, 32, 64, 128, 16, 32, 64, 128, 16, 32, 64, 128)
        let bit = grp_lanes16(half == 0 ? low : high, type<VU>)
        return cmp_eq(tsb_row_bytes(p, type<VB>, type<VU>) & bit, bit) & VU(16)
    }
}

//! every byte times nine: the bytes shifted three as 16-bit lanes with what crossed a byte masked off, plus the
//! byte - a shift and an add, where a byte multiply is neither
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private tsb_times9(q : auto(VU)) : VU {
    static_if (typeinfo sizeof(type<VU>) == 64) {
        return (unsafe(reinterpret<VU>(unsafe(reinterpret<ushort32>(q)) << 3)) & VU(248)) + q
    } static_elif (typeinfo sizeof(type<VU>) == 32) {
        return (unsafe(reinterpret<VU>(unsafe(reinterpret<ushort16>(q)) << 3)) & VU(248)) + q
    } else {
        return (unsafe(reinterpret<VU>(unsafe(reinterpret<ushort8>(q)) << 3)) & VU(248)) + q
    }
}

//! trit `n` of every byte, 0..2: the byte times three to the `n` wraps to eight bits, and three times that over 256 is
//! the trit. At 128 bits a byte multiply and a halving add of the product and its half; wider, with no byte multiply,
//! shifts and adds and two rounding averages of the product less one.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private tsb_trits(bytes : auto(VU); n : int) : VU {
    static_if (typeinfo sizeof(type<VU>) == 16) {
        var scaled = bytes
        if (n != 0) {
            scaled = bytes * VU(tq1_pow3(n))
        }
        let half = scaled >> 1
        return ((scaled & half) + ((scaled ^ half) >> 1)) >> 6
    } else {
        var q = bytes
        if (n % 2 == 1) {
            q = q + q + q
        }
        if (n >= 2) {
            q = tsb_times9(q)
        }
        if (n >= 4) {
            q = tsb_times9(q)
        }
        let scaled = sub_sat(q, VU(1))
        return avg(scaled, avg(scaled, VU(0))) >> 6
    }
}

//! the two-bit field at bit `shift` of every byte
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private tsb_crumbs(v : auto(VU); shift : int) : VU => (shift == 0 ? v : (v >> shift)) & VU(3)

//! the codes of dword group `j` of block `blk`, its low sixteen or its high (`half`), off a row group's quant plane
//! at `wb`: a vector is a dword a row. Q4_K and Q4_0 keep nibble pairs; Q5_K adds a fifth bit and Q6_K two bits off
//! planes of their own; Q3_K keeps two bits and a third; Q2_K and TQ2_0 two bits; TQ1_0 a trit of a byte.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def tsb_codes(wb : auto(WT) const?; blk, j, qd, mr, half : int; fmt : auto(F); panel : bool;
              _b : type<auto(VB)>; _u : type<auto(VU)>; _i : type<auto(VI)>) : VU {
    let vb = typeinfo sizeof(type<VU>)
    unsafe {
        if (fmt == KqFmt.k3) {
            let low = vload(wb + int64((blk * 2 + half) * 4 * mr + qd * vb), type<VU>)
            let third = vload(wb + int64((64 + blk * 4) * mr + qd * vb), type<VU>)
            return tsb_crumbs(low, 2 * j) | (((third >> (4 * half + j)) & VU(1)) << 2)
        } elif (fmt == KqFmt.tq1) {
            let at = tq1_dword_trit(blk * 8 + 4 * half + j)
            return tsb_trits(vload(wb + int64(at.x * 4 * mr + qd * vb), type<VU>), at.y)
        } elif (fmt == KqFmt.k2 || fmt == KqFmt.tq2) {
            let column = (blk / 4) * 8 + 4 * half + j
            return tsb_crumbs(vload(wb + int64(column * 4 * mr + qd * vb), type<VU>), (blk % 4) * 2)
        }
        let at = int64((blk * 16 + j * 4) * mr + qd * vb)
        if (panel) return vload(wb + at + int64(half * 128 * mr), type<VU>)
        let pair = vload(wb + at, type<VU>)
        var code = half == 0 ? (pair & VU(15)) : (pair >> 4)
        if (fmt == KqFmt.k5) {
            code |= tsb_k5_bits(wb + int64(128 * mr + (blk * 4 + j) * mr + qd * (vb / 4)), half, type<VB>, type<VU>)
        } elif (fmt == KqFmt.k6) {
            let high = vload(wb + int64(128 * mr + (blk * 2 + half) * 4 * mr + qd * vb), type<VU>)
            code |= tsb_crumbs(high, 2 * j) << 4
        }
        return code
    }
}

//! block `blk`'s sub-scale of row vector `qd`, a row a 32-bit lane, off a superblock's scale rows at `sb`: the low
//! sixteen's or the high's (`half`), or where `minimum` that sixteen's minimum. Q6_K and Q3_K keep a signed byte a
//! sixteen; Q2_K a nibble pair a sixteen; Q4_K and Q5_K a byte a block of each; TQ2_0 and TQ1_0 the constant one.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def tsb_sub_scale(sb : auto(ST) const?; blk, qd, mr, half : int; minimum : bool; fmt : auto(F); _i : type<auto(VI)>) : VI {
    let rows = typeinfo sizeof(type<VI>) / 4
    unsafe {
        if (fmt == KqFmt.k6) {
            return (tsb_row_ints(sb + int64((2 * blk + half) * mr + qd * rows), type<VI>) ^ VI(128)) - VI(128)
        } elif (fmt == KqFmt.k3) {
            return tsb_row_signed(sb + int64((2 * blk + half) * mr + qd * rows), type<VI>)
        } elif (fmt == KqFmt.k2) {
            let pair = tsb_row_ints(sb + int64((2 * blk + half) * mr + qd * rows), type<VI>)
            return minimum ? (pair >> 4) : (pair & VI(15))
        } elif (fmt == KqFmt.k4 || fmt == KqFmt.k5) {
            return tsb_row_ints(sb + int64(((minimum ? 12 : 4) + blk) * mr + qd * rows), type<VI>)
        }
        return VI(minimum ? TQ2_ZERO : 1)
    }
}

//! a sub-scale a row as the row's two 16-bit lanes, for the word-pair multiply-add
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private tsb_word_pairs(s : auto(VI)) : short16 => unsafe(reinterpret<short16>((s & VI(65535)) | (s << 16)))

//! block `blk`'s dots on the 256-bit byte-pair multiply-add. The pair sums ride 16-bit chains, a sixteen a chain -
//! Q6_K's cut in two, the most its codes leave room for - and the word-pair multiply-add widens and scales them in
//! one step into `dot_sum`. Q4_0 has no sub-scale: its block's dot goes to `plain`.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = wb, noalias = sb, noalias = x)]
def private tsb_pair_dots(var dot_sum : auto(VI)[]; var plain : VI[]; wb : auto(WT) const?; sb : auto(ST) const?; x : int8 const?;
                          n, sbi : int64; blk, nt, mr : int; fmt : auto(F); panel : bool) {
    let rq = mr / 8
    unsafe {
        var low_pairs, high_pairs : short16[8]
        for [unroll_full] (j in range(4)) {
            for (qd in range(rq)) {
                let wlo = tsb_codes(wb, blk, j, qd, mr, 0, fmt, panel, type<byte32>, type<ubyte32>, type<vint8>)
                let whi = tsb_codes(wb, blk, j, qd, mr, 1, fmt, panel, type<byte32>, type<ubyte32>, type<vint8>)
                for (t in range(nt)) {
                    let xt = x + int64(t) * n + sbi * 256l + int64(blk * 32 + j * 4)
                    low_pairs[t * rq + qd] += maddubs(wlo, reinterpret<byte32>(vint8(vload(xt, type<int>))))
                    high_pairs[t * rq + qd] += maddubs(whi, reinterpret<byte32>(vint8(vload(xt + 16l, type<int>))))
                }
            }
            if (j == 3 || (j == 1 && fmt == KqFmt.k6)) {
                for (t in range(nt)) {
                    for (qd in range(rq)) {
                        let at = t * rq + qd
                        if (fmt == KqFmt.q40) {
                            plain[at] = idot2(low_pairs[at] + high_pairs[at], short16(1))
                        } else {
                            dot_sum[at] += (idot2(low_pairs[at], tsb_word_pairs(tsb_sub_scale(sb, blk, qd, mr, 0, false, fmt, type<vint8>)))
                                + idot2(high_pairs[at], tsb_word_pairs(tsb_sub_scale(sb, blk, qd, mr, 1, false, fmt, type<vint8>))))
                        }
                        low_pairs[at] = short16(0)
                        high_pairs[at] = short16(0)
                    }
                }
            }
        }
    }
}

//! block `blk`'s dots by the one dot: the low sixteen's into `low` and the high sixteen's into `high`, a vector a
//! token and row vector. At 128 bits a block under one scale keeps both in `low`: there a group of eight rows is
//! two vectors a token, and two sums each leave the registers short.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = wb, noalias = x)]
def private tsb_plain_dots(var low : auto(VI)[]; var high : VI[]; wb : auto(WT) const?; x : int8 const?; n, sbi : int64; blk, nt, mr : int;
                           fmt : auto(F); panel : bool; _b : type<auto(VB)>; _u : type<auto(VU)>) {
    let rq = mr * 4 / typeinfo sizeof(type<VB>)
    let one_sum = typeinfo sizeof(type<VB>) == 16 && (!tsb_per16(fmt) || fmt == KqFmt.tq1 || fmt == KqFmt.tq2)
    unsafe {
        var first, second : int4[4]
        static_if (typeinfo sizeof(type<VB>) == 16) {
            for (t in range(nt)) {
                first[t] = vload(x + int64(t) * n + sbi * 256l + int64(blk * 32), type<int4>)
                second[t] = vload(x + int64(t) * n + sbi * 256l + int64(blk * 32 + 16), type<int4>)
            }
        }
        for [unroll_full] (j in range(4)) {
            for (qd in range(rq)) {
                let wlo = tsb_codes(wb, blk, j, qd, mr, 0, fmt, panel, type<VB>, type<VU>, type<VI>)
                let whi = tsb_codes(wb, blk, j, qd, mr, 1, fmt, panel, type<VB>, type<VU>, type<VI>)
                for (t in range(nt)) {
                    let xt = x + int64(t) * n + sbi * 256l + int64(blk * 32)
                    let at = t * rq + qd
                    low[at] = rm_dot(low[at], VB(wlo), grp_x_dword(first[t], xt, j, type<VB>, type<VI>), type<VU>, false, false)
                    if (one_sum) {
                        low[at] = rm_dot(low[at], VB(whi), grp_x_dword(second[t], xt + 16l, j, type<VB>, type<VI>), type<VU>, false, false)
                    } else {
                        high[at] = rm_dot(high[at], VB(whi), grp_x_dword(second[t], xt + 16l, j, type<VB>, type<VI>), type<VU>, false, false)
                    }
                }
            }
        }
    }
}

//! one quant column of a TQ1_0 superblock against `nt` tokens: trit `k` of its bytes is weight dword `first + k step`,
//! `trits` of them. The dots alternate two sums a token; on the byte-pair multiply-add a column's pair sums ride one
//! 16-bit chain a token - five trits leave it room - and widen once.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = wb, noalias = x)]
def private tsb_tq1_column(var even : auto(VI)[]; var odd : VI[]; wb : auto(WT) const?; x : int8 const?; n, sbi : int64;
                           column, first, step, trits, nt, mr : int; _b : type<auto(VB)>; _u : type<auto(VU)>; maddubs_form : bool) {
    let vb = typeinfo sizeof(type<VU>)
    let rq = mr * 4 / vb
    unsafe {
        for (qd in range(rq)) {
            let bytes = vload(wb + int64(column * 4 * mr + qd * vb), type<VU>)
            static_if (typeinfo sizeof(type<VU>) == 32) {
                if (maddubs_form) {
                    var pairs : short16[4]
                    for [unroll_full] (k in range(trits)) {
                        let weights = tsb_trits(bytes, k)
                        for (t in range(nt)) {
                            let xt = vload(x + int64(t) * n + sbi * 256l + int64((first + k * step) * 4), type<int>)
                            pairs[t] += maddubs(weights, reinterpret<byte32>(vint8(xt)))
                        }
                    }
                    for (t in range(nt)) {
                        even[t * rq + qd] += idot2(pairs[t], short16(1))
                    }
                    continue
                }
            }
            for [unroll_full] (k in range(trits)) {
                let weights = VB(tsb_trits(bytes, k))
                for (t in range(nt)) {
                    let xt = reinterpret<VB>(VI(vload(x + int64(t) * n + sbi * 256l + int64((first + k * step) * 4), type<int>)))
                    let at = t * rq + qd
                    if (k % 2 == 0) {
                        even[at] = rm_dot(even[at], weights, xt, type<VU>, false, maddubs_form)
                    } else {
                        odd[at] = rm_dot(odd[at], weights, xt, type<VU>, false, maddubs_form)
                    }
                }
            }
        }
    }
}

//! a TQ1_0 superblock against `nt` tokens into `dot_sum`, a quant column at a time (five trits a byte over twelve
//! columns, four over the thirteenth), so a column loads once and meets every token. Walked block by block, the
//! compiler orders the superblock a token at a time and keeps every weight vector on the stack.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = wb, noalias = x)]
def private tsb_tq1_dots(var dot_sum : auto(VI)[]; wb : auto(WT) const?; x : int8 const?; n, sbi : int64; nt, mr : int;
                         _b : type<auto(VB)>; _u : type<auto(VU)>; maddubs_form : bool) {
    var even, odd : VI[8]
    for [dont_unroll] (column in range(TQ1_HEAD_COLS)) {
        tsb_tq1_column(even, odd, wb, x, n, sbi, column, column, TQ1_HEAD_COLS, 5, nt, mr, type<VB>, type<VU>, maddubs_form)
    }
    for [dont_unroll] (column in range(TQ1_MID_COLS)) {
        tsb_tq1_column(even, odd, wb, x, n, sbi, TQ1_HEAD_COLS + column, TQ1_HEAD_DWORDS + column, TQ1_MID_COLS, 5, nt, mr, type<VB>, type<VU>, maddubs_form)
    }
    tsb_tq1_column(even, odd, wb, x, n, sbi, TQ1_QH_COL, TQ1_QS_DWORDS, 1, 4, nt, mr, type<VB>, type<VU>, maddubs_form)
    for (at in range(nt * (mr * 4 / typeinfo sizeof(type<VU>)))) {
        dot_sum[at] += even[at] + odd[at]
    }
}

//! block `blk` against `nt` tokens: dots under the sub-scales into `dot_sum`, the minimum or code offset off the sixteens'
//! sums into `min_sum`, or Q4_0's level under its block scale into `block_sum`. Q2_K widens its nibble pair once: a nibble at
//! a time widens twice. At 128 bits a one-scale block takes its sixteens' sum from `pairs`: added here, it crosses from a general register.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = wb, noalias = sb, noalias = x, noalias = xbs, noalias = pairs)]
def private tsb_block_dots(var dot_sum : auto(VI)[]; var min_sum : VI[]; var block_sum : auto(VF)[]; wb : auto(WT) const?; sb : auto(ST) const?; x : int8 const?; xbs : int const?;
                           pairs : int const?; n, sbi : int64; blk, nt, mr : int; fmt : auto(F); panel : bool; _b : type<auto(VB)>; _u : type<auto(VU)>; maddubs_form : bool) {
    let rows = typeinfo sizeof(type<VI>) / 4
    let rq = mr / rows
    let paired = typeinfo sizeof(type<VB>) == 32 && maddubs_form
    unsafe {
        var low, high : VI[8]
        static_if (typeinfo sizeof(type<VB>) == 32) {
            if (maddubs_form) {
                tsb_pair_dots(dot_sum, low, wb, sb, x, n, sbi, blk, nt, mr, fmt, panel)
            } else {
                tsb_plain_dots(low, high, wb, x, n, sbi, blk, nt, mr, fmt, panel, type<VB>, type<VU>)
            }
        } else {
            tsb_plain_dots(low, high, wb, x, n, sbi, blk, nt, mr, fmt, panel, type<VB>, type<VU>)
        }
        for (t in range(nt)) {
            let sums = xbs + int64(t) * (n / 16l) + sbi * 16l + int64(2 * blk)
            for (qd in range(rq)) {
                let at = t * rq + qd
                if (fmt == KqFmt.q40) {
                    let level = low[at] + high[at] - VI(8 * (sums[0] + sums[1]))
                    block_sum[at] = mad(VF(level), tsb_halves(sb + int64(2 * blk * mr + 2 * qd * rows), type<VF>), block_sum[at])
                } elif (fmt == KqFmt.k2 && !paired) {
                    let first = tsb_row_ints(sb + int64(2 * blk * mr + qd * rows), type<VI>)
                    let second = tsb_row_ints(sb + int64((2 * blk + 1) * mr + qd * rows), type<VI>)
                    dot_sum[at] += (first & VI(15)) * low[at] + (second & VI(15)) * high[at]
                    min_sum[at] += (first >> 4) * VI(sums[0]) + (second >> 4) * VI(sums[1])
                } elif (tsb_per16(fmt)) {
                    if (!paired) {
                        dot_sum[at] += (tsb_sub_scale(sb, blk, qd, mr, 0, false, fmt, type<VI>) * low[at]
                            + tsb_sub_scale(sb, blk, qd, mr, 1, false, fmt, type<VI>) * high[at])
                    }
                    if (fmt != KqFmt.tq1) {
                        let minimum = fmt != KqFmt.k6 && fmt != KqFmt.k3
                        min_sum[at] += (tsb_sub_scale(sb, blk, qd, mr, 0, minimum, fmt, type<VI>) * VI(sums[0])
                            + tsb_sub_scale(sb, blk, qd, mr, 1, minimum, fmt, type<VI>) * VI(sums[1]))
                    }
                } else {
                    if (!paired) {
                        dot_sum[at] += tsb_sub_scale(sb, blk, qd, mr, 0, false, fmt, type<VI>) * (low[at] + high[at])
                    }
                    static_if (typeinfo sizeof(type<VB>) == 16) {
                        min_sum[at] += tsb_sub_scale(sb, blk, qd, mr, 0, true, fmt, type<VI>) * VI(pairs[t * 8 + blk])
                    } else {
                        min_sum[at] += tsb_sub_scale(sb, blk, qd, mr, 0, true, fmt, type<VI>) * VI(sums[0] + sums[1])
                    }
                }
            }
        }
    }
}

//! a 16-bit word a row at `p`, widened to the row's 32-bit lane
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def tsb_row_words(p : auto(PT) const?; _i : type<auto(VI)>) : VI {
    var v : VI
    unsafe {
        for (i in range(typeinfo sizeof(type<VI>) / 4)) {
            v[i] = int(vload(p + int64(2 * i), type<uint16>))
        }
    }
    return v
}

//! a nibble's weight off the format's sixteen-entry table: IQ4_NL's and IQ4_XS's codebook, the odd values of IQ3_S's
//! served form, or NVFP4's doubled levels
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def tsb_table(c : auto(VU); fmt : auto(F); _b : type<auto(VB)>) : VB => shuffle(rm_lanes16(rm_levels16(fmt), type<VB>), c)

//! block `blk`'s dots of row vector `qd` under its sub-scales: an unsigned byte a sixteen where the format scales
//! each sixteen on its own, else a signed byte a block. `sb` is the superblock's scale rows.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private tsb_block_sum(sb : auto(ST) const?; blk, qd, mr : int; low, high : auto(VI); fmt : auto(F)) : VI {
    let rows = typeinfo sizeof(type<VI>) / 4
    unsafe {
        if (tsb_strip_fmt(fmt)) {
            return (tsb_row_ints(sb + int64((4 + 2 * blk) * mr + qd * rows), type<VI>) * low
                + tsb_row_ints(sb + int64((5 + 2 * blk) * mr + qd * rows), type<VI>) * high)
        }
        return tsb_row_signed(sb + int64((4 + blk) * mr + qd * rows), type<VI>) * (low + high)
    }
}

//! block `blk` of a signed format's superblock against `nt` tokens: IQ4_NL folds into `f`, NVFP4 each sixteen under its own
//! scale into `strip_sum`, the rest under a sub-scale into `dot_sum`. One sum a token and row vector, but two for the 256-bit
//! one dot over one row vector: four chains of eight lag two dots a cycle (the byte-pair form's one-cycle add needs no split).
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = wb, noalias = sb, noalias = x, noalias = xs)]
def private tsb_signed_dots(var f : auto(VF)[]; var dot_sum : auto(VI)[]; var strip_sum : VF[]; wb : auto(WT) const?; sb : auto(ST) const?;
                            x : int8 const?; xs : float const?; n, nsb, sbi : int64; blk, nt, mr : int; fmt : auto(F); panel : bool;
                            _b : type<auto(VB)>; _u : type<auto(VU)>; maddubs_form : bool) {
    let rows = typeinfo sizeof(type<VI>) / 4
    let rq = mr / rows
    let vb = typeinfo sizeof(type<VB>)
    let one_sum = (maddubs_form || typeinfo sizeof(type<VB>) != 32 || rq > 1) && !tsb_strip_fmt(fmt) && fmt != KqFmt.nv4
    unsafe {
        var low, high : VI[8]
        var first, second : int4[4]
        static_if (typeinfo sizeof(type<VB>) == 16) {
            for (t in range(nt)) {
                first[t] = vload(x + int64(t) * n + sbi * 256l + int64(blk * 32), type<int4>)
                second[t] = vload(x + int64(t) * n + sbi * 256l + int64(blk * 32 + 16), type<int4>)
            }
        }
        for [unroll_full] (j in range(4)) {
            for (qd in range(rq)) {
                let at = int64((blk * 16 + j * 4) * mr + qd * vb)
                var wlo, whi : VB
                if (panel) {
                    wlo = vload(wb + at, type<VB>)
                    whi = vload(wb + at + int64(128 * mr), type<VB>)
                } else {
                    let pair = vload(wb + at, type<VU>)
                    wlo = tsb_table(pair & VU(15), fmt, type<VB>)
                    whi = tsb_table(pair >> 4, fmt, type<VB>)
                }
                for (t in range(nt)) {
                    let xt = x + int64(t) * n + sbi * 256l + int64(blk * 32)
                    let k = t * rq + qd
                    low[k] = rm_dot(low[k], wlo, grp_x_dword(first[t], xt, j, type<VB>, type<VI>), type<VU>, true, maddubs_form)
                    if (one_sum) {
                        low[k] = rm_dot(low[k], whi, grp_x_dword(second[t], xt + 16l, j, type<VB>, type<VI>), type<VU>, true, maddubs_form)
                    } else {
                        high[k] = rm_dot(high[k], whi, grp_x_dword(second[t], xt + 16l, j, type<VB>, type<VI>), type<VU>, true, maddubs_form)
                    }
                }
            }
        }
        for (qd in range(rq)) {
            for (t in range(nt)) {
                let k = t * rq + qd
                if (fmt == KqFmt.iq4nl) {
                    let d = tsb_halves(sb + int64(2 * blk * mr + 2 * qd * rows), type<VF>)
                    f[k] = mad(VF(low[k] + high[k]), d * VF(xs[int64(t) * nsb + sbi]), f[k])
                } elif (fmt == KqFmt.nv4) {
                    let pairs = tsb_row_words(sb + int64(2 * blk * mr + 2 * qd * rows), type<VI>)
                    strip_sum[k] = mad(VF(low[k]), sb_ue4m3_halves(pairs & VI(255), type<VF>), strip_sum[k])
                    strip_sum[k] = mad(VF(high[k]), sb_ue4m3_halves(pairs >> 8, type<VF>), strip_sum[k])
                } else {
                    dot_sum[k] += tsb_block_sum(sb, blk, qd, mr, low[k], high[k], fmt)
                }
            }
        }
    }
}

//! superblock `sbi` of a signed format's row group against `nt` tokens, folded into `f`: the blocks, then the
//! superblock's fold under its scale and the token's - a 1-bit format's scale an eighth of its f16. At 128 bits
//! the blocks run unrolled against several tokens and stay a loop against one; wider, the other way round.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = wg, noalias = sg, noalias = x, noalias = xs)]
def private tsb_signed_block(var f : auto(VF)[]; wg : auto(WT) const?; sg : auto(ST) const?; x : int8 const?; xs : float const?;
                             n, nsb, sbi : int64; nt, mr : int; fmt : auto(F); panel : bool;
                             _b : type<auto(VB)>; _u : type<auto(VU)>; _i : type<auto(VI)>; maddubs_form : bool) {
    let rows = typeinfo sizeof(type<VI>) / 4
    let rq = mr / rows
    unsafe {
        let wb = wg + sbi * int64(mr * tsb_quant_bytes(fmt, panel))
        let sb = sg + sbi * int64(mr * tsb_scale_bytes(fmt))
        var dot_sum : VI[8]
        var strip_sum : VF[8]
        if ((nt == 1 && typeinfo sizeof(type<VB>) != 16) || (maddubs_form && fmt == KqFmt.iq4nl) || (nt != 1 && typeinfo sizeof(type<VB>) == 16)) {
            for [unroll_full] (blk in range(8)) {
                tsb_signed_dots(f, dot_sum, strip_sum, wb, sb, x, xs, n, nsb, sbi, blk, nt, mr, fmt, panel, type<VB>, type<VU>, maddubs_form)
            }
        } else {
            for [dont_unroll] (blk in range(8)) {
                tsb_signed_dots(f, dot_sum, strip_sum, wb, sb, x, xs, n, nsb, sbi, blk, nt, mr, fmt, panel, type<VB>, type<VU>, maddubs_form)
            }
        }
        for (t in range(nt)) {
            let xscale = VF(xs[int64(t) * nsb + sbi])
            for (qd in range(rq)) {
                let k = t * rq + qd
                if (fmt == KqFmt.nv4) {
                    f[k] = mad(strip_sum[k], xscale, f[k])
                } elif (fmt != KqFmt.iq4nl) {
                    var d = tsb_halves(sb + int64(2 * qd * rows), type<VF>)
                    if (fmt == KqFmt.iq1s || fmt == KqFmt.iq1m) {
                        d = d * VF(IQ1_DELTA)
                    }
                    f[k] = mad(VF(dot_sum[k]), d * xscale, f[k])
                }
            }
        }
    }
}

//! superblock `sbi` of a row group against `nt` tokens into `f` (a vector a token and row vector): a code vector unpacked
//! once meets every token; the dots sum as integers under the sub-scales, the code offset and minimum come off via `xbs`,
//! and the superblock folds once under its scale and the token's - Q4_0 a block at a time under the block's.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = wg, noalias = sg, noalias = x, noalias = xs, noalias = xbs), arch(at = "../ARCHITECTURE_CPU_KERNELS_TEMPLATES.md#tsb-block-unroll")]
def private tsb_block(var f : auto(VF)[]; wg : auto(WT) const?; sg : auto(ST) const?; x : int8 const?; xs : float const?; xbs : int const?;
                      n, nsb, sbi : int64; nt, mr : int; fmt : auto(F); panel : bool;
                      _b : type<auto(VB)>; _u : type<auto(VU)>; _i : type<auto(VI)>; maddubs_form : bool) {
    let rows = typeinfo sizeof(type<VI>) / 4
    let rq = mr / rows
    let q40 = fmt == KqFmt.q40
    let own_term = fmt == KqFmt.k6 || fmt == KqFmt.k3 || fmt == KqFmt.tq2 || fmt == KqFmt.tq1
    if (tsb_signed_fmt(fmt)) {
        tsb_signed_block(f, wg, sg, x, xs, n, nsb, sbi, nt, mr, fmt, panel, type<VB>, type<VU>, type<VI>, maddubs_form)
        return
    }
    unsafe {
        let wb = wg + sbi * int64(mr * tsb_quant_bytes(fmt, panel))
        let sb = sg + sbi * int64(mr * tsb_scale_bytes(fmt))
        var dot_sum, min_sum : VI[8]
        var block_sum : VF[8]
        var pair_sums : int[32]
        static_if (typeinfo sizeof(type<VB>) == 16) {
            if (!q40 && !tsb_per16(fmt)) {
                for (t in range(nt)) {
                    let sums = xbs + int64(t) * (n / 16l) + sbi * 16l
                    for [unroll_full] (half in range(2)) {
                        let first = vload(sums + int64(8 * half), type<int4>)
                        let second = vload(sums + int64(8 * half + 4), type<int4>)
                        vstore(addr(pair_sums[t * 8 + 4 * half]), int4(first.x, first.z, second.x, second.z) + int4(first.y, first.w, second.y, second.w))
                    }
                }
            }
        }
        let pairs = addr(pair_sums[0])
        if (fmt == KqFmt.tq1 && nt != 1 && typeinfo sizeof(type<VB>) != 16) {
            tsb_tq1_dots(dot_sum, wb, x, n, sbi, nt, mr, type<VB>, type<VU>, maddubs_form)
        } elif ((nt == 1 && !maddubs_form) || fmt == KqFmt.k2 || fmt == KqFmt.tq2 || fmt == KqFmt.tq1 || (typeinfo sizeof(type<VB>) == 16 && !q40 && !tsb_per16(fmt))) {
            for [unroll_full] (blk in range(8)) {
                tsb_block_dots(dot_sum, min_sum, block_sum, wb, sb, x, xbs, pairs, n, sbi, blk, nt, mr, fmt, panel, type<VB>, type<VU>, maddubs_form)
            }
        } else {
            for [dont_unroll] (blk in range(8)) {
                tsb_block_dots(dot_sum, min_sum, block_sum, wb, sb, x, xbs, pairs, n, sbi, blk, nt, mr, fmt, panel, type<VB>, type<VU>, maddubs_form)
            }
        }
        for (t in range(nt)) {
            let xscale = VF(xs[int64(t) * nsb + sbi])
            var whole = 0
            if (fmt == KqFmt.tq1) {
                let sums = xbs + int64(t) * (n / 16l) + sbi * 16l
                for (i in range(16)) {
                    whole += sums[i]
                }
            }
            for (qd in range(rq)) {
                let at = t * rq + qd
                if (q40) {
                    f[at] = mad(block_sum[at], xscale, f[at])
                } elif (own_term) {
                    let d = tsb_halves(sb + int64((tsb_scale_bytes(fmt) - 2) * mr + 2 * qd * rows), type<VF>)
                    let offset = fmt == KqFmt.k6 ? 32 : (fmt == KqFmt.k3 ? 4 : TQ2_ZERO)
                    let level = dot_sum[at] - (fmt == KqFmt.tq1 ? VI(whole) : min_sum[at] * VI(offset))
                    f[at] = mad(VF(level), d * xscale, f[at])
                } else {
                    let field = fmt == KqFmt.k2 ? 16 : 0
                    let d = tsb_halves(sb + int64(field * mr + 2 * qd * rows), type<VF>)
                    let dmin = tsb_halves(sb + int64((field + 2) * mr + 2 * qd * rows), type<VF>)
                    f[at] = mad(VF(dot_sum[at]), d * xscale, f[at])
                    f[at] = mad(VF(min_sum[at]), -(dmin * xscale), f[at])
                }
            }
        }
    }
}

//! one row group against `nt` tokens over all of K, then the tokens' outputs stored `ystride` floats apart
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = yp, noalias = wg, noalias = sg, noalias = x, noalias = xs, noalias = xbs)]
def private tsb_slice(var yp : float?; wg : auto(WT) const?; sg : auto(ST) const?; x : int8 const?; xs : float const?; xbs : int const?;
                      n, nsb, ystride : int64; nt, mr, ahead : int; fmt : auto(F); panel : bool;
                      _b : type<auto(VB)>; _u : type<auto(VU)>; _i : type<auto(VI)>; _f : type<auto(VF)>; maddubs_form : bool) {
    let rows = typeinfo sizeof(type<VI>) / 4
    let rq = mr / rows
    var f : VF[8]
    for (sbi in range64(nsb)) {
        if (ahead != 0) {
            let lines = mr * tsb_quant_bytes(fmt, panel)
            for [unroll_full] (line in range(lines / 64)) {
                unsafe {
                    prefetch(wg + sbi * int64(lines) + int64(ahead + line * 64))
                }
            }
        }
        tsb_block(f, wg, sg, x, xs, xbs, n, nsb, sbi, nt, mr, fmt, panel, type<VB>, type<VU>, type<VI>, maddubs_form)
    }
    unsafe {
        for (t in range(nt)) {
            for (qd in range(rq)) {
                vstore(yp + int64(t) * ystride + int64(qd * rows), f[t * rq + qd])
            }
        }
    }
}

//! Y[four tokens from `t0`][the `mr` rows of group `g`] over a group's superblock planes, `nrsplit` tokens a walk
//! over K. The activations are a scale a superblock and a sum a sixteen.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = yp, noalias = wg, noalias = sg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def tsb_tile(var yp : float?; wg : auto(WT) const?; sg : auto(ST) const?; xqp : int8 const?; xsp : float const?; xbsp : int const?;
             n, d, g, t0 : int64; fmt : auto(F); panel : bool;
             _b : type<auto(VB)>; _u : type<auto(VU)>; _i : type<auto(VI)>; _f : type<auto(VF)>;
             mr, nrsplit, ahead : int; maddubs_form : bool) : void {
    let nsb = n / 256l
    unsafe {
        for (part in range(4 / nrsplit)) {
            let tk = t0 + int64(part * nrsplit)
            tsb_slice(yp + tk * d + g * int64(mr), wg, sg, xqp + tk * n, xsp + tk * nsb, xbsp + tk * (n / 16l), n, nsb, d, nrsplit, mr, ahead, fmt, panel,
                type<VB>, type<VU>, type<VI>, type<VF>, maddubs_form)
        }
    }
}

//! rows [rb, re) of a plane of row groups against one token; both bounds are multiples of `mr`
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = yp, noalias = wp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def tsb_gemv(var yp : float?; wp : auto(WT) const?; sp : auto(ST) const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64;
             fmt : auto(F); _b : type<auto(VB)>; _u : type<auto(VU)>; _i : type<auto(VI)>; _f : type<auto(VF)>;
             mr : int; maddubs_form : bool) : void {
    let nsb = n / 256l
    let wstride = int64(tsb_quant_bytes(fmt, false)) * nsb
    let sstride = int64(tsb_scale_bytes(fmt)) * nsb
    unsafe {
        for (g in range64(rb / int64(mr), re / int64(mr))) {
            let row = g * int64(mr)
            tsb_slice(yp + row, wp + row * wstride, sp + row * sstride, xqp, xsp, xbsp, n, nsb, 0l, 1, mr, 0, fmt, false,
                type<VB>, type<VU>, type<VI>, type<VF>, maddubs_form)
        }
    }
}

//! the bytes a row keeps a superblock of a grid format's quants in: the file's own record
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def tsb_grid_record(fmt : auto(F)) : int {
    if (fmt == KqFmt.iq3s) return int(IQ3S_QSB)
    if (fmt == KqFmt.iq3xxs) return int(IQ3XXS_QSB)
    if (fmt == KqFmt.iq2s) return int(IQ2S_QSB)
    if (fmt == KqFmt.iq2xs) return int(IQ2XS_QSB)
    if (fmt == KqFmt.iq2xxs) return int(IQ2XXS_QSB)
    return kq_ladder_unnamed(fmt)
}

//! block `jj`'s sub-scale of one row over the lanes of a dot of `VB` from weight `at`: a signed byte a block, or
//! - IQ2_S and IQ2_XS - an unsigned byte a sixteen. `sb` is the row's byte of the superblock's scale rows.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private tsb_grid_scales(sb : auto(ST) const?; jj, mr : int; at : int64; fmt : auto(F); _i : type<auto(VI)>) : VI {
    unsafe {
        if (!tsb_strip_fmt(fmt)) return VI(int(int8(sb[(4 + jj) * mr])))
        static_if (typeinfo sizeof(type<VI>) == 32) {
            return vint8(int4(int(sb[(4 + 2 * jj) * mr])), int4(int(sb[(5 + 2 * jj) * mr])))
        } else {
            return VI(int(sb[(4 + 2 * jj + int(at) / 16) * mr]))
        }
    }
}

//! rows [rb, re) of a grid format's grouped planes against one token, a row at a time: a block's 32 signed weights off
//! the grid as the row-major kernel decodes them, dotted under the block's sub-scale, folded once a superblock. A plane's
//! `mr` rows share nothing here, so the same code serves every `mr`.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = yp, noalias = wp, noalias = sp, noalias = xqp, noalias = xsp), arch(at = "../ARCHITECTURE_CPU_KERNELS.md#grid-decode-forms")]
def tsb_grid_gemv(var yp : float?; wp : auto(WT) const?; sp : auto(ST) const?; xqp : int8 const?; xsp : float const?; n, rb, re : int64;
                  fmt : auto(F); _b : type<auto(VB)>; _u : type<auto(VU)>; _i : type<auto(VI)>; mr : int; maddubs_form : bool) : void {
    let nsb = n / 256l
    let record = tsb_grid_record(fmt)
    let tables = sb_tables(fmt)
    unsafe {
        for (row in range64(rb, re)) {
            let g = row / int64(mr)
            let r = row % int64(mr)
            let wg = wp + g * int64(mr * record) * nsb + r * 4l
            let sg = sp + g * int64(mr * 20) * nsb
            var y = 0.0
            for (sbi in range64(nsb)) {
                let q = reinterpret<uint8 const?>(wg + sbi * int64(mr * record))
                let sb = sg + sbi * int64(mr * 20)
                var sum : VI
                for [unroll_full] (jj in range(8)) {
                    let x = xqp + sbi * 256l + int64(jj * 32)
                    static_if (typeinfo sizeof(type<VB>) == 32) {
                        let dot = rm_dot(VI(0), sb_grid_weights(q, tables, jj, 4 * mr, 0l, fmt, type<VB>, false), vload(x, type<VB>), type<VU>, true, maddubs_form)
                        sum += dot * tsb_grid_scales(sb + r, jj, mr, 0l, fmt, type<VI>)
                    } else {
                        let low = rm_dot(VI(0), sb_grid_weights(q, tables, jj, 4 * mr, 0l, fmt, type<VB>, false), vload(x, type<VB>), type<VU>, true, maddubs_form)
                        let high = rm_dot(VI(0), sb_grid_weights(q, tables, jj, 4 * mr, 16l, fmt, type<VB>, false), vload(x + 16l, type<VB>), type<VU>, true, maddubs_form)
                        sum += low * tsb_grid_scales(sb + r, jj, mr, 0l, fmt, type<VI>) + high * tsb_grid_scales(sb + r, jj, mr, 16l, fmt, type<VI>)
                    }
                }
                var whole = 0
                for (i in range(typeinfo sizeof(type<VI>) / 4)) {
                    whole += sum[i]
                }
                let d = f16_to_f32(uint(vload(sb + r * 2l, type<uint16>)))
                y = mad(float(whole), d * xsp[sbi], y)
            }
            yp[row] = y
        }
    }
}

//! where dword group `group` of block `blk`, 0 .. 7, sits in a superblock's byte panel of `mr` rows: the blocks' low
//! sixteens, then their high ones
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def tsb_panel_group(blk, group : int; mr : auto(MT)) : int => ((group / 4) * 128 + (blk * 4 + group % 4) * 4) * int(mr)

//! a grid superblock of `mr` rows at `wb` as magnitudes in the byte panel `bytes`, a row at a time: a scalar loop the
//! compiler turns into gathers where the target has them. `whole` reads IQ3_XXS's eight index bytes as two words (half the
//! loads), and runs IQ2_S four rows a step on typed loads and stores, which keep panel, planes and grid apart: through `vload`/`vstore` they alias as one.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = bytes, noalias = wb, noalias = grid)]
def tsb_grid_magnitudes(var bytes : uint8?; wb : auto(WT) const?; grid : uint const?; mr : int; fmt : auto(F); whole : bool) {
    unsafe {
        if (whole && fmt == KqFmt.iq2s) {
            for [vectorize] (row in range64(int64(mr))) {
                for [unroll_full] (blk in range(8)) {
                    let high = uint(wb[int64((16 + blk / 4) * 4 * mr + blk % 4) + 4l * row])
                    for [unroll_full] (l in range(4)) {
                        let low = uint(wb[int64(blk * 4 * mr + l) + 4l * row])
                        let at = low | ((high << uint(8 - 2 * l)) & 0x300u)
                        let eight = reinterpret<uint64 const?>(grid)[at]
                        var first = reinterpret<uint?>(bytes + (int64(tsb_panel_group(blk, 2 * l, mr)) + 4l * row))
                        var second = reinterpret<uint?>(bytes + (int64(tsb_panel_group(blk, 2 * l + 1, mr)) + 4l * row))
                        *first = uint(eight)
                        *second = uint(eight >> 32ul)
                    }
                }
            }
            return
        }
        for (row in range(mr)) {
            let record = wb + int64(4 * row)
            for [unroll_full] (blk in range(8)) {
                if (whole && fmt == KqFmt.iq3xxs) {
                    let first = vload(record + int64(2 * blk * 4 * mr), type<uint>)
                    let second = vload(record + int64((2 * blk + 1) * 4 * mr), type<uint>)
                    for [unroll_full] (l in range(8)) {
                        let at = l < 4 ? ((first >> uint(8 * l)) & 255u) : ((second >> uint(8 * (l - 4))) & 255u)
                        vstore(bytes + int64(tsb_panel_group(blk, l, mr) + 4 * row), grid[at])
                    }
                } elif (fmt == KqFmt.iq3s || fmt == KqFmt.iq3xxs) {
                    for [unroll_full] (l in range(8)) {
                        vstore(bytes + int64(tsb_panel_group(blk, l, mr) + 4 * row), sb_grid_word(record, grid, blk, l, 4 * mr, fmt))
                    }
                } else {
                    for [unroll_full] (l in range(4)) {
                        let pair = sb_grid_pair(record, grid, blk, l, 4 * mr, fmt)
                        vstore(bytes + int64(tsb_panel_group(blk, 2 * l, mr) + 4 * row), pair.x)
                        vstore(bytes + int64(tsb_panel_group(blk, 2 * l + 1, mr) + 4 * row), pair.y)
                    }
                }
            }
        }
    }
}

//! block `blk`'s sign bytes of row vector `qd`, a dword a row: byte l signs the row's eight weights of grid group l. IQ3_S
//! and IQ2_S keep the bytes; the rest a 7-bit code whose eighth bit is its parity (four in a word, or atop IQ2_XS's words).
//! At 128 bits a vector is four rows, and a row's `ksigns` bytes are four loads where the parity is a dozen vector steps.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def tsb_grid_sign_bytes(wb : auto(WT) const?; ksigns : uint8 const?; blk, qd, mr : int; fmt : auto(F); _u : type<auto(VU)>; _w : type<auto(VW)>) : VU {
    let at = qd * typeinfo sizeof(type<VU>)
    unsafe {
        if (fmt == KqFmt.iq3s) return vload(wb + int64((18 + blk) * 4 * mr + at), type<VU>)
        if (fmt == KqFmt.iq2s) return vload(wb + int64((8 + blk) * 4 * mr + at), type<VU>)
        static_if (typeinfo sizeof(type<VU>) == 16) {
            var rows : uint4
            for [unroll_full] (i in range(4)) {
                rows[i] = reinterpret<uint4>(sb_grid_signs(wb + int64(4 * (qd * 4 + i)), ksigns, blk, 4 * mr, fmt)).x
            }
            return reinterpret<VU>(rows)
        }
        var signs = VW(0u)
        for [unroll_full] (l in range(4)) {
            var code : VW
            if (fmt == KqFmt.iq2xs) {
                let words = vload(wb + int64((2 * blk + l / 2) * 4 * mr + at), type<VW>)
                code = ((l % 2 == 0 ? (words & VW(65535u)) : (words >> 16)) >> 9)
            } else {
                let codes = vload(wb + int64((fmt == KqFmt.iq3xxs ? 16 + blk : 2 * blk + 1) * 4 * mr + at), type<VW>)
                code = (codes >> (7 * l)) & VW(127u)
            }
            var parity = code ^ (code >> 4)
            parity = parity ^ (parity >> 2)
            parity = parity ^ (parity >> 1)
            signs = signs | ((code | ((parity & VW(1u)) << 7)) << (8 * l))
        }
        return reinterpret<VU>(signs)
    }
}

//! all ones over each byte of dword group `group` of a block, 0 .. 7, whose weight is negative: its bit of the row's
//! sign byte is set - the byte of grid group `group / 2`, the low four bits for the group's first dword
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def tsb_grid_negative(signs : auto(VU); group : int; _b : type<auto(VB)>) : VU {
    let l = group / 2
    let first = 1 << (4 * (group % 2))
    let pick = grp_lanes16(ubyte16(l, l, l, l, 4 + l, 4 + l, 4 + l, 4 + l, 8 + l, 8 + l, 8 + l, 8 + l, 12 + l, 12 + l, 12 + l, 12 + l), type<VU>)
    let bit = grp_lanes16(ubyte16(first, 2 * first, 4 * first, 8 * first, first, 2 * first, 4 * first, 8 * first,
        first, 2 * first, 4 * first, 8 * first, first, 2 * first, 4 * first, 8 * first), type<VU>)
    let spread = unsafe(reinterpret<VU>(shuffle(unsafe(reinterpret<VB>(signs)), pick)))
    return cmp_eq(spread & bit, bit)
}

//! dword group `group` of a block under its signs
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def tsb_grid_signed(magnitudes, signs : auto(VU); group : int; _b : type<auto(VB)>) : VU {
    let negative = tsb_grid_negative(signs, group, type<VB>)
    return (magnitudes ^ negative) - negative
}

//! rows [rb, re) of a grid format's grouped planes against one token, a row group at a time; both bounds are multiples of `mr`
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = yp, noalias = wp, noalias = sp, noalias = xqp, noalias = xsp), arch(at = "../ARCHITECTURE_CPU_KERNELS.md#grid-decode-forms")]
def tsb_grid_panel_gemv(var yp : float?; wp : auto(WT) const?; sp : auto(ST) const?; xqp : int8 const?; xsp : float const?; n, rb, re : int64;
                        fmt : auto(F); _b : type<auto(VB)>; _u : type<auto(VU)>; _i : type<auto(VI)>; _w : type<auto(VW)>; _f : type<auto(VF)>;
                        mr : int; maddubs_form : bool) : void {
    let nsb = n / 256l
    let vb = typeinfo sizeof(type<VU>)
    let rows = vb / 4
    let rq = mr / rows
    let record = int64(mr * tsb_grid_record(fmt))
    let tables = sb_tables(fmt)
    var panel : uint8[4096]
    unsafe {
        var bytes = addr(panel[0])
        for (g in range64(rb / int64(mr), re / int64(mr))) {
            let wg = wp + g * record * nsb
            let sg = sp + g * int64(mr * tsb_scale_bytes(fmt)) * nsb
            var f : VF[8]
            for (sbi in range64(nsb)) {
                let wb = wg + sbi * record
                let sb = sg + sbi * int64(mr * tsb_scale_bytes(fmt))
                tsb_grid_magnitudes(bytes, wb, tables.grid, mr, fmt, maddubs_form)
                var dot_sum : VI[8]
                for [unroll_full] (blk in range(8)) {
                    for (qd in range(rq)) {
                        let signs = tsb_grid_sign_bytes(wb, tables.signs, blk, qd, mr, fmt, type<VU>, type<VW>)
                        var low, high : VI
                        for [unroll_full] (group in range(8)) {
                            let magnitudes = vload(bytes + int64(tsb_panel_group(blk, group, mr) + qd * vb), type<VU>)
                            let xt = xqp + sbi * 256l + int64(blk * 32 + (group / 4) * 16)
                            var sixteen : int4
                            static_if (typeinfo sizeof(type<VB>) == 16) {
                                sixteen = vload(xt, type<int4>)
                            }
                            let activations = reinterpret<VU>(grp_x_dword(sixteen, xt, group % 4, type<VB>, type<VI>))
                            let negative = tsb_grid_negative(signs, group, type<VB>)
                            let signed = reinterpret<VB>((activations ^ negative) - negative)
                            if (group < 4) {
                                low = rm_dot(low, reinterpret<VB>(magnitudes), signed, type<VU>, false, maddubs_form)
                            } else {
                                high = rm_dot(high, reinterpret<VB>(magnitudes), signed, type<VU>, false, maddubs_form)
                            }
                        }
                        dot_sum[qd] += tsb_block_sum(sb, blk, qd, mr, low, high, fmt)
                    }
                }
                let xscale = VF(xsp[sbi])
                for (qd in range(rq)) {
                    f[qd] = mad(VF(dot_sum[qd]), tsb_halves(sb + int64(2 * qd * rows), type<VF>) * xscale, f[qd])
                }
            }
            for (qd in range(rq)) {
                vstore(yp + g * int64(mr) + int64(qd * rows), f[qd])
            }
        }
    }
}

//! every 7-bit sign code's eight weights as a byte each of +1 or -1: a weight is negative where its bit of the
//! code's `ksigns_iq2xs` byte is set - the code's own bits, and for the eighth weight its odd parity
def private tsb_sign_rows() : uint64[128] {
    var rows : uint64[128]
    let signs = ksigns_iq2xs()
    for (code in range(128)) {
        let bits = int(signs[code])
        var row = 0ul
        for (k in range(8)) {
            row |= (((bits >> k) & 1) != 0 ? 0xFFul : 0x01ul) << uint64(8 * k)
        }
        rows[code] = row
    }
    return rows
}

let shared TSB_SIGN_ROWS = tsb_sign_rows()

//! the eight magnitudes of grid group `l` (0 .. 3) of a row's block as one word: an IQ2 entry in one load, an IQ3 format's
//! two words joined - not the rows kernel's IQ3 path, where joined words cross from a general register. `whole` reads
//! IQ2_XXS's four index bytes as one word: at 128 bits, read a byte at a time, they round-trip through a vector.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private tsb_grid_eight(record : auto(WT) const?; grid : uint const?; blk, l, stride : int; fmt : auto(F); whole : bool) : uint64 {
    unsafe {
        if (fmt == KqFmt.iq3s || fmt == KqFmt.iq3xxs) {
            return (uint64(sb_grid_word(record, grid, blk, 2 * l, stride, fmt))
                | (uint64(sb_grid_word(record, grid, blk, 2 * l + 1, stride, fmt)) << 32ul))
        }
        var at = 0
        if (whole && fmt == KqFmt.iq2xxs) {
            at = int((vload(record + int64(2 * blk * stride), type<uint>) >> uint(8 * l)) & 255u)
        } else {
            at = sb_grid_entry(record, blk, l, stride, fmt)
        }
        return vload(grid + int64(2 * at), type<uint64>)
    }
}

//! block `blk` against one token, rows side by side: a vector is eight rows' grid entries (four at 256 bits, two at 128)
//! against the same activations, the signs on the activations - at 128 bits a sign-code format multiplies in the code's
//! +1/-1 row instead. Rows join in pairs, fours, eights: built a scalar a lane, a vector costs three whole-width permutes.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = wb, noalias = grid, noalias = x)]
def private tsb_grid_rows_dots(var low : auto(VI)[]; var high : VI[]; wb : auto(WT) const?; grid : uint const?; ksigns : uint8 const?; sign_rows : uint64 const?; x : int8 const?; sbi : int64;
                               blk, mr : int; fmt : auto(F); _b : type<auto(VB)>; _u : type<auto(VU)>; _w : type<auto(VW)>; maddubs_form : bool) {
    let vb = typeinfo sizeof(type<VU>)
    let rows = vb / 4
    let side = vb / 8
    let bit = grp_lanes16(ubyte16(1, 2, 4, 8, 16, 32, 64, 128, 1, 2, 4, 8, 16, 32, 64, 128), type<VU>)
    let by_sign_rows = typeinfo sizeof(type<VU>) == 16 && fmt != KqFmt.iq2s && fmt != KqFmt.iq3s
    unsafe {
        for (qd in range(mr / rows)) {
            var signs : VW
            if (!by_sign_rows) {
                signs = reinterpret<VW>(tsb_grid_sign_bytes(wb, ksigns, blk, qd, mr, fmt, type<VU>, type<VW>))
            }
            var sum : VI[4]
            for [unroll_full] (l in range(4)) {
                let xp = x + sbi * 256l + int64(blk * 32 + l * 8)
                let x0 = vload(xp, type<int>)
                let x1 = vload(xp + 4l, type<int>)
                for [unroll_full] (g in range(2)) {
                    var twos : uint4[4]
                    for [unroll_full] (i in range(side / 2)) {
                        let one = wb + int64(4 * (qd * rows + g * side + 2 * i))
                        if (fmt == KqFmt.iq3s || fmt == KqFmt.iq3xxs) {
                            twos[i] = uint4(sb_grid_word(one, grid, blk, 2 * l, 4 * mr, fmt), sb_grid_word(one, grid, blk, 2 * l + 1, 4 * mr, fmt),
                                sb_grid_word(one + 4l, grid, blk, 2 * l, 4 * mr, fmt), sb_grid_word(one + 4l, grid, blk, 2 * l + 1, 4 * mr, fmt))
                        } else {
                            let first = tsb_grid_eight(one, grid, blk, l, 4 * mr, fmt, vb == 16)
                            let second = tsb_grid_eight(one + 4l, grid, blk, l, 4 * mr, fmt, vb == 16)
                            twos[i] = reinterpret<uint4>(urange64(first, second))
                        }
                    }
                    var magnitudes, activations : VU
                    var doubled : VB
                    static_if (typeinfo sizeof(type<VU>) == 64) {
                        magnitudes = reinterpret<VU>(vuint16(vuint8(twos[0], twos[1]), vuint8(twos[2], twos[3])))
                        activations = reinterpret<VU>(vint16(x0, x1, x0, x1, x0, x1, x0, x1, x0, x1, x0, x1, x0, x1, x0, x1))
                        var half = signs.lo
                        if (g == 1) {
                            half = signs.hi
                        }
                        doubled = reinterpret<VB>(half.s0011223344556677)
                    } static_elif (typeinfo sizeof(type<VU>) == 16) {
                        magnitudes = reinterpret<VU>(twos[0])
                        activations = reinterpret<VU>(int4(x0, x1, x0, x1))
                        if (by_sign_rows) {
                            let first = sign_rows[sb_sign_code(wb + int64(4 * (qd * rows + g * side)), blk, l, 4 * mr, fmt)]
                            let second = sign_rows[sb_sign_code(wb + int64(4 * (qd * rows + g * side + 1)), blk, l, 4 * mr, fmt)]
                            magnitudes = magnitudes * reinterpret<VU>(urange64(first, second))
                        } elif (g == 0) {
                            doubled = reinterpret<VB>(signs.xxyy)
                        } else {
                            doubled = reinterpret<VB>(signs.zzww)
                        }
                    } else {
                        magnitudes = reinterpret<VU>(vuint8(twos[0], twos[1]))
                        activations = reinterpret<VU>(vint8(x0, x1, x0, x1, x0, x1, x0, x1))
                        var half = signs.lo
                        if (g == 1) {
                            half = signs.hi
                        }
                        doubled = reinterpret<VB>(half.s00112233)
                    }
                    let spread = reinterpret<VU>(shuffle(doubled, grp_lanes16(ubyte16(l, l, l, l, l, l, l, l, 8 + l, 8 + l, 8 + l, 8 + l, 8 + l, 8 + l, 8 + l, 8 + l), type<VU>)))
                    let at = (l / 2) * 2 + g
                    if (by_sign_rows) {
                        sum[at] = rm_dot(sum[at], reinterpret<VB>(magnitudes), reinterpret<VB>(activations), type<VU>, true, maddubs_form)
                    } else {
                        let negative = cmp_eq(spread & bit, bit)
                        sum[at] = rm_dot(sum[at], reinterpret<VB>(magnitudes), reinterpret<VB>((activations ^ negative) - negative), type<VU>, false, maddubs_form)
                    }
                }
            }
            static_if (typeinfo sizeof(type<VU>) == 64) {
                low[qd] = vint16(sum[0].s02468ace + sum[0].s13579bdf, sum[1].s02468ace + sum[1].s13579bdf)
                high[qd] = vint16(sum[2].s02468ace + sum[2].s13579bdf, sum[3].s02468ace + sum[3].s13579bdf)
            } static_elif (typeinfo sizeof(type<VU>) == 16) {
                let low0 = sum[0].xz + sum[0].yw
                let low1 = sum[1].xz + sum[1].yw
                let high0 = sum[2].xz + sum[2].yw
                let high1 = sum[3].xz + sum[3].yw
                low[qd] = int4(low0.x, low0.y, low1.x, low1.y)
                high[qd] = int4(high0.x, high0.y, high1.x, high1.y)
            } else {
                low[qd] = vint8(sum[0].s0246 + sum[0].s1357, sum[1].s0246 + sum[1].s1357)
                high[qd] = vint8(sum[2].s0246 + sum[2].s1357, sum[3].s0246 + sum[3].s1357)
            }
        }
    }
}

//! rows [rb, re) of a grid format's grouped planes against one token, the rows side by side.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = yp, noalias = wp, noalias = sp, noalias = xqp, noalias = xsp), arch(at = "../ARCHITECTURE_CPU_KERNELS.md#grid-decode-forms")]
def tsb_grid_rows_gemv(var yp : float?; wp : auto(WT) const?; sp : auto(ST) const?; xqp : int8 const?; xsp : float const?; n, rb, re : int64;
                       fmt : auto(F); _b : type<auto(VB)>; _u : type<auto(VU)>; _i : type<auto(VI)>; _w : type<auto(VW)>; _f : type<auto(VF)>;
                       mr : int; maddubs_form : bool) : void {
    let nsb = n / 256l
    let rows = typeinfo sizeof(type<VI>) / 4
    let rq = mr / rows
    let record = int64(mr * tsb_grid_record(fmt))
    let tables = sb_tables(fmt)
    unsafe {
        let sign_rows = addr(TSB_SIGN_ROWS[0])
        for (g in range64(rb / int64(mr), re / int64(mr))) {
            let wg = wp + g * record * nsb
            let sg = sp + g * int64(mr * tsb_scale_bytes(fmt)) * nsb
            var f : VF[8]
            for (sbi in range64(nsb)) {
                let wb = wg + sbi * record
                let sb = sg + sbi * int64(mr * tsb_scale_bytes(fmt))
                var dot_sum : VI[8]
                for [dont_unroll] (blk in range(8)) {
                    var low, high : VI[8]
                    tsb_grid_rows_dots(low, high, wb, tables.grid, tables.signs, sign_rows, xqp, sbi, blk, mr, fmt, type<VB>, type<VU>, type<VW>, maddubs_form)
                    for (qd in range(rq)) {
                        dot_sum[qd] += tsb_block_sum(sb, blk, qd, mr, low[qd], high[qd], fmt)
                    }
                }
                let xscale = VF(xsp[sbi])
                for (qd in range(rq)) {
                    f[qd] = mad(VF(dot_sum[qd]), tsb_halves(sb + int64(2 * qd * rows), type<VF>) * xscale, f[qd])
                }
            }
            for (qd in range(rq)) {
                vstore(yp + g * int64(mr) + int64(qd * rows), f[qd])
            }
        }
    }
}

//! where a magnitude sits in its format's short list of magnitudes: IQ3_XXS's eight halved ones, IQ3_S's eight odd
//! ones, the three of the IQ2 grids
def private tsb_symbol(magnitude : int; fmt : KqFmt) : int {
    if (fmt == KqFmt.iq3xxs) return magnitude == 31 ? 7 : (magnitude - 2) / 4
    if (fmt == KqFmt.iq3s) return (magnitude - 1) / 2
    return magnitude == 8 ? 0 : (magnitude == 25 ? 1 : 2)
}

let TSB_SYMBOL_PLANE = 1024     //! the bytes of one symbol plane: a byte a grid entry, the largest grid's count

//! a grid as two planes of packed symbols, the second `TSB_SYMBOL_PLANE` bytes after the first: an IQ3 entry's four
//! magnitudes two a plane at three bits each, an IQ2 entry's eight four a plane at two bits each
def private tsb_symbol_planes(fmt : KqFmt) : uint8[TSB_SYMBOL_PLANE * 2] {
    var planes : uint8[TSB_SYMBOL_PLANE * 2]
    let iq3 = fmt == KqFmt.iq3s || fmt == KqFmt.iq3xxs
    let entries = (fmt == KqFmt.iq3xxs || fmt == KqFmt.iq2xxs) ? 256 : (fmt == KqFmt.iq2s ? 1024 : 512)
    for (e in range(entries)) {
        var first = 0u
        var second = 0u
        if (fmt == KqFmt.iq3s) {
            first = IQ3S_GRID[e]
            second = first >> 16u
        } elif (fmt == KqFmt.iq3xxs) {
            first = IQ3XXS_GRID[e]
            second = first >> 16u
        } elif (fmt == KqFmt.iq2s) {
            first = IQ2S_GRID[2 * e]
            second = IQ2S_GRID[2 * e + 1]
        } elif (fmt == KqFmt.iq2xs) {
            first = IQ2XS_GRID[2 * e]
            second = IQ2XS_GRID[2 * e + 1]
        } else {
            first = IQ2XXS_GRID[2 * e]
            second = IQ2XXS_GRID[2 * e + 1]
        }
        let bits = iq3 ? 3 : 2
        var low = 0
        var high = 0
        for (t in range(iq3 ? 2 : 4)) {
            low |= tsb_symbol(int((first >> uint(8 * t)) & 255u), fmt) << (bits * t)
            high |= tsb_symbol(int((second >> uint(8 * t)) & 255u), fmt) << (bits * t)
        }
        planes[e] = uint8(low)
        planes[TSB_SYMBOL_PLANE + e] = uint8(high)
    }
    return planes
}

let shared TSB_PLANES_IQ3S = tsb_symbol_planes(KqFmt.iq3s)
let shared TSB_PLANES_IQ3XXS = tsb_symbol_planes(KqFmt.iq3xxs)
let shared TSB_PLANES_IQ2S = tsb_symbol_planes(KqFmt.iq2s)
let shared TSB_PLANES_IQ2XS = tsb_symbol_planes(KqFmt.iq2xs)
let shared TSB_PLANES_IQ2XXS = tsb_symbol_planes(KqFmt.iq2xxs)

//! 64 bytes of a symbol plane through 64 indices of up to ten bits: `at` carries the low eight, `bit8` and `bit9` are byte
//! masks of the two above. A two-table permute covers 128 entries; the index's top bit and the masks pick among them.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private tsb_lookup(plane : auto(TT) const?; entries : int; at, bit8, bit9 : ubyte64) : ubyte64 {
    unsafe {
        var level : ubyte64[8]
        for (k in range(entries / 128)) {
            level[k] = permute2(vload(plane + int64(128 * k), type<ubyte64>), at, vload(plane + int64(128 * k + 64), type<ubyte64>))
        }
        let bit7 = cmp_eq(at & ubyte64(128), ubyte64(128))
        for (j in range(entries / 256)) {
            level[j] = select(bit7, level[2 * j + 1], level[2 * j])
        }
        if (entries >= 512) {
            for (j in range(entries / 512)) {
                level[j] = select(bit8, level[2 * j + 1], level[2 * j])
            }
        }
        if (entries >= 1024) {
            level[0] = select(bit9, level[1], level[0])
        }
        return level[0]
    }
}

//! a byte mask of one bit of each row's high byte for block `blk`: the row's lane `i` of four tests bit
//! `bit + step * i` of byte `blk % 4` of the row's dword of `high`
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private tsb_high_bits(high : auto(HT); blk, bit, step : int) : ubyte64 {
    let b = blk % 4
    let own = grp_lanes16(ubyte16(b, b, b, b, 4 + b, 4 + b, 4 + b, 4 + b, 8 + b, 8 + b, 8 + b, 8 + b, 12 + b, 12 + b, 12 + b, 12 + b), type<ubyte64>)
    let one = 1 << bit
    let two = 1 << (bit + step)
    let three = 1 << (bit + 2 * step)
    let four = 1 << (bit + 3 * step)
    let bits = grp_lanes16(ubyte16(one, two, three, four, one, two, three, four, one, two, three, four, one, two, three, four), type<ubyte64>)
    return cmp_eq(ubyte64(shuffle(byte64(high), own)) & bits, bits)
}

//! sixteen rows' sign bytes off their 7-bit codes, a code a byte: the code's own seven bits under its parity
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private tsb_code_signs(codes : auto(CT)) : ubyte64 {
    unsafe {
        let bytes = addr(KSIGNS_IQ2XS[0])
        return permute2(vload(bytes, type<ubyte64>), codes & ubyte64(127), vload(bytes + 64l, type<ubyte64>))
    }
}

//! block `blk` of sixteen rows of a grid format against one token, on the 512-bit byte permutes; a row's two lanes of
//! each dot add into its lane of `low` - or, for IQ2_S and IQ2_XS, whose sixteens scale apart, the block's high sixteen
//! into `high`
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = wb, noalias = x)]
def private tsb_lattice_dots(var low : vint16&; var high : vint16&; wb : auto(WT) const?; x : int8 const?; blk : int; fmt : auto(F)) {
    let iq3 = fmt == KqFmt.iq3s || fmt == KqFmt.iq3xxs
    let entries = (fmt == KqFmt.iq3xxs || fmt == KqFmt.iq2xxs) ? 256 : (fmt == KqFmt.iq2s ? 1024 : 512)
    unsafe {
        var planes : uint8 const?
        var magnitudes = ubyte16(8, 25, 43, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        if (fmt == KqFmt.iq3s) {
            planes = addr(TSB_PLANES_IQ3S[0])
            magnitudes = ubyte16(1, 3, 5, 7, 9, 11, 13, 15, 0, 0, 0, 0, 0, 0, 0, 0)
        } elif (fmt == KqFmt.iq3xxs) {
            planes = addr(TSB_PLANES_IQ3XXS[0])
            magnitudes = ubyte16(2, 6, 10, 14, 18, 22, 26, 31, 0, 0, 0, 0, 0, 0, 0, 0)
        } elif (fmt == KqFmt.iq2s) {
            planes = addr(TSB_PLANES_IQ2S[0])
        } elif (fmt == KqFmt.iq2xs) {
            planes = addr(TSB_PLANES_IQ2XS[0])
        } else {
            planes = addr(TSB_PLANES_IQ2XXS[0])
        }
        var first, second : ubyte64[2]
        var signs : ubyte64
        for (c in range(iq3 ? 2 : 1)) {
            var at, bit8, bit9 : ubyte64
            if (fmt == KqFmt.iq2xxs || fmt == KqFmt.iq3xxs) {
                at = vload(wb + int64((2 * blk + c) * 64), type<ubyte64>)
            } elif (fmt == KqFmt.iq3s) {
                at = vload(wb + int64((2 * blk + c) * 64), type<ubyte64>)
                bit8 = tsb_high_bits(vload(wb + int64((16 + blk / 4) * 64), type<ubyte64>), blk, 4 * c, 1)
            } elif (fmt == KqFmt.iq2s) {
                at = vload(wb + int64(blk * 64), type<ubyte64>)
                let top = vload(wb + int64((16 + blk / 4) * 64), type<ubyte64>)
                bit8 = tsb_high_bits(top, blk, 0, 2)
                bit9 = tsb_high_bits(top, blk, 1, 2)
                signs = vload(wb + int64((8 + blk) * 64), type<ubyte64>)
            } else {
                let words_low = vload(wb + int64(2 * blk * 64), type<ubyte64>)
                let words_high = vload(wb + int64((2 * blk + 1) * 64), type<ubyte64>)
                var low_bytes, high_bytes : ubyte64
                for [unroll_full] (k in range(64)) {
                    let from = (k % 4 < 2 ? 0 : 64) + (k / 4) * 4 + 2 * (k % 2)
                    low_bytes[k] = uint8(from)
                    high_bytes[k] = uint8(from + 1)
                }
                at = permute2(words_low, low_bytes, words_high)
                let tops = permute2(words_low, high_bytes, words_high)
                bit8 = cmp_eq(tops & ubyte64(1), ubyte64(1))
                signs = tsb_code_signs(tops >> 1)
            }
            first[c] = tsb_lookup(planes, entries, at, bit8, bit9)
            second[c] = tsb_lookup(planes + int64(TSB_SYMBOL_PLANE), entries, at, bit8, bit9)
        }
        if (fmt == KqFmt.iq3s) {
            signs = vload(wb + int64((18 + blk) * 64), type<ubyte64>)
        } elif (fmt == KqFmt.iq2xxs || fmt == KqFmt.iq3xxs) {
            let codes = vload(wb + int64((fmt == KqFmt.iq3xxs ? 16 + blk : 2 * blk + 1) * 64), type<ubyte64>)
            signs = tsb_code_signs(multishift(grp_lanes16(ubyte16(0, 7, 14, 21, 32, 39, 46, 53, 0, 7, 14, 21, 32, 39, 46, 53), type<ubyte64>), codes))
        }
        var sums : vint16[4]
        for [unroll_full] (l in range(4)) {
            let eight = x + int64(blk * 32 + l * 8)
            let activations = rm_lanes16(reinterpret<byte16>(uint4(vload(eight, type<uint>), vload(eight + 4l, type<uint>), vload(eight, type<uint>), vload(eight + 4l, type<uint>))), type<byte64>)
            for [unroll_full] (g in range(2)) {
                var symbol_bytes, sign_bytes : ubyte64
                for [unroll_full] (k in range(64)) {
                    let row = (g * 8 + k / 8) * 4
                    if (iq3) {
                        let lane = k % 8
                        symbol_bytes[k] = uint8((lane == 1 || lane == 3 ? 64 : 0) + row + (2 * l) % 4 + (lane == 2 || lane == 3 ? 1 : 0))
                    } else {
                        symbol_bytes[k] = uint8((k % 8 == 1 ? 64 : 0) + row + l)
                    }
                    sign_bytes[k] = uint8(row + l)
                }
                var symbols = permute2(first[iq3 ? l / 2 : 0], symbol_bytes, second[iq3 ? l / 2 : 0])
                if (iq3) {
                    symbols = multishift(grp_lanes16(ubyte16(0, 3, 8, 11, 16, 19, 24, 27, 0, 3, 8, 11, 16, 19, 24, 27), type<ubyte64>), symbols) & ubyte64(7)
                } else {
                    symbols = multishift(grp_lanes16(ubyte16(0, 2, 4, 6, 8, 10, 12, 14, 0, 2, 4, 6, 8, 10, 12, 14), type<ubyte64>), symbols) & ubyte64(3)
                }
                let weights = ubyte64(shuffle(byte64(grp_lanes16(magnitudes, type<ubyte64>)), symbols))
                let spread = multishift(grp_lanes16(ubyte16(0, 1, 2, 3, 4, 5, 6, 7, 0, 1, 2, 3, 4, 5, 6, 7), type<ubyte64>), permute2(signs, sign_bytes, signs)) & ubyte64(1)
                let negative = byte64(ubyte64(0) - spread)
                let at = (tsb_strip_fmt(fmt) && l >= 2 ? 2 : 0) + g
                sums[at] = idot4(sums[at], weights, (activations ^ negative) - negative)
            }
        }
        var even_lanes, odd_lanes : ubyte64
        for [unroll_full] (k in range(64)) {
            let from = (k >= 32 ? 64 : 0) + ((k / 4) % 8) * 8 + k % 4
            even_lanes[k] = uint8(from)
            odd_lanes[k] = uint8(from + 4)
        }
        low += (reinterpret<vint16>(permute2(reinterpret<ubyte64>(sums[0]), even_lanes, reinterpret<ubyte64>(sums[1])))
            + reinterpret<vint16>(permute2(reinterpret<ubyte64>(sums[0]), odd_lanes, reinterpret<ubyte64>(sums[1]))))
        if (tsb_strip_fmt(fmt)) {
            high += (reinterpret<vint16>(permute2(reinterpret<ubyte64>(sums[2]), even_lanes, reinterpret<ubyte64>(sums[3])))
                + reinterpret<vint16>(permute2(reinterpret<ubyte64>(sums[2]), odd_lanes, reinterpret<ubyte64>(sums[3]))))
        }
    }
}

//! rows [rb, re) of a grid format's grouped planes of sixteen rows against one token, on the 512-bit byte permutes;
//! both bounds are multiples of sixteen
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = yp, noalias = wp, noalias = sp, noalias = xqp, noalias = xsp), arch(at = "../ARCHITECTURE_CPU_KERNELS.md#vbmi-lattice")]
def tsb_lattice_gemv(var yp : float?; wp : auto(WT) const?; sp : auto(ST) const?; xqp : int8 const?; xsp : float const?; n, rb, re : int64; fmt : auto(F)) : void {
    let nsb = n / 256l
    let record = tsb_grid_record(fmt)
    unsafe {
        for (g in range64(rb / 16l, re / 16l)) {
            let wg = wp + g * int64(16 * record) * nsb
            let sg = sp + g * int64(16 * 20) * nsb
            var f : vfloat16
            for (sbi in range64(nsb)) {
                let wb = wg + sbi * int64(16 * record)
                let sb = sg + sbi * int64(16 * 20)
                var dot_sum : vint16
                for [unroll_full] (blk in range(8)) {
                    var low, high : vint16
                    tsb_lattice_dots(low, high, wb, xqp + sbi * 256l, blk, fmt)
                    if (tsb_strip_fmt(fmt)) {
                        dot_sum += (tsb_row_ints(sb + int64((4 + 2 * blk) * 16), type<vint16>) * low
                            + tsb_row_ints(sb + int64((5 + 2 * blk) * 16), type<vint16>) * high)
                    } else {
                        dot_sum += ((tsb_row_ints(sb + int64((4 + blk) * 16), type<vint16>) ^ vint16(128)) - vint16(128)) * low
                    }
                }
                f = mad(vfloat16(dot_sum), tsb_halves(sb, type<vfloat16>) * vfloat16(xsp[sbi]), f)
            }
            vstore(yp + g * 16l, f)
        }
    }
}

//! a row's f16 scale bits of a 1-bit superblock: IQ1_S's as stored, IQ1_M's a nibble atop each of its four scale
//! words
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private tsb_bits_scale(s : auto(ST) const?; fmt : auto(F)) : uint64 {
    unsafe {
        if (fmt == KqFmt.iq1s) return uint64(vload(s, type<uint16>))
        let tops = vload(s, type<uint64>) & 0xF000F000F000F000ul
        return ((tops >> 12ul) | (tops >> 24ul) | (tops >> 36ul) | (tops >> 48ul)) & 0xFFFFul
    }
}

//! where a row's grid entry `l` of block `jj` sits in the eighths grid: a byte and three or four bits of the
//! block's high word `high`, and the delta's sign as the bit that picks the grid's half - IQ1_M's the entry's own
//! fourth bit, IQ1_S's the block's, the top of its high word.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private tsb_bits_entry(q : auto(QT) const?; high : uint; jj, l : int; fmt : auto(F)) : uint {
    unsafe {
        let low = uint(q[4 * jj + l])
        if (fmt == KqFmt.iq1s) return low | (((high >> uint(3 * l)) & 7u) << 8u) | ((high >> 4u) & 0x800u)
        return low | (((high >> uint(4 * l)) & 15u) << 8u)
    }
}

//! four rows' sixteen weights each as four stores of the rows' dwords side by side, `stride` bytes apart
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private tsb_bits_store(var at : auto(PT)?; stride : int64; rows : uint4[4]) {
    unsafe {
        let low01 = uint4(rows[0].x, rows[1].x, rows[0].y, rows[1].y)
        let low23 = uint4(rows[2].x, rows[3].x, rows[2].y, rows[3].y)
        let high01 = uint4(rows[0].z, rows[1].z, rows[0].w, rows[1].w)
        let high23 = uint4(rows[2].z, rows[3].z, rows[2].w, rows[3].w)
        vstore(at, uint4(low01.x, low01.y, low23.x, low23.y))
        vstore(at + stride, uint4(low01.z, low01.w, low23.z, low23.w))
        vstore(at + 2l * stride, uint4(high01.x, high01.y, high23.x, high23.y))
        vstore(at + 3l * stride, uint4(high01.z, high01.w, high23.z, high23.w))
    }
}

//! IQ1_M's sixteen strip scales 2 s + 1 of four rows into the scale row at `at`, a strip's four bytes `mr` apart:
//! the rows' scale words go side by side a word index first, so a three-bit field of all of them is one shift
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private tsb_bits_strips(var at : auto(PT)?; mr : int64; s : uint8 const? [4]) {
    unsafe {
        let pairs = ubyte16(0, 1, 8, 9, 4, 5, 12, 13, 2, 3, 10, 11, 6, 7, 14, 15)
        let first = reinterpret<uint4>(shuffle(reinterpret<byte16>(reinterpret<uint4>(urange64(vload(s[0], type<uint64>), vload(s[1], type<uint64>)))), pairs))
        let second = reinterpret<uint4>(shuffle(reinterpret<byte16>(reinterpret<uint4>(urange64(vload(s[2], type<uint64>), vload(s[3], type<uint64>)))), pairs))
        var words : ushort8[2]
        words[0] = reinterpret<ushort8>(uint4(first.x, second.x, first.z, second.z))
        words[1] = reinterpret<ushort8>(uint4(first.y, second.y, first.w, second.w))
        for [unroll_full] (half in range(2)) {
            for [unroll_full] (field in range(4)) {
                let scale = (((words[half] >> (3 * field)) & ushort8(7)) << 1) | ushort8(1)
                let bytes = reinterpret<uint4>(shuffle(reinterpret<byte16>(scale), ubyte16(0, 2, 4, 6, 8, 10, 12, 14, 0, 2, 4, 6, 8, 10, 12, 14)))
                vstore(at + int64(8 * half + field) * mr, bytes.x)
                vstore(at + int64(8 * half + 4 + field) * mr, bytes.y)
            }
        }
    }
}

//! a group of `mr` rows of a 1-bit format, off its rows' own planes `kqg` and `ksg`, into the panel the tile reads at
//! `dst`, then the group's scale rows. Four rows a step, so a store is the four rows' dwords together: `mr` is a multiple
//! of four. A row's sixteen weights are two eighths-grid entries loaded straight into one vector, the delta in them.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = kqg, noalias = ksg, noalias = dst), arch(at = "../ARCHITECTURE_ENGINE_FORMATS_IQ1.md#iq1-grp-cpu")]
def tsb_unpack_bits(kqg, ksg : uint8 const?; var dst : uint8?; mr, nsb : int64; fmt : auto(F)) : void {
    var sbytes = IQ1M_SSB
    if (fmt == KqFmt.iq1s) {
        sbytes = IQ1S_SSB
    }
    let qrow = nsb * IQ1S_QSB
    let srow = nsb * sbytes
    let tables = sb_tables(fmt)
    unsafe {
        var scales = dst + mr * nsb * 256l
        for (r0 in range64(mr / 4l)) {
            for (sbi in range64(nsb)) {
                var panel = dst + sbi * mr * 256l + r0 * 16l
                var row = scales + sbi * mr * 20l
                var bits = 0ul
                var q, s : uint8 const? [4]
                for [unroll_full] (i in range(4)) {
                    q[i] = kqg + (r0 * 4l + int64(i)) * qrow + sbi * IQ1S_QSB
                    s[i] = ksg + (r0 * 4l + int64(i)) * srow + sbi * sbytes
                    bits |= tsb_bits_scale(s[i], fmt) << uint64(16 * i)
                }
                if (fmt != KqFmt.iq1s) {
                    tsb_bits_strips(row + 4l * mr + r0 * 4l, mr, s)
                }
                for [unroll_full] (jj in range(8)) {
                    var words : uint[4]
                    for [unroll_full] (i in range(4)) {
                        words[i] = uint(vload(q[i] + IQ1_QS_BYTES + int64(2 * jj), type<uint16>))
                    }
                    for [unroll_full] (half in range(2)) {
                        var rows : uint4[4]
                        for [unroll_full] (i in range(4)) {
                            let low = vload(tables.grid + int64(2u * tsb_bits_entry(q[i], words[i], jj, 2 * half, fmt)), type<uint64>)
                            let high = vload(tables.grid + int64(2u * tsb_bits_entry(q[i], words[i], jj, 2 * half + 1, fmt)), type<uint64>)
                            rows[i] = reinterpret<uint4>(reinterpret<byte16>(reinterpret<uint4>(urange64(low, high))) - byte16(IQ1_EIGHTHS_BIAS))
                        }
                        tsb_bits_store(panel + int64(4 * jj) * mr * 4l + int64(half) * mr * 128l, mr * 4l, rows)
                    }
                    if (fmt == KqFmt.iq1s) {
                        var strips = 0u
                        for [unroll_full] (i in range(4)) {
                            strips |= (((words[i] >> 12u) & 7u) * 2u + 1u) << uint(8 * i)
                        }
                        vstore(row + int64(4 + 2 * jj) * mr + r0 * 4l, strips)
                        vstore(row + int64(5 + 2 * jj) * mr + r0 * 4l, strips)
                    }
                }
                vstore(row + r0 * 8l, bits)
                var pad : uint64
                vstore(row + mr * 2l + r0 * 8l, pad)
            }
        }
    }
}

//! the bodies a perm of a superblock tile family stamps; the family's annotation binds `fmt`. Under the matrix-unit
//! perm the tile is the bf16 one (`kqg` its panel, `xqp` the bf16 activations), and a companion bound `form=tile4`
//! is the 512-bit tile with the four tokens one walk, packed planes asked for 2048 bytes ahead.
def template sbg_tile_template(var yp : float ?; kqg : uint8 const ?; ksg : uint8 const ?; xqp : int8 const ?; xsp : float const ?; xbsp : int const ?; n, d, g, t0 : int64;
        fmt : KqFmt = KqFmt.k4; dot : string = "sdot"; width : int = 128; mr : int = 4; nrsplit : int = 4; form : string = "tile") : void {
    if (dot == "amx_bf16") {
        if (form == "tile4") {
            tsb_tile(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0, fmt, tsb_tile_panel(fmt),
                type<byte64>, type<ubyte64>, type<vint16>, type<vfloat16>, mr, 4, tsb_tile_panel(fmt) ? 0 : 2048, false)
        } else {
            amx_bf16_tile(yp, kqg, xqp, n, d, g, t0)
        }
        return
    }
    static_if (width == 512) {
        tsb_tile(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0, fmt, tsb_tile_panel(fmt),
            type<byte64>, type<ubyte64>, type<vint16>, type<vfloat16>, mr, nrsplit, 0, false)
    } static_elif (width == 256) {
        tsb_tile(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0, fmt, tsb_tile_panel(fmt),
            type<byte32>, type<ubyte32>, type<vint8>, type<vfloat8>, mr, nrsplit, 0, dot == "maddubs")
    } else {
        tsb_tile(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0, fmt, tsb_tile_panel(fmt),
            type<byte16>, type<ubyte16>, type<int4>, type<float4>, mr, nrsplit, 0, false)
    }
}

//! the rows companion, over the packed planes
def template sbg_gemv_template(var yp : float ?; kqp : uint8 const ?; ksp : uint8 const ?; xqp : int8 const ?; xsp : float const ?; xbsp : int const ?; n, rb, re : int64;
        fmt : KqFmt = KqFmt.k4; dot : string = "sdot"; width : int = 128; mr : int = 4) : void {
    static_if (width == 512) {
        tsb_gemv(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, fmt, type<byte64>, type<ubyte64>, type<vint16>, type<vfloat16>, mr, false)
    } static_elif (width == 256) {
        tsb_gemv(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, fmt, type<byte32>, type<ubyte32>, type<vint8>, type<vfloat8>, mr, dot == "maddubs")
    } else {
        tsb_gemv(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, fmt, type<byte16>, type<ubyte16>, type<int4>, type<float4>, mr, false)
    }
}

//! the rows companion of a grid format off the packed planes, in the form its width and format take. The perm whose
//! `grid` names the 512-bit byte permutes decodes through them.
def template sbg_grid_gemv_template(var yp : float ?; kqp : uint8 const ?; ksp : uint8 const ?; xqp : int8 const ?; xsp : float const ?; xbsp : int const ?; n, rb, re : int64;
        fmt : KqFmt = KqFmt.iq3s; dot : string = "sdot"; width : int = 128; mr : int = 4; grid : string = "") : void {
    if (grid == "vbmi") {
        tsb_lattice_gemv(yp, kqp, ksp, xqp, xsp, n, rb, re, fmt)
        return
    }
    static_if (width == 512) {
        if (fmt == KqFmt.iq2xxs || fmt == KqFmt.iq2xs || fmt == KqFmt.iq2s) {
            tsb_grid_rows_gemv(yp, kqp, ksp, xqp, xsp, n, rb, re, fmt, type<byte64>, type<ubyte64>, type<vint16>, type<vuint16>, type<vfloat16>, mr, false)
        } else {
            tsb_grid_panel_gemv(yp, kqp, ksp, xqp, xsp, n, rb, re, fmt, type<byte64>, type<ubyte64>, type<vint16>, type<vuint16>, type<vfloat16>, mr, false)
        }
    } static_elif (width == 256) {
        if (fmt == KqFmt.iq2xxs || fmt == KqFmt.iq2xs || (fmt == KqFmt.iq2s && dot != "maddubs")) {
            tsb_grid_rows_gemv(yp, kqp, ksp, xqp, xsp, n, rb, re, fmt, type<byte32>, type<ubyte32>, type<vint8>, type<vuint8>, type<vfloat8>, mr, dot == "maddubs")
        } else {
            tsb_grid_panel_gemv(yp, kqp, ksp, xqp, xsp, n, rb, re, fmt, type<byte32>, type<ubyte32>, type<vint8>, type<vuint8>, type<vfloat8>, mr, dot == "maddubs")
        }
    } else {
        if (fmt == KqFmt.iq3s) {
            tsb_grid_gemv(yp, kqp, ksp, xqp, xsp, n, rb, re, fmt, type<byte16>, type<ubyte16>, type<int4>, mr, false)
        } else {
            tsb_grid_rows_gemv(yp, kqp, ksp, xqp, xsp, n, rb, re, fmt, type<byte16>, type<ubyte16>, type<int4>, type<uint4>, type<float4>, mr, false)
        }
    }
}

//! the rows companion of a grid format on the perm that names the 512-bit byte permutes
def template sbg_lattice_gemv_template(var yp : float ?; kqp : uint8 const ?; ksp : uint8 const ?; xqp : int8 const ?; xsp : float const ?; xbsp : int const ?; n, rb, re : int64;
        fmt : KqFmt = KqFmt.iq3s) : void {
    tsb_lattice_gemv(yp, kqp, ksp, xqp, xsp, n, rb, re, fmt)
}

//! a 1-bit format's panel decode, the tile's wrapper calls it a group at a time
def template sbg_unpack_template(kqg : uint8 const ?; ksg : uint8 const ?; var dst : uint8 ?; mr, nsb : int64; fmt : KqFmt = KqFmt.iq1s) : void {
    tsb_unpack_bits(kqg, ksg, dst, mr, nsb, fmt)
}

//! the tile form a stamped superblock family answers: the row groups of its bf16 panel under the matrix-unit perm,
//! and 0 - the planes as they are - under any other
def template sbg_tileform_template(dot : string = ""; nrsplit : int = 4) : int =>
    dot == "amx_bf16" ? nrsplit : 0

//! what a vector perm's stamp loads before its tiles run: nothing
def template sbg_cfg_template() : void {
}
