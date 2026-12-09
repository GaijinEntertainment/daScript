options gen2
require dastest/testing_boost
require math
require daslib/math_bits
require daslib/fp4_cvt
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

[test(description = "f32_to_e2m1 returns each E2M1 magnitude's own code in both signs, takes a tie to the even code, saturates at 6 and keeps a zero's sign; e2m1_to_f16 is each code's value as a half")]
def test_fp4_cvt_e2m1(t : T?) {
    let mags = fixed_array(0.0, 0.5, 1.0, 1.5, 2.0, 3.0, 4.0, 6.0)
    let halves = fixed_array(0x0000u, 0x3800u, 0x3C00u, 0x3E00u, 0x4000u, 0x4200u, 0x4400u, 0x4600u)
    for (m, h, c in mags, halves, count()) {
        t |> equal(f32_to_e2m1(m), uint(c), "{m} is code {c}")
        t |> equal(f32_to_e2m1(-m), uint(c) | 8u, "-{m} is code {c} under the sign bit")
        t |> equal(e2m1_to_f16(uint(c)), h, "code {c} is {m} as a half")
        t |> equal(e2m1_to_f16(uint(c) | 8u), h | 0x8000u, "... and -{m} under the sign bit")
    }
    t |> equal(f32_to_e2m1(0.25), 0u, "the tie at 0.25 goes to 0, the even code")
    t |> equal(f32_to_e2m1(0.75), 2u, "the tie at 0.75 goes to 1")
    t |> equal(f32_to_e2m1(2.5), 4u, "the tie at 2.5 goes to 2")
    t |> equal(f32_to_e2m1(5.0), 6u, "the tie at 5 goes to 4")
    t |> equal(f32_to_e2m1(5.01), 7u, "past the tie is 6")
    t |> equal(f32_to_e2m1(1.0e30), 7u, "a large value saturates at 6")
    t |> equal(f32_to_e2m1(-0.1), 8u, "a negative that rounds to zero keeps its sign bit")
    t |> equal(f32_to_e2m1(uint_bits_to_float(0x7FC00000u)), 7u, "a NaN saturates at 6")
}

[test(description = "f32_to_ue4m3 returns every finite E4M3 byte for that byte's own value, rounds a midpoint to the even byte, saturates at 0x7E and converts zero, a negative and a NaN to 0")]
def test_fp4_cvt_ue4m3(t : T?) {
    var misses = 0
    for (b in range(127)) {
        let e = b >> 3
        let m = b & 7
        var v = float(e == 0 ? m : 8 + m)   // in units of 2^-9 at exponent 0, 2^(e - 10) above it
        for (_ in range(e == 0 ? 9 : abs(e - 10))) {
            v *= e < 10 ? 0.5 : 2.0
        }
        misses += int(f32_to_ue4m3(v)) == b ? 0 : 1
    }
    t |> equal(misses, 0, "every byte 0x00 .. 0x7E round-trips its value")
    t |> equal(f32_to_ue4m3(1.0), 0x38u, "1.0 is 0x38")
    t |> equal(f32_to_ue4m3(1.0625), 0x38u, "the midpoint of 1.0 and 1.125 goes to the even byte")
    t |> equal(f32_to_ue4m3(1.1875), 0x3Au, "the midpoint of 1.125 and 1.25 goes to the even byte")
    t |> equal(f32_to_ue4m3(448.0), 0x7Eu, "448 is the largest finite byte")
    t |> equal(f32_to_ue4m3(3.0e38), 0x7Eu, "a large value saturates there, never the NaN code")
    t |> equal(f32_to_ue4m3(0.0), 0u, "zero")
    t |> equal(f32_to_ue4m3(-2.0), 0u, "a negative")
    t |> equal(f32_to_ue4m3(uint_bits_to_float(0x7FC00000u)), 0u, "a NaN")
}
