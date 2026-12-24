options gen2
options indenting = 4
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_gemm_tile_grp shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_gemm_rows_rm
require dasllama/dasllama_gemm_tile_amx
require dasllama/dasllama_kqformat
require dasllama/dasllama_gemm_schema
require daslib/f16_cvt
require math

//! the bytes a row keeps a block of 32 weights in: Q8's bytes, a nibble plane, or a nibble plane and a fifth-bit word
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private grp_block_bytes(fmt : auto(F)) : int {
    if (fmt == KqFmt.q8) return int(Q8_QPB)
    if (fmt == KqFmt.q5032) return int(Q5032_QB)
    if (fmt == KqFmt.q51) return int(Q51_QB)
    if (fmt == KqFmt.q4032) return int(Q4032_QB)
    if (fmt == KqFmt.iq4nl32) return int(IQ4NL32_QB)
    if (fmt == KqFmt.mx4) return int(MX4_QB)
    return kq_ladder_unnamed(fmt)
}

//! the scale plane's elements a row keeps a block: Q8's float or half, MXFP4's exponent byte, the two bytes of an
//! f16, or Q5_1's four of a scale and a minimum
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private grp_scale_elems(fmt : auto(F)) : int => fmt == KqFmt.q51 ? 4 : (fmt == KqFmt.q8 || fmt == KqFmt.mx4 ? 1 : 2)

//! sixteen unsigned bytes in every 128-bit lane
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def grp_lanes16(v : ubyte16; _u : type<auto(VU)>) : VU {
    static_if (typeinfo sizeof(type<VU>) == 16) {
        return v
    } static_elif (typeinfo sizeof(type<VU>) == 32) {
        return ubyte32(v, v)
    } else {
        return ubyte64(ubyte32(v, v), ubyte32(v, v))
    }
}

//! Q5_1's scales of a vector's rows at `p`, or where `second` their minimums: a row keeps the two as a pair of
//! halves, so the pairs are read as one vector and its even or odd halves widened
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private grp_pair_halves(p : auto(PT) const?; second : bool; _f : type<auto(VF)>) : VF {
    var v : VF
    let at = second ? 1 : 0
    unsafe {
        static_if (typeinfo sizeof(type<VF>) == 64) {
            let pairs = vload(p, type<ushort32>)
            for (i in range(16)) {
                v[i] = f16_to_f32(uint(pairs[2 * i + at]))
            }
        } static_elif (typeinfo sizeof(type<VF>) == 32) {
            let pairs = vload(p, type<ushort16>)
            for (i in range(8)) {
                v[i] = f16_to_f32(uint(pairs[2 * i + at]))
            }
        } else {
            let pairs = vload(p, type<ushort8>)
            for (i in range(4)) {
                v[i] = f16_to_f32(uint(pairs[2 * i + at]))
            }
        }
    }
    return v
}

//! the scales of a vector's rows from row `row` of a group's block-ordered scale plane: Q8's floats as they lie or
//! its halves widened, MXFP4's E8M0 exponent as the halved power of two, an f16 a row, or - Q5_1 - an f16 scale and,
//! where `second`, its f16 minimum
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def grp_scales(sg : auto(ST) const?; row : int64; fmt : auto(F); second : bool; _f : type<auto(VF)>) : VF {
    unsafe {
        static_if (typeinfo sizeof(type<ST>) == 4) {
            return vload(sg + row, type<VF>)
        } else {
            static_if (typeinfo sizeof(type<ST>) == 1) {
                if (fmt == KqFmt.q51) return grp_pair_halves(sg + row * 4l, second, type<VF>)
            }
            var v : VF
            for (i in range(typeinfo sizeof(type<VF>) / 4)) {
                let at = row + int64(i)
                static_if (typeinfo sizeof(type<ST>) == 2) {
                    v[i] = f16_to_f32(uint(sg[at]))
                } else {
                    if (fmt == KqFmt.mx4) {
                        let e = uint(sg[at])
                        v[i] = reinterpret<float>(e < 2u ? (0x00200000u << e) : ((e - 1u) << 23u))
                    } else {
                        v[i] = f16_to_f32(uint(vload(sg + at * 2l, type<uint16>)))
                    }
                }
            }
            return v
        }
    }
}

//! the fifth bits of dword group `j` as bytes, all ones where set: `qh` keeps a row's 32-bit word in the row's
//! dword, and byte i of the row's four reads bit 4 j + i of it - sixteen bits up for the block's high half
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private grp_fifth_bits(qh : auto(VU); j, half : int; _b : type<auto(VB)>) : VU {
    let b = half * 2 + j / 2
    let picks = ubyte16(b, b, b, b, 4 + b, 4 + b, 4 + b, 4 + b, 8 + b, 8 + b, 8 + b, 8 + b, 12 + b, 12 + b, 12 + b, 12 + b)
    let low = ubyte16(1, 2, 4, 8, 1, 2, 4, 8, 1, 2, 4, 8, 1, 2, 4, 8)
    let high = ubyte16(16, 32, 64, 128, 16, 32, 64, 128, 16, 32, 64, 128, 16, 32, 64, 128)
    let bit = grp_lanes16(j % 2 == 0 ? low : high, type<VU>)
    return cmp_eq(VU(shuffle(VB(qh), grp_lanes16(picks, type<VU>))) & bit, bit)
}

//! a five-bit weight off a nibble and its fifth bit `set`: Q5_1's code (the nibble, plus 16 where set); Q5_0's level,
//! 16 below - the nibble where set, less 16 where clear, so the bit is the sign and no later test finds it. The 128-bit
//! vector takes the 16 off as an add of the mask's complement; the wider ones select, the faster there.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private grp_five_bit(nibble, set : auto(VU); fmt : auto(F); _b : type<auto(VB)>) : VB {
    if (fmt == KqFmt.q5032) {
        static_if (typeinfo sizeof(type<VB>) == 16) {
            return unsafe(reinterpret<VB>(nibble + ((set ^ VU(255)) & VU(240))))
        } else {
            return unsafe(reinterpret<VB>(select(set, nibble, nibble - VU(16))))
        }
    }
    return VB(nibble | (set & VU(16)))
}

//! minus 128 times the sum of a block's 32 activations: what a dot over weights kept 128 high starts from
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private grp_bias_start(xlo, xhi : auto(XT)) : int {
    let s = idot4(vint8(0), ubyte32(128), unsafe(reinterpret<byte32>(vint8(xlo, xhi))))
    return -(s[0] + s[1] + s[2] + s[3] + s[4] + s[5] + s[6] + s[7])
}

//! `acc` plus the dot of a weight vector and an activation dword in every lane. A plane kept 128 high (`high`) is
//! unsigned as it lies; otherwise the weights are signed or, where `signed_w` is false, unsigned codes
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private grp_dot(acc : auto(VI); w, x : auto(VB); _u : type<auto(VU)>; high, signed_w, maddubs_form : bool) : VI {
    static_if (typeinfo sizeof(type<VB>) != 16) {
        if (high) return idot4(acc, unsafe(reinterpret<VU>(w)), x)
    }
    return rm_dot(acc, w, x, type<VU>, signed_w, maddubs_form)
}

//! activation dword `l` of the sixteen bytes at `p` in every lane. At 128 bits a swizzle of the loaded `sixteen` (a lane
//! read out by number turns back into a broadcast load); wider, a broadcast straight from memory: held in registers, a
//! block's eight sixteens are half of what an AVX2 target has.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def grp_x_dword(sixteen : int4; p : int8 const?; l : int; _b : type<auto(VB)>; _i : type<auto(VI)>) : VB {
    unsafe {
        static_if (typeinfo sizeof(type<VB>) == 16) {
            if (l == 0) return reinterpret<VB>(sixteen.xxxx)
            if (l == 1) return reinterpret<VB>(sixteen.yyyy)
            if (l == 2) return reinterpret<VB>(sixteen.zzzz)
            return reinterpret<VB>(sixteen.wwww)
        } else {
            return reinterpret<VB>(VI(vload(p + int64(4 * l), type<int>)))
        }
    }
}

//! how a stamp walks a grouped plane, passed as one argument
struct GrpWalk {
    mr : int                //! the rows a group keeps side by side
    kstep : int             //! the blocks a step of the K loop takes
    nrsplit : int           //! the tokens a walk over K takes
    bias : int              //! 128 where Q8's plane is kept 128 high
    prefetch : int          //! the bytes ahead Q8's tile asks for each weight line; 0 for none
    maddubs_form : bool     //! the byte-pair multiply-add in place of the one dot
}

//! a block's weights off a row group's plane at `wb`, a vector a dword group of k and row vector. Q8's plane keeps
//! the block as eight dword groups, each `mr` rows of four bytes. A nibble plane keeps four groups of nibble pairs,
//! the low nibbles k 0..15 and the high k 16..31: a table entry each, or with the row's fifth bit a five-bit weight.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private grp_weights(var w : auto(VB)[]; wb : auto(WT) const?; mr, ahead : int; fmt : auto(F); _u : type<auto(VU)>) {
    let vbytes = typeinfo sizeof(type<VB>)
    let rq = mr * 4 / vbytes
    unsafe {
        if (fmt == KqFmt.q8) {
            for (kg in range(8)) {
                for (qd in range(rq)) {
                    w[kg * rq + qd] = vload(wb + int64(kg * 4 * mr + qd * vbytes), type<VB>)
                    if (ahead != 0) {
                        prefetch(wb + int64(kg * 4 * mr + qd * vbytes + ahead))
                    }
                }
            }
            return
        }
        var qh : VU[2]
        if (rm_q5_fmt(fmt)) {
            for (qd in range(rq)) {
                qh[qd] = vload(wb + int64(16 * mr + qd * vbytes), type<VU>)
            }
        }
        for (j in range(4)) {
            for (qd in range(rq)) {
                let c = vload(wb + int64(j * 4 * mr + qd * vbytes), type<VU>)
                let lo = c & VU(15)
                let hi = c >> 4
                if (rm_q5_fmt(fmt)) {
                    w[j * rq + qd] = grp_five_bit(lo, grp_fifth_bits(qh[qd], j, 0, type<VB>), fmt, type<VB>)
                    w[(4 + j) * rq + qd] = grp_five_bit(hi, grp_fifth_bits(qh[qd], j, 1, type<VB>), fmt, type<VB>)
                } else {
                    w[j * rq + qd] = rm_weights(lo, fmt, type<VB>)
                    w[(4 + j) * rq + qd] = rm_weights(hi, fmt, type<VB>)
                }
            }
        }
    }
}

//! block `bi` of a row group against `nt` tokens, a weight dword a row against a token's activation dword whole, folded
//! into `f` under the rows' scales times the token's block scale (Q5_1 adds its minimum times the `xbs` sum before the token's scale). `bias`
//! 128 is Q8's plane kept 128 high: the unsigned dot, started from the activation sum - off `xbs`, or here (`own_start`).
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = wg, noalias = sg, noalias = x, noalias = xs, noalias = xbs)]
def private grp_block(var f : auto(VF)[]; wg : auto(WT) const?; sg : auto(ST) const?; x : int8 const?; xs : float const?; xbs : int const?;
                      n, nb, bi : int64; nt : int; own_start : bool; walk : GrpWalk; fmt : auto(F);
                      _b : type<auto(VB)>; _u : type<auto(VU)>; _i : type<auto(VI)>) {
    let mr = walk.mr
    let bias = walk.bias
    let maddubs_form = walk.maddubs_form
    let rows = typeinfo sizeof(type<VI>) / 4
    let rq = mr / rows
    unsafe {
        var w : VB[16]
        grp_weights(w, wg + bi * int64(mr * grp_block_bytes(fmt)), mr, walk.prefetch, fmt, type<VU>)
        var xv : int4[8]
        var a : VI[8]
        for (t in range(nt)) {
            let xt = x + int64(t) * n + bi * 32l
            xv[2 * t] = vload(xt, type<int4>)
            xv[2 * t + 1] = vload(xt + 16l, type<int4>)
            if (bias != 0) {
                let start = own_start ? grp_bias_start(xv[2 * t], xv[2 * t + 1]) : xbs[int64(t) * nb + bi]
                for (qd in range(rq)) {
                    a[t * rq + qd] = VI(start)
                }
            }
        }
        for (h in range(2)) {
            for (l in range(4)) {
                for (t in range(nt)) {
                    let xb = grp_x_dword(xv[2 * t + h], x + int64(t) * n + bi * 32l + int64(16 * h), l, type<VB>, type<VI>)
                    for (qd in range(rq)) {
                        a[t * rq + qd] = grp_dot(a[t * rq + qd], w[(4 * h + l) * rq + qd], xb, type<VU>, bias != 0, fmt != KqFmt.q51, maddubs_form)
                    }
                }
            }
        }
        var s, m : VF[2]
        for (qd in range(rq)) {
            let row = bi * int64(mr) + int64(qd * rows)
            s[qd] = grp_scales(sg, row, fmt, false, type<VF>)
            if (fmt == KqFmt.q51) {
                m[qd] = grp_scales(sg, row, fmt, true, type<VF>)
            }
        }
        for (t in range(nt)) {
            let q = VF(xs[int64(t) * nb + bi])
            if (fmt == KqFmt.q51) {
                let xsum = VF(float(xbs[int64(t) * nb + bi]))
                for (qd in range(rq)) {
                    f[t * rq + qd] = mad(mad(s[qd], VF(a[t * rq + qd]), m[qd] * xsum), q, f[t * rq + qd])
                }
            } else {
                for (qd in range(rq)) {
                    f[t * rq + qd] = mad(VF(a[t * rq + qd]), s[qd] * q, f[t * rq + qd])
                }
            }
        }
    }
}

//! one row group against `nt` tokens over all of K, `kstep` blocks a step, then the tokens' outputs stored `ystride`
//! floats apart. A step of the 512-bit vector, and of the 128-bit one against several tokens, is left as written:
//! unrolled further, its blocks no longer fit the registers.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = yp, noalias = wg, noalias = sg, noalias = x, noalias = xs, noalias = xbs)]
def private grp_slice(var yp : float?; wg : auto(WT) const?; sg : auto(ST) const?; x : int8 const?; xs : float const?; xbs : int const?;
                      n, nb, ystride : int64; nt : int; own_start : bool; walk : GrpWalk; fmt : auto(F);
                      _b : type<auto(VB)>; _u : type<auto(VU)>; _i : type<auto(VI)>; _f : type<auto(VF)>) {
    let mr = walk.mr
    let kstep = walk.kstep
    let rows = typeinfo sizeof(type<VI>) / 4
    let rq = mr / rows
    var f : VF[8]
    let whole = nb - nb % int64(kstep)
    if (typeinfo sizeof(type<VB>) == 64 || (typeinfo sizeof(type<VB>) == 16 && nt != 1)) {
        for [dont_unroll] (step in range64(whole / int64(kstep))) {
            for (u in range(kstep)) {
                grp_block(f, wg, sg, x, xs, xbs, n, nb, step * int64(kstep) + int64(u), nt, own_start, walk, fmt, type<VB>, type<VU>, type<VI>)
            }
        }
    } else {
        for (step in range64(whole / int64(kstep))) {
            for (u in range(kstep)) {
                grp_block(f, wg, sg, x, xs, xbs, n, nb, step * int64(kstep) + int64(u), nt, own_start, walk, fmt, type<VB>, type<VU>, type<VI>)
            }
        }
    }
    for (bi in range64(whole, nb)) {
        grp_block(f, wg, sg, x, xs, xbs, n, nb, bi, nt, own_start, walk, fmt, type<VB>, type<VU>, type<VI>)
    }
    unsafe {
        for (t in range(nt)) {
            for (qd in range(rq)) {
                vstore(yp + int64(t) * ystride + int64(qd * rows), f[t * rq + qd])
            }
        }
    }
}

//! Y[four tokens from `t0`][the `mr` rows of group `g`] over a group's interleaved plane `wg` and scale plane `sg`,
//! `nrsplit` tokens a walk over K. `xbsp` is the tokens' block sums: the start of a plane kept 128 high, or the
//! sums Q5_1's minimum multiplies.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = yp, noalias = wg, noalias = sg, noalias = xqp, noalias = xsp, noalias = xbsp), arch(at = "../ARCHITECTURE_CPU_KERNELS_TEMPLATES.md#template-walk-shape")]
def grp_tile(var yp : float?; wg : auto(WT) const?; sg : auto(ST) const?; xqp : int8 const?; xsp : float const?; xbsp : int const?;
             n, d, g, t0 : int64; fmt : auto(F); _b : type<auto(VB)>; _u : type<auto(VU)>; _i : type<auto(VI)>; _f : type<auto(VF)>;
             walk : GrpWalk) : void {
    let mr = walk.mr
    let nrsplit = walk.nrsplit
    let nb = n / 32l
    unsafe {
        for (part in range(4 / nrsplit)) {
            let tk = t0 + int64(part * nrsplit)
            grp_slice(yp + tk * d + g * int64(mr), wg, sg, xqp + tk * n, xsp + tk * nb, xbsp + tk * nb, n, nb, d, nrsplit, false, walk, fmt,
                type<VB>, type<VU>, type<VI>, type<VF>)
        }
    }
}

//! rows [rb, re) of a plane of row groups against one token, `kstep` blocks a step; both bounds are multiples of
//! `mr`. `xbsp` is the token's block sums where the format reads them; a plane kept 128 high works its own.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = yp, noalias = wp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def grp_gemv(var yp : float?; wp : auto(WT) const?; sp : auto(ST) const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64;
             fmt : auto(F); _b : type<auto(VB)>; _u : type<auto(VU)>; _i : type<auto(VI)>; _f : type<auto(VF)>;
             walk : GrpWalk) : void {
    let mr = walk.mr
    let nb = n / 32l
    let wstride = int64(grp_block_bytes(fmt)) * nb
    let sstride = int64(grp_scale_elems(fmt)) * nb
    unsafe {
        for (g in range64(rb / int64(mr), re / int64(mr))) {
            let row = g * int64(mr)
            grp_slice(yp + row, wp + row * wstride, sp + row * sstride, xqp, xsp, xbsp, n, nb, 0l, 1, true, walk, fmt,
                type<VB>, type<VU>, type<VI>, type<VF>)
        }
    }
}

//! the bodies a perm of a grouped-plane tile family stamps: the perm's values stand in the trailing parameters

//! Q8's tile. Under the matrix-unit perm a companion bound `form=tile4` is the 512-bit tile over the same plane:
//! four blocks a step, the four tokens one walk, each weight line asked for 2048 bytes ahead.
def template q8q8_tile_template(var yp : float ?; wg : int8 const ?; sg : float const ?; xqp : int8 const ?; xsp : float const ?; xbsp : int const ?; n, d, g, t0 : int64;
        dot : string = "sdot"; width : int = 128; mr : int = 4; kstep : int = 2; nrsplit : int = 4; bias : int = 0; form : string = "tile") : void {
    if (dot == "amx_bf16") {
        if (form == "tile4") {
            grp_tile(yp, wg, sg, xqp, xsp, xbsp, n, d, g, t0, KqFmt.q8, type<byte64>, type<ubyte64>, type<vint16>, type<vfloat16>, GrpWalk(mr = mr, kstep = 4, nrsplit = 4, bias = bias, prefetch = 2048))
        } else {
            amx_bf16_tile(yp, wg, xqp, n, d, g, t0)
        }
        return
    }
    static_if (width == 512) {
        grp_tile(yp, wg, sg, xqp, xsp, xbsp, n, d, g, t0, KqFmt.q8, type<byte64>, type<ubyte64>, type<vint16>, type<vfloat16>, GrpWalk(mr = mr, kstep = kstep, nrsplit = nrsplit, bias = bias, maddubs_form = false))
    } static_elif (width == 256) {
        grp_tile(yp, wg, sg, xqp, xsp, xbsp, n, d, g, t0, KqFmt.q8, type<byte32>, type<ubyte32>, type<vint8>, type<vfloat8>, GrpWalk(mr = mr, kstep = kstep, nrsplit = nrsplit, bias = bias, maddubs_form = dot == "maddubs"))
    } else {
        grp_tile(yp, wg, sg, xqp, xsp, xbsp, n, d, g, t0, KqFmt.q8, type<byte16>, type<ubyte16>, type<int4>, type<float4>, GrpWalk(mr = mr, kstep = kstep, nrsplit = nrsplit, bias = bias, maddubs_form = false))
    }
}

//! what a perm of Q8's family adds to every weight byte of its plane: its `bias`
def template q8q8_wbias_template(bias : int = 0) : int => bias

//! the K bytes a row keeps side by side in a group of Q8's plane: a dword, on every perm
def template q8q8_kgroup_template() : int => 4

//! Q8's one-token rows companion, `gkstep` blocks a step
def template q8q8_gemv_template(var yp : float ?; wp : int8 const ?; sp : float const ?; xqp : int8 const ?; xsp : float const ?; n, rb, re : int64;
        dot : string = "sdot"; width : int = 128; mr : int = 4; gkstep : int = 1; bias : int = 0) : void {
    static_if (width == 512) {
        grp_gemv(yp, wp, sp, xqp, xsp, null, n, rb, re, KqFmt.q8, type<byte64>, type<ubyte64>, type<vint16>, type<vfloat16>, GrpWalk(mr = mr, kstep = gkstep, nrsplit = 1, bias = bias, maddubs_form = false))
    } static_elif (width == 256) {
        grp_gemv(yp, wp, sp, xqp, xsp, null, n, rb, re, KqFmt.q8, type<byte32>, type<ubyte32>, type<vint8>, type<vfloat8>, GrpWalk(mr = mr, kstep = gkstep, nrsplit = 1, bias = bias, maddubs_form = dot == "maddubs"))
    } else {
        grp_gemv(yp, wp, sp, xqp, xsp, null, n, rb, re, KqFmt.q8, type<byte16>, type<ubyte16>, type<int4>, type<float4>, GrpWalk(mr = mr, kstep = gkstep, nrsplit = 1, bias = bias, maddubs_form = false))
    }
}

//! MXFP4's tile over the group's nibble plane `wn` and exponent plane `we`: the Q8 tile's walk, never kept 128 high
def template mx4q8_tile_template(var yp : float ?; wn : uint8 const ?; we : uint8 const ?; xqp : int8 const ?; xsp : float const ?; xbsp : int const ?; n, d, g, t0 : int64;
        dot : string = "sdot"; width : int = 128; mr : int = 4; kstep : int = 2; nrsplit : int = 4) : void {
    static_if (width == 512) {
        grp_tile(yp, wn, we, xqp, xsp, xbsp, n, d, g, t0, KqFmt.mx4, type<byte64>, type<ubyte64>, type<vint16>, type<vfloat16>, GrpWalk(mr = mr, kstep = kstep, nrsplit = nrsplit, maddubs_form = false))
    } static_elif (width == 256) {
        grp_tile(yp, wn, we, xqp, xsp, xbsp, n, d, g, t0, KqFmt.mx4, type<byte32>, type<ubyte32>, type<vint8>, type<vfloat8>, GrpWalk(mr = mr, kstep = kstep, nrsplit = nrsplit, maddubs_form = dot == "maddubs"))
    } else {
        grp_tile(yp, wn, we, xqp, xsp, xbsp, n, d, g, t0, KqFmt.mx4, type<byte16>, type<ubyte16>, type<int4>, type<float4>, GrpWalk(mr = mr, kstep = kstep, nrsplit = nrsplit, maddubs_form = false))
    }
}

//! MXFP4's rows companion
def template mx4q8_gemv_template(var yp : float ?; wn : uint8 const ?; we : uint8 const ?; xqp : int8 const ?; xsp : float const ?; n, rb, re : int64;
        dot : string = "sdot"; width : int = 128; mr : int = 4; gkstep : int = 1) : void {
    static_if (width == 512) {
        grp_gemv(yp, wn, we, xqp, xsp, null, n, rb, re, KqFmt.mx4, type<byte64>, type<ubyte64>, type<vint16>, type<vfloat16>, GrpWalk(mr = mr, kstep = gkstep, nrsplit = 1, maddubs_form = false))
    } static_elif (width == 256) {
        grp_gemv(yp, wn, we, xqp, xsp, null, n, rb, re, KqFmt.mx4, type<byte32>, type<ubyte32>, type<vint8>, type<vfloat8>, GrpWalk(mr = mr, kstep = gkstep, nrsplit = 1, maddubs_form = dot == "maddubs"))
    } else {
        grp_gemv(yp, wn, we, xqp, xsp, null, n, rb, re, KqFmt.mx4, type<byte16>, type<ubyte16>, type<int4>, type<float4>, GrpWalk(mr = mr, kstep = gkstep, nrsplit = 1, maddubs_form = false))
    }
}

//! the tile of a format whose grouped planes are a quant plane and a scale plane of bytes, a block a step; the
//! family's annotation binds `fmt`
def template b32g_tile_template(var yp : float ?; qgp : uint8 const ?; sgp : uint8 const ?; xqp : int8 const ?; xsp : float const ?; xbsp : int const ?; n, d, g, t0 : int64;
        fmt : KqFmt = KqFmt.q51; dot : string = "sdot"; width : int = 128; mr : int = 4; nrsplit : int = 4) : void {
    static_if (width == 512) {
        grp_tile(yp, qgp, sgp, xqp, xsp, xbsp, n, d, g, t0, fmt, type<byte64>, type<ubyte64>, type<vint16>, type<vfloat16>, GrpWalk(mr = mr, kstep = 1, nrsplit = nrsplit, maddubs_form = false))
    } static_elif (width == 256) {
        grp_tile(yp, qgp, sgp, xqp, xsp, xbsp, n, d, g, t0, fmt, type<byte32>, type<ubyte32>, type<vint8>, type<vfloat8>, GrpWalk(mr = mr, kstep = 1, nrsplit = nrsplit, maddubs_form = dot == "maddubs"))
    } else {
        grp_tile(yp, qgp, sgp, xqp, xsp, xbsp, n, d, g, t0, fmt, type<byte16>, type<ubyte16>, type<int4>, type<float4>, GrpWalk(mr = mr, kstep = 1, nrsplit = nrsplit, maddubs_form = false))
    }
}

//! its rows companion
def template b32g_gemv_template(var yp : float ?; qgp : uint8 const ?; sgp : uint8 const ?; xqp : int8 const ?; xsp : float const ?; xbsp : int const ?; n, rb, re : int64;
        fmt : KqFmt = KqFmt.q51; dot : string = "sdot"; width : int = 128; mr : int = 4) : void {
    static_if (width == 512) {
        grp_gemv(yp, qgp, sgp, xqp, xsp, xbsp, n, rb, re, fmt, type<byte64>, type<ubyte64>, type<vint16>, type<vfloat16>, GrpWalk(mr = mr, kstep = 1, nrsplit = 1, maddubs_form = false))
    } static_elif (width == 256) {
        grp_gemv(yp, qgp, sgp, xqp, xsp, xbsp, n, rb, re, fmt, type<byte32>, type<ubyte32>, type<vint8>, type<vfloat8>, GrpWalk(mr = mr, kstep = 1, nrsplit = 1, maddubs_form = dot == "maddubs"))
    } else {
        grp_gemv(yp, qgp, sgp, xqp, xsp, xbsp, n, rb, re, fmt, type<byte16>, type<ubyte16>, type<int4>, type<float4>, GrpWalk(mr = mr, kstep = 1, nrsplit = 1, maddubs_form = false))
    }
}

//! the rows a stamped family's planes group, or the f32 tile's rows: the perm's `mr`
def template grp_layout_template(mr : int = 4) : int => mr
