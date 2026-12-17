options gen2
options indenting = 4

module jit_x64_intrin_math shared public

require asm/asm_x64
require asm/jit_x64_frame
require asm/jit_x64_intrin_common
require daslib/ast_boost
require daslib/rtti

//! the intrinsics of `math`: the lane-by-lane arithmetic of floats,
//! doubles and integers, roots, estimates, rounding, and the dot,
//! reduce and cross products of float vectors

//! how a float value is worked on: a float in lane 0 of a register, a
//! double in its low 8 bytes, or a vector of floats in every lane
enum private MathShape {
    none
    f32
    f64
    lanes
}

def private math_shape(t : TypeDeclPtr) : MathShape {
    let b = value_base(t)
    return MathShape.f32 if (b == Type.tFloat)
    return MathShape.f64 if (b == Type.tDouble)
    return MathShape.lanes if (b == Type.tFloat2 || b == Type.tFloat3 || b == Type.tFloat4)
    return MathShape.none
}

//! the row of `op` for the shape: the scalar row for a float, its
//! double row, or its packed row for a vector
def private arith(op : Sse; s : MathShape) : Sse =>
    s == MathShape.lanes ? packed(op) : sized_sse(op, s == MathShape.f64 ? 64 : 32)

//! a vector of 32-bit integer lanes; the ranges are not
def private int_lanes(t : TypeDeclPtr) : bool => is_int_vector(t) && !is_range(t)

//! a register of the pool the handler writes: `l`'s own, or a fresh
//! one `l` is loaded into, or with no `l` a fresh one for a value the
//! handler keeps. The handler has taken its operands by then, so an
//! empty pool fails the function
def private own(var f : JitFrame; expr : ExprCall const?; l : Loc = Loc(fp = true)) : Reg {
    let r = l.kind == LocKind.none ? f->pool_reg(32, true) : f->pool_own(l)
    return r if (r != Reg.none)
    f->fail("{expr.func.name}: no free register", expr.at)
    return f->scratch(l.bits, l.fp, 0)
}

//! the constant of the blob with every float the one whose bits are
//! `bits32`, or for a double every double the one whose bits are
//! `bits64`
def private constant(var f : JitFrame; s : MathShape; bits32 : uint; bits64 : uint64) : Loc {
    return f->every(bits32) if (s != MathShape.f64)
    let lo = uint(bits64 & 0xfffffffful)
    let hi = uint(bits64 >> 32ul)
    return f->blob(lo, hi, lo, hi, 4)
}

let private ONE = 0x3f800000u
let private ONE64 = 0x3ff0000000000000ul
let private HALF = 0x3f000000u
let private HALF64 = 0x3fe0000000000000ul
let private MAGNITUDE = 0x7fffffffu
let private MAGNITUDE64 = 0x7ffffffffffffffful
let private SIGN64 = 0x8000000000000000ul

//! a lane of all ones becomes 1.0, a lane of zeros stays 0: the top
//! bits of the mask shifted to the exponent of one
def private one_where(var f : JitFrame; r : Reg) {
    f.prog.a |> pshift(Sse.psrld, r, 25)
    f.prog.a |> pshift(Sse.pslld, r, 23)
}

//! the result of a float handler, in the register `d`
def private float_done(var f : JitFrame; expr : ExprCall const?; d : Reg) {
    f->finish(expr, d, scalar_bits(expr._type), lanes_of(expr._type))
}

//! `abs`: a float's sign bit cleared, as fabs and the runtime's
//! vector mask clear it; an integer's negation where it is below
//! zero, so the least integer stays itself; an unsigned value as it
//! is. Vectors of signed integers are pabsb, pabsw and pabsd of their
//! lanes, and wide vectors of floats have the sign bit of every lane
//! cleared
def abs_of(var f : JitFrame; expr : ExprCall const?) : bool {
    let t = expr.arguments[0]._type
    let k = lane_kind(t)
    if (is_whole(t) ? !is_signed(t) : (k.bytes != 0 && !k.signed && !k.fp && !k.half)) {
        same_vector(f, expr)
        return true
    }
    let s = math_shape(t)
    if (s != MathShape.none) {
        let d = own(f, expr, f->take(expr.arguments[0]))
        f->spread(Reg.xmm1, constant(f, s, MAGNITUDE, MAGNITUDE64))
        f.prog.a |> sse(Sse.andps, d, Reg.xmm1)
        float_done(f, expr, d)
        return true
    } elif (is_whole(t)) {
        let bits = scalar_bits(t)
        let d = own(f, expr, f->take(expr.arguments[0]))
        let r = gp(bits, 0)
        f.prog.a |> mov(r, d)
        f.prog.a |> unary(Unary.neg, r)
        f.prog.a |> test(d, d)
        f.prog.a |> cmov(Cond.s, d, r)
        f->finish(expr, d, bits)
        return true
    }
    let vector = lanes_of(t) != 0 || is_small(t) || isWideValue(t)
    return false if (!vector || k.bytes == 0 || k.bytes == 8 || k.half || (k.fp && !isWideValue(t)))
    let row = k.bytes == 1 ? Sse38.pabsb : (k.bytes == 2 ? Sse38.pabsw : Sse38.pabsd)
    return f->lanewise(expr, false, k.fp ? MAGNITUDE : 0u) $(ops, c, _t) {
        f->read_lanes(ops[0], c, Reg.xmm0)
        if (k.fp) {
            f.prog.a |> sse(Sse.andps, Reg.xmm0, Reg.xmm1)
        } else {
            f.prog.a |> sse38(row, Reg.xmm0, Reg.xmm0)
        }
        return Reg.xmm0
    }
}

//! `sign`. A float or a double is 0 where it equals zero, 1 above it,
//! and -1 below it and for a NaN; a vector of floats is 1 above zero,
//! -1 below it, and 0 for a zero and a NaN. An integer is 1, 0 or -1,
//! an unsigned one 1 or 0
def sign_of(var f : JitFrame; expr : ExprCall const?) : bool {
    let t = expr.arguments[0]._type
    let s = math_shape(t)
    let whole = is_whole(t)
    let bits = scalar_bits(t)
    return false if (s == MathShape.none && !whole && !int_lanes(t))
    let d = own(f, expr, f->take(expr.arguments[0]))
    if (s == MathShape.f64) {
        double_sign(f, d)
    } elif (s != MathShape.none) {
        float_sign(f, d, s == MathShape.lanes)
    } elif (whole) {
        int_sign(f, d, bits, is_signed(t))
    } else {
        lanes_sign(f, d, signed_lanes(t))
    }
    if (whole) {
        f->finish(expr, d, bits)
    } else {
        float_done(f, expr, d)
    }
    return true
}

//! the sign of the floats in `d`, into `d`: the lanes above zero and
//! those below it (for a scalar, those not at or above it, which
//! takes in a NaN) give 1.0, and the second also the sign bit
def private float_sign(var f : JitFrame; d : Reg; lanes : bool) {
    assume a = f.prog.a
    if (lanes) {
        a |> sse(Sse.movaps, Reg.xmm1, d)
        a |> sse(Sse.xorps, Reg.xmm0, Reg.xmm0)
        a |> cmpps(Reg.xmm1, Reg.xmm0, 1)
    } else {
        a |> sse(Sse.xorps, Reg.xmm1, Reg.xmm1)
        a |> cmpps(Reg.xmm1, d, 6)
        a |> sse(Sse.xorps, Reg.xmm0, Reg.xmm0)
    }
    a |> cmpps(Reg.xmm0, d, 1)
    a |> sse(Sse.orps, Reg.xmm0, Reg.xmm1)
    one_where(f, Reg.xmm0)
    a |> pshift(Sse.pslld, Reg.xmm1, 31)
    a |> sse(Sse.orps, Reg.xmm0, Reg.xmm1)
    a |> sse(Sse.movaps, d, Reg.xmm0)
}

//! the sign of the double in `d`, into `d`, picked by the flags of
//! its comparison with zero: -1.0, 1.0 above, 0 at, and -1.0 again
//! for a NaN, which sets the zero flag too
def private double_sign(var f : JitFrame; d : Reg) {
    assume a = f.prog.a
    a |> sse(Sse.xorps, Reg.xmm0, Reg.xmm0)
    a |> sse(Sse.ucomisd, d, Reg.xmm0)
    a |> mov(Reg.rax, int64(0xbff0000000000000ul))
    a |> mov(Reg.rcx, int64(ONE64))
    a |> cmov(Cond.a, Reg.rax, Reg.rcx)
    a |> mov(Reg.ecx, 0)
    a |> cmov(Cond.e, Reg.rax, Reg.rcx)
    a |> mov(Reg.rcx, int64(0xbff0000000000000ul))
    a |> cmov(Cond.p, Reg.rax, Reg.rcx)
    a |> movd(d, Reg.rax)
}

//! the sign of the integer in `d`, into `d`: (d > 0) - (d < 0), or
//! d != 0 unsigned
def private int_sign(var f : JitFrame; d : Reg; bits : int; signed : bool) {
    assume a = f.prog.a
    a |> alu(Alu.xor, Reg.eax, Reg.eax)
    a |> alu(Alu.xor, Reg.ecx, Reg.ecx)
    a |> test(d, d)
    a |> setcc(signed ? Cond.g : Cond.ne, Reg.al)
    if (signed) {
        a |> setcc(Cond.l, Reg.cl)
        a |> alu(Alu.sub, Reg.rax, Reg.rcx)
    }
    a |> mov(d, gp(bits, 0))
}

//! the sign of the integer lanes in `d`, into `d`: a lane above zero
//! gives 1 and the sign of one below it -1; an unsigned lane is 1
//! when it is not zero
def private lanes_sign(var f : JitFrame; d : Reg; signed : bool) {
    assume a = f.prog.a
    a |> sse(Sse.pxor, Reg.xmm0, Reg.xmm0)
    if (signed) {
        a |> sse(Sse.movaps, Reg.xmm1, d)
        a |> sse(Sse.pcmpgtd, Reg.xmm1, Reg.xmm0)
        a |> pshift(Sse.psrld, Reg.xmm1, 31)
        a |> pshift(Sse.psrad, d, 31)
        a |> sse(Sse.por, d, Reg.xmm1)
    } else {
        a |> sse(Sse.pcmpeqd, Reg.xmm0, d)
        f->invert(Reg.xmm0, Reg.xmm1)
        a |> pshift(Sse.psrld, Reg.xmm0, 31)
        a |> sse(Sse.movaps, d, Reg.xmm0)
    }
}

//! `min` and `max`. Of floats and doubles minss and maxss are the
//! runtime's `a < b ? a : b` and `a > b ? a : b` with the operands in
//! that order, a NaN and a zero of either sign too; integers compare
//! as signed or unsigned
def min_max(var f : JitFrame; expr : ExprCall const?) : bool {
    let t = expr.arguments[0]._type
    let s = math_shape(t)
    let whole = is_whole(t)
    let bits = scalar_bits(t)
    let least = expr.func.name == "min"
    return false if (s == MathShape.none && !whole && !int_lanes(t))
    let r = f->take(expr.arguments[1])
    let d = own(f, expr, f->take(expr.arguments[0]))
    if (s != MathShape.none) {
        f->float_op(least ? Sse.minss : Sse.maxss, d, r)
    } elif (whole) {
        let other = f->read_reg(r, 1)
        f.prog.a |> alu(Alu.cmp, d, other)
        f.prog.a |> cmov(pick(least, is_signed(t)), d, other)
    } else {
        let row = (signed_lanes(t) ? (least ? Sse38.pminsd : Sse38.pmaxsd)
            : (least ? Sse38.pminud : Sse38.pmaxud))
        f.prog.a |> sse38(row, d, f->read_reg(r, 1))
    }
    f->release(r)
    if (whole) {
        f->finish(expr, d, bits)
    } else {
        float_done(f, expr, d)
    }
    return true
}

//! the condition under which `min` or `max` of two integers takes the
//! second: it is not below, or not above, the first
def private pick(least, signed : bool) : Cond {
    return signed ? Cond.ge : Cond.ae if (least)
    return signed ? Cond.le : Cond.be
}

//! `clamp(t, a, b)`. The runtime's scalar is `t > a ? (t < b ? t : b)
//! : a`, picked lane by lane by a mask; its vectors are max(min(t,
//! b), a) of each lane
def clamp_of(var f : JitFrame; expr : ExprCall const?) : bool {
    let t = expr.arguments[0]._type
    let s = math_shape(t)
    let whole = is_whole(t)
    let bits = scalar_bits(t)
    return false if (s == MathShape.none && !whole && !int_lanes(t))
    let hi = f->take(expr.arguments[2])
    let lo = f->take(expr.arguments[1])
    let d = own(f, expr, f->take(expr.arguments[0]))
    if (s == MathShape.lanes) {
        f->float_op(Sse.minss, d, hi)
        f->float_op(Sse.maxss, d, lo)
    } elif (s != MathShape.none) {
        let rlo = own(f, expr, lo)
        let rhi = own(f, expr, hi)
        scalar_clamp(f, s, d, rlo, rhi)
        f->release_reg(rlo)
        f->release_reg(rhi)
    } elif (whole) {
        let rlo = own(f, expr, lo)
        let rhi = own(f, expr, hi)
        int_clamp(f, d, rlo, rhi, bits, is_signed(t))
        f->release_reg(rlo)
        f->release_reg(rhi)
    } else {
        let signed = signed_lanes(t)
        f.prog.a |> sse38(signed ? Sse38.pminsd : Sse38.pminud, d, f->read_reg(hi, 1))
        f.prog.a |> sse38(signed ? Sse38.pmaxsd : Sse38.pmaxud, d, f->read_reg(lo, 1))
    }
    if (s == MathShape.lanes || (s == MathShape.none && !whole)) {
        f->release(hi)
        f->release(lo)
    }
    if (whole) {
        f->finish(expr, d, bits)
    } else {
        float_done(f, expr, d)
    }
    return true
}

//! `t > lo ? (t < hi ? t : hi) : lo` of the float or the double in
//! `d`, into `d`: minss gives the inner choice, and the mask of lo <
//! t picks
def private scalar_clamp(var f : JitFrame; s : MathShape; d, lo, hi : Reg) {
    assume a = f.prog.a
    a |> sse(Sse.movaps, Reg.xmm0, d)
    a |> sse(arith(Sse.minss, s), Reg.xmm0, hi)
    a |> sse(Sse.movaps, Reg.xmm1, lo)
    less_mask(f, s, Reg.xmm1, d)
    a |> sse(Sse.andps, Reg.xmm0, Reg.xmm1)
    a |> sse(Sse.andnps, Reg.xmm1, lo)
    a |> sse(Sse.orps, Reg.xmm0, Reg.xmm1)
    a |> sse(Sse.movaps, d, Reg.xmm0)
}

//! `d` becomes the mask of its lanes below those of `r`: cmpps, or
//! cmppd for doubles
def private less_mask(var f : JitFrame; s : MathShape; d, r : Reg) {
    if (s == MathShape.f64) {
        f.prog.a |> cmppd(d, r, 1)
    } else {
        f.prog.a |> cmpps(d, r, 1)
    }
}

//! `t > lo ? (t < hi ? t : hi) : lo` of the integer in `d`, into `d`
def private int_clamp(var f : JitFrame; d, lo, hi : Reg; bits : int; signed : bool) {
    assume a = f.prog.a
    let inner = gp(bits, 0)
    let res = gp(bits, 1)
    a |> mov(inner, d)
    a |> alu(Alu.cmp, inner, hi)
    a |> cmov(signed ? Cond.ge : Cond.ae, inner, hi)
    a |> mov(res, lo)
    a |> alu(Alu.cmp, d, lo)
    a |> cmov(signed ? Cond.g : Cond.a, res, inner)
    a |> mov(d, res)
}

//! `saturate`: a float or a double is `x > 0 ? (x < 1 ? x : 1) : 0`,
//! the smaller of it and one where zero is below it; a vector of
//! floats is max(min(x, 1), 0)
def saturate_of(var f : JitFrame; expr : ExprCall const?) : bool {
    let s = math_shape(expr.arguments[0]._type)
    return false if (s == MathShape.none)
    assume a = f.prog.a
    let d = own(f, expr, f->take(expr.arguments[0]))
    f->spread(Reg.xmm1, constant(f, s, ONE, ONE64))
    if (s == MathShape.lanes) {
        a |> sse(Sse.minps, d, Reg.xmm1)
        a |> sse(Sse.xorps, Reg.xmm1, Reg.xmm1)
        a |> sse(Sse.maxps, d, Reg.xmm1)
    } else {
        a |> sse(Sse.movaps, Reg.xmm0, d)
        a |> sse(arith(Sse.minss, s), Reg.xmm0, Reg.xmm1)
        a |> sse(Sse.xorps, Reg.xmm1, Reg.xmm1)
        less_mask(f, s, Reg.xmm1, d)
        a |> sse(Sse.andps, Reg.xmm0, Reg.xmm1)
        a |> sse(Sse.movaps, d, Reg.xmm0)
    }
    float_done(f, expr, d)
    return true
}

//! `mad(a, b, c)`: a * b + c, the product rounded before the sum, or
//! wrapped for integers. A runtime built with FMA rounds the float
//! forms once; either is the builtin's answer, as under the LLVM JIT.
//! A scalar `b` with vectors is every lane; wide vectors go 16 bytes
//! at a time
def mad_of(var f : JitFrame; expr : ExprCall const?) : bool {
    let t = expr.arguments[0]._type
    return wide_mad(f, expr) if (isWideValue(t))
    let s = math_shape(t)
    let whole = is_whole(t)
    let bits = scalar_bits(t)
    return false if (s == MathShape.none && !whole && !int_lanes(t))
    let by_lanes = lanes_of(expr.arguments[1]._type) != 0 || s != MathShape.lanes
    let c = f->take(expr.arguments[2])
    let b = f->take(expr.arguments[1])
    let d = own(f, expr, f->take(expr.arguments[0]))
    if (whole) {
        f->imul_loc(d, b)
        f->alu_loc(Alu.add, d, c)
    } elif (s != MathShape.none) {
        if (by_lanes) {
            f->float_op(Sse.mulss, d, b)
        } else {
            f->spread(Reg.xmm1, b)
            f.prog.a |> sse(Sse.mulps, d, Reg.xmm1)
        }
        f->float_op(Sse.addss, d, c)
    } else {
        if (lanes_of(expr.arguments[1]._type) != 0) {
            f.prog.a |> pmulld(d, f->read_reg(b, 1))
        } else {
            f->spread(Reg.xmm1, b)
            f.prog.a |> pmulld(d, Reg.xmm1)
        }
        f->vec_loc(Sse.paddd, d, c)
    }
    f->release(b)
    f->release(c)
    if (whole) {
        f->finish(expr, d, bits)
    } else {
        float_done(f, expr, d)
    }
    return true
}

//! `mad` of wide vectors, 16 bytes at a time; a scalar `b` is every
//! lane of a register of the pool
def private wide_mad(var f : JitFrame; expr : ExprCall const?) : bool {
    let floats = wide_floats(expr.arguments[0]._type)
    let wide_b = isWideValue(expr.arguments[1]._type)
    return f->lanewise(expr, !wide_b, 0u) $(ops, c, t) {
        assume a = f.prog.a
        f->read_lanes(ops[0], c, Reg.xmm0)
        var by = t
        if (wide_b) {
            f->read_lanes(ops[1], c, Reg.xmm1)
            by = Reg.xmm1
        }
        if (floats) {
            a |> sse(Sse.mulps, Reg.xmm0, by)
        } else {
            a |> pmulld(Reg.xmm0, by)
        }
        f->read_lanes(ops[2], c, Reg.xmm1)
        a |> sse(floats ? Sse.addps : Sse.paddd, Reg.xmm0, Reg.xmm1)
        return Reg.xmm0
    }
}

//! `lerp(a, b, t)`: (b - a) * t + a, each step rounded on its own; a
//! scalar `t` with vectors is every lane. As with `mad`, a runtime
//! built with FMA rounds the multiply-add of its vectors once
def lerp_of(var f : JitFrame; expr : ExprCall const?) : bool {
    let s = math_shape(expr.arguments[0]._type)
    return false if (s == MathShape.none)
    let by = f->take(expr.arguments[2])
    let to = f->take(expr.arguments[1])
    let from = f->take(expr.arguments[0])
    let d = own(f, expr, to)
    f->float_op(Sse.subss, d, from)
    if (s == MathShape.lanes && lanes_of(expr.arguments[2]._type) == 0) {
        f->spread(Reg.xmm1, by)
        f.prog.a |> sse(Sse.mulps, d, Reg.xmm1)
    } else {
        f->float_op(Sse.mulss, d, by)
    }
    f->float_op(Sse.addss, d, from)
    f->release(by)
    f->release(from)
    float_done(f, expr, d)
    return true
}

//! `step(edge, x)`: `x < edge ? 0 : 1`, the mask of x < edge cleared
//! out of 1.0
def step_of(var f : JitFrame; expr : ExprCall const?) : bool {
    let s = math_shape(expr.arguments[0]._type)
    return false if (s != MathShape.f32 && s != MathShape.lanes)
    let edge = f->take(expr.arguments[0])
    let d = own(f, expr, f->take(expr.arguments[1]))
    f.prog.a |> cmpps(d, f->read_reg(edge, 1), 1)
    f->release(edge)
    f->spread(Reg.xmm1, f->every(ONE))
    f.prog.a |> sse(Sse.andnps, d, Reg.xmm1)
    float_done(f, expr, d)
    return true
}

//! `smoothstep(e0, e1, x)`: t = (x - e0) / (e1 - e0) held to [0, 1],
//! then t * t * (3 - 2 * t). The runtime's scalar holds t as `t < 0 ?
//! 0 : (t > 1 ? 1 : t)`, which keeps a NaN, its vectors as max(min(t,
//! 1), 0), which make a NaN 1. A runtime built with FMA fuses the
//! vectors' 3 - 2 * t, as with `mad`
def smoothstep_of(var f : JitFrame; expr : ExprCall const?) : bool {
    let s = math_shape(expr.arguments[0]._type)
    return false if (s != MathShape.f32 && s != MathShape.lanes)
    assume a = f.prog.a
    let x = f->take(expr.arguments[2])
    let e1 = own(f, expr, f->take(expr.arguments[1]))
    let e0 = own(f, expr, f->take(expr.arguments[0]))
    let d = own(f, expr, x)
    a |> sse(arith(Sse.subss, s), d, e0)
    a |> sse(arith(Sse.subss, s), e1, e0)
    a |> sse(arith(Sse.divss, s), d, e1)
    f->release_reg(e0)
    f->release_reg(e1)
    f->spread(Reg.xmm1, f->every(ONE))
    if (s == MathShape.lanes) {
        a |> sse(Sse.minps, d, Reg.xmm1)
        a |> sse(Sse.xorps, Reg.xmm1, Reg.xmm1)
        a |> sse(Sse.maxps, d, Reg.xmm1)
    } else {
        a |> sse(Sse.movaps, Reg.xmm0, Reg.xmm1)
        a |> cmpps(Reg.xmm0, d, 1)
        a |> sse(Sse.andps, Reg.xmm1, Reg.xmm0)
        a |> sse(Sse.andnps, Reg.xmm0, d)
        a |> sse(Sse.orps, Reg.xmm0, Reg.xmm1)
        a |> sse(Sse.xorps, Reg.xmm1, Reg.xmm1)
        a |> cmpps(d, Reg.xmm1, 1)
        a |> sse(Sse.andnps, d, Reg.xmm0)
    }
    a |> sse(Sse.movaps, Reg.xmm0, d)
    a |> sse(arith(Sse.mulss, s), Reg.xmm0, d)
    f->spread(Reg.xmm1, f->every(0x40000000u))
    a |> sse(arith(Sse.mulss, s), Reg.xmm1, d)
    f->spread(d, f->every(0x40400000u))
    a |> sse(arith(Sse.subss, s), d, Reg.xmm1)
    a |> sse(arith(Sse.mulss, s), Reg.xmm0, d)
    a |> sse(Sse.movaps, d, Reg.xmm0)
    float_done(f, expr, d)
    return true
}

//! `radians` and `degrees` of floats: one product with the float the
//! runtime folds, pi / 180 or 180 / pi
def angle_of(var f : JitFrame; expr : ExprCall const?) : bool {
    let s = math_shape(expr.arguments[0]._type)
    return false if (s != MathShape.f32 && s != MathShape.lanes)
    let d = own(f, expr, f->take(expr.arguments[0]))
    f->spread(Reg.xmm1, f->every(expr.func.name == "radians" ? 0x3c8efa35u : 0x42652ee0u))
    f.prog.a |> sse(arith(Sse.mulss, s), d, Reg.xmm1)
    float_done(f, expr, d)
    return true
}

//! `rcp`: one divided by the value, of floats and doubles alike
def reciprocal(var f : JitFrame; expr : ExprCall const?) : bool {
    let s = math_shape(expr.arguments[0]._type)
    return false if (s == MathShape.none)
    let d = own(f, expr, f->take(expr.arguments[0]))
    f->spread(Reg.xmm1, constant(f, s, ONE, ONE64))
    f.prog.a |> sse(arith(Sse.divss, s), Reg.xmm1, d)
    f.prog.a |> sse(Sse.movaps, d, Reg.xmm1)
    float_done(f, expr, d)
    return true
}

//! `rsqrt`, one divided by the root, and `rsqrt_est`, the estimate
//! rsqrtss refined once as the runtime refines it: with r the
//! estimate, ((x * r * r) - 3) * (r * -0.5)
def root_reciprocal(var f : JitFrame; expr : ExprCall const?) : bool {
    let s = math_shape(expr.arguments[0]._type)
    return false if (s != MathShape.f32 && s != MathShape.lanes)
    assume a = f.prog.a
    let d = own(f, expr, f->take(expr.arguments[0]))
    if (expr.func.name == "rsqrt") {
        a |> sse(arith(Sse.sqrtss, s), d, d)
        f->spread(Reg.xmm1, f->every(ONE))
        a |> sse(arith(Sse.divss, s), Reg.xmm1, d)
        a |> sse(Sse.movaps, d, Reg.xmm1)
    } else {
        a |> sse(arith(Sse.rsqrtss, s), Reg.xmm0, d)
        a |> sse(arith(Sse.mulss, s), d, Reg.xmm0)
        a |> sse(arith(Sse.mulss, s), d, Reg.xmm0)
        f->spread(Reg.xmm1, f->every(0xc0400000u))
        a |> sse(arith(Sse.addss, s), d, Reg.xmm1)
        f->spread(Reg.xmm1, f->every(0xbf000000u))
        a |> sse(arith(Sse.mulss, s), Reg.xmm0, Reg.xmm1)
        a |> sse(arith(Sse.mulss, s), d, Reg.xmm0)
    }
    float_done(f, expr, d)
    return true
}

//! the floats of `d` rounded to whole numbers into xmm0, `d` kept:
//! down for `mode` 1, up for 2, toward zero for 3. An SSE4 build of
//! the runtime rounds with roundps; an SSE2 one converts to integers
//! and back and steps by one where that went the wrong way, so a
//! float out of the range of int comes back as the runtime's -2^31
def private whole_lanes(var f : JitFrame; d : Reg; mode : int) {
    assume a = f.prog.a
    if (f.prog.vecmath_sse >= 4) {
        a |> roundps(Reg.xmm0, d, 8 | mode)
        return
    }
    a |> sse(Sse.cvttps2dq, Reg.xmm0, d)
    a |> sse(Sse.cvtdq2ps, Reg.xmm0, Reg.xmm0)
    return if (mode == 3)
    if (mode == 1) {
        a |> sse(Sse.movaps, Reg.xmm1, d)
        a |> cmpps(Reg.xmm1, Reg.xmm0, 1)
    } else {
        a |> sse(Sse.movaps, Reg.xmm1, Reg.xmm0)
        a |> cmpps(Reg.xmm1, d, 1)
    }
    one_where(f, Reg.xmm1)
    a |> sse(mode == 1 ? Sse.subps : Sse.addps, Reg.xmm0, Reg.xmm1)
}

//! the floats of `d` rounded half away from zero into xmm0, as the
//! runtime rounds them: t, the value cut toward zero, gains one with
//! the value's sign where the remainder, its sign flipped by the
//! value's, is at least a half. `d` is spent
def private round_lanes(var f : JitFrame; expr : ExprCall const?; d : Reg) {
    assume a = f.prog.a
    whole_lanes(f, d, 3)
    let sign = own(f, expr)
    a |> sse(Sse.movaps, sign, d)
    a |> pshift(Sse.psrld, sign, 31)
    a |> pshift(Sse.pslld, sign, 31)
    a |> sse(Sse.movaps, Reg.xmm1, d)
    a |> sse(Sse.subps, Reg.xmm1, Reg.xmm0)
    a |> sse(Sse.xorps, Reg.xmm1, sign)
    f->spread(d, f->every(HALF))
    a |> cmpps(d, Reg.xmm1, 2)
    one_where(f, d)
    a |> sse(Sse.orps, d, sign)
    a |> sse(Sse.addps, Reg.xmm0, d)
    f->release_reg(sign)
}

//! the double in `d` rounded half away from zero into xmm0, as C's
//! round: the value cut toward zero gains one with the value's sign
//! where the exact remainder is a half or more
def private round_double(var f : JitFrame; expr : ExprCall const?; d : Reg) {
    assume a = f.prog.a
    let held = own(f, expr)
    a |> roundsd(Reg.xmm0, d, 11)
    a |> sse(Sse.movaps, Reg.xmm1, d)
    a |> sse(Sse.subsd, Reg.xmm1, Reg.xmm0)
    f->spread(held, constant(f, MathShape.f64, 0u, MAGNITUDE64))
    a |> sse(Sse.andps, Reg.xmm1, held)
    f->spread(held, constant(f, MathShape.f64, 0u, HALF64))
    a |> cmppd(held, Reg.xmm1, 2)
    f->spread(Reg.xmm1, constant(f, MathShape.f64, 0u, ONE64))
    a |> sse(Sse.andps, held, Reg.xmm1)
    f->spread(Reg.xmm1, constant(f, MathShape.f64, 0u, SIGN64))
    a |> sse(Sse.andps, Reg.xmm1, d)
    a |> sse(Sse.orps, held, Reg.xmm1)
    a |> sse(Sse.addsd, Reg.xmm0, held)
    f->release_reg(held)
}

//! the rounding mode `floor`, `ceil` and their integer forms name: 1
//! down, 2 up
def private mode_of(name : string) : int => name == "ceil" || name == "ceili" ? 2 : 1

//! `floor`, `ceil`, `round` and `fract` (the value less its floor). A
//! double is C's: roundsd is exact; floats are the runtime's
//! `whole_lanes` and `round_lanes`
def rounding(var f : JitFrame; expr : ExprCall const?) : bool {
    let s = math_shape(expr.arguments[0]._type)
    return false if (s == MathShape.none)
    assume a = f.prog.a
    let name = string(expr.func.name)
    let d = own(f, expr, f->take(expr.arguments[0]))
    if (name == "round") {
        if (s == MathShape.f64) {
            round_double(f, expr, d)
        } else {
            round_lanes(f, expr, d)
        }
    } elif (s == MathShape.f64) {
        a |> roundsd(Reg.xmm0, d, 8 | mode_of(name))
    } else {
        whole_lanes(f, d, mode_of(name))
    }
    if (name == "fract") {
        a |> sse(arith(Sse.subss, s), d, Reg.xmm0)
    } else {
        a |> sse(Sse.movaps, d, Reg.xmm0)
    }
    float_done(f, expr, d)
    return true
}

//! `trunci`, `floori`, `ceili` and `roundi`: the rounded value cut to
//! an integer. Floats round as `whole_lanes` and `round_lanes` do,
//! but an SSE2 build of the runtime steps the integer, not the float
def rounding_to_int(var f : JitFrame; expr : ExprCall const?) : bool {
    let s = math_shape(expr.arguments[0]._type)
    return false if (s == MathShape.none)
    assume a = f.prog.a
    let name = string(expr.func.name)
    let d = own(f, expr, f->take(expr.arguments[0]))
    if (s == MathShape.f64) {
        var from = Reg.xmm0
        if (name == "trunci") {
            from = d
        } elif (name == "roundi") {
            round_double(f, expr, d)
        } else {
            a |> roundsd(Reg.xmm0, d, 8 | mode_of(name))
        }
        a |> sse(Sse.cvttsd2si, Reg.eax, from)
    } else {
        if (name == "roundi") {
            round_lanes(f, expr, d)
            a |> sse(Sse.cvttps2dq, d, Reg.xmm0)
        } elif (name == "trunci") {
            a |> sse(Sse.cvttps2dq, d, d)
        } elif (f.prog.vecmath_sse >= 4) {
            a |> roundps(Reg.xmm0, d, 8 | mode_of(name))
            a |> sse(Sse.cvttps2dq, d, Reg.xmm0)
        } else {
            step_int(f, d, mode_of(name))
        }
        if (s == MathShape.lanes) {
            float_done(f, expr, d)
            return true
        }
        a |> movd(Reg.eax, d)
    }
    f->release_reg(d)
    let r = f->alloc(32, false)
    a |> mov(r, Reg.eax)
    f->finish(expr, r, 32)
    return true
}

//! an SSE2 build's floori and ceili of the floats in `d`, into `d`:
//! the integer cut toward zero, less one where its float is above the
//! value (`mode` 1), or plus one where it is below (2)
def private step_int(var f : JitFrame; d : Reg; mode : int) {
    assume a = f.prog.a
    a |> sse(Sse.cvttps2dq, Reg.xmm0, d)
    a |> sse(Sse.cvtdq2ps, Reg.xmm1, Reg.xmm0)
    if (mode == 1) {
        a |> cmpps(d, Reg.xmm1, 1)
        a |> pshift(Sse.psrld, d, 31)
        a |> sse(Sse.psubd, Reg.xmm0, d)
    } else {
        a |> cmpps(Reg.xmm1, d, 1)
        a |> pshift(Sse.psrld, Reg.xmm1, 31)
        a |> sse(Sse.paddd, Reg.xmm0, Reg.xmm1)
    }
    a |> sse(Sse.movaps, d, Reg.xmm0)
}

//! `rcp_est`: rcpss refined once as the interpreter refines it, `y *
//! (2 - a * y)`
def rcp_est(var f : JitFrame; expr : ExprCall const?) : bool {
    let s = math_shape(expr.arguments[0]._type)
    return false if (s != MathShape.f32 && s != MathShape.lanes)
    assume a = f.prog.a
    let d = own(f, expr, f->take(expr.arguments[0]))
    a |> sse(arith(Sse.rcpss, s), Reg.xmm0, d)
    a |> sse(arith(Sse.mulss, s), d, Reg.xmm0)
    f->spread(Reg.xmm1, f->every(0x40000000u))
    a |> sse(arith(Sse.subss, s), Reg.xmm1, d)
    a |> sse(arith(Sse.mulss, s), Reg.xmm1, Reg.xmm0)
    a |> sse(Sse.movaps, d, Reg.xmm1)
    float_done(f, expr, d)
    return true
}

//! the sum of the lanes of xmm0, left in lane 0 of xmm1. Float
//! addition keeps the order, and the runtime has its own for each
//! sum: of three lanes it adds x and y first, or with `z_first` x and
//! z; of four it adds x + y and z + w and then the two, or with
//! `crossed` x + z and y + w
def private sum_lanes(var f : JitFrame; lanes : int; z_first, crossed : bool) {
    assume a = f.prog.a
    a |> sse(Sse.movaps, Reg.xmm1, Reg.xmm0)
    if (lanes == 4) {
        a |> shufps(Reg.xmm1, Reg.xmm1, crossed ? 78 : 245)
        a |> sse(Sse.addps, Reg.xmm1, Reg.xmm0)
        a |> sse(Sse.movaps, Reg.xmm0, Reg.xmm1)
        a |> shufps(Reg.xmm0, Reg.xmm0, crossed ? 85 : 170)
        a |> sse(Sse.addss, Reg.xmm1, Reg.xmm0)
        return
    }
    //! two lanes have no z to add first
    a |> shufps(Reg.xmm1, Reg.xmm1, z_first && lanes == 3 ? 170 : 85)
    a |> sse(Sse.addss, Reg.xmm1, Reg.xmm0)
    if (lanes == 3) {
        a |> shufps(Reg.xmm0, Reg.xmm0, z_first ? 85 : 170)
        a |> sse(Sse.addss, Reg.xmm1, Reg.xmm0)
    }
}

//! how many lanes a float vector has; 0 for any other type
def private float_lanes(t : TypeDeclPtr) : int =>
    getVectorElementType(t.baseType) == Type.tFloat ? getVectorElementCount(t.baseType) : 0

//! the family of the dot product: `dot(a, b)`, `length_sq(a)`,
//! `length(a)`, `inv_length(a)`, and `distance`, `distance_sq`,
//! `inv_distance` and `inv_distance_sq` of two points, which are the
//! same of their difference. The lanes are multiplied and summed as
//! the host's build of the runtime sums a dot product - of three
//! lanes an SSE4 build adds x and z first - then the root is taken,
//! and one is divided by the answer, as the name says. The runtime's
//! inv_distance_sq of two lanes sums three, the third the zero a
//! float2's z is when it reaches the runtime, which leaves the sum be
def vector_dot(var f : JitFrame; expr : ExprCall const?) : bool {
    let lanes = float_lanes(expr.arguments[0]._type)
    return false if (lanes == 0)
    assume name = expr.func.name
    let two = length(expr.arguments) == 2
    return false if (two && float_lanes(expr.arguments[1]._type) != lanes)
    var b = Loc()
    if (two) {
        b = f->take(expr.arguments[1])
    }
    let l = f->take(expr.arguments[0])
    let d = f->alloc(32, true)
    f->load(Reg.xmm0, l)
    if (two) {
        f->load(Reg.xmm1, b)
        f.prog.a |> sse(name == "dot" ? Sse.mulps : Sse.subps, Reg.xmm0, Reg.xmm1)
    }
    if (name != "dot") {
        f.prog.a |> sse(Sse.mulps, Reg.xmm0, Reg.xmm0)
    }
    sum_lanes(f, lanes, f.prog.vecmath_sse >= 4, false)
    if (name == "length" || name == "inv_length" || name == "distance"
        || name == "inv_distance") {
        f.prog.a |> sse(Sse.sqrtss, Reg.xmm1, Reg.xmm1)
    }
    if (name == "inv_length" || name == "inv_distance" || name == "inv_distance_sq") {
        f->load(Reg.xmm0, Loc(kind = LocKind.imm, imm = 1065353216l, bits = 32, fp = true))
        f.prog.a |> sse(Sse.divss, Reg.xmm0, Reg.xmm1)
        f.prog.a |> sse(Sse.movaps, d, Reg.xmm0)
    } else {
        f.prog.a |> sse(Sse.movaps, d, Reg.xmm1)
    }
    f->release(l)
    f->release(b)
    f->finish(expr, d, 32)
    return true
}

//! `hadd`, `hmin` and `hmax`: the lanes of a float vector added, or
//! the least or the greatest of them, in the order the runtime takes
//! them. Its sum of four lanes pairs x with y in an SSE4 build and x
//! with z in an SSE2 one; its least of three is min(x, min(y, z)), of
//! four min(min(x, y), min(z, w)), and min(a, b) is a where a < b and
//! b otherwise, a NaN among them too
def vector_reduce(var f : JitFrame; expr : ExprCall const?) : bool {
    let lanes = float_lanes(expr.arguments[0]._type)
    return false if (lanes == 0)
    assume a = f.prog.a
    //! three registers are at work below: the answer needs one of its own
    let d = f->pool_reg(32, true)
    return false if (d == Reg.none)
    let l = f->take(expr.arguments[0])
    f->load(Reg.xmm0, l)
    f->release(l)
    if (expr.func.name == "hadd") {
        sum_lanes(f, lanes, false, f.prog.vecmath_sse < 4)
        a |> sse(Sse.movaps, d, Reg.xmm1)
        f->finish(expr, d, 32)
        return true
    }
    let least = expr.func.name == "hmin"
    let one = least ? Sse.minss : Sse.maxss
    a |> sse(Sse.movaps, Reg.xmm1, Reg.xmm0)
    if (lanes == 3) {
        a |> sse(Sse.movaps, d, Reg.xmm0)
        a |> shufps(d, d, 170)
        a |> shufps(Reg.xmm1, Reg.xmm1, 85)
        a |> sse(one, Reg.xmm1, d)
        a |> sse(one, Reg.xmm0, Reg.xmm1)
    } else {
        a |> shufps(Reg.xmm1, Reg.xmm1, 57)
        if (lanes == 4) {
            a |> sse(least ? Sse.minps : Sse.maxps, Reg.xmm0, Reg.xmm1)
            a |> sse(Sse.movaps, Reg.xmm1, Reg.xmm0)
            a |> shufps(Reg.xmm1, Reg.xmm1, 78)
        }
        a |> sse(one, Reg.xmm0, Reg.xmm1)
    }
    a |> sse(Sse.movaps, d, Reg.xmm0)
    f->finish(expr, d, 32)
    return true
}

//! `cross(a, b)` of two float3: a.yzx * b.zxy - a.zxy * b.yzx, each
//! product rounded on its own as the runtime rounds it
def vector_cross(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (float_lanes(expr.arguments[0]._type) != 3
                     || float_lanes(expr.arguments[1]._type) != 3)
    assume a = f.prog.a
    let d = f->pool_reg(128, true)
    return false if (d == Reg.none)
    let r = f->take(expr.arguments[1])
    let l = f->take(expr.arguments[0])
    f->load(Reg.xmm0, l)
    f->load(Reg.xmm1, r)
    f->release(l)
    f->release(r)
    a |> sse(Sse.movaps, d, Reg.xmm0)
    a |> shufps(d, d, 201)
    a |> shufps(Reg.xmm1, Reg.xmm1, 210)
    a |> sse(Sse.mulps, d, Reg.xmm1)
    a |> shufps(Reg.xmm0, Reg.xmm0, 210)
    a |> shufps(Reg.xmm1, Reg.xmm1, 210)
    a |> sse(Sse.mulps, Reg.xmm0, Reg.xmm1)
    a |> sse(Sse.subps, d, Reg.xmm0)
    f->finish(expr, d, 96, 3)
    return true
}

//! `sqrt` of a float or a double, sqrtss or sqrtsd, and of a vector
//! of floats, sqrtps
def square_root(var f : JitFrame; expr : ExprCall const?) : bool {
    let s = math_shape(expr.arguments[0]._type)
    return false if (s == MathShape.none)
    if (s != MathShape.lanes) {
        one_instruction(f, expr, s == MathShape.f32 ? Sse.sqrtss : Sse.sqrtsd)
        return true
    }
    let d = own(f, expr, f->take(expr.arguments[0]))
    f.prog.a |> sse(Sse.sqrtps, d, d)
    float_done(f, expr, d)
    return true
}

//! `fast_normalize` and `normalize` of a float vector: the vector
//! divided by its length in every lane. `fast_normalize` sums the
//! squares as the runtime's dot product of its lanes does;
//! `normalize` sums them in every lane the way the runtime's dot
//! product to all lanes does, takes the root of lane 0, and gives 0
//! in each lane whose sum is below 4e-19
def normalized(var f : JitFrame; expr : ExprCall const?) : bool {
    let lanes = float_lanes(expr.arguments[0]._type)
    return false if (lanes == 0)
    assume a = f.prog.a
    let d = own(f, expr, f->take(expr.arguments[0]))
    a |> sse(Sse.movaps, Reg.xmm0, d)
    a |> sse(Sse.mulps, Reg.xmm0, d)
    if (expr.func.name == "fast_normalize") {
        sum_lanes(f, lanes, f.prog.vecmath_sse >= 4, false)
        a |> sse(Sse.sqrtss, Reg.xmm1, Reg.xmm1)
        a |> shufps(Reg.xmm1, Reg.xmm1, 0)
        a |> sse(Sse.divps, d, Reg.xmm1)
    } else {
        sums_to_lanes(f, lanes)
        a |> sse(Sse.movaps, Reg.xmm1, Reg.xmm0)
        a |> sse(Sse.sqrtss, Reg.xmm1, Reg.xmm1)
        a |> shufps(Reg.xmm1, Reg.xmm1, 0)
        a |> sse(Sse.divps, d, Reg.xmm1)
        f->spread(Reg.xmm1, f->every(0x20ec1e4au))
        a |> cmpps(Reg.xmm0, Reg.xmm1, 1)
        a |> sse(Sse.andnps, Reg.xmm0, d)
        a |> sse(Sse.movaps, d, Reg.xmm0)
    }
    float_done(f, expr, d)
    return true
}

//! the squares in xmm0 summed into every lane of xmm0 as the
//! runtime's v_dot2, v_dot3 and v_dot4 sum them. An SSE2 build adds
//! each lane's own square first: of three lanes x + z, y + x and z +
//! y, then the third; of four, pairs of neighbours and then the two
//! pairs. An SSE4 build has lane 0 of that in every lane, which for
//! four lanes is the sum SSE2 gives lane 1
def private sums_to_lanes(var f : JitFrame; lanes : int) {
    assume a = f.prog.a
    if (lanes == 2) {
        a |> sse(Sse.movaps, Reg.xmm1, Reg.xmm0)
        a |> shufps(Reg.xmm1, Reg.xmm1, 85)
        a |> shufps(Reg.xmm0, Reg.xmm0, 0)
        a |> sse(Sse.addps, Reg.xmm0, Reg.xmm1)
        return
    }
    a |> sse(Sse.movaps, Reg.xmm1, Reg.xmm0)
    if (lanes == 3) {
        a |> shufps(Reg.xmm1, Reg.xmm1, 82)
        a |> sse(Sse.addps, Reg.xmm1, Reg.xmm0)
        a |> shufps(Reg.xmm0, Reg.xmm0, 9)
        a |> sse(Sse.addps, Reg.xmm0, Reg.xmm1)
    } else {
        a |> shufps(Reg.xmm1, Reg.xmm1, 147)
        a |> sse(Sse.addps, Reg.xmm0, Reg.xmm1)
        a |> sse(Sse.movaps, Reg.xmm1, Reg.xmm0)
        a |> shufps(Reg.xmm1, Reg.xmm1, 78)
        a |> sse(Sse.addps, Reg.xmm0, Reg.xmm1)
    }
    if (f.prog.vecmath_sse >= 4) {
        a |> shufps(Reg.xmm0, Reg.xmm0, lanes == 3 ? 0 : 85)
    }
}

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
