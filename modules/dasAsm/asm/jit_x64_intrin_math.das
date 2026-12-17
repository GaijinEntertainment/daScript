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

//! the interpreter's estimate is rcpss refined once: `y * (2 - a *
//! y)`
def rcp_est(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (expr.arguments[0]._type.baseType != Type.tFloat)
    let l = f->take(expr.arguments[0])
    let d = f->alloc(32, true)
    f->fresh(Reg.xmm0)
    f->sse_loc(Sse.rcpss, Reg.xmm0, l)
    f->load(Reg.xmm1, l)
    f.prog.a |> sse(Sse.mulss, Reg.xmm1, Reg.xmm0)
    f->load(d, Loc(kind = LocKind.imm, imm = 1073741824l, bits = 32, fp = true))
    f.prog.a |> sse(Sse.subss, d, Reg.xmm1)
    f.prog.a |> sse(Sse.mulss, d, Reg.xmm0)
    f->release(l)
    f->finish(expr, d, 32)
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
//! and one is divided by the answer, as the name says
def vector_dot(var f : JitFrame; expr : ExprCall const?) : bool {
    let lanes = float_lanes(expr.arguments[0]._type)
    return false if (lanes == 0)
    assume name = expr.func.name
    let two = length(expr.arguments) == 2
    //! the runtime's inv_distance_sq of two lanes sums three
    return false if ((two && float_lanes(expr.arguments[1]._type) != lanes)
                     || (name == "inv_distance_sq" && lanes == 2))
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
    let d = f->alloc(32, true)
    if (index_of(d) < 2) {
        //! three registers are at work below: the answer needs one of its own
        f->release(Loc(kind = LocKind.reg, reg = d, bits = 32, fp = true))
        return false
    }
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
    let d = f->alloc(128, true)
    if (index_of(d) < 2) {
        f->release(Loc(kind = LocKind.reg, reg = d, bits = 128, fp = true))
        return false
    }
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

def square_root(var f : JitFrame; expr : ExprCall const?) : bool {
    let t = expr.arguments[0]._type.baseType
    return false if (t != Type.tFloat && t != Type.tDouble)
    one_instruction(f, expr, t == Type.tFloat ? Sse.sqrtss : Sse.sqrtsd)
    return true
}
