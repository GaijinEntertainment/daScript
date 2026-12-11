options gen2

module fp4_cvt shared public

require math
require daslib/math_bits

def f32_to_e2m1(x : float) : uint {
    //! fp32 to an FP4 E2M1 nibble: a sign bit over {0, 0.5, 1, 1.5, 2,
    //! 3, 4, 6}, ties to even, saturated at 6 (PTX `cvt.rn.satfinite`).
    //! A zero or a negative rounded to zero keeps its sign; NaN is 6.
    let a = abs(x)
    let mag = ((a <= 0.25 ? 0u : 1u) + (a < 0.75 ? 0u : 1u) + (a <= 1.25 ? 0u : 1u)
        + (a < 1.75 ? 0u : 1u) + (a <= 2.5 ? 0u : 1u) + (a < 3.5 ? 0u : 1u)
        + (a <= 5.0 ? 0u : 1u))
    return mag | ((float_bits_to_uint(x) >> 31u) << 3u)
}

def e2m1_to_f16(code : uint) : uint {
    //! Convert an FP4 E2M1 nibble to IEEE-754 binary16 bits, a signed
    //! zero staying signed.
    let e = (code >> 1u) & 3u
    let m = code & 1u
    let mag = e == 0u ? m * 0x3800u : (((e + 14u) << 10u) | (m << 9u))
    return mag | ((code & 8u) << 12u)
}

def e4m3_to_f16(code : uint) : uint {
    //! Convert an FP8 E4M3 byte (a sign, four exponent bits at bias 7,
    //! three mantissa bits, subnormals m x 2^-9) to IEEE-754 binary16
    //! bits, a signed zero staying signed. Every finite code is exact
    //! in binary16; the NaN codes 0x7F and 0xFF give a quiet NaN.
    let a = code & 0x7Fu
    let e = a >> 3u
    let m = a & 7u
    let sub = m == 0u ? 0u : (m == 1u ? 0x1800u : (m < 4u ? 0x1C00u | ((m & 1u) << 9u) : 0x2000u | ((m & 3u) << 8u)))
    let mag = a == 0x7Fu ? 0x7E00u : (e == 0u ? sub : (((e + 8u) << 10u) | (m << 7u)))
    return mag | ((code & 0x80u) << 8u)
}

def f32_to_ue4m3(x : float) : uint {
    //! fp32 to an unsigned FP8 E4M3 byte (bias 7, subnormals m x 2^-9):
    //! ties to even, saturated at 448 = 0x7E (PTX `cvt.rn.satfinite` of
    //! a value clamped at zero). Zero, negatives and NaN give 0.
    if (!(x > 0.0)) return 0u
    let bits = float_bits_to_uint(x)
    let e = int(bits >> 23u) - 127
    if (e < -6) {
        let q = x * 512.0
        let f = floor(q)
        let d = q - f
        let up = d > 0.5 || (d == 0.5 && (int(f) & 1) == 1)
        return uint(int(f) + (up ? 1 : 0))
    }
    var m3 = (bits >> 20u) & 7u
    let rem = bits & 0xFFFFFu
    if (rem > 0x80000u || (rem == 0x80000u && (m3 & 1u) == 1u)) {
        m3++
    }
    return min((uint(e + 7) << 3u) + m3, 0x7Eu)
}
