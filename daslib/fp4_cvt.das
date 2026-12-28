options gen2

module fp4_cvt shared public

require math
require daslib/math_bits

def f32_to_e2m1(x : float) : uint {
    //! fp32 to an FP4 E2M1 nibble (PTX `cvt.rn.satfinite`): the sign bit
    //! and 0, 0.5, 1, 1.5, 2, 3, 4 or 6, ties to even. NaN is 6, and
    //! integer compares keep that in fast math.
    let bits = float_bits_to_uint(x)
    let a = bits & 0x7FFFFFFFu
    let mag = ((a <= 0x3E800000u ? 0u : 1u) + (a < 0x3F400000u ? 0u : 1u)
        + (a <= 0x3FA00000u ? 0u : 1u) + (a < 0x3FE00000u ? 0u : 1u)
        + (a <= 0x40200000u ? 0u : 1u) + (a < 0x40600000u ? 0u : 1u)
        + (a <= 0x40A00000u ? 0u : 1u))
    return mag | ((bits >> 31u) << 3u)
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
    //! An FP8 E4M3 byte (sign, bias-7 exponent, three mantissa bits,
    //! subnormals m x 2^-9) as IEEE-754 binary16 bits, exact, a zero's
    //! sign kept; the NaN codes 0x7F and 0xFF both give 0x7FFF.
    let a = code & 0x7Fu
    let e = a >> 3u
    let m = a & 7u
    let sub_wide = m < 4u ? 0x1C00u | ((m & 1u) << 9u) : 0x2000u | ((m & 3u) << 8u)
    let sub = m == 0u ? 0u : (m == 1u ? 0x1800u : sub_wide)
    return 0x7FFFu if (a == 0x7Fu)
    let mag = e == 0u ? sub : (((e + 8u) << 10u) | (m << 7u))
    return mag | ((code & 0x80u) << 8u)
}

def f32_to_ue4m3(x : float) : uint {
    //! fp32 to an unsigned FP8 E4M3 byte (PTX `cvt.rn.satfinite`): bias
    //! 7, subnormals m x 2^-9, ties to even, at most 448 = 0x7E. Zero,
    //! a negative and a NaN give 0, the NaN in fast math too.
    let bits = float_bits_to_uint(x)
    return 0u if (bits - 1u >= 0x7F800000u)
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
