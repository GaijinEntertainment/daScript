options gen2
options indenting = 4
options relaxed_pointer_const

module llvm_jit_vecmath shared public

//! The runtime's math functions as LLVM IR. Each `v_*` takes the
//! steps of its namesake in include/vecmath/ or, where there is none,
//! of the expression the runtime's binding writes, on a float or on a
//! vector of two, three or four, so its result has the runtime's
//! bits.

require llvm/daslib/llvm_boost
require llvm/daslib/llvm_jit_common
require llvm/daslib/ir_dsl
require daslib/ast_boost
require daslib/strings_boost

let private SIGN = 0x80000000u
let private ONE_BITS = 0x3f800000u
//! LLVMFastMathApproxFunc of the C API
let private FAST_MATH_AFN = 0x40u

//! 0 for a scalar
def private lane_count(x : Ir) : int {
    let t = LLVMTypeOf(x.v)
    return (LLVMGetTypeKind(t) == LLVMTypeKind.LLVMVectorTypeKind
        ? int(LLVMGetVectorSize(t)) : 0)
}

//! the type of 32-bit integers in the shape of `x`
def private int_shape(x : Ir) : LLVMOpaqueType? {
    let lanes = lane_count(x)
    return (lanes == 0 ? g_prim_t.t_int32
        : LLVMVectorType(g_prim_t.t_int32, uint(lanes)))
}

def private like(x : Ir; value : double) : Ir => const_real(LLVMTypeOf(x.v), value)
def private int_like(x : Ir; value : uint) : Ir => const_int(int_shape(x), int(value))

def private int_bits(x : Ir) : Ir => bits_as(x, int_shape(x))
def private float_bits(i, x : Ir) : Ir => bits_as(i, LLVMTypeOf(x.v))

def private unary(name : string; x : Ir) : Ir => intrinsic("llvm.{name}", LLVMTypeOf(x.v), [x])

//! `a` or `b` as SSE's minps and maxps pick: `b` where either is a
//! NaN and where the two are equal
def smaller(a, b : Ir) : Ir => select(fcmp(a, b, LLVMRealPredicate.LLVMRealOLT), a, b)
def larger(a, b : Ir) : Ir => select(fcmp(a, b, LLVMRealPredicate.LLVMRealOGT), a, b)

//! a * b + c, rounded once where the runtime beside `target` rounds
//! it once; `may_reorder` lets LLVM round twice and reorder the sum
[arch(at = "../ARCHITECTURE_VECTOR_MATH.md#vector-poly-fusion"),
    arch(at = "../ARCHITECTURE_VECTOR_MATH.md#mad-in-a-sum")]
def v_madd(target : JitTarget; a, b, c : Ir; may_reorder = false) : Ir {
    return intrinsic(may_reorder ? "llvm.fmuladd" : "llvm.fma", LLVMTypeOf(a.v),
        [a, b, c]) if (target_fuses_math(target))
    return fadd(fmul(a, b), c)
}

//! c[0] * x^n + ... + c[n], where `step` gives sum * x + c
def private horner(x : Ir; coefficients : array<double>;
                   step : block<(sum, c : Ir) : Ir>) : Ir {
    var sum = like(x, coefficients[0])
    for (i in range(1, length(coefficients))) {
        sum = invoke(step, sum, like(x, coefficients[i]))
    }
    return sum
}

//! a rounding for each product and each sum
[arch(at = "../ARCHITECTURE_VECTOR_MATH.md#vector-poly-fusion")]
def private polynomial(x : Ir; coefficients : array<double>) : Ir =>
    horner(x, coefficients) $(sum, c) => fadd(fmul(sum, x), c)

//! in steps of `v_madd`
[arch(at = "../ARCHITECTURE_VECTOR_MATH.md#vector-poly-fusion")]
def private fused_polynomial(target : JitTarget; x : Ir; coefficients : array<double>) : Ir =>
    horner(x, coefficients) $(sum, c) => v_madd(target, sum, x, c)

//! `op` of `x` widened to four lanes, cut back to the shape of `x`
def private in_four_lanes(x : Ir; op : block<(wide : Ir) : Ir>) : Ir {
    let lanes = lane_count(x)
    return invoke(op, x) if (lanes == 4)
    let r = invoke(op, shuffle(x, x, [for (i in range(4)); i < lanes ? i : -1]))
    return shuffle(r, r, [for (i in range(lanes)); i])
}

//! the function `name` over values of type `t`; its body serves
//! callers of either kind, so it keeps no fast-math flag
def private define_lane_function_once(name : string; t : LLVMOpaqueType?; body : block<void>) {
    return if (LLVMGetNamedFunction(g_mod, name) != null)
    let fn = ir_function(name, LLVMFunctionType(t, [t]), -1, -1, body)
    LLVMSetLinkage(fn, LLVMLinkage.LLVMExternalLinkage)
    LLVMAddAttributeToFunction(fn, LLVMGetEnumAttribute(g_ctx, "noinline"))
    LLVMAddTargetDependentFunctionAttr(fn, LANE_FUNCTION_ATTR, "")
    LLVMAddTargetDependentFunctionAttr(fn, JIT_NEVER_FAST_MATH_ATTR, "")
}

//! `op` of vectors of `widths` lanes, for the one float `x`: a call
//! the loop vectorizer replaces with a call on a vector
[arch(at = "../ARCHITECTURE_VECTOR_MATH.md#lane-functions")]
def private in_one_lane(name : string; widths : array<int>; x : Ir;
                        op : block<(wide : Ir) : Ir>) : Ir {
    let scalar_name = "das.{name}"
    let float_type = LLVMTypeOf(x.v)
    define_lane_function_once(scalar_name, float_type) {
        let four = ir(LLVMGetPoison(LLVMVectorType(float_type, 4u)))
        ret(element(invoke(op, with_element(four, arg(0), ir(0u))), ir(0u)))
    }
    for (lanes in widths) {
        let vector_type = LLVMVectorType(float_type, uint(lanes))
        define_lane_function_once("{scalar_name}.{lanes}", vector_type) {
            ret(invoke(op, arg(0)))
        }
    }
    let res = call(scalar_name, [x])
    let variants <- [for (lanes in widths);
        "_ZGV_LLVM_N{lanes}v_{scalar_name}({scalar_name}.{lanes})"]
    add_call_attribute(res, "vector-function-abi-variant", join(variants, ","))
    return res
}

//! `x` cut to int the way the runtime beside `target` cuts it: x86-64
//! gives INT_MIN for a NaN and past the range of int, others saturate
[arch(at = "../ARCHITECTURE_VECTOR_MATH.md#vector-poly-rail")]
def private v_cvt_vec4i(target : JitTarget; x : Ir) : Ir {
    return to_int_sat(x, int_shape(x), true) if (!target_x64(target))
    if (lane_count(x) == 0) {
        let fits = fcmp(unary("fabs", x), like(x, 2147483648.0lf), LLVMRealPredicate.LLVMRealOLT)
        return select(fits, to_int(x, int_shape(x)), int_like(x, SIGN))
    }
    return in_four_lanes(x) $(wide) => intrinsic("llvm.x86.sse2.cvttps2dq", null, [wide])
}

//! `v`, which fast math may not reorder
def as_written(v : Ir) : Ir {
    // `afn` is a flag of its own, so the stamp passes `v` by
    if (LLVMIsAInstruction(v.v) != null) {
        LLVMSetFastMathFlags(v.v, FAST_MATH_AFN)
    }
    return v
}

//! x - n * (the sum of `parts`), a part at a time
[arch(at = "../ARCHITECTURE_VECTOR_MATH.md#vector-poly-fusion")]
def private reduced(target : JitTarget; x, n : Ir; parts : array<double>) : Ir {
    var r = x
    for (part in parts) {
        r = (target_fuses_math(target) ? v_madd(target, n, like(x, -part), r)
            : as_written(fsub(r, as_written(fmul(n, like(x, part))))))
    }
    return r
}

[arch(at = "../ARCHITECTURE_VECTOR_MATH.md#vector-poly-rail")]
def v_sin_or_cos(target : JitTarget; x : Ir; cosine : bool) : Ir {
    let sign = int_like(x, SIGN)
    let half = float_bits((int_bits(x) & sign) | int_like(x, 0x3f000000u), x)
    let scaled = fadd(fmul(x, like(x, 0.63661977lf)), half)
    let q = v_cvt_vec4i(target, scaled)
    let by_int = target_x64(target) && !target_fuses_math(target)
    let n = by_int ? from_int(q, LLVMTypeOf(x.v)) : unary("trunc", scaled)
    let r = (target_fuses_math(target)
        ? reduced(target, x, n, [1.57079625129lf, 7.54978995489e-8lf])
        : reduced(target, x, n, [1.5703125lf, 4.837512969970703125e-4lf, 7.54978995489e-8lf]))
    let r2 = fmul(r, r)
    let c = fused_polynomial(target, r2, [-0.0013602249lf, 0.0416566950lf, -0.4999990225lf, 1.0lf])
    let s_tail = fused_polynomial(target, r2, [-0.0001950727lf, 0.0083320758lf, -0.1666665247lf])
    let s = v_madd(target, s_tail, fmul(r2, r), r)
    let swap = q << int_like(x, 31u)
    let odd = icmp(swap, int_like(x, 0u), LLVMIntPredicate.LLVMIntSLT)
    let flip = (q << int_like(x, 30u)) & sign
    let res = cosine ? select(odd, s, c) : select(odd, c, s)
    return float_bits(int_bits(res) ^ (cosine ? flip ^ swap : flip), x)
}

def v_tan(target : JitTarget; x : Ir) : Ir {
    let ax = unary("fabs", x)
    let octant = v_cvt_vec4i(target, fmul(ax, like(x, 1.27323954lf)))
    let q = (octant + int_like(x, 1u)) & int_like(x, 0xfffffffeu)
    let r = reduced(target, ax, from_int(q, LLVMTypeOf(x.v)),
        [0.78515625lf, 2.4187564849853515625e-4lf, 3.77489497744594108e-8lf])
    let r2 = fmul(r, r)
    let tail = fused_polynomial(target, r2, [9.38540185543e-3lf, 3.11992232697e-3lf,
        2.44301354525e-2lf, 5.34112807005e-2lf, 1.33387994085e-1lf, 3.33331568548e-1lf])
    let far = fcmp(ax, like(x, 1.0e-4lf), LLVMRealPredicate.LLVMRealOGT)
    let y = select(far, v_madd(target, fmul(tail, r2), r, r), r)
    let direct = (q & int_like(x, 2u)) == int_like(x, 0u)
    let res = select(direct, y, fdiv(like(x, -1.0lf), y))
    return float_bits(int_bits(res) ^ (int_bits(x) & int_like(x, SIGN)), x)
}

[arch(at = "../ARCHITECTURE_VECTOR_MATH.md#kept-as-written")]
def v_tanh(target : JitTarget; x : Ir) : Ir {
    let one = like(x, 1.0lf)
    let ROUND = 12582912.0lf
    let clamped = larger(smaller(x, like(x, 9.0lf)), like(x, -9.0lf))
    let twice = fadd(clamped, clamped)
    let scaled = as_written(v_madd(target, twice, like(x, 1.4426950216293335lf), like(x, ROUND)))
    let n = as_written(fsub(scaled, like(x, ROUND)))
    let r = reduced(target, twice, n, [0.693145751953125lf, 1.428606765330187e-6lf])
    let r2 = fmul(r, r)
    let high = v_madd(target, like(x, 0.008247390389442444lf), r, like(x, 0.04189976677298546lf))
    let low = v_madd(target, like(x, 0.16668395698070526lf), r, like(x, 0.4999912679195404lf))
    let first = fmul(like(x, 0.9999994039535522lf), r)
    let p = v_madd(target, v_madd(target, high, r2, low), r2, first)
    let power = float_bits((int_bits(scaled) << int_like(x, 23u)) + int_like(x, ONE_BITS), x)
    let t = v_madd(target, p, power, power)
    let quotient = fdiv(fsub(t, one), fadd(t, one))
    let series = fused_polynomial(target, fmul(x, x), [0.021869488536155203lf,
        -0.05396825396825397lf, 0.13333333333333333lf, -0.3333333333333333lf, 1.0lf])
    let near = fcmp(unary("fabs", x), like(x, 0.25lf), LLVMRealPredicate.LLVMRealOLT)
    let res = select(near, fmul(x, series), quotient)
    return select(fcmp(x, x, LLVMRealPredicate.LLVMRealOEQ), res, x)
}

def v_exp2(x : Ir) : Ir {
    let clamped = larger(smaller(x, like(x, 128.5lf)), like(x, -126.99999lf))
    let n = unary("floor", clamped)
    let rest = fsub(clamped, n)
    let power = float_bits((to_int(n, int_shape(x)) + int_like(x, 127u)) << int_like(x, 23u), x)
    let p = polynomial(rest, [1.8775767e-3lf, 8.9893397e-3lf, 5.5826318e-2lf, 2.4015361e-1lf,
        6.9315308e-1lf, 9.9999994e-1lf])
    let is_whole = fcmp(rest, like(x, 0.0lf), LLVMRealPredicate.LLVMRealOEQ)
    return select(is_whole, power, fmul(power, p))
}

def v_exp(x : Ir) : Ir => v_exp2(fmul(x, like(x, 1.4426950408889634lf)))

[arch(at = "../ARCHITECTURE_VECTOR_MATH.md#vector-log2-estimate")]
def v_log2_est_p5(x : Ir) : Ir {
    let i = int_bits(x)
    let exponent = (i & int_like(x, 0x7f800000u)) >> int_like(x, 23u)
    let e = from_int(exponent - int_like(x, 127u), LLVMTypeOf(x.v))
    let m = float_bits((i & int_like(x, 0x007fffffu)) | int_like(x, ONE_BITS), x)
    let p = polynomial(m, [-3.4436006e-2lf, 3.1821337e-1lf, -1.2315303lf, 2.5988452lf,
        -3.3241990lf, 3.1157899lf])
    return fadd(fmul(p, fsub(m, like(x, 1.0lf))), e)
}

def v_log(x : Ir) : Ir => fmul(v_log2_est_p5(x), like(x, 0.6931471805599453lf))

def v_pow(x, y : Ir) : Ir {
    let zeroth = fcmp(y, like(y, 0.0lf), LLVMRealPredicate.LLVMRealOEQ)
    return select(zeroth, like(x, 1.0lf), v_exp2(fmul(v_log2_est_p5(x), y)))
}

//! `v_pow` with the sign of `x` where `y` is odd
def v_pow_signed(target : JitTarget; x, y : Ir) : Ir {
    let odd = (v_cvt_vec4i(target, y) & int_like(y, 1u)) << int_like(y, 31u)
    return float_bits(int_bits(v_pow(x, y)) ^ (odd & int_bits(x)), x)
}

//! `op`, an estimate `name` the CPU gives for four or eight lanes
[arch(at = "../ARCHITECTURE_VECTOR_MATH.md#reciprocal-estimates")]
def private estimate(target : JitTarget; name : string; x : Ir;
                     op : block<(wide : Ir) : Ir>) : Ir {
    return in_four_lanes(x, op) if (lane_count(x) != 0)
    return in_one_lane(name, target.features.avx2 ? [4, 8] : [4], x, op)
}

//! x64's estimate `name`, "rcp" or "rsqrt"
def private x64_estimate(target : JitTarget; name : string; x : Ir) : Ir {
    return estimate(target, name, x) $(wide) => intrinsic(lane_count(wide) == 8
        ? "llvm.x86.avx.{name}.ps.256" : "llvm.x86.sse.{name}.ps", null, [wide])
}

//! aarch64's estimate `name`, "recp" or "rsqrt", after two of the
//! CPU's own steps; `power` gives what a step takes of the estimate
def private aarch64_estimate(target : JitTarget; name : string; x : Ir;
                             power : block<(y : Ir) : Ir>) : Ir {
    return estimate(target, name, x) $(wide) {
        var y = unary("aarch64.neon.f{name}e", wide)
        for (_step in range(2)) {
            y = fmul(y, intrinsic("llvm.aarch64.neon.f{name}s", LLVMTypeOf(wide.v),
                [invoke(power, y), wide]))
        }
        return y
    }
}

//! an estimate the CPU gives, made better by Newton's steps
[arch(at = "../ARCHITECTURE_VECTOR_MATH.md#reciprocal-estimates")]
def v_rcp_est(target : JitTarget; x : Ir) : Ir {
    if (target_x64(target)) {
        let y = x64_estimate(target, "rcp", x)
        return fmul(y, fsub(like(x, 2.0lf), fmul(x, y)))
    }
    return aarch64_estimate(target, "recp", x) $(y) => y if (target_aarch64(target))
    return fdiv(like(x, 1.0lf), x)
}

[arch(at = "../ARCHITECTURE_VECTOR_MATH.md#reciprocal-estimates")]
def v_rsqrt_est(target : JitTarget; x : Ir) : Ir {
    if (target_x64(target)) {
        let y = x64_estimate(target, "rsqrt", x)
        let rest = fadd(fmul(fmul(x, y), y), like(x, -3.0lf))
        return fmul(rest, fmul(y, like(x, -0.5lf)))
    }
    return aarch64_estimate(target, "rsqrt", x) $(y) => fmul(y, y) if (target_aarch64(target))
    return fdiv(like(x, 1.0lf), unary("sqrt", x))
}

//! the smallest or the largest lane of `x`
def v_hmin_or_hmax(target : JitTarget; x : Ir; smallest : bool) : Ir {
    let lanes = lane_count(x)
    if (target_aarch64(target) && lanes > 2) {
        return intrinsic("llvm.vector.reduce.{smallest ? "fminimum" : "fmaximum"}",
            LLVMTypeOf(x.v), [x])
    }
    let better = $(a, b : Ir) : Ir => smallest ? smaller(a, b) : larger(a, b)
    if (lanes == 4) {
        let pairs = invoke(better, x, shuffle(x, x, [1, -1, 3, -1]))
        return invoke(better, element(pairs, ir(0u)), element(pairs, ir(2u)))
    }
    let last = element(x, ir(1u))
    return invoke(better, element(x, ir(0u)),
        lanes == 2 ? last : invoke(better, last, element(x, ir(2u))))
}

//! `x` between `low` and `high`: a NaN of a vector's lane gives
//! `high`
def v_clamp(x, low, high : Ir) : Ir {
    return larger(smaller(x, high), low) if (lane_count(x) != 0)
    return select(fcmp(x, low, LLVMRealPredicate.LLVMRealOGT), smaller(x, high), low)
}

def v_saturate(x : Ir) : Ir => v_clamp(x, like(x, 0.0lf), like(x, 1.0lf))

//! the sum of `products` in every lane, as `v_dot3` and `v_dot4` of a
//! runtime below SSE4 add it: each lane begins with its own product
def v_dot_sse2(products : Ir) : Ir {
    if (lane_count(products) == 3) {
        let pairs = fadd(products, shuffle(products, products, [2, 0, 1]))
        return fadd(shuffle(products, products, [1, 2, 0]), pairs)
    }
    let pairs = fadd(products, shuffle(products, products, [3, 0, 1, 2]))
    return fadd(pairs, shuffle(pairs, pairs, [2, 3, 0, 1]))
}

//! on aarch64 a product of 0 and an infinity is 2 or -2, not a NaN,
//! as it is in the runtime there
[arch(at = "../ARCHITECTURE_VECTOR_MATH.md#vector-poly-rail")]
def v_cross3(target : JitTarget; a, b : Ir) : Ir {
    let product = $(x, y : Ir) : Ir => (target_aarch64(target)
        ? intrinsic("llvm.aarch64.neon.fmulx", LLVMTypeOf(x.v), [x, y]) : fmul(x, y))
    let plus = invoke(product, shuffle(a, a, [1, 2, 0, -1]), shuffle(b, b, [2, 0, 1, -1]))
    let minus = invoke(product, shuffle(a, a, [2, 0, 1, -1]), shuffle(b, b, [1, 2, 0, -1]))
    let lanes = fsub(plus, minus)
    return shuffle(lanes, lanes, [0, 1, 2])
}

//! 0 for a NaN
def v_sign(x : Ir) : Ir {
    let zero = like(x, 0.0lf)
    let negative = select(fcmp(x, zero, LLVMRealPredicate.LLVMRealOLT), like(x, -1.0lf), zero)
    return select(fcmp(x, zero, LLVMRealPredicate.LLVMRealOGT), like(x, 1.0lf), negative)
}

def v_smoothstep(low, high, x : Ir) : Ir {
    let zero = like(x, 0.0lf)
    let one = like(x, 1.0lf)
    var t = fdiv(fsub(x, low), fsub(high, low))
    t = (lane_count(x) != 0 ? v_saturate(t)
        : select(fcmp(t, zero, LLVMRealPredicate.LLVMRealOLT), zero,
            select(fcmp(t, one, LLVMRealPredicate.LLVMRealOGT), one, t)))
    return fmul(fmul(t, t), fsub(like(x, 3.0lf), fmul(like(x, 2.0lf), t)))
}

//! the function `math::<name>` of `args`, one the runtime takes from
//! vecmath
def vecmath_call(target : JitTarget; name : string; args : array<Ir>) : Ir {
    let x = args[0]
    return v_sin_or_cos(target, x, name == "cos") if (name == "sin" || name == "cos")
    return v_hmin_or_hmax(target, x, name == "hmin") if (name == "hmin" || name == "hmax")
    return v_tan(target, x) if (name == "tan")
    return v_tanh(target, x) if (name == "tanh")
    return v_exp(x) if (name == "exp")
    return v_exp2(x) if (name == "exp2")
    return v_log(x) if (name == "log")
    return v_log2_est_p5(x) if (name == "log2")
    return v_pow_signed(target, x, args[1]) if (name == "pow")
    return v_pow(x, args[1]) if (name == "pow_est")
    return v_rcp_est(target, x) if (name == "rcp_est")
    return v_rsqrt_est(target, x) if (name == "rsqrt_est")
    return v_saturate(x) if (name == "saturate")
    return fmul(x, like(x, double(3.14159265358979323846 / 180.0))) if (name == "radians")
    return fmul(x, like(x, double(180.0 / 3.14159265358979323846))) if (name == "degrees")
    return v_smoothstep(x, args[1], args[2]) if (name == "smoothstep")
    return v_cross3(target, x, args[1]) if (name == "cross")
    panic("vecmath has no {name}")
}
