options gen2
options strict_math
options no_aot = true // strict math promises nothing about AOT

require dastest/testing_boost public
require math
require jit
require daslib/math_bits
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
