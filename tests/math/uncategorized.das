options gen2
require dastest/testing_boost
require math
require jit
require daslib/math_bits
require UnitTest

[test(description = "the switched scalar builtins return exactly the CRT results and the measuring twins stay within a few ulp of the double CRT")]
def test_scalar_crt_twins(t : T?) {
    t |> run("switched scalar builtins are the CRT exactly") @@(t : T?) {
        // windows x86 keeps the vecmath exp, exp2, log2 and pow (sim_policy.h)
        if (get_platform_name() == "windows" && get_architecture_name() == "x86") {
            return
        }
        var y = 0.05f
        while (y < 20.) {
            t |> equal(exp(y), crt_expf(y), "exp({y})")
            t |> equal(exp2(y), crt_exp2f(y), "exp2({y})")
            t |> equal(log2(y), crt_log2f(y), "log2({y})")
            t |> equal(pow(y, 1.5f), crt_powf(y, 1.5f), "pow({y}, 1.5)")
            y += 0.37f
        }
    }
    t |> run("the measuring twins agree with the double CRT") @@(t : T?) {
        var y = 0.05f
        while (y < 20.) {
            t |> success(abs(crt_logf(y) - float(log(double(y)))) <= 4e-7f * max(1.0f, abs(crt_logf(y))), "crt_logf({y}) = {crt_logf(y)}")
            y += 0.37f
        }
        var z = -1.4f
        while (z < 1.4) {
            t |> success(abs(crt_sinf(z) - float(sin(double(z)))) <= 4e-7f, "crt_sinf({z}) = {crt_sinf(z)}")
            t |> success(abs(crt_cosf(z) - float(cos(double(z)))) <= 4e-7f, "crt_cosf({z}) = {crt_cosf(z)}")
            t |> success(abs(crt_tanf(z) - float(tan(double(z)))) <= 2e-6f * max(1.0f, abs(crt_tanf(z))), "crt_tanf({z}) = {crt_tanf(z)}")
            z += 0.11f
        }
    }
}

var g_abs_top_bit = 0x80000000u

[never_inline]
def private unsigned_abs(x : uint; y : uint64;
                         v : uint4) : tuple<x : uint; y : uint64; v : uint4> =>
    (x = abs(x), y = abs(y), v = abs(v))

[test(description = "abs of an unsigned value is the value itself, also when its top bit is set, for uint, uint64 and uint4.")]
def test_abs_of_unsigned(t : T?) {
    let top = g_abs_top_bit + 5u
    let top64 = (uint64(g_abs_top_bit) << 32ul) + 5ul
    let res = unsigned_abs(top, top64, uint4(top, 1u, top + 1u, 0xffffffffu))
    t |> equal(res.x, top)
    t |> equal(res.y, top64)
    t |> equal(res.v, uint4(top, 1u, top + 1u, 0xffffffffu))
}

[never_inline]
def private unsigned_to_float(v2 : uint2; v3 : uint3;
                              v4 : uint4) : tuple<a : float2; b : float3; c : float4> =>
    (a = float2(v2), b = float3(v3), c = float4(v4))

[never_inline]
def private float_to_unsigned(v2 : float2; v3 : float3;
                              v4 : float4) : tuple<a : uint2; b : uint3; c : uint4> =>
    (a = uint2(v2), b = uint3(v3), c = uint4(v4))

[test(description = "the last column of look_at is 0, 0, 0, 1, so a point it moves keeps its w")]
def test_look_at_last_column(t : T?) {
    let view = look_at(float3(1.0, 2.0, 3.0), float3(0.0), float3(0.0, 1.0, 0.0))
    t |> equal(float4(view[0].w, view[1].w, view[2].w, view[3].w), float4(0.0, 0.0, 0.0, 1.0))
    t |> equal(view[3].xyz, float3(1.0, 2.0, 3.0))
}

[test(description = "A uint vector with the top bit set converts to float as an unsigned value, and a float past 2^31 converts to uint, lane by lane as the scalar casts do, for 2, 3 and 4 lanes.")]
def test_unsigned_vector_conversions(t : T?) {
    let top = g_abs_top_bit + 256u
    let big = float(top)
    let f = unsigned_to_float(uint2(top, 1u), uint3(1u, top, 2u), uint4(3u, 4u, 5u, top))
    t |> equal(f.a, float2(big, 1.0))
    t |> equal(f.b, float3(1.0, big, 2.0))
    t |> equal(f.c, float4(3.0, 4.0, 5.0, big))
    let u = float_to_unsigned(float2(big, 1.0), float3(1.0, big, 2.0), float4(3.0, 4.0, 5.0, big))
    t |> equal(u.a, uint2(top, 1u))
    t |> equal(u.b, uint3(1u, top, 2u))
    t |> equal(u.c, uint4(3u, 4u, 5u, top))
}

[never_inline]
def private rounded(x : float4) : tuple<down : float4; up : float4; cut : float4; near : float4> =>
    (down = floor(x), up = ceil(x), cut = trunc(x), near = round(x))

[never_inline]
def private rounded(x : float) : float4 => float4(floor(x), ceil(x), trunc(x), round(x))

[test(description = "floor, ceil, trunc and round return a float past the int range as it is, and a zero they return keeps the sign of the argument but in a fast-math build, for a float and for a float4")]
def test_rounding_past_int_range(t : T?) {
    let big = float4(1e10, -1e10, 2147483648.0, -8388609.0)
    let whole = rounded(big)
    t |> equal(whole.down, big)
    t |> equal(whole.up, big)
    t |> equal(whole.cut, big)
    t |> equal(whole.near, big)
    t |> equal(fract(big), float4(0.0))
    for (i in range(4)) {
        t |> equal(rounded(big[i]), float4(big[i]))
    }
    return if (HOST_FAST_MATH)
    let minus = 0x80000000u
    let small = rounded(float4(-0.0, 0.0, -0.25, 0.25))
    t |> equal(float_bits_to_uint(small.cut), uint4(minus, 0u, minus, 0u))
    t |> equal(float_bits_to_uint(small.near), uint4(minus, 0u, minus, 0u))
    t |> equal(float_bits_to_uint(small.up).xyz, uint3(minus, 0u, minus))
    t |> equal(float_bits_to_uint(small.down).xyw, uint3(minus, 0u, 0u))
    t |> equal(float_bits_to_uint(rounded(-0.0)), uint4(minus))
    t |> equal(float_bits_to_uint(rounded(-0.25)).yzw, uint3(minus))
}

[test(description = "tan(-0.0) is -0.0 and tan(0.0) is 0.0")]
def test_tan_of_a_zero(t : T?) {
    if (HOST_FAST_MATH) {
        t |> skip("a fast-math build does not keep the sign of a zero")
        return
    }
    let zeros = tan(float4(-0.0, 0.0, -0.0, 0.0))
    t |> equal(float_bits_to_uint(zeros), uint4(0x80000000u, 0u, 0x80000000u, 0u))
}

[never_inline]
def private waves(x : float) : float3 => float3(sin(x), cos(x), tan(x))

[test(description = "sin, cos and tan of a large float stay within 0.0005 of the exact value where the runtime fuses a product and a sum, and sincos of it is within 1e-6 of sin and cos")]
def test_waves_of_a_large_float(t : T?) {
    let got = waves(1e6)
    var s, c : float
    sincos(1e6, s, c)
    t |> success(abs(s - got.x) < 1e-6 && abs(c - got.y) < 1e-6, "sincos(1e6) = {s}, {c}")
    if (!math_is_fused()) {
        t |> skip("this runtime rounds the product of the range reduction")
        return
    }
    t |> success(abs(got.x + 0.349994) < 5e-4, "sin(1e6) = {got.x}")
    t |> success(abs(got.y - 0.936752) < 5e-4, "cos(1e6) = {got.y}")
    t |> success(abs(got.z + 0.373624) < 5e-4, "tan(1e6) = {got.z}")
}

[test(description = "orthonormal_inverse of a float3x3 rotation undoes the rotation, and that of a float3x4 undoes the rotation and the move")]
def test_orthonormal_inverse(t : T?) {
    var turn = identity3x3()
    turn[0] = float3(0.6, 0.8, 0.0)
    turn[1] = float3(-0.8, 0.6, 0.0)
    let back = orthonormal_inverse(turn)
    let same = back * turn
    for (row in range(3)) {
        t |> success(length(same[row] - identity3x3()[row]) < 1e-6, "row {row} is {same[row]}")
    }
    t |> success(length(back[0] - float3(0.6, -0.8, 0.0)) < 1e-6, "the inverse is {back[0]}")
    var placed = identity3x4()
    placed[0] = turn[0]
    placed[1] = turn[1]
    placed[3] = float3(1.0, 2.0, 3.0)
    let point = float3(5.0, -6.0, 7.0)
    let returned = orthonormal_inverse(placed) * (placed * point)
    t |> success(length(returned - point) < 1e-5, "the point comes back as {returned}")
}

//! even integers at and past the ends of int
var g_past_int = float4(2147483648.0, 3000000000.0, -2147483648.0, -3000000000.0)
var g_negative_bases = float4(-1.0)

[test(description = "pow of a float4 takes no sign from an exponent past the range of int, which is an even integer: pow of -1 is 1 there, and an odd exponent that fits keeps the sign of the base")]
def test_pow_past_the_range_of_int_is_even(t : T?) {
    t |> equal(pow(g_negative_bases, g_past_int), float4(1.0))
    t |> equal(pow(g_negative_bases, float4(3.0, 2.0, -3.0, 16777215.0)),
        float4(-1.0, 1.0, -1.0, -1.0))
}
