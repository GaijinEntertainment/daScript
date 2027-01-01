options gen2
options strict_math
options no_aot = true // strict math promises nothing about AOT

require dastest/testing_boost public
require math
require jit
require daslib/math_bits
require daslib/ast_boost
require daslib/rtti
require _strict_math_helper

//! g_a * g_b rounds to -g_c: a `mad` that rounds the product gives 0
var g_a = 1.1
var g_b = 3.3
var g_c = -3.63
var g_from_initializer = mad(g_a, g_b, g_c)

let FUSED_MAD_BITS = 0xb3bd70a4

def private hinted_sum(a, b : array<float>) : float {
    var sum = 0.0
    for [vectorize] (x, y in a, b) {
        sum = mad(x, y, sum)
    }
    return sum
}

def private plain_sum(a, b : array<float>) : float {
    var sum = 0.0
    for (x, y in a, b) {
        sum = mad(x, y, sum)
    }
    return sum
}

[test(description = "under strict_math mad adds c to the rounded product for a float, a double and float vectors of every width, by a scalar too, in a constant expression and in the initializer of a global; a loop with a vectorize hint sums through mad in the order written")]
def test_strict_mad_rounds_the_product(t : T?) {
    if (HOST_FAST_MATH) {
        t |> skip("a fast-math runtime promises no bits")
        return
    }
    t |> equal(float_bits_to_uint(mad(g_a, g_b, g_c)), 0u)
    t |> equal(float_bits_to_uint(mad(1.1, 3.3, -3.63)), 0u)
    t |> equal(float_bits_to_uint(g_from_initializer), 0u)
    t |> equal(mad(float2(g_a), float2(g_b), float2(g_c)), float2(0.0))
    t |> equal(mad(float3(g_a), float3(g_b), float3(g_c)), float3(0.0))
    t |> equal(mad(float4(g_a), float4(g_b), float4(g_c)), float4(0.0))
    t |> equal(mad(float3(g_a), g_b, float3(g_c)), float3(0.0))
    let a8 = vfloat8(float4(g_a), float4(g_a))
    let b8 = vfloat8(float4(g_b), float4(g_b))
    let c8 = vfloat8(float4(g_c), float4(g_c))
    t |> equal(mad(a8, b8, c8), vfloat8(0.0))
    t |> equal(mad(a8, g_b, c8), vfloat8(0.0))
    t |> equal(mad(vfloat16(a8, a8), vfloat16(b8, b8), vfloat16(c8, c8)), vfloat16(0.0))
    t |> equal(mad(vfloat16(a8, a8), g_b, vfloat16(c8, c8)), vfloat16(0.0))
    let xs <- [for (i in range(1003)); 1.1 + float(i) * 0.37]
    let ys <- [for (i in range(1003)); 3.3 - float(i) * 0.011]
    t |> equal(float_bits_to_uint(hinted_sum(xs, ys)), float_bits_to_uint(plain_sum(xs, ys)))
    let a = double(g_a) * 1.000001lf
    let b = double(g_b)
    let c = double(g_c)
    t |> equal(mad(a, b, c), a * b + c)
}

[test(description = "an [inline] function and a generic of a module without the option compute strict in a strict_math caller, a function that module keeps as a call fuses as the box does, and a lambda made in the strict module is strict")]
def test_strict_reaches_spliced_and_generated_code(t : T?) {
    if (HOST_FAST_MATH) {
        t |> skip("a fast-math runtime promises no bits")
        return
    }
    t |> equal(float_bits_to_uint(spliced_mad(g_a, g_b, g_c)), 0u)
    t |> equal(float_bits_to_uint(generic_mad(g_a, g_b, g_c)), 0u)
    t |> equal(float_bits_to_uint(called_mad(g_a, g_b, g_c)), math_is_fused() ? FUSED_MAD_BITS : 0u)
    var wave <- @(a, b, c : float) : float => mad(a, b, c)
    t |> equal(float_bits_to_uint(invoke(wave, g_a, g_b, g_c)), 0u)
    unsafe {
        delete wave
    }
}

//! the squares of the lanes add to another float in every order but
//! strict math's
var g_lanes3 = float3(5167.0, 7178.0, -4013.0)
var g_lanes4 = float4(6778.0, 5661.0, 286.0, -2237.0)
//! (x + y) + (z + w) is 1, (x + z) + (y + w) is 2
var g_cancels = float4(16777216.0, 1.0, -16777216.0, 1.0)

[test(description = "under strict_math a sum of three lanes adds x and y and then z, and a sum of four adds x + y and z + w, whatever order the runtime of the box has: dot, length, length_sq, inv_length, distance, distance_sq, inv_distance, inv_distance_sq, fast_normalize and normalize of float3, hadd and normalize of float4, and a call folded at compile time")]
def test_strict_lane_sums_have_one_order(t : T?) {
    if (HOST_FAST_MATH) {
        t |> skip("a fast-math runtime promises no bits")
        return
    }
    let v = g_lanes3
    let xx = v.x * v.x
    let yy = v.y * v.y
    let zz = v.z * v.z
    let sum = (xx + yy) + zz
    t |> success(sum != (xx + zz) + yy && sum != (yy + zz) + xx,
        "the three lanes do not tell the orders apart")
    let root = sqrt(sum)
    t |> equal(dot(v, v), sum)
    t |> equal(length_sq(v), sum)
    t |> equal(length(v), root)
    t |> equal(inv_length(v), 1.0 / root)
    t |> equal(distance_sq(v + v, v), sum)
    t |> equal(distance(v + v, v), root)
    t |> equal(inv_distance(v + v, v), 1.0 / root)
    t |> equal(inv_distance_sq(v + v, v), 1.0 / sum)
    t |> equal(fast_normalize(v), float3(v.x / root, v.y / root, v.z / root))
    t |> equal(normalize(v), float3(v.x / root, v.y / root, v.z / root))
    t |> equal(dot(float3(4096.0, 1.0, 4096.0), float3(4096.0, 1.0, -4096.0)), 0.0)

    let q = g_lanes4
    let sq = q * q
    let sum4 = (sq.x + sq.y) + (sq.z + sq.w)
    let apart = (sum4 != (sq.x + sq.z) + (sq.y + sq.w) && sum4 != (sq.x + sq.w) + (sq.y + sq.z)
        && sum4 != ((sq.x + sq.y) + sq.z) + sq.w)
    t |> success(apart, "the four lanes do not tell the orders apart")
    let root4 = sqrt(sum4)
    t |> equal(normalize(q), float4(q.x / root4, q.y / root4, q.z / root4, q.w / root4))
    t |> equal(hadd(sq), sum4)
    t |> equal(hadd(g_cancels), 1.0)
    t |> equal(hadd(float4(16777216.0, 1.0, -16777216.0, 1.0)), 1.0)
}

//! the dot product is 0 in strict math's order, 1 with x + z first
var g_ray = float3(4096.0, 1.0, 4096.0)
var g_normal = float3(4096.0, 1.0, -4096.0)
//! a fused sincos rounds the sine of this angle one bit down
var g_angle = -4.0

let STRICT_SINE_BITS = 0x3f41bdd0
let FUSED_SINE_BITS = 0x3f41bdcf
//! a fused tanh rounds each of these another way
var g_tanh_angles = float4(0.29, 0.44, 0.53, 1.92)
let STRICT_TANH_BITS = uint4(0x3e9073f9, 0x3ed3c934, 0x3ef883de, 0x3f753a11)
//! a fused runtime rounds each of these another way:
//! asin of x, acos of y, atan of z and atan_est of w
var g_arc_points = uint4(0xbf25e96c, 0xbf578801, 0xc0a42680, 0xc07ec88a)
let STRICT_ARC_BITS = uint4(0xbf347ff9, 0x40249585, 0xbfb06b14, 0xbfa98f6c)
//! a fused runtime rounds each of these another way:
//! atan2 of x and atan2_est of y, both over g_arc_run
var g_arc_rises = uint4(0xc096ede5, 0xc0b4ad43, 0xc096ede5, 0xc0b4ad43)
var g_arc_run = 1.3
let STRICT_ARC2_BITS = uint2(0xbfa6a2f8, 0xbfac1838)

[test(description = "under strict_math a function the JITs call in the runtime takes its strict body: sincos gives the bits of sin and cos, sin, cos, tan and tanh of eight and of sixteen the bits of their float4 forms over angles a fused runtime rounds another way, and inv_length_sq, reflect and refract of float3 and hadd of a wide vector add the lanes in strict math's order; refract answers zero past the critical angle and for a NaN ratio; sincos in a module without the option in the same program calls the body of the box")]
def test_strict_calls_take_the_strict_body(t : T?) {
    if (HOST_FAST_MATH) {
        t |> skip("a fast-math runtime promises no bits")
        return
    }
    for (i in range(48)) {
        let x = float(i) * 0.37 - 4.0
        var s, c : float
        sincos(x, s, c)
        t |> equal(float2(s, c), float2(sin(x), cos(x)), "sincos of {x}")
        let lo = float4(x, x + 0.1, x + 0.2, x + 0.3)
        let hi = float4(x + 0.4, x + 0.5, x + 0.6, x + 0.7)
        let wide = vfloat8(lo, hi)
        t |> equal(sin(wide), vfloat8(sin(lo), sin(hi)), "sin of eight from {x}")
        t |> equal(cos(wide), vfloat8(cos(lo), cos(hi)), "cos of eight from {x}")
        t |> equal(tan(wide), vfloat8(tan(lo), tan(hi)), "tan of eight from {x}")
        t |> equal(tanh(wide), vfloat8(tanh(lo), tanh(hi)), "tanh of eight from {x}")
        let wider = vfloat16(wide, wide)
        t |> equal(sin(wider), vfloat16(sin(wide), sin(wide)), "sin of sixteen from {x}")
        t |> equal(cos(wider), vfloat16(cos(wide), cos(wide)), "cos of sixteen from {x}")
        t |> equal(tan(wider), vfloat16(tan(wide), tan(wide)), "tan of sixteen from {x}")
        t |> equal(tanh(wider), vfloat16(tanh(wide), tanh(wide)), "tanh of sixteen from {x}")
    }
    let curve = uint_bits_to_float(STRICT_TANH_BITS)
    t |> equal(tanh(vfloat8(g_tanh_angles, g_tanh_angles)), vfloat8(curve, curve))
    var sine, cosine : float
    sincos(g_angle, sine, cosine)
    t |> equal(float_bits_to_uint(sine), STRICT_SINE_BITS)
    t |> equal(float_bits_to_uint(called_sine(g_angle)),
        math_is_fused() ? FUSED_SINE_BITS : STRICT_SINE_BITS)
    let v = g_lanes3
    let vv = v * v
    let sum = (vv.x + vv.y) + vv.z
    t |> equal(inv_length_sq(v), 1.0 / sum)
    let twice = v * sum + v * sum
    t |> equal(reflect(v, v), v - twice)
    t |> equal(dot(g_ray, g_normal), 0.0)
    t |> equal(reflect(g_ray, g_normal), g_ray)
    let ratio = 0.75
    let bent = g_ray * ratio - g_normal * sqrt(1.0 - ratio * ratio)
    t |> equal(refract(g_ray, g_normal, ratio), bent)
    t |> equal(refract(g_ray, g_normal, 1.5), float3(0.0))
    t |> equal(refract(g_ray, g_normal, uint_bits_to_float(0x7fc00000)), float3(0.0))
    t |> equal(hadd(vfloat8(g_cancels, g_cancels)), 2.0)
    t |> equal(hadd(vfloat16(vfloat8(g_cancels, g_cancels), vfloat8(g_cancels, g_cancels))), 4.0)
}

[test(description = "under strict_math asin, acos, safe_asin, safe_acos, atan, atan2, atan_est and atan2_est of a float4, and the two estimates of a float, give the pinned bits of the unfused bodies")]
def test_strict_inverse_trig_takes_the_strict_body(t : T?) {
    if (HOST_FAST_MATH) {
        t |> skip("a fast-math runtime promises no bits")
        return
    }
    let p = uint_bits_to_float(g_arc_points)
    let arcs = float4(asin(p).x, acos(p).y, atan(p).z, atan_est(p).w)
    t |> equal(float_bits_to_uint(arcs), STRICT_ARC_BITS)
    let safe = float2(safe_asin(p).x, safe_acos(p).y)
    t |> equal(float_bits_to_uint(safe), STRICT_ARC_BITS.xy)
    t |> equal(float_bits_to_uint(atan_est(p.w)), STRICT_ARC_BITS.w)
    let rise = uint_bits_to_float(g_arc_rises)
    let run = float4(g_arc_run)
    let slopes = float2(atan2(rise, run).x, atan2_est(rise, run).y)
    t |> equal(float_bits_to_uint(slopes), STRICT_ARC2_BITS)
    t |> equal(float_bits_to_uint(atan2_est(rise.y, g_arc_run)), STRICT_ARC2_BITS.y)
}

[test(description = "in a module without the option asin, acos, atan, atan_est, atan2 and atan2_est of a float4 give other bits than the strict bodies where the runtime fuses a product and a sum")]
def test_inverse_trig_of_a_plain_module_follows_the_runtime(t : T?) {
    if (HOST_FAST_MATH) {
        t |> skip("a fast-math runtime promises no bits")
        return
    }
    if (!math_is_fused()) {
        t |> skip("this runtime promises no fused step")
        return
    }
    let arcs = float_bits_to_uint(called_arcs(uint_bits_to_float(g_arc_points)))
    let rise = uint_bits_to_float(g_arc_rises)
    let slopes = float_bits_to_uint(called_slopes(rise, float4(g_arc_run)))
    t |> success(arcs.x != STRICT_ARC_BITS.x, "asin gives {arcs.x}")
    t |> success(arcs.y != STRICT_ARC_BITS.y, "acos gives {arcs.y}")
    t |> success(arcs.z != STRICT_ARC_BITS.z, "atan gives {arcs.z}")
    t |> success(arcs.w != STRICT_ARC_BITS.w, "atan_est gives {arcs.w}")
    t |> success(slopes.x != STRICT_ARC2_BITS.x, "atan2 gives {slopes.x}")
    t |> success(slopes.y != STRICT_ARC2_BITS.y, "atan2_est gives {slopes.y}")
}

def private arcs_match_at_every_width(t : T?; lo, hi, unit_lo, unit_hi : float4; at : string) {
    let w8 = vfloat8(lo, hi)
    let unit8 = vfloat8(unit_lo, unit_hi)
    t |> strictEqual(asin(unit8), vfloat8(asin(unit_lo), asin(unit_hi)), "asin of 8 {at}")
    t |> strictEqual(acos(unit8), vfloat8(acos(unit_lo), acos(unit_hi)), "acos of 8 {at}")
    t |> strictEqual(safe_asin(w8), vfloat8(safe_asin(lo), safe_asin(hi)), "safe_asin of 8 {at}")
    t |> strictEqual(safe_acos(w8), vfloat8(safe_acos(lo), safe_acos(hi)), "safe_acos of 8 {at}")
    t |> strictEqual(atan(w8), vfloat8(atan(lo), atan(hi)), "atan of 8 {at}")
    t |> strictEqual(atan_est(w8), vfloat8(atan_est(lo), atan_est(hi)), "atan_est of 8 {at}")
    t |> strictEqual(atan2(w8, unit8), vfloat8(atan2(lo, unit_lo), atan2(hi, unit_hi)),
        "atan2 of 8 {at}")
    t |> strictEqual(atan2_est(w8, unit8),
        vfloat8(atan2_est(lo, unit_lo), atan2_est(hi, unit_hi)), "atan2_est of 8 {at}")
    let w16 = vfloat16(w8, w8)
    let unit16 = vfloat16(unit8, unit8)
    t |> strictEqual(asin(unit16), vfloat16(asin(unit8), asin(unit8)), "asin of 16 {at}")
    t |> strictEqual(acos(unit16), vfloat16(acos(unit8), acos(unit8)), "acos of 16 {at}")
    t |> strictEqual(safe_asin(w16), vfloat16(safe_asin(w8), safe_asin(w8)), "safe_asin of 16 {at}")
    t |> strictEqual(safe_acos(w16), vfloat16(safe_acos(w8), safe_acos(w8)), "safe_acos of 16 {at}")
    t |> strictEqual(atan(w16), vfloat16(atan(w8), atan(w8)), "atan of 16 {at}")
    t |> strictEqual(atan_est(w16), vfloat16(atan_est(w8), atan_est(w8)), "atan_est of 16 {at}")
    t |> strictEqual(atan2(w16, unit16), vfloat16(atan2(w8, unit8), atan2(w8, unit8)),
        "atan2 of 16 {at}")
    t |> strictEqual(atan2_est(w16, unit16),
        vfloat16(atan2_est(w8, unit8), atan2_est(w8, unit8)), "atan2_est of 16 {at}")
}

[test(description = "under strict_math the inverse trigonometric functions of eight and of sixteen floats give the bits of their float4 forms, at the pinned inputs too, and atan_est and atan2_est of a float the bits of a lane")]
def test_strict_inverse_trig_has_one_body_for_every_width(t : T?) {
    if (HOST_FAST_MATH) {
        t |> skip("a fast-math runtime promises no bits")
        return
    }
    for (i in range(48)) {
        let x = float(i) * 0.37 - 4.0
        let lo = float4(x, x + 0.1, x + 0.2, x + 0.3)
        let hi = float4(x + 0.4, x + 0.5, x + 0.6, x + 0.7)
        let unit_lo = lo * 0.07
        arcs_match_at_every_width(t, lo, hi, unit_lo, hi * 0.07, "from {x}")
        t |> strictEqual(atan_est(x), atan_est(lo).x, "atan_est of {x}")
        t |> strictEqual(atan2_est(x, unit_lo.x), atan2_est(lo, unit_lo).x, "atan2_est of {x}")
    }
    let p = uint_bits_to_float(g_arc_points)
    arcs_match_at_every_width(t, p, p, p, p, "at the pinned points")
    let rise = uint_bits_to_float(g_arc_rises)
    let run = float4(g_arc_run)
    arcs_match_at_every_width(t, rise, rise, run, run, "at the pinned rises")
}

//! the vector bodies answer one ulp nearer zero than the exact arc
//! here: asin of x, acos of y
var g_inexact_arcs = uint2(0xbf7d25ee, 0xbf7caff7)
let STRICT_INEXACT_ARC_BITS = uint2(0xbfb5f031, 0x403ec144)

[test(description = "under strict_math exp, exp2, log2, pow, tanh, asin, acos, safe_asin, safe_acos, atan and atan2 of a float give the bits of the x lane of their float4 forms, and all but the first four give the pinned bits of the strict bodies, asin, acos and their safe forms also at two points where the exact arc rounds to the next float")]
def test_strict_floats_take_the_vector_body(t : T?) {
    if (HOST_FAST_MATH) {
        t |> skip("a fast-math runtime promises no bits")
        return
    }
    for (i in range(48)) {
        let x = float(i) * 0.37 - 4.0
        let unit = x * 0.07
        let positive = x * x + 0.25
        t |> strictEqual(exp(x), exp(float4(x)).x, "exp of {x}")
        t |> strictEqual(exp2(x), exp2(float4(x)).x, "exp2 of {x}")
        t |> strictEqual(log2(positive), log2(float4(positive)).x, "log2 of {positive}")
        t |> strictEqual(pow(positive, x), pow(float4(positive), float4(x)).x,
            "pow of {positive}, {x}")
        t |> strictEqual(tanh(x), tanh(float4(x)).x, "tanh of {x}")
        t |> strictEqual(asin(unit), asin(float4(unit)).x, "asin of {unit}")
        t |> strictEqual(acos(unit), acos(float4(unit)).x, "acos of {unit}")
        t |> strictEqual(safe_asin(x), safe_asin(float4(x)).x, "safe_asin of {x}")
        t |> strictEqual(safe_acos(x), safe_acos(float4(x)).x, "safe_acos of {x}")
        t |> strictEqual(atan(x), atan(float4(x)).x, "atan of {x}")
        t |> strictEqual(atan2(x, unit), atan2(float4(x), float4(unit)).x, "atan2 of {x}")
    }
    let p = uint_bits_to_float(g_arc_points)
    let arcs = float3(asin(p.x), acos(p.y), atan(p.z))
    t |> equal(float_bits_to_uint(arcs), STRICT_ARC_BITS.xyz)
    t |> equal(float_bits_to_uint(float2(safe_asin(p.x), safe_acos(p.y))), STRICT_ARC_BITS.xy)
    let rise = uint_bits_to_float(g_arc_rises)
    t |> equal(float_bits_to_uint(atan2(rise.x, g_arc_run)), STRICT_ARC2_BITS.x)
    t |> equal(float_bits_to_uint(tanh(g_tanh_angles.x)), STRICT_TANH_BITS.x)
    let q = uint_bits_to_float(g_inexact_arcs)
    t |> equal(float_bits_to_uint(float2(asin(q.x), acos(q.y))), STRICT_INEXACT_ARC_BITS)
    t |> equal(float_bits_to_uint(float2(safe_asin(q.x), safe_acos(q.y))), STRICT_INEXACT_ARC_BITS)
}

//! even integers at and past the ends of int
var g_past_int = float4(2147483648.0, 3000000000.0, -2147483648.0, -3000000000.0)
var g_negative_base = -1.0

[test(description = "under strict_math pow of a float takes no sign from an exponent past the range of int and keeps it for an odd exponent that fits: pow of -1 is 1 there and -1 at 3")]
def test_strict_pow_of_a_float_signs_as_the_vector(t : T?) {
    for (i in range(4)) {
        t |> equal(pow(g_negative_base, g_past_int[i]), 1.0, "pow of -1 and {g_past_int[i]}")
    }
    t |> equal(pow(g_negative_base, 3.0), -1.0)
}

var g_infinity = uint_bits_to_float(0x7f800000)
var g_not_a_number = uint_bits_to_float(0x7fc00000)
//! its square is past the range of a float
var g_near_max = 3.0e38

[test(description = "under strict_math hypot of two floats is the square root of the sum of their squares in double, rounded to a float, an infinity where either is one even beside a NaN, and hypot of a vector of every width is hypot of each lane")]
def test_strict_hypot_has_one_body(t : T?) {
    if (HOST_FAST_MATH) {
        t |> skip("a fast-math runtime promises no bits")
        return
    }
    for (i in range(48)) {
        let x = float(i) * 0.37 - 4.0
        let y = float(47 - i) * 1.3 - 20.0
        let squares = double(x) * double(x) + double(y) * double(y)
        t |> strictEqual(hypot(x, y), float(sqrt(squares)), "hypot of {x}, {y}")
        let xs = float4(x, x + 0.1, x + 0.2, x + 0.3)
        let ys = float4(y, y + 0.4, y + 0.5, y + 0.6)
        let lanes = float4(hypot(xs.x, ys.x), hypot(xs.y, ys.y),
            hypot(xs.z, ys.z), hypot(xs.w, ys.w))
        t |> strictEqual(hypot(xs, ys), lanes, "hypot of four from {x}")
        t |> strictEqual(hypot(xs.xyz, ys.xyz), lanes.xyz, "hypot of three from {x}")
        t |> strictEqual(hypot(xs.xy, ys.xy), lanes.xy, "hypot of two from {x}")
        let w8 = vfloat8(xs, ys)
        t |> strictEqual(hypot(w8, vfloat8(ys, xs)), vfloat8(lanes, lanes), "hypot of 8 from {x}")
        let w16 = vfloat16(w8, w8)
        t |> strictEqual(hypot(w16, vfloat16(vfloat8(ys, xs), vfloat8(ys, xs))),
            vfloat16(vfloat8(lanes, lanes), vfloat8(lanes, lanes)), "hypot of 16 from {x}")
    }
    t |> equal(hypot(g_infinity, g_not_a_number), g_infinity)
    t |> equal(hypot(g_not_a_number, -g_infinity), g_infinity)
    t |> success(is_nan(hypot(g_not_a_number, g_a)), "a NaN beside a number is a NaN")
    t |> equal(hypot(g_near_max, g_near_max), g_infinity)
    t |> equal(hypot(float4(g_infinity), float4(g_not_a_number)), float4(g_infinity))
}

def private columns4(c0, c1, c2, c3 : float4) : float4x4 {
    var m : float4x4
    m[0] = c0
    m[1] = c1
    m[2] = c2
    m[3] = c3
    return m
}

def private columns3(c0, c1, c2 : float3) : float3x3 {
    var m : float3x3
    m[0] = c0
    m[1] = c1
    m[2] = c2
    return m
}

def private affine(c0, c1, c2, c3 : float3) : float3x4 {
    var m : float3x4
    m[0] = c0
    m[1] = c1
    m[2] = c2
    m[3] = c3
    return m
}

var g_edge_x = float3(1.0, 0.0, -1.0)
var g_edge_y = float3(0.0, 4096.0, -1.0)

[test(description = "under strict_math float4x4 * float4, float3x4 * float3, rotate, float3x3 * float3 and the last column of orthonormal_inverse round each multiply-add apart: g_c + g_a * g_b is 0 in every one of them; each column of a matrix by a matrix is the matrix by that column; determinant of float3x3 and float3x4, inverse of float3x4 and look_at add three lanes in strict math's order; determinant of float4x4, and inverse of float4x4, differ from a module without the option in a build that fuses and equal it in one that does not")]
def test_strict_matrices_round_every_step(t : T?) {
    if (HOST_FAST_MATH) {
        t |> skip("a fast-math runtime promises no bits")
        return
    }
    let zero4 = float4(0.0)
    let m4 = columns4(float4(g_c), zero4, float4(g_a), zero4)
    t |> equal(m4 * float4(1.0, 0.0, g_b, 0.0), zero4)
    let w4 = columns4(zero4, float4(g_c), zero4, float4(g_a))
    t |> equal(w4 * float4(0.0, 1.0, 0.0, g_b), zero4)
    let along4 = float4(1.0, 0.0, g_b, 0.0)
    let n4 = columns4(along4, g_lanes4, float4(0.5), g_cancels)
    let product4 = m4 * n4
    let scaled4 = m4 * columns4(along4, along4 * 2.0, along4 * 4.0, along4 * 8.0)
    for (k in range(4)) {
        t |> equal(product4[k], m4 * n4[k], "column {k} of float4x4 * float4x4")
        t |> equal(scaled4[k], zero4, "column {k} of float4x4 * float4x4 rounds apart")
    }

    let zero3 = float3(0.0)
    let along_y = float3(1.0, g_b, 0.0)
    let along_z = float3(1.0, 0.0, g_b)
    let m34 = affine(float3(g_c), zero3, float3(g_a), zero3)
    t |> equal(m34 * along_z, zero3)
    t |> equal(affine(zero3, float3(g_a), zero3, float3(g_c)) * float3(0.0, g_b, 0.0), zero3)
    let r34 = affine(float3(g_c), float3(g_a), zero3, g_lanes3)
    t |> equal(rotate(r34, along_y), zero3)
    t |> equal(rotate(m34, along_z), zero3)
    let n34 = affine(along_y, g_lanes3, g_ray, g_normal)
    let product34 = r34 * n34
    t |> equal(product34[0], zero3)
    let scaled34 = r34 * affine(along_y, along_y * 2.0, along_y * 4.0, zero3)
    for (k in range(3)) {
        t |> equal(product34[k], rotate(r34, n34[k]), "column {k} of float3x4 * float3x4")
        t |> equal(scaled34[k], zero3, "column {k} of float3x4 * float3x4 rounds apart")
    }
    t |> equal(product34[3], r34 * n34[3])

    let m33 = columns3(float3(g_c), float3(g_a), zero3)
    t |> equal(m33 * along_y, zero3)
    t |> equal(columns3(float3(g_c), zero3, float3(g_a)) * along_z, zero3)
    let n33 = columns3(along_y, g_lanes3, g_ray)
    let product33 = m33 * n33
    t |> equal(product33[0], zero3)
    for (k in range(3)) {
        t |> equal(product33[k], m33 * n33[k], "column {k} of float3x3 * float3x3")
    }

    let column_y = float3(g_c, g_a, 0.0)
    t |> equal(orthonormal_inverse(affine(column_y, column_y, column_y, along_y))[3], zero3)
    let column_z = float3(g_c, 0.0, g_a)
    t |> equal(orthonormal_inverse(affine(column_z, column_z, column_z, along_z))[3], zero3)

    t |> equal(cross(g_edge_x, g_edge_y), g_ray)
    t |> equal(determinant(columns3(g_edge_x, g_edge_y, g_normal)), 0.0)
    let flat = affine(g_edge_x, g_edge_y, g_normal, g_lanes3)
    t |> equal(determinant(flat), 0.0)
    t |> equal(inverse(flat)[0], zero3)
    let up = float3(2.75, 1.0, 0.5)
    let view = look_at(zero3, g_lanes3, up)
    t |> equal(view[2].xyz, normalize(g_lanes3))
    t |> equal(view[0].xyz, normalize(cross(up, view[2].xyz)))
    t |> equal(view[1].xyz, cross(view[2].xyz, view[0].xyz))

    var determinants_apart = 0
    var inverses_apart = 0
    for (i in range(64)) {
        let x = float(i) * 0.37 - 4.0
        let m = columns4(float4(x, 1.1, 3.3, -3.63), float4(0.7, x * x, 1.3, 2.9),
            float4(-1.9, 0.3, x + 5.1, 7.7), float4(2.3, -0.9, 1.7, x - 3.1))
        determinants_apart += determinant(m) == called_determinant(m) ? 0 : 1
        inverses_apart += inverse(m) == called_inverse(m) ? 0 : 1
    }
    let fused = math_is_fused()
    t |> success(fused ? determinants_apart > 0 : determinants_apart == 0,
        "{determinants_apart} of 64 determinants differ from a module without the option")
    t |> success(fused ? inverses_apart > 0 : inverses_apart == 0,
        "{inverses_apart} of 64 inverses differ from a module without the option")
}

def private rotation_at(x : float) : float4 => normalize(float4(x, 1.1, 3.3, -3.63))

def private other_rotation_at(x : float) : float4 => normalize(float4(0.7, x * x, 1.3, 2.9))

[test(description = "under strict_math quat_mul, quat_mul_vec and compose round every product and sum apart: each gives the bits of its formula written out with * and +")]
def test_strict_quaternion_products_round_every_step(t : T?) {
    if (HOST_FAST_MATH) {
        t |> skip("a fast-math runtime promises no bits")
        return
    }
    for (i in range(64)) {
        let x = float(i) * 0.37 - 4.0
        let a = rotation_at(x)
        let b = other_rotation_at(x)
        var xyz = b.xyz * a.w
        xyz = a.xyz * b.w + xyz
        xyz = a.yzx * b.zxy + xyz
        xyz = xyz - a.zxy * b.yzx
        let w = (a.w * b.w - a.z * b.z) - (a.x * b.x + a.y * b.y)
        t |> equal(quat_mul(a, b), float4(xyz, w), "quat_mul at {x}")

        let v = b.xyz
        let bend = cross(a.xyz, v) + cross(a.xyz, v)
        t |> equal(quat_mul_vec(a, v), v + (bend * a.w + cross(a.xyz, bend)), "quat_mul_vec at {x}")

        let twice = a + a
        let t0 = a.zxy * twice.xyz + twice.yzx * a.w
        let t1 = (float3(1.0) - a.yzx * twice.yzx) - a.zxy * twice.zxy
        let t2 = a.yzx * twice.xyz - twice.zxy * a.w
        let scale = v + float3(2.0)
        let placed = compose(v, a, scale)
        t |> equal(placed[0], float4(float3(t1.x, t0.y, t2.z) * scale.x, 0.0),
            "column 0 of compose at {x}")
        t |> equal(placed[1], float4(float3(t2.x, t1.y, t0.z) * scale.y, 0.0),
            "column 1 of compose at {x}")
        t |> equal(placed[2], float4(float3(t0.x, t2.y, t1.z) * scale.z, 0.0),
            "column 2 of compose at {x}")
        t |> equal(placed[3], float4(v, 1.0), "column 3 of compose at {x}")
    }
}

[test(description = "under strict_math quat_from_unit_vec_ang, quat_from_euler of a vector and of three floats and euler_from_quat away from the poles and at both give the bits of their formulas over the strict sin, cos and atan2 of a vector")]
def test_strict_quaternions_take_the_strict_trigonometry(t : T?) {
    if (HOST_FAST_MATH) {
        t |> skip("a fast-math runtime promises no bits")
        return
    }
    for (i in range(64)) {
        let x = float(i) * 0.37 - 4.0
        let a = rotation_at(x)
        let b = other_rotation_at(x)
        let axis = normalize(b.xyz)
        let half = x * 0.5
        t |> equal(quat_from_unit_vec_ang(axis, x), float4(axis * sin(half), cos(half)),
            "quat_from_unit_vec_ang at {x}")

        let angles = b.xyz * x
        let s = sin(angles * 0.5)
        let c = cos(angles * 0.5)
        let q1 = float4(s.x * s.y, s.x * c.y, c.x * s.y, c.x * c.y) * c.z
        let q2 = float4(c.x * c.y, c.x * s.y, s.x * c.y, s.x * s.y) * s.z
        let turned = float4((q1 + q2).xy, (q1 - q2).zw)
        t |> equal(quat_from_euler(angles), turned, "quat_from_euler of a vector at {x}")
        t |> equal(quat_from_euler(angles.x, angles.y, angles.z), turned,
            "quat_from_euler of three floats at {x}")

        let half_sin_attitude = a.x * a.y + a.z * a.w
        if (abs(half_sin_attitude) < 0.49) {
            let sq = a * a
            let sin_attitude = half_sin_attitude + half_sin_attitude
            let rise = float4(a.y * a.w - a.x * a.z, sin_attitude, a.x * a.w - a.y * a.z, 0.0)
            let run = float4(0.5 - (sq.y + sq.z), sqrt(1.0 - sin_attitude * sin_attitude),
                0.5 - (sq.x + sq.z), 1.0)
            t |> equal(euler_from_quat(a), atan2(rise, run).xyz, "euler_from_quat at {x}")
        }

        let m = sin(x) * sqrt(0.5)
        let n = cos(x) * sqrt(0.5)
        let heading = atan2(float4(m), float4(n)).x
        t |> equal(euler_from_quat(float4(m, m, n, n)), float3(heading + heading, PI * 0.5, 0.0),
            "euler_from_quat at the upper pole, {x}")
        let down = atan2(float4(m), float4(-n)).x
        t |> equal(euler_from_quat(float4(m, -m, n, -n)),
            float3(-abs(down + down), -PI * 0.5, 0.0), "euler_from_quat at the lower pole, {x}")
    }
    let rise = uint_bits_to_float(g_arc_rises).x
    let turn = uint_bits_to_float(STRICT_ARC2_BITS.x)
    t |> equal(euler_from_quat(float4(rise, 0.5 / rise, 0.0, g_arc_run)),
        float3(turn + turn, PI * 0.5, 0.0), "euler_from_quat at a pole over the pinned atan2")
}

//! cosines whose fused arc cosine has other bits than the strict one
var g_slerp_cosines = uint4(0x3e5e1932, 0x3e672978, 0x3e6a387f, 0x3e6f87aa)

[test(description = "under strict_math quat_slerp far from the same rotation, next to it and next to its opposite gives the bits of its formula over the strict acos and sin of a vector and the strict dot of four lanes")]
def test_strict_quat_slerp_takes_the_strict_trigonometry(t : T?) {
    if (HOST_FAST_MATH) {
        t |> skip("a fast-math runtime promises no bits")
        return
    }
    let weight = 0.3
    for (i in range(64)) {
        let x = float(i) * 0.37 - 4.0
        let a = rotation_at(x)
        let b = other_rotation_at(x)
        let cosine = dot(a, b)
        if (abs(cosine) < 0.9999) {
            let arc = acos(float4(abs(cosine))).x
            let parts = sin(float4(arc * (1.0 - weight), arc * weight, arc, arc))
            let b_on_side_of_a = cosine < 0.0 ? -b : b
            t |> equal(quat_slerp(weight, a, b),
                (a * parts.x + b_on_side_of_a * parts.y) / parts.z, "quat_slerp at {x}")
        }
        let close_to_a = normalize(a + float4(0.001, -0.002, 0.0005, 0.001))
        let toward = a + (close_to_a - a) * weight
        t |> equal(quat_slerp(weight, a, close_to_a), toward / sqrt(dot(toward, toward)),
            "quat_slerp next to the same rotation at {x}")
        let away = (a - close_to_a) * weight - a
        t |> equal(quat_slerp(weight, a, -close_to_a), away / sqrt(dot(away, away)),
            "quat_slerp next to the opposite rotation at {x}")
    }
    let cosines = uint_bits_to_float(g_slerp_cosines)
    for (lane in range(4)) {
        let cosine = cosines[lane]
        let a = float4(1.0, 0.0, 0.0, 0.0)
        let b = float4(cosine, sqrt(1.0 - cosine * cosine), 0.0, 0.0)
        let arc = acos(float4(cosine)).x
        let parts = sin(float4(arc * (1.0 - weight), arc * weight, arc, arc))
        t |> equal(quat_slerp(weight, a, b), (a * parts.x + b * parts.y) / parts.z,
            "quat_slerp over a cosine of {cosine}")
    }
}

[test(description = "under strict_math quat_from_unit_arc, quat of float3x3, float3x4 and float4x4 and decompose add three lanes in strict math's order: an arc of two vectors whose dot product is 0 in that order is a quarter turn, an arc of opposite vectors is a half turn about an axis across the first, a matrix whose determinant is 0 in that order is not mirrored, and decompose gives the lengths of the columns as its scale and the rotation quat gives")]
def test_strict_quaternions_add_lanes_in_one_order(t : T?) {
    if (HOST_FAST_MATH) {
        t |> skip("a fast-math runtime promises no bits")
        return
    }
    t |> equal(quat_from_unit_arc(g_ray, g_normal),
        float4(cross(g_ray, g_normal), 1.0) / sqrt(2.0))
    for (i in range(64)) {
        let x = float(i) * 0.37 - 4.0
        let v = normalize(float3(x, 1.1, 3.3))
        let across = float4(v.y, -v.x, 0.0, 0.0)
        t |> equal(quat_from_unit_arc(v, -v), across / sqrt(dot(across, across)),
            "quat_from_unit_arc of opposite vectors at {x}")
    }
    t |> equal(quat_from_unit_arc(float3(0.0, 0.0, 1.0), float3(0.0, 0.0, -1.0)),
        float4(1.0, 0.0, 0.0, 0.0))

    let flat = columns3(g_edge_x, g_edge_y, -g_normal)
    t |> equal(determinant(flat), 0.0)
    let upright = quat(columns3(g_edge_x, g_edge_y, g_normal))
    t |> success(quat(flat) != upright, "quat of float3x3 mirrors a determinant of 0")
    t |> success(quat(affine(g_edge_x, g_edge_y, -g_normal, g_lanes3)) != upright,
        "quat of float3x4 mirrors a determinant of 0")
    let flat4 = columns4(float4(g_edge_x, 0.0), float4(g_edge_y, 0.0), float4(-g_normal, 0.0),
        float4(g_lanes3, 1.0))
    t |> success(quat(flat4) != upright, "quat of float4x4 mirrors a determinant of 0")
    t |> equal(quat(flat4), quat(flat))

    var pos, scale : float3
    var rot : float4
    decompose(flat4, pos, rot, scale)
    t |> equal(pos, g_lanes3)
    t |> equal(scale, float3(length(g_edge_x), length(g_edge_y), length(g_normal)))
    t |> equal(rot, quat(flat4))
    for (i in range(64)) {
        let x = float(i) * 0.37 - 4.0
        let m = columns4(float4(x, 1.1, 3.3, 0.0), float4(0.7, x * x, 1.3, 0.0),
            float4(-1.9, 0.3, x + 5.1, 0.0), float4(2.3, -0.9, 1.7, 1.0))
        decompose(m, pos, rot, scale)
        let lengths = float3(length(m[0].xyz), length(m[1].xyz), length(m[2].xyz))
        t |> equal(abs(scale), lengths, "the scale of decompose at {x}")
        t |> equal(rot, quat(m), "the rotation of decompose at {x}")
    }
}

[test(description = "in a module without the option quat_mul, quat_mul_vec, quat_from_unit_vec_ang, quat_from_euler, euler_from_quat, quat_slerp, compose and decompose give other bits than under strict_math for some of 256 rotations where the runtime fuses a product and a sum, and the same bits where it does not")]
def test_quaternions_of_a_plain_module_follow_the_runtime(t : T?) {
    if (HOST_FAST_MATH) {
        t |> skip("a fast-math runtime promises no bits")
        return
    }
    var apart : int[12]
    for (i in range(256)) {
        let x = float(i) * 0.031 - 4.0
        let strict = quaternion_results(rotation_at(x), other_rotation_at(x), 0.3)
        let plain = called_quaternion_results(rotation_at(x), other_rotation_at(x), 0.3)
        for (count, strict_result, plain_result in apart, strict, plain) {
            count += strict_result == plain_result ? 0 : 1
        }
    }
    let fused = math_is_fused()
    for (count, name in apart, QUATERNION_RESULTS) {
        t |> success(fused ? count > 0 : count == 0,
            "{count} of 256 results of {name} differ from a module without the option")
    }
}

[test(description = "in a module without the option quat_from_unit_arc and quat of float3x3, float3x4 and float4x4 add three lanes in the order dot of float3 has there: where that dot of two vectors is 1 and the strict one is 0, the arc is not a quarter turn and the matrix is mirrored")]
def test_quaternion_lane_sums_of_a_plain_module_follow_the_box(t : T?) {
    if (HOST_FAST_MATH) {
        t |> skip("a fast-math runtime promises no bits")
        return
    }
    let box_dot = called_dot(g_ray, g_normal)
    t |> equal(called_arc(g_ray, g_normal),
        float4(cross(g_ray, g_normal), box_dot + 1.0) / sqrt(box_dot * 2.0 + 2.0))

    let flat = columns3(g_edge_x, g_edge_y, -g_normal)
    let rotation = box_dot == 0.0 ? quat(flat) : quat(columns3(g_edge_x, g_edge_y, g_normal))
    t |> equal(called_quat(flat), rotation, "quat of float3x3")
    t |> equal(called_quat(affine(g_edge_x, g_edge_y, -g_normal, g_lanes3)), rotation,
        "quat of float3x4")
    let flat4 = columns4(float4(g_edge_x, 0.0), float4(g_edge_y, 0.0), float4(-g_normal, 0.0),
        float4(g_lanes3, 1.0))
    t |> equal(called_quat(flat4), rotation, "quat of float4x4")
}

[test(description = "sinh, cosh, asinh, acosh, atanh, expm1, log10, log1p, cbrt and exp_std have no strict body, so under strict_math they stay the C library's")]
def test_the_c_library_keeps_the_rest(t : T?) {
    for (name in ["sinh", "cosh", "asinh", "acosh", "atanh", "expm1", "log10", "log1p", "cbrt",
            "exp_std"]) {
        var seen = 0
        get_module("math") |> for_each_function(name) $(fn) {
            t |> success(get_strict_builtin_function_address(fn) == null,
                "{name} has no strict body")
            seen ++
        }
        t |> success(seen > 0, "{name} is a function of math")
    }
}

[test(description = "get_strict_builtin_function_address answers the strict body of sincos of a float, apart from the address of its plain one in a build that fuses, and null for sincos of a double, which has no strict body and no strict link name")]
def test_strict_body_getters(t : T?) {
    var seen = 0
    get_module("math") |> for_each_function("sincos") $(fn) {
        let strict = get_strict_builtin_function_address(fn)
        if (get_mangled_name(fn) == "@math::sincos Cf &If &If") {
            t |> success(strict != null, "sincos of a float has a strict body")
            if (math_is_fused()) {
                t |> success(strict != get_builtin_function_address(fn), "it is not the plain one")
            }
        } else {
            t |> success(strict == null, "sincos of a double has no strict body")
            t |> success(empty(get_strict_builtin_function_link_name(fn)), "and no name for one")
        }
        seen ++
    }
    t |> equal(seen, 2)
}
