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
