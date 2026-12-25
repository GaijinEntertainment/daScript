options gen2
options indenting = 4

module jit_x64_intrin_vmath shared public

require asm/asm_x64
require asm/asm_x64_vec
require asm/jit_x64_frame
require asm/jit_x64_intrin_math
require daslib/ast_boost

//! the functions of `math` the runtime computes by polynomial: each
//! follows the runtime's own steps, so that it gives the same bits.
//! `tanh` alone has no polynomial there and follows the LLVM JIT's

let private SIGN = 0x80000000u
let private MAGNITUDE = 0x7fffffffu

//! `d` where a lane of `mask` is all ones and `other` where it is 0,
//! into `d`; `mask` is spent
def private keep_where(var f : JitFrame; d, mask, other : Reg) {
    f.prog.a |> sse(Sse.andps, d, mask)
    f.prog.a |> sse(Sse.andnps, mask, other)
    f.prog.a |> sse(Sse.orps, d, mask)
}

//! `d` times `m` plus `c` into `d`, as the runtime's v_madd: rounded
//! once where it is `fused`, the product and the sum each on its own
//! where it is not
def private times_plus(var f : JitFrame; d, m, c : Reg; fused : bool) {
    if (fused) {
        f.prog.a |> fma(Fma.madd213ps, d, m, c)
    } else {
        f.prog.a |> sse(Sse.mulps, d, m)
        f.prog.a |> sse(Sse.addps, d, c)
    }
}

//! `op d, c` with `c` in every 32-bit lane
def private by(var f : JitFrame; op : Sse; d : Reg; c : uint) {
    f->spread(Reg.xmm1, f->every(c))
    f.prog.a |> sse(op, d, Reg.xmm1)
}

//! `pow_est(x, y)` and `pow(x, y)` of float vectors, as the runtime's
//! v_pow: 2 to the power of log2(x) * y, with its polynomial
//! estimates of log2 and of 2 to a fraction, and 1 in every lane
//! where y is 0. `pow` then takes the sign of x where y cut to an
//! integer is odd
def power_estimate(var f : JitFrame; expr : ExprCall const?) : bool {
    assume a = f.prog.a
    let ly = f->take(expr.arguments[1])
    let x = own(f, expr, f->take(expr.arguments[0]))
    let y = own(f, expr, ly)
    let held = own(f, expr)
    let signed = expr.func.name == "pow"
    let sign = signed ? own(f, expr) : Reg.none
    if (signed) {
        a |> sse(Sse.cvttps2dq, sign, y)
        by(f, Sse.pand, sign, 1u)
        a |> pshift(Sse.pslld, sign, 31)
        a |> sse(Sse.andps, sign, x)
    }
    log2_estimate(f, x, held)
    a |> sse(Sse.mulps, Reg.xmm0, y)
    exp2_of(f, x, held)
    a |> sse(Sse.xorps, Reg.xmm1, Reg.xmm1)
    a |> cmpps(y, Reg.xmm1, 0)
    f->spread(Reg.xmm1, f->every(ONE))
    a |> sse(Sse.andps, Reg.xmm1, y)
    a |> sse(Sse.andnps, y, x)
    a |> sse(Sse.orps, y, Reg.xmm1)
    if (signed) {
        a |> sse(Sse.xorps, y, sign)
        f->release_reg(sign)
    }
    f->release_reg(x)
    f->release_reg(held)
    float_done(f, expr, y)
    return true
}

//! `exp2`, `exp`, `log2` and `log` of float vectors, as the runtime's
//! v_exp2, v_exp - 2 to the power of x * log2(e) - v_log2_est_p5 and
//! v_log, that estimate times ln 2
def exponent_logarithm(var f : JitFrame; expr : ExprCall const?) : bool {
    assume a = f.prog.a
    let name = string(expr.func.name)
    let x = own(f, expr, f->take(expr.arguments[0]))
    let held = own(f, expr)
    if (name == "exp2" || name == "exp") {
        a |> sse(Sse.movaps, Reg.xmm0, x)
        if (name == "exp") {
            by(f, Sse.mulps, Reg.xmm0, 0x3fb8aa3bu)
        }
        exp2_of(f, x, held)
    } else {
        log2_estimate(f, x, held)
        if (name == "log") {
            by(f, Sse.mulps, Reg.xmm0, 0x3f317218u)
        }
        a |> sse(Sse.movaps, x, Reg.xmm0)
    }
    f->release_reg(held)
    float_done(f, expr, x)
    return true
}

//! `sin` and `cos` of float vectors, as the runtime's v_sincos: the
//! quadrant q of x * 2/pi rounded away from zero, x less q * pi/2 in
//! the runtime's steps, a polynomial of its square for the sine and
//! one for the cosine, and by q - one further for `cos` - which of
//! the two it is and its sign. The whole part of the scaled x is cut
//! the way the runtime's build cuts it, and each product and sum of
//! its v_madd and v_nmsub is rounded once where that build fuses them
def sine_cosine(var f : JitFrame; expr : ExprCall const?) : bool {
    assume a = f.prog.a
    let x = own(f, expr, f->take(expr.arguments[0]))
    let q = own(f, expr)
    let h = own(f, expr)
    let s = own(f, expr)
    a |> sse(Sse.movaps, Reg.xmm0, x)
    by(f, Sse.mulps, Reg.xmm0, 0x3f22f983u)
    a |> sse(Sse.movaps, h, x)
    by(f, Sse.andps, h, SIGN)
    by(f, Sse.orps, h, 0x3f000000u)
    a |> sse(Sse.addps, Reg.xmm0, h)
    a |> sse(Sse.cvttps2dq, q, Reg.xmm0)
    if (f.prog.vecmath_sse >= 4) {
        a |> roundps(Reg.xmm0, Reg.xmm0, 11)
    } else {
        a |> sse(Sse.cvtdq2ps, Reg.xmm0, q)
    }
    let fused = f.prog.vecmath_fma
    if (fused) {
        for (part in fixed_array(0x3fc90fdau, 0x33a22169u)) {
            f->spread(Reg.xmm1, f->every(part))
            a |> fma(Fma.nmadd231ps, x, Reg.xmm0, Reg.xmm1)
        }
    } else {
        let split = f.prog.vecmath_sincos_split
        let parts = fixed_array(split ? 0x3fc90000u : 0x3fc90fdau, 0x39fda000u)
        for (i in range(split ? 2 : 1)) {
            a |> sse(Sse.movaps, h, Reg.xmm0)
            by(f, Sse.mulps, h, parts[i])
            a |> sse(Sse.subps, x, h)
        }
        by(f, Sse.mulps, Reg.xmm0, 0x33a22169u)
        a |> sse(Sse.subps, x, Reg.xmm0)
    }
    a |> sse(Sse.movaps, h, x)
    a |> sse(Sse.mulps, h, h)
    polynomial(f, Reg.xmm0, h, [0xbab24993u, 0x3d2aa036u, 0xbeffffdfu, ONE], fused)
    polynomial(f, s, h, [0xb94c8c6eu, 0x3c088342u, 0xbe2aaaa1u], fused)
    a |> sse(Sse.mulps, h, x)
    times_plus(f, s, h, x, fused)
    by(f, Sse.pand, q, 3u)
    if (expr.func.name == "cos") {
        by(f, Sse.paddd, q, 1u)
    }
    a |> sse(Sse.movaps, h, q)
    by(f, Sse.pand, h, 1u)
    a |> sse(Sse.pxor, x, x)
    a |> sse(Sse.pcmpeqd, h, x)
    keep_where(f, s, h, Reg.xmm0)
    by(f, Sse.pand, q, 2u)
    a |> sse(Sse.pcmpeqd, q, x)
    by(f, Sse.andnps, q, SIGN)
    a |> sse(Sse.xorps, s, q)
    f->release_reg(x)
    f->release_reg(q)
    f->release_reg(h)
    float_done(f, expr, s)
    return true
}

//! `tan` of float vectors, as the runtime's v_tan: the octant q of
//! |x| * 4/pi rounded up to even, |x| less q * pi/4 in three steps, a
//! polynomial of its square - the reduced x itself up to 1e-4 - its
//! negated reciprocal in every second octant pair, and the sign of x.
//! |x| is x with its sign bit cleared, the LLVM JIT's too: a build of
//! the runtime that takes the larger of x and -x differs at -0. The
//! reduced x takes the sign, and every step after it is odd in x, so
//! the answer has it; four registers of the pool are all Windows has.
//! Each product and sum of its v_madd is rounded once where the
//! runtime's build fuses them
def tangent(var f : JitFrame; expr : ExprCall const?) : bool {
    assume a = f.prog.a
    let x = own(f, expr, f->take(expr.arguments[0]))
    let q = own(f, expr)
    let h = own(f, expr)
    let y = own(f, expr)
    a |> sse(Sse.movaps, y, x)
    by(f, Sse.andps, y, SIGN)
    by(f, Sse.andps, x, MAGNITUDE)
    a |> sse(Sse.movaps, Reg.xmm0, x)
    by(f, Sse.mulps, Reg.xmm0, 0x3fa2f983u)
    f->spread(h, f->every(0x38d1b717u))
    a |> cmpps(h, x, 1)
    a |> sse(Sse.cvttps2dq, q, Reg.xmm0)
    by(f, Sse.paddd, q, 1u)
    by(f, Sse.pand, q, 0xfffffffeu)
    a |> sse(Sse.cvtdq2ps, Reg.xmm0, q)
    let fused = f.prog.vecmath_fma
    for (step in fixed_array(0xbf490000u, 0xb97da000u, 0xb3222169u)) {
        f->spread(Reg.xmm1, f->every(step))
        if (fused) {
            a |> fma(Fma.madd231ps, x, Reg.xmm0, Reg.xmm1)
        } else {
            a |> sse(Sse.mulps, Reg.xmm1, Reg.xmm0)
            a |> sse(Sse.addps, x, Reg.xmm1)
        }
    }
    a |> sse(Sse.xorps, x, y)
    a |> sse(Sse.movaps, Reg.xmm0, x)
    a |> sse(Sse.mulps, Reg.xmm0, Reg.xmm0)
    polynomial(f, y, Reg.xmm0, [0x3c19c53bu, 0x3b4c779cu, 0x3cc821b5u, 0x3d5ac5c9u, 0x3e0896ddu,
                                0x3eaaaa6fu], fused)
    a |> sse(Sse.mulps, y, Reg.xmm0)
    times_plus(f, y, x, x, fused)
    keep_where(f, y, h, x)
    by(f, Sse.pand, q, 2u)
    a |> sse(Sse.pxor, h, h)
    a |> sse(Sse.pcmpeqd, q, h)
    f->spread(Reg.xmm0, f->every(0xbf800000u))
    a |> sse(Sse.divps, Reg.xmm0, y)
    keep_where(f, y, q, Reg.xmm0)
    f->release_reg(x)
    f->release_reg(q)
    f->release_reg(h)
    float_done(f, expr, y)
    return true
}

//! `tanh` of float vectors, the LLVM JIT's: (t - 1) / (t + 1) for t
//! the polynomial e to the power of 2x, x held to [-9, 9] where the
//! quotient is already 1 or -1; x times a polynomial of its square
//! where |x| is below 1/4, since the quotient cancels there; and a
//! NaN as it is. The runtime calls C's tanh a lane, so the answers
//! differ from its by the error of the polynomials. Each product and
//! sum rounds on its own, where the LLVM JIT fuses them on a host
//! that can
def hyperbolic_tangent(var f : JitFrame; expr : ExprCall const?) : bool {
    assume a = f.prog.a
    let x = own(f, expr, f->take(expr.arguments[0]))
    let z = own(f, expr)
    let n = own(f, expr)
    let u = own(f, expr)
    a |> sse(Sse.movaps, Reg.xmm0, x)
    by(f, Sse.minps, Reg.xmm0, 0x41100000u)
    by(f, Sse.maxps, Reg.xmm0, 0xc1100000u)
    a |> sse(Sse.addps, Reg.xmm0, Reg.xmm0)
    //! z: the power times log2(e), plus the number that rounds the sum
    //! to a whole one and leaves it in the low bits; n: that whole number
    a |> sse(Sse.movaps, z, Reg.xmm0)
    by(f, Sse.mulps, z, 0x3fb8aa3bu)
    by(f, Sse.addps, z, 0x4b400000u)
    a |> sse(Sse.movaps, n, z)
    by(f, Sse.subps, n, 0x4b400000u)
    //! n: the power less n * ln 2, taken in two parts
    a |> sse(Sse.movaps, u, n)
    by(f, Sse.mulps, u, 0xbf317200u)
    a |> sse(Sse.addps, u, Reg.xmm0)
    by(f, Sse.mulps, n, 0xb5bfbe8eu)
    a |> sse(Sse.addps, n, u)
    //! the square of n waits in xmm1 between two constants, so the
    //! four registers of the pool Windows has are enough
    polynomial(f, u, n, [0x3e2aaf33u, 0x3efffedbu])
    polynomial(f, Reg.xmm0, n, [0x3c072010u, 0x3d2b9f17u])
    a |> sse(Sse.movaps, Reg.xmm1, n)
    a |> sse(Sse.mulps, Reg.xmm1, Reg.xmm1)
    a |> sse(Sse.mulps, Reg.xmm0, Reg.xmm1)
    a |> sse(Sse.addps, Reg.xmm0, u)
    a |> sse(Sse.mulps, Reg.xmm0, Reg.xmm1)
    by(f, Sse.mulps, n, 0x3f7ffff6u)
    a |> sse(Sse.addps, Reg.xmm0, n)
    //! z: 2 to the power n, built in the exponent bits; xmm0: e to the
    //! power, then the quotient
    a |> pshift(Sse.pslld, z, 23)
    by(f, Sse.paddd, z, ONE)
    a |> sse(Sse.mulps, Reg.xmm0, z)
    a |> sse(Sse.addps, Reg.xmm0, z)
    a |> sse(Sse.movaps, n, Reg.xmm0)
    by(f, Sse.addps, n, ONE)
    by(f, Sse.subps, Reg.xmm0, ONE)
    a |> sse(Sse.divps, Reg.xmm0, n)
    a |> sse(Sse.movaps, u, x)
    a |> sse(Sse.mulps, u, u)
    polynomial(f, n, u, [0x3cb327a4u, 0xbd5d0dd1u, 0x3e088889u, 0xbeaaaaabu, ONE])
    a |> sse(Sse.mulps, n, x)
    a |> sse(Sse.movaps, z, x)
    by(f, Sse.andps, z, MAGNITUDE)
    f->spread(Reg.xmm1, f->every(0x3e800000u))
    a |> cmpps(z, Reg.xmm1, 1)
    keep_where(f, n, z, Reg.xmm0)
    a |> sse(Sse.movaps, z, x)
    a |> cmpps(z, x, 3)
    keep_where(f, x, z, n)
    f->release_reg(z)
    f->release_reg(n)
    f->release_reg(u)
    float_done(f, expr, x)
    return true
}

//! the polynomial `coefficients` of `at`, highest first, into `d`:
//! each step a product and a sum rounded on their own, as the
//! runtime's POLY macros evaluate it, or with `fused` rounded once,
//! as its v_madd is where the runtime is built with FMA
def private polynomial(var f : JitFrame; d, at : Reg; coefficients : array<uint>;
                       fused : bool = false) {
    f->spread(d, f->every(coefficients[0]))
    for (i in range(1, length(coefficients))) {
        f->spread(Reg.xmm1, f->every(coefficients[i]))
        times_plus(f, d, at, Reg.xmm1, fused)
    }
}

//! the runtime's v_log2_est_p5 of `x` into xmm0: the exponent e as a
//! float, the mantissa m in [1, 2), and p(m) * (m - 1) + e for its
//! polynomial p. `x` is spent, `held` keeps e
def private log2_estimate(var f : JitFrame; x, held : Reg) {
    assume a = f.prog.a
    a |> sse(Sse.movaps, Reg.xmm0, x)
    f->spread(Reg.xmm1, f->every(0x7f800000u))
    a |> sse(Sse.andps, Reg.xmm0, Reg.xmm1)
    a |> pshift(Sse.psrld, Reg.xmm0, 23)
    f->spread(Reg.xmm1, f->every(127u))
    a |> sse(Sse.psubd, Reg.xmm0, Reg.xmm1)
    a |> sse(Sse.cvtdq2ps, held, Reg.xmm0)
    f->spread(Reg.xmm1, f->every(0x007fffffu))
    a |> sse(Sse.andps, x, Reg.xmm1)
    f->spread(Reg.xmm1, f->every(ONE))
    a |> sse(Sse.orps, x, Reg.xmm1)
    polynomial(f, Reg.xmm0, x, [0xbd0d0cc5u, 0x3ea2ecddu, 0xbf9da2c9u, 0x4026537bu, 0xc054bfadu,
                                0x4047691au])
    f->spread(Reg.xmm1, f->every(ONE))
    a |> sse(Sse.subps, x, Reg.xmm1)
    a |> sse(Sse.mulps, Reg.xmm0, x)
    a |> sse(Sse.addps, Reg.xmm0, held)
}

//! the runtime's v_exp2 of xmm0 into `x`: the power held to
//! [-126.99999, 129], its integer part i rounded to nearest from the
//! power less nearly a half, 2^i built in the exponent bits, times
//! its polynomial of the fraction left - or 2^i alone where that
//! fraction is 0
def private exp2_of(var f : JitFrame; x, held : Reg) {
    assume a = f.prog.a
    f->spread(Reg.xmm1, f->every(0x43010000u))
    a |> sse(Sse.minps, Reg.xmm0, Reg.xmm1)
    f->spread(Reg.xmm1, f->every(0xc2fdffffu))
    a |> sse(Sse.maxps, Reg.xmm0, Reg.xmm1)
    a |> sse(Sse.movaps, x, Reg.xmm0)
    f->spread(Reg.xmm1, f->every(0x3effff80u))
    a |> sse(Sse.subps, x, Reg.xmm1)
    a |> sse(Sse.cvtps2dq, x, x)
    a |> sse(Sse.cvtdq2ps, Reg.xmm1, x)
    a |> sse(Sse.subps, Reg.xmm0, Reg.xmm1)
    f->spread(Reg.xmm1, f->every(127u))
    a |> sse(Sse.paddd, x, Reg.xmm1)
    a |> pshift(Sse.pslld, x, 23)
    a |> sse(Sse.movaps, held, Reg.xmm0)
    polynomial(f, Reg.xmm0, held, [0x3af61905u, 0x3c134806u, 0x3d64aa23u, 0x3e75ead4u, 0x3f31727bu,
                                   0x3f7fffffu])
    a |> sse(Sse.mulps, Reg.xmm0, x)
    a |> sse(Sse.xorps, Reg.xmm1, Reg.xmm1)
    a |> cmpps(held, Reg.xmm1, 0)
    keep_where(f, x, held, Reg.xmm0)
}
