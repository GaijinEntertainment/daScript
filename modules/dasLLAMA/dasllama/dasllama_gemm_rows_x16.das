options gen2
options indenting = 4
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_gemm_rows_x16 shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_kqformat
require dasllama/dasllama_gemm_schema  // nolint:STYLE030,LINT019 — used by a template body, which compiles only where a perm stamps it
require daslib/f16_cvt
require math  // nolint:STYLE030,LINT019 — used by a template body, which compiles only where a perm stamps it

//! block `i`'s scale off a float plane, or off a plane of halves, widened
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private x16_scale(p : auto(ST) const?; i : int64) : float {
    unsafe {
        static_if (typeinfo sizeof(type<ST>) == 2) {
            return f16_to_f32(uint(p[i]))
        } else {
            return p[i]
        }
    }
}

//! `ntk` tokens from token `t0` of row `row` of a Q8_0 plane: each 32-block's four pair-sum lanes scaled into the
//! token's four float lanes, the lanes summed in order at the row's end
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = yp, noalias = wrow, noalias = srow, noalias = x16, noalias = xsp)]
def private q8x16_tokens(var yp : float?; wrow : int8 const?; srow : auto(ST) const?; x16 : int16 const?; xsp : float const?;
                         n, d, nb, row, t0 : int64; ntk : int) {
    unsafe {
        var facc : float4[4]
        for (bi in range64(nb)) {
            var sums : int4[4]
            for (s in range(4)) {
                let w = short8(vload(wrow + bi * Q8_BLOCK_ELEMS + int64(s * 8), type<byte8>))
                for (u in range(ntk)) {
                    let x = vload(x16 + (t0 + int64(u)) * n + bi * Q8_BLOCK_ELEMS + int64(s * 8), type<short8>)
                    sums[u] = idot2(sums[u], w, x)
                }
            }
            let ws = x16_scale(srow, bi)
            for (u in range(ntk)) {
                let xs = xsp[(t0 + int64(u)) * nb + bi]
                facc[u] += float4(sums[u]) * float4(ws * xs)
            }
        }
        for (u in range(ntk)) {
            let f = facc[u]
            yp[(t0 + int64(u)) * d + row] = f.x + f.y + f.z + f.w
        }
    }
}

//! rows [rb, re) of a Q8_0 plane against `ntok` tokens of a 16-bit activation image, `nt` tokens abreast and the
//! rest one at a time; the scale plane is floats or halves. A generic, so each stamped function holds its own copy.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = yp, noalias = wp, noalias = sp, noalias = x16, noalias = xsp)]
def q8x16_rows(var yp : float?; wp : int8 const?; sp : auto(ST) const?; x16 : int16 const?; xsp : float const?;
               n, d, ntok, rb, re : int64; nt : int) : void {
    let nb = n / Q8_BLOCK_ELEMS
    let tmain = ntok - ntok % int64(nt)
    unsafe {
        for (row in range64(rb, re)) {
            let wrow = wp + row * n
            let srow = sp + row * nb
            var t = 0l
            while (t < tmain) {
                q8x16_tokens(yp, wrow, srow, x16, xsp, n, d, nb, row, t, nt)
                t += int64(nt)
            }
            if (nt > 1) {
                while (t < ntok) {
                    q8x16_tokens(yp, wrow, srow, x16, xsp, n, d, nb, row, t, 1)
                    t ++
                }
            }
        }
    }
}

//! a Q4_K / Q5_K superblock's row weights as scaled int16 at `wdst` - quant q of 32-element sub-block j stored as
//! q * scale j, weight order - and its eight mins as int16 at `mdst`. `sp` is the scale block's twelve packed bytes,
//! six bits a scale and a min; `high_bit` is Q5_K, whose quant takes bit j of the element's byte past the nibbles.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = qp, noalias = sp, noalias = wdst, noalias = mdst)]
def private k45x16_weights(qp : auto(QT) const?; sp : uint8 const?; var wdst, mdst : int16?; high_bit : bool) {
    unsafe {
        var sc : short8[8]
        for (j in range(K45_SUBS)) {
            let sm = k4_sc_mn(sp, int64(j))
            mdst[j] = int16(sm.y)
            sc[j] = short8(sm.x)
        }
        for (h in range(2)) {
            var hb : ubyte16
            if (high_bit) {
                hb = vload(qp + K4_QSB + int64(h * 16), type<ubyte16>)
            }
            for (js in range(4)) {
                let q = vload(qp + int64(js * 32 + h * 16), type<ubyte16>)
                for (hi in range(2)) {
                    let j = js * 2 + hi
                    var nib = hi == 0 ? q & ubyte16(15) : q >> 4
                    if (high_bit) {
                        nib |= ((hb >> j) & ubyte16(1)) << 4
                    }
                    vstore(wdst + int64(j * 32 + h * 16), short8(ushort8(nib.lo)) * sc[j])
                    vstore(wdst + int64(j * 32 + h * 16 + 8), short8(ushort8(nib.hi)) * sc[j])
                }
            }
        }
    }
}

//! a Q6_K superblock's row weights as scaled int16 at `wdst`: quant q of 16-element sub-block j stored as
//! (q - 32) * scale j, weight order; `sp` is its sixteen signed scales
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = qp, noalias = sp, noalias = wdst)]
def private k6x16_weights(qp : auto(QT) const?; sp : uint8 const?; var wdst : int16?) {
    unsafe {
        for (half in range(2)) {
            for (g in range(4)) {
                for (part in range(2)) {
                    let ql = vload(qp + int64(half * 64 + (g & 1) * 32 + part * 16), type<ubyte16>)
                    let qh = vload(qp + K6_QL_BYTES + int64(half) * (K6_QH_BYTES / 2l) + int64(part * 16), type<ubyte16>)
                    let lo = g < 2 ? ql & ubyte16(15) : ql >> 4
                    let q = byte16((lo | (((qh >> (g * 2)) & ubyte16(3)) << 4)) - ubyte16(32))
                    let sc = short8(int(int8(sp[half * 8 + g * 2 + part])))
                    let at = int64((half * 4 + g) * 32 + part * 16)
                    vstore(wdst + at, short8(q.lo) * sc)
                    vstore(wdst + at + 8l, short8(q.hi) * sc)
                }
            }
        }
    }
}

//! `ntk` tokens from token `t0` of row `row`: each superblock's dots against the scaled row, then the float fold in
//! `dot_kq`'s order; `mins` adds the Q4_K scale block's second term, the mins against the 32-element sums
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = yp, noalias = x16, noalias = xsp, noalias = xb16, noalias = wrow, noalias = mrow, noalias = frow)]
def private kqx16_tokens(var yp : float?; x16 : auto(XT) const?; xsp : float const?; xb16 : int16 const?; wrow, mrow : int16 const?; frow : float const?;
                         n, d, nsb, nb, row, t0 : int64; ntk : int; mins : bool) {
    unsafe {
        var facc : float[4]
        for (sb in range64(nsb)) {
            var acc : int4[4]
            for (k in range64(KQ_SB_ELEMS / 8l)) {
                let w = vload(wrow + sb * KQ_SB_ELEMS + k * 8l, type<short8>)
                for (u in range(ntk)) {
                    let x = vload(x16 + (t0 + int64(u)) * n + sb * KQ_SB_ELEMS + k * 8l, type<short8>)
                    acc[u] = idot2(acc[u], w, x)
                }
            }
            let dd = frow[sb * 2l]
            for (u in range(ntk)) {
                let tk = t0 + int64(u)
                let d8 = xsp[tk * nsb + sb]
                let a = acc[u]
                var f = facc[u] + float(a.x + a.y + a.z + a.w) * (dd * d8)
                if (mins) {
                    let b = idot2(vload(mrow + sb * 8l, type<short8>), vload(xb16 + tk * nb + sb * 8l, type<short8>))
                    f -= float(b.x + b.y + b.z + b.w) * (frow[sb * 2l + 1l] * d8)
                }
                facc[u] = f
            }
        }
        for (u in range(ntk)) {
            yp[(t0 + int64(u)) * d + row] = facc[u]
        }
    }
}

//! rows [rb, re) of a disk-order K-quant plane (`bits` 4, 5 or 6) against `ntok` tokens of a 16-bit activation image,
//! `nt` abreast and the rest one at a time. A row's weights build once into `scratch`: the scaled int16 weights, then
//! eight int16 mins a superblock, then two float scales a superblock. A generic over its quant plane: a copy a stamp.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = yp, noalias = kqp, noalias = ksp, noalias = x16, noalias = xsp, noalias = xb16, noalias = scratch)]
def kqx16_rows(var yp : float?; kqp : auto(QT) const?; ksp : uint8 const?; x16 : int16 const?; xsp : float const?; xb16 : int16 const?; var scratch : uint8?;
               n, d, ntok, rb, re : int64; nt, bits : int) : void {
    let k6 = bits == 6
    var qsb = K4_QSB
    var ssb = K4_SSB
    var d_at = 0l
    if (bits == 5) {
        qsb = K5_QSB
    } elif (k6) {
        qsb = K6_QSB
        ssb = K6_SSB
        d_at = K6_D_AT
    }
    let nsb = n / KQ_SB_ELEMS
    let nb = n / KQ_B32_ELEMS
    let tmain = ntok - ntok % int64(nt)
    unsafe {
        var wrow = reinterpret<int16?>(scratch)
        var mrow = wrow + n
        var frow = reinterpret<float?>(mrow + nsb * 8l)
        for (row in range64(rb, re)) {
            let kqrow = kqp + row * nsb * qsb
            let ksrow = ksp + row * nsb * ssb
            for (sb in range64(nsb)) {
                let sp = ksrow + sb * ssb
                frow[sb * 2l] = f16_to_f32(uint(vload(sp + d_at, type<uint16>)))
                if (k6) {
                    k6x16_weights(kqrow + sb * qsb, sp, wrow + sb * KQ_SB_ELEMS)
                } else {
                    frow[sb * 2l + 1l] = f16_to_f32(uint(vload(sp + 2l, type<uint16>)))
                    k45x16_weights(kqrow + sb * qsb, sp + K45_HEAD_BYTES, wrow + sb * KQ_SB_ELEMS, mrow + sb * 8l, bits == 5)
                }
            }
            var t = 0l
            while (t < tmain) {
                kqx16_tokens(yp, x16, xsp, xb16, wrow, mrow, frow, n, d, nsb, nb, row, t, nt, !k6)
                t += int64(nt)
            }
            if (nt > 1) {
                while (t < ntok) {
                    kqx16_tokens(yp, x16, xsp, xb16, wrow, mrow, frow, n, d, nsb, nb, row, t, 1, !k6)
                    t ++
                }
            }
        }
    }
}

//! the bodies a perm of the K-quant 16-bit rows families stamps, one a format: `nt` is the perm's
def template k4x16_rows_template(var yp : float ?; kqp : uint8 const ?; ksp : uint8 const ?; x16 : int16 const ?; xsp : float const ?; xb16 : int16 const ?;
                                 var _scratch : uint8?; n, d, ntok, rb, re : int64; nt : int = 4) : void {
    kqx16_rows(yp, kqp, ksp, x16, xsp, xb16, _scratch, n, d, ntok, rb, re, nt, 4)
}

def template k5x16_rows_template(var yp : float ?; kqp : uint8 const ?; ksp : uint8 const ?; x16 : int16 const ?; xsp : float const ?; xb16 : int16 const ?;
                                 var _scratch : uint8?; n, d, ntok, rb, re : int64; nt : int = 4) : void {
    kqx16_rows(yp, kqp, ksp, x16, xsp, xb16, _scratch, n, d, ntok, rb, re, nt, 5)
}

def template k6x16_rows_template(var yp : float ?; kqp : uint8 const ?; ksp : uint8 const ?; x16 : int16 const ?; xsp : float const ?; _xb16 : int16 const ?;
                                 var _scratch : uint8?; n, d, ntok, rb, re : int64; nt : int = 4) : void {
    kqx16_rows(yp, kqp, ksp, x16, xsp, _xb16, _scratch, n, d, ntok, rb, re, nt, 6)
}

//! the body a perm of the q8 16-bit rows family stamps, for either scale plane: `nt` is the perm's
def template q8x16_rows_template(var yp : float ?; wp : int8 const ?; sp : float const ?; x16 : int16 const ?; xsp : float const ?;
                                 n, d, ntok, rb, re : int64; nt : int = 4) : void {
    q8x16_rows(yp, wp, sp, x16, xsp, n, d, ntok, rb, re, nt)
}
