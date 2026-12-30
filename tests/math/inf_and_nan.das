options gen2
require dastest/testing_boost
require daslib/math_boost
require strings

let inf = 1.0 / 0.0         // nolint:LINT006 — deliberate: this test is about IEEE inf/nan
let neg_inf = -1.0 / 0.0    // nolint:LINT006
let neg_nan = inf / inf     // nolint:LINT007 — inf/inf is how a nan is produced here
let nan = -(inf / inf)      // nolint:LINT007

def private host_folds_nan_compares() : bool {
    let a = opaque(unsafe(reinterpret<double>(0x7FF8000000000000ul)))
    let b = opaque(unsafe(reinterpret<double>(0x7FF8000000000000ul)))
    return a == b || !(a != b)
}

[sideeffects]
def eq(a, b) => a == b

[sideeffects]
def neq(a, b) => a != b

[sideeffects]
def less(a, b) => a < b

[sideeffects]
def greater(a, b) => a > b

[sideeffects]
def leq(a, b) => a <= b

[sideeffects]
def geq(a, b) => a >= b

[sideeffects]
def opaque(x) => x

[test(description = "half subnormals round-trip through float conversion and a value below half the minimum subnormal flushes to zero")]
def test_half_subnormals_survive_conversion(t : T?) {
    t |> equal(float(half(opaque(3.0517578e-5f))), 3.0517578e-5f)
    t |> equal(float(half(opaque(5.9604645e-8f))), 5.9604645e-8f)   // min subnormal
    t |> equal(float(half(opaque(6.097555e-5f))), 6.097555e-5f)     // max subnormal
    t |> equal(float(half(opaque(2.9802322e-8f))), 0.0f)            // half of min: to zero
}

[test(description = "abs of negative zero has the sign bit cleared for float, double and vector types, folded and at runtime")]
def test_abs_clears_the_sign_of_zero(t : T?) {
    t |> run("folded") @@(t : T?) {
        t |> equal(unsafe(reinterpret<uint>(abs(-0.0f))), 0u)
        t |> equal(unsafe(reinterpret<uint64>(abs(-0.0lf))), 0ul)
        t |> equal(unsafe(reinterpret<uint4>(abs(float4(-0.0f, -0.0f, -0.0f, -0.0f)))), uint4(0u, 0u, 0u, 0u))
    }
    t |> run("runtime") @@(t : T?) {
        t |> equal(unsafe(reinterpret<uint>(abs(opaque(-0.0f)))), 0u)
        t |> equal(unsafe(reinterpret<uint64>(abs(opaque(-0.0lf)))), 0ul)
        let mz4 = float4(opaque(-0.0f), opaque(-0.0f), opaque(-0.0f), opaque(-0.0f))
        t |> equal(unsafe(reinterpret<uint4>(abs(mz4))), uint4(0u, 0u, 0u, 0u))
        let mz2 = float2(opaque(-0.0f), opaque(-0.0f))
        t |> equal(unsafe(reinterpret<uint2>(abs(mz2))), uint2(0u, 0u))
    }
}

[test(description = "infinities and NaN are classified by is_finite and is_nan and compare as IEEE requires")]
def test_inf_and_nan(t : T?) {
    if (HOST_FAST_MATH || host_folds_nan_compares()) {
        t |> skip("host runtime is built -ffast-math/-ffinite-math-only: nan compares fold")
        return
    }
    t |> run("inf and neg inf") @@(t : T?) {
        t |> strictEqual(100.0 / 0.0, inf)
        t |> strictEqual(-100.0 / 0.0, neg_inf)
        t |> strictEqual(inf / inf, neg_nan)
        t |> strictEqual(-(inf / inf), nan)
    }

    t |> run("is_finite and is_nan") @@(t : T?) {
        t |> success(!is_finite(inf))
        t |> success(!is_finite(neg_inf))
        t |> success(!is_finite(nan))
        t |> success(!is_finite(neg_nan))
        t |> success(is_finite(1.))
        t |> success(is_finite(0.))
        t |> success(is_nan(nan))
        t |> success(is_nan(neg_nan))
        t |> success(!is_nan(inf))
        t |> success(!is_nan(neg_inf))
        t |> success(!is_nan(1.))
        t |> success(!is_nan(0.))
    }

    t |> run("inf and nan comparisons") @@(t : T?) {
        t |> success(!eq(nan, nan))
        t |> success(!eq(1., nan))
        t |> success(!eq(nan, 1.))
        t |> success(!eq(inf, nan))
        t |> success(!eq(nan, inf))

        t |> success(neq(nan, nan))
        t |> success(neq(1., nan))
        t |> success(neq(nan, 1.))
        t |> success(neq(inf, nan))
        t |> success(neq(nan, inf))

        t |> success(!less(nan, nan))
        t |> success(!less(1., nan))
        t |> success(!less(nan, 1.))
        t |> success(!less(inf, nan))
        t |> success(!less(nan, inf))

        t |> success(!leq(nan, nan))
        t |> success(!leq(1., nan))
        t |> success(!leq(nan, 1.))
        t |> success(!leq(inf, nan))
        t |> success(!leq(nan, inf))

        t |> success(!greater(nan, nan))
        t |> success(!greater(1., nan))
        t |> success(!greater(nan, 1.))
        t |> success(!greater(inf, nan))
        t |> success(!greater(nan, inf))

        t |> success(!geq(nan, nan))
        t |> success(!geq(1., nan))
        t |> success(!geq(nan, 1.))
        t |> success(!geq(inf, nan))
        t |> success(!geq(nan, inf))
    }
}

[test(description = "a NaN constant the folder produced keeps its sign bit in every tier")]
def test_folded_nan_constant_keeps_its_bits(t : T?) {
    t |> run("float") @@(t : T?) {
        let nan_bits = unsafe(reinterpret<uint>(opaque(0.0f / 0.0f)))
        let negated_bits = unsafe(reinterpret<uint>(opaque(-(0.0f / 0.0f))))
        t |> equal(nan_bits ^ negated_bits, 0x80000000u)
    }
    t |> run("double") @@(t : T?) {
        let nan_bits = unsafe(reinterpret<uint64>(opaque(0.0lf / 0.0lf)))
        let negated_bits = unsafe(reinterpret<uint64>(opaque(-(0.0lf / 0.0lf))))
        t |> equal(nan_bits ^ negated_bits, 0x8000000000000000ul)
    }
}

[test(description = "sign, min and clamp of uint4 take a lane whose bits form a NaN or an infinity as a nonzero value, on every host")]
def test_uint_lanes_with_nan_bits(t : T?) {
    let v = opaque(uint4(0xffffffffu, 0x7fc00000u, 0xff800000u, 0u))
    let want = uint4(1u, 1u, 1u, 0u)
    t |> equal(sign(v), want, "sign")
    t |> equal(min(v, uint4(1u)), want, "min with 1")
    t |> equal(min(uint4(1u), v), want, "min of 1")
    t |> equal(clamp(v, uint4(0u), uint4(1u)), want, "clamp to 0 and 1")
}

// bit-built values, so no arithmetic a finite-math host could fold; this test never skips
[test(description = "is_nan and is_finite answer correctly for float and double on every host")]
def test_is_nan_and_is_finite_hold_on_every_host(t : T?) {
    t |> run("float") @@(t : T?) {
        let fnan = opaque(unsafe(reinterpret<float>(0x7FC00000u)))
        let fneg_nan = opaque(unsafe(reinterpret<float>(0xFFC00000u)))
        let finf = opaque(unsafe(reinterpret<float>(0x7F800000u)))
        let fneg_inf = opaque(unsafe(reinterpret<float>(0xFF800000u)))
        let fmax = opaque(unsafe(reinterpret<float>(0x7F7FFFFFu)))
        let fone = opaque(1.0f)
        t |> success(is_nan(fnan))
        t |> success(is_nan(fneg_nan))
        t |> success(!is_nan(finf))
        t |> success(!is_nan(fneg_inf))
        t |> success(!is_nan(fmax))
        t |> success(!is_nan(fone))
        t |> success(!is_finite(fnan))
        t |> success(!is_finite(fneg_nan))
        t |> success(!is_finite(finf))
        t |> success(!is_finite(fneg_inf))
        t |> success(is_finite(fmax))
        t |> success(is_finite(fone))
    }
    t |> run("double") @@(t : T?) {
        let dnan = opaque(unsafe(reinterpret<double>(0x7FF8000000000000ul)))
        let dneg_nan = opaque(unsafe(reinterpret<double>(0xFFF8000000000000ul)))
        let dinf = opaque(unsafe(reinterpret<double>(0x7FF0000000000000ul)))
        let dneg_inf = opaque(unsafe(reinterpret<double>(0xFFF0000000000000ul)))
        let dmax = opaque(unsafe(reinterpret<double>(0x7FEFFFFFFFFFFFFFul)))
        let done = opaque(1.0lf)
        t |> success(is_nan(dnan))
        t |> success(is_nan(dneg_nan))
        t |> success(!is_nan(dinf))
        t |> success(!is_nan(dneg_inf))
        t |> success(!is_nan(dmax))
        t |> success(!is_nan(done))
        t |> success(!is_finite(dnan))
        t |> success(!is_finite(dneg_nan))
        t |> success(!is_finite(dinf))
        t |> success(!is_finite(dneg_inf))
        t |> success(is_finite(dmax))
        t |> success(is_finite(done))
    }
}

def private formatted(spec : string; value : auto(TT)) : string {
    let returned = fmt(spec, value)
    let written = build_string() $(var writer) {
        writer |> fmt(spec, value)
    }
    return returned == written ? returned : "fmt returned '{returned}' and wrote '{written}'"
}

def private check_formats(t : T?; positive_inf, negative_inf, positive_nan,
                          negative_nan : auto(TT)) {
    for (spec in [":.3f", ":g", ":#g", ":-f", ""]) {
        t |> equal(formatted(spec, positive_inf), "inf", spec)
        t |> equal(formatted(spec, negative_inf), "-inf", spec)
        t |> equal(formatted(spec, positive_nan), "nan", spec)
        t |> equal(formatted(spec, negative_nan), "-nan", spec)
    }
    t |> equal(formatted(":G", negative_inf), "-INF")
    t |> equal(formatted(":E", positive_nan), "NAN")
    t |> equal(formatted(":+.1f", positive_inf), "+inf")
    t |> equal(formatted(": f", positive_nan), " nan")
    t |> equal(formatted(":+.1f", negative_inf), "-inf")
    t |> equal(formatted(":8.2f", positive_inf), "inf     ")
    t |> equal(formatted(":<8.2f", positive_inf), "inf     ")
    t |> equal(formatted(":#8.3g", positive_inf), "inf     ")
    t |> equal(formatted(":>8.2f", negative_inf), "    -inf")
    t |> equal(formatted(":>08.2f", positive_inf), "     inf")
    t |> equal(formatted(":08.2f", positive_nan), "     nan")
    t |> equal(formatted(":0>8", positive_inf), "     inf")
    t |> equal(formatted(":*^+9.1F", positive_inf), "**+INF***")
    t |> equal(formatted(":é>6", negative_inf), "éé-inf")
    let values = [positive_inf, negative_inf, positive_nan, negative_nan]
    for (value, text in values, ["inf", "-inf", "nan", "-nan"]) {
        let printed = sprint(value, print_flags.fixedPoint)
        t |> success(printed |> ends_with(" = {text}"), "fixed point {text}")
    }
    for (spec in [":d", ":\{\}", ":.\{\}f", "0:\{0\}f", "0:.\{0\}f"]) {
        var raised = false
        try {
            let text = fmt(spec, positive_inf)
            t |> equal(text, "", spec)
        } recover {
            raised = true
        }
        t |> success(raised, "the format raises: {spec}")
    }
}

[test(description = "a fixed-point sprint writes an infinity and a NaN by name; fmt does it with the sign, case, fill and width of the format, turns a zero fill into spaces, and raises on a format that is not of a float or takes a width or precision from an argument, on every host")]
def test_format_of_inf_and_nan(t : T?) {
    t |> run("float") @@(t : T?) {
        let bits = [0x7F800000u, 0xFF800000u, 0x7FC00000u, 0xFFC00000u]
        let values <- [for (b in bits); opaque(unsafe(reinterpret<float>(b)))]
        check_formats(t, values[0], values[1], values[2], values[3])
    }
    t |> run("double") @@(t : T?) {
        let bits = [0x7FF0000000000000ul, 0xFFF0000000000000ul,
            0x7FF8000000000000ul, 0xFFF8000000000000ul]
        let values <- [for (b in bits); opaque(unsafe(reinterpret<double>(b)))]
        check_formats(t, values[0], values[1], values[2], values[3])
    }
}

[test(description = "text that names an infinity or a NaN converts to its bits through every string and byte-view conversion to float and double, which stop after the name; a part of a name is an invalid argument, on every host")]
def test_parse_of_inf_and_nan(t : T?) {
    let names <- [
        (text = "inf", float_bits = 0x7F800000u, length = 3),
        (text = "-INF", float_bits = 0xFF800000u, length = 4),
        (text = "Infinity", float_bits = 0x7F800000u, length = 8),
        (text = "-infinityx", float_bits = 0xFF800000u, length = 9),
        (text = "infinit", float_bits = 0x7F800000u, length = 3),
        (text = "nan", float_bits = 0x7FC00000u, length = 3),
        (text = "-NaN(abc_1)", float_bits = 0xFFC00000u, length = 11),
        (text = "nan(ab", float_bits = 0x7FC00000u, length = 3)
    ]
    for (name in names) {
        let sign = uint64(name.float_bits & 0x80000000u) << 32ul
        let double_bits = sign | (0x7FFul << 52ul) | (uint64(name.float_bits & 0x00400000u) << 29ul)
        t |> equal(unsafe(reinterpret<uint>(to_float(name.text))), name.float_bits, name.text)
        t |> equal(unsafe(reinterpret<uint>(float(name.text))), name.float_bits, name.text)
        t |> equal(unsafe(reinterpret<uint64>(to_double(name.text))), double_bits, name.text)
        t |> equal(unsafe(reinterpret<uint64>(double(name.text))), double_bits, name.text)
        var result : ConversionResult
        var offset = 0
        let value = float(name.text, result, offset)
        t |> equal(unsafe(reinterpret<uint>(value)), name.float_bits, name.text)
        t |> success(result == ConversionResult.ok, name.text)
        t |> equal(offset, name.length, name.text)
        offset = 0
        let double_value = double(name.text, result, offset)
        t |> equal(unsafe(reinterpret<uint64>(double_value)), double_bits, name.text)
        t |> equal(offset, name.length, name.text)
        peek_data(name.text) $(bytes) {
            offset = 0
            let from_view = float(bytes, result, offset)
            t |> equal(unsafe(reinterpret<uint>(from_view)), name.float_bits, name.text)
            t |> equal(offset, name.length, name.text)
            offset = 0
            let double_from_view = double(bytes, result, offset)
            t |> equal(unsafe(reinterpret<uint64>(double_from_view)), double_bits, name.text)
            t |> equal(offset, name.length, name.text)
        }
    }
    for (text in ["in", "na", "-", "ifn"]) {
        var result : ConversionResult
        var offset = 0
        let value = float(text, result, offset)
        t |> equal(value, 0.0, text)
        t |> success(result == ConversionResult.invalid_argument, text)
    }
}

def private half_of(bits : uint) : half => opaque(unsafe(reinterpret<half>(uint16(bits))))

[test(description = "halves compare as numbers on every host, a fast-math one too: the two zeros are equal, a NaN is unequal to everything and in no order, and negative numbers, subnormals and infinities are in order; two vectors with zeros of either sign are equal, and one with a NaN lane is unequal to itself")]
def test_half_compare(t : T?) {
    let ascending = [0xfc00u, 0xc000u, 0xbc00u, 0x8001u, 0x0000u, 0x0001u, 0x3c00u, 0x7c00u]
    for (i in range(length(ascending))) {
        for (j in range(length(ascending))) {
            let a = half_of(ascending[i])
            let b = half_of(ascending[j])
            t |> equal(eq(a, b), i == j)
            t |> equal(neq(a, b), i != j)
            t |> equal(less(a, b), i < j)
            t |> equal(leq(a, b), i <= j)
            t |> equal(greater(a, b), i > j)
            t |> equal(geq(a, b), i >= j)
        }
    }
    let zeros = half2(half_of(0x0000u), half_of(0x8000u))
    t |> success(eq(zeros, half2(zeros.y, zeros.x)), "the zeros of a vector are equal")
    t |> success(eq(zeros.x, zeros.y) && !less(zeros.y, zeros.x), "the two zeros are equal")
    for (bits in [0x7c01u, 0x7e00u, 0xfe00u]) {
        let nan_half = half_of(bits)
        for (other in [0x3c00u, 0x7c00u, 0xfc00u, bits]) {
            let b = half_of(other)
            t |> success(!eq(nan_half, b) && neq(nan_half, b), "{bits:x} is unequal to {other:x}")
            t |> success(!less(nan_half, b) && !leq(nan_half, b), "{bits:x} is not below {other:x}")
            t |> success(!greater(nan_half, b) && !geq(nan_half, b),
                "{bits:x} is not above {other:x}")
        }
        let pair = half2(half_of(0x3c00u), nan_half)
        t |> success(!eq(pair, pair) && neq(pair, pair), "a vector with a NaN lane is unequal")
    }
}
