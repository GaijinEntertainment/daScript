options gen2
options indenting = 4

module jit_x64_intrin_vmath shared public

require asm/asm_x64
require asm/asm_x64_vec
require asm/jit_x64_frame
require asm/jit_x64_intrin_math
require daslib/ast_boost

//! the functions of `math` the runtime computes by polynomial: each
//! follows the runtime's own steps, so that it gives the same bits

//! `pow_est(x, y)` of float vectors, as the runtime's v_pow: 2 to the
//! power of log2(x) * y, with its polynomial estimates of log2 and of
//! 2 to a fraction, and 1 in every lane where y is 0
def power_estimate(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (math_shape(expr.arguments[0]._type) != MathShape.lanes)
    assume a = f.prog.a
    let ly = f->take(expr.arguments[1])
    let x = own(f, expr, f->take(expr.arguments[0]))
    let y = own(f, expr, ly)
    let held = own(f, expr)
    log2_estimate(f, x, held)
    a |> sse(Sse.mulps, Reg.xmm0, y)
    exp2_of(f, x, held)
    a |> sse(Sse.xorps, Reg.xmm1, Reg.xmm1)
    a |> cmpps(y, Reg.xmm1, 0)
    f->spread(Reg.xmm1, f->every(ONE))
    a |> sse(Sse.andps, Reg.xmm1, y)
    a |> sse(Sse.andnps, y, x)
    a |> sse(Sse.orps, y, Reg.xmm1)
    f->release_reg(x)
    f->release_reg(held)
    float_done(f, expr, y)
    return true
}

//! the polynomial `coefficients` of `at`, highest first, into xmm0:
//! each step a product and a sum rounded on their own, as the
//! runtime's POLY macros evaluate it
def private polynomial(var f : JitFrame; at : Reg; coefficients : array<uint>) {
    assume a = f.prog.a
    f->spread(Reg.xmm0, f->every(coefficients[0]))
    for (i in range(1, length(coefficients))) {
        a |> sse(Sse.mulps, Reg.xmm0, at)
        f->spread(Reg.xmm1, f->every(coefficients[i]))
        a |> sse(Sse.addps, Reg.xmm0, Reg.xmm1)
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
    polynomial(f, x, [0xbd0d0cc5u, 0x3ea2ecddu, 0xbf9da2c9u, 0x4026537bu, 0xc054bfadu,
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
    polynomial(f, held, [0x3af61905u, 0x3c134806u, 0x3d64aa23u, 0x3e75ead4u, 0x3f31727bu,
                         0x3f7fffffu])
    a |> sse(Sse.mulps, Reg.xmm0, x)
    a |> sse(Sse.xorps, Reg.xmm1, Reg.xmm1)
    a |> cmpps(held, Reg.xmm1, 0)
    a |> sse(Sse.andps, x, held)
    a |> sse(Sse.andnps, held, Reg.xmm0)
    a |> sse(Sse.orps, x, held)
}
