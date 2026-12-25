options gen2
require dastest/testing_boost
require daslib/faker
require daslib/fuzzer

require _fake_numeric

require math

[test(description = "min and max pass the generated fuzz comparison for every numeric type")]
def test_min_max(t : T?) {
    fake_numeric2(min)
    fake_numeric2(max)
}

[test(description = "the float and double math functions pass the generated fuzz comparison, and is_finite, is_nan and sincos survive fuzzing")]
def test_float_and_double(t : T?) {
    fake_numeric(sin)
    fake_numeric(cos)
    fake_numeric(tan)
    fake_numeric(atan)
    fake_numeric(asin)
    fake_numeric(acos)
    fake_numeric2(atan2)
    fake_numeric(exp)
    fake_numeric(log)
    fake_numeric(exp2)
    fake_numeric(log2)
    fake_numeric(log10)
    fake_numeric(log1p)
    fake_numeric(expm1)
    fake_numeric(cbrt)
    fake_numeric(rcp)
    fake_numeric2(pow)
    fake_numeric2(hypot)
    fake_numeric2(fmod)
    fake_numeric2(remainder)
    fake_numeric(sqrt)
    fake_numeric(trunc)
    fake_numeric(abs)
    fake_numeric(sign)
    fake_numeric(sinh)
    fake_numeric(cosh)
    fake_numeric(tanh)
    fake_numeric(asinh)
    fake_numeric(acosh)
    fake_numeric(atanh)

    fake_float(ceil)
    fake_float(floor)
    fake_float(saturate)

    t |> run("fuzz is_finit") @@(t : T?) {
        var fake <- Faker()
        fuzz() {
            t |> accept(is_finite(fake |> random_float))
        }
        fuzz() {
            t |> accept(is_finite(fake |> random_double))
        }
    }

    t |> run("fuzz is_nan") @@(t : T?) {
        var fake <- Faker()
        fuzz() {
            t |> accept(is_nan(fake |> random_float))
        }
        fuzz() {
            t |> accept(is_nan(fake |> random_double))
        }
    }

    t |> run("fuzz sincos") @@(t : T?) {
        var fake <- Faker()
        fuzz() {
            var s, c : float
            sincos(fake |> random_float, s, c)
        }
        fuzz() {
            var s, c : double
            sincos(fake |> random_double, s, c)
        }
    }
}

[test(description = "the float-only math functions pass the generated fuzz comparison")]
def test_float_only(t : T?) {
    fake_float(atan_est)
    fake_float2(atan2_est)
    fake_float(rcp_est)
    fake_float(rsqrt)
    fake_float(rsqrt_est)
    fake_float(ceili)
    fake_float(roundi)
    fake_float(trunci)
    fake_float(floori)
}


[test(description = "cross, distance and reflect on float3 survive fuzzing")]
def test_float3_only(t : T?) {
    t |> run("fuzz cross") @@(t : T?) {
        var fake <- Faker()
        fuzz() {
            t |> accept(cross(fake |> random_float3, fake |> random_float3))
        }
    }

    t |> run("fuzz distance") @@(t : T?) {
        var fake <- Faker()
        fuzz() {
            t |> accept(distance(fake |> random_float3, fake |> random_float3))
        }
    }

    t |> run("fuzz distance_sq") @@(t : T?) {
        var fake <- Faker()
        fuzz() {
            t |> accept(distance_sq(fake |> random_float3, fake |> random_float3))
        }
    }

    t |> run("fuzz inv_distance") @@(t : T?) {
        var fake <- Faker()
        fuzz() {
            t |> accept(inv_distance(fake |> random_float3, fake |> random_float3))
        }
    }

    t |> run("fuzz inv_distance_sq") @@(t : T?) {
        var fake <- Faker()
        fuzz() {
            t |> accept(inv_distance_sq(fake |> random_float3, fake |> random_float3))
        }
    }

    t |> run("fuzz reflect") @@(t : T?) {
        var fake <- Faker()
        fuzz() {
            t |> accept(reflect(fake |> random_float3, fake |> random_float3))
        }
    }
}

[test(description = "the float2, float3 and float4 math functions pass the generated fuzz comparison")]
def test_float234(t : T?) {
    fake_float2_234(dot)
    fake_float_234(fast_normalize)
    fake_float_234(normalize)
    fake_float_234(length)
    fake_float_234(inv_length)
    fake_float_234(length_sq)
    fake_float_234(inv_length_sq)
}

[test(description = "lerp, mad and clamp pass the generated fuzz comparison")]
def test_lerp_mad_clamp(t : T?) {
    fake_float3(lerp)
    fake_float3(mad)
    fake_numeric3(clamp)
}

[sideeffects, never_inline]
def private all_distances(a, b) =>
    float4(distance(a, b), distance_sq(a, b), inv_distance(a, b), inv_distance_sq(a, b))

def private check_distances(t : T?; a, b; want : float) {
    let got = all_distances(a, b)
    t |> equal(got.xy, float2(want, want * want))
    t |> success(abs(got.z - 1. / want) < 1e-6, "one over {want} is {got.z}")
    t |> success(abs(got.w - 1. / (want * want)) < 1e-6, "one over the square of {want} is {got.w}")
}

[test(description = "distance and distance_sq of two float2, float3 and float4 whose distance is a whole number are that number and its square, and inv_distance and inv_distance_sq are one over them within 1e-6")]
def test_distances(t : T?) {
    check_distances(t, float2(1., 7.), float2(4., 3.), 5.)
    check_distances(t, float3(1., 7., -2.), float3(3., 3., 2.), 6.)
    check_distances(t, float4(1., 7., -2., 0.), float4(3., 3., 3., 6.), 9.)
}

[test(description = "clz and ctz of zero give the width of the type")]
def test_bit_scan_of_zero(t : T?) {
    var zero32 = 0u // nolint:LINT003
    var zero64 = 0ul // nolint:LINT003
    t |> equal(clz(zero32), 32u)
    t |> equal(ctz(zero32), 32u)
    t |> equal(clz(zero64), 64ul)
    t |> equal(ctz(zero64), 64ul)
}

[test(description = "inv_length_sq and inv_distance_sq of a float2 read two components only")]
def test_inverse_square_of_a_float2(t : T?) {
    var q = float4(3.0, 4.0, 5.0, 6.0) // nolint:LINT003
    t |> success(abs(inv_length_sq((q * q).xy) * 337.0 - 1.0) < 0.01)
    t |> success(abs(inv_distance_sq((q + q).xy, (q * q).xy) * 73.0 - 1.0) < 0.01)
}

[test(description = "a byte vector made of a float outside the byte range keeps the low byte, as a scalar cast does")]
def test_byte_vector_from_a_float(t : T?) {
    var big = 300.0 // nolint:LINT003
    var negative = -1.0 // nolint:LINT003
    t |> equal(byte3(big, negative, 1.0), byte3(int(big), int(negative), 1))
    t |> equal(ubyte3(big, negative, 1.0), ubyte3(int(big), int(negative), 1))
}
