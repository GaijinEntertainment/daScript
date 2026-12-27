options gen2
options force_inscope_pod
options indenting = 4

module jit_x64_intrin_x64_avx shared public

require asm/asm_x64
require asm/asm_x64_vec
require asm/jit_x64_frame
require asm/jit_x64_intrin_math
require asm/jit_x64_intrin_common
require daslib/ast_boost

//! the verbs of `daslib/x64_avx`, each named after an instruction and
//! compiled to it, and the half float conversions of `daslib/f16_cvt`

//! `maddubs(u, s)` is pmaddubsw, the sums of the products of two
//! pairs of bytes, unsigned by signed, saturated to 16 bits; and
//! `sign_apply(x, w)` is psignb, each byte of x negated where the
//! byte of w is negative and cleared where it is zero. Both work
//! each 16 bytes on their own, so a wide vector takes them a step at
//! a time
def byte_pairs(var f : JitFrame; expr : ExprCall const?) : bool =>
    binary_lanes(f, expr, expr.func.name == "maddubs" ? Sse38.pmaddubsw : Sse38.psignb)

//! true for a verb of `daslib/x64_avx` that works 32 bytes in ymm
//! registers and so has its instructions under AVX2 alone
def takes_ymm_bytes(name : string) : bool =>
    (name == "dot32" || name == "dot32_ps" || name == "dot32_acc8" || name == "dot32_mx4"
        || name == "mx4_dequant32")

//! true for a verb of `daslib/x64_avx` that has a handler in code
//! built for `features`: any but one that works 32 bytes without AVX2
def verb_is_built(name : string; features : CpuFeatures) : bool =>
    features.avx2 || !takes_ymm_bytes(name)

//! the sums of each four products of the signed bytes of `w` and `x`,
//! a 32-bit lane each, into `w`; both are scratch registers of one
//! width and both are spent. x86 multiplies an unsigned byte by a
//! signed one, so w gives its magnitude and x takes w's sign: psignb,
//! pabsb, pmaddubsw - whose sums of two never saturate while no byte
//! of x is -128 - and pmaddwd by ones
def private quad_dots(var f : JitFrame; w, x : Reg) {
    f->lane_op38(Sse38.psignb, x, x, w)
    f.prog.a |> sse38(Sse38.pabsb, w, w)
    f->lane_op38(Sse38.pmaddubsw, w, w, x)
    f->spread(vec_of(x, 128), f->every(0x00010001u))
    f->both_halves(x, bits_of(w) / 8)
    f->lane_op(Sse.pmaddwd, w, w, x)
}

//! the 32 bytes the 16 bytes at `wn` name, into ymm0: byte j is the
//! byte of the 16 at `lut` that the low four bits of wn's byte j
//! pick, byte 16 + j the one its high four bits pick. One vpshufb,
//! the table in both halves of its register. `t` is a register of the
//! pool
def private nibbles_looked_up(var f : JitFrame; lut, wn : Loc; t : Reg) {
    assume a = f.prog.a
    let wide = vec_of(t, 256)
    a |> sse(Sse.movups, Reg.xmm1, mem(f->read_reg(wn, 0)))
    a |> sse(Sse.movaps, t, Reg.xmm1)
    a |> pshift(Sse.psrlw, t, 4)
    a |> vinsertf128(Reg.ymm1, t, 1)
    f->spread(t, f->every(0x0f0f0f0fu))
    f->both_halves(t, 32)
    a |> sse(Sse.pand, Reg.ymm1, Reg.ymm1, wide)
    a |> sse(Sse.movups, Reg.xmm0, mem(f->read_reg(lut, 0)))
    f->both_halves(Reg.xmm0, 32)
    a |> sse38(Sse38.pshufb, Reg.ymm0, Reg.ymm0, Reg.ymm1)
}

//! the signed bytes at `x` into `r1` and, unless `r0` holds its bytes
//! already, those at `w` into `r0`; then the sums of each four of
//! their products in `r0`. Both pointers are released
def private dot_at(var f : JitFrame; w, x : Loc; r0, r1 : Reg; loaded : bool) {
    if (!loaded) {
        f.prog.a |> sse(Sse.movups, r0, mem(f->read_reg(w, 0)))
    }
    f.prog.a |> sse(Sse.movups, r1, mem(f->read_reg(x, 0)))
    f->release(w)
    f->release(x)
    quad_dots(f, r0, r1)
}

//! the dots of `daslib/x64_avx` over signed bytes behind pointers,
//! exact in 32 bits: `dot4` of 16 bytes, four sums of four products;
//! `dot32` of 32 bytes, the eight sums folded to four, the upper half
//! onto the lower; `dot32_ps` those four as floats times a scale;
//! `dot32_mx4` with the bytes of w looked up by the nibbles at `wn`.
//! Each adds to the accumulator it is given. The 32-byte ones need
//! AVX2, and a constant pointer leaves the call to the body
def byte_dots(var f : JitFrame; expr : ExprCall const?) : bool {
    let name = string(expr.func.name)
    let wide = name != "dot4"
    return false if (!verb_is_built(name, f.prog.features))
    for (arg in expr.arguments) {
        return false if (f->peek(arg).kind == LocKind.imm && arg._type.isPointer)
    }
    assume a = f.prog.a
    let count = length(expr.arguments)
    let scaled = name == "dot32_ps"
    let scale = scaled ? f->take(expr.arguments[count - 1]) : Loc()
    let x = f->take(expr.arguments[scaled ? count - 2 : count - 1])
    let w = f->take(expr.arguments[scaled ? count - 3 : count - 2])
    let lut = name == "dot32_mx4" ? f->take(expr.arguments[1]) : Loc()
    let acc = own(f, expr, f->take(expr.arguments[0]))
    let r0 = wide ? Reg.ymm0 : Reg.xmm0
    let r1 = wide ? Reg.ymm1 : Reg.xmm1
    if (name == "dot32_mx4") {
        let t = own(f, expr)
        nibbles_looked_up(f, lut, w, t)
        f->release_reg(t)
        f->release(lut)
    }
    dot_at(f, w, x, r0, r1, name == "dot32_mx4")
    if (wide) {
        a |> vextractf128(Reg.xmm1, Reg.ymm0, 1)
        a |> sse(Sse.paddd, Reg.xmm0, Reg.xmm1)
    }
    if (scaled) {
        a |> sse(Sse.cvtdq2ps, Reg.xmm0, Reg.xmm0)
        f->spread(Reg.xmm1, scale)
        f->release(scale)
        a |> sse(Sse.mulps, Reg.xmm0, Reg.xmm1)
        a |> sse(Sse.addps, acc, Reg.xmm0)
    } else {
        a |> sse(Sse.paddd, acc, Reg.xmm0)
    }
    float_done(f, expr, acc)
    return true
}

//! `dot32_acc8(acc, w, x, s)`: the eight sums of four products of the
//! 32 signed bytes at `w` and `x`, as floats times `s`, added to the
//! eight floats at `acc`. AVX2
def byte_dots_to_floats(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (!verb_is_built(string(expr.func.name), f.prog.features))
    for (i in range(3)) {
        return false if (f->peek(expr.arguments[i]).kind == LocKind.imm)
    }
    assume a = f.prog.a
    let scale = f->take(expr.arguments[3])
    let x = f->take(expr.arguments[2])
    let w = f->take(expr.arguments[1])
    let acc = f->take(expr.arguments[0])
    dot_at(f, w, x, Reg.ymm0, Reg.ymm1, false)
    a |> sse(Sse.cvtdq2ps, Reg.ymm0, Reg.ymm0)
    f->spread(Reg.xmm1, scale)
    f->release(scale)
    f->both_halves(Reg.xmm1, 32)
    a |> sse(Sse.mulps, Reg.ymm0, Reg.ymm0, Reg.ymm1)
    let at = mem(f->read_reg(acc, 0))
    a |> sse(Sse.movups, Reg.ymm1, at)
    a |> sse(Sse.addps, Reg.ymm0, Reg.ymm1, Reg.ymm0)
    a |> sse_store(Sse.movups, at, Reg.ymm0)
    f->release(acc)
    f->done(expr)
    return true
}

//! `mx4_dequant32(lut, wn, dst)`: the 32 bytes the nibbles of the 16
//! at `wn` pick from the 16 at `lut`, written at `dst`. AVX2
def nibble_bytes(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (!verb_is_built(string(expr.func.name), f.prog.features))
    for (arg in expr.arguments) {
        return false if (f->peek(arg).kind == LocKind.imm)
    }
    let dst = f->take(expr.arguments[2])
    let wn = f->take(expr.arguments[1])
    let lut = f->take(expr.arguments[0])
    let t = f->pool_reg(128, true)
    if (t == Reg.none) {
        f->fail("mx4_dequant32: no free register", expr.at)
        return true
    }
    nibbles_looked_up(f, lut, wn, t)
    f->release_reg(t)
    f->release(lut)
    f->release(wn)
    f.prog.a |> sse_store(Sse.movups, mem(f->read_reg(dst, 0)), Reg.ymm0)
    f->release(dst)
    f->done(expr)
    return true
}

//! `f16_to_f32(h)` and `f32_to_f16(f)` of `daslib/f16_cvt` where the
//! code is built for F16C: vcvtph2ps of the low 16 bits, and
//! vcvtps2ph rounded to the nearest, ties to even, which is what the
//! functions' own bodies compute for every number. False where it is
//! not, and the body is called
def half_bits(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (!f.prog.features.f16c)
    let v = f->take(expr.arguments[0])
    if (expr.func.name == "f16_to_f32") {
        f->half_to_float(expr, v)
    } else {
        f->float_to_half(expr, v, 32)
    }
    return true
}
