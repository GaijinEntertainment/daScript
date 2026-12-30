options gen2
require dastest/testing_boost
require math
require daslib/math_bits
require daslib/fp4_cvt

[test(description = "f32_to_e2m1 returns each E2M1 magnitude's own code in both signs, takes a tie to the even code, saturates at 6, gives 6 for a NaN under its sign bit and keeps a zero's sign; e2m1_to_f16 is each code's value as a half")]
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
    t |> equal(f32_to_e2m1(1.25), 2u, "the tie at 1.25 goes to 1")
    t |> equal(f32_to_e2m1(1.75), 4u, "the tie at 1.75 goes to 2")
    t |> equal(f32_to_e2m1(3.5), 6u, "the tie at 3.5 goes to 4")
    t |> equal(f32_to_e2m1(5.0), 6u, "the tie at 5 goes to 4")
    t |> equal(f32_to_e2m1(5.01), 7u, "past the tie is 6")
    t |> equal(f32_to_e2m1(1.0e30), 7u, "a large value saturates at 6")
    t |> equal(f32_to_e2m1(-0.1), 8u, "a negative that rounds to zero keeps its sign bit")
    t |> equal(f32_to_e2m1(uint_bits_to_float(0x7FC00000u)), 7u, "a NaN saturates at 6")
    t |> equal(f32_to_e2m1(uint_bits_to_float(0xFFC00000u)), 15u, "a negative NaN saturates at -6")
    t |> equal(f32_to_e2m1(uint_bits_to_float(0xFF800001u)), 15u, "a signaling NaN too")
}

[test(description = "e4m3_to_f16 returns every finite E4M3 byte's own value as a half in both signs, keeps a zero's sign and gives 0x7FFF at both NaN codes")]
def test_fp4_cvt_e4m3(t : T?) {
    var misses = 0
    for (b in range(1, 127)) {
        let e = b >> 3
        let m = b & 7
        var v = float(e == 0 ? m : 8 + m)   // in units of 2^-9 at exponent 0, 2^(e - 10) above it
        for (_ in range(e == 0 ? 9 : abs(e - 10))) {
            v *= e < 10 ? 0.5 : 2.0
        }
        let h = e4m3_to_f16(uint(b))
        let he = int((h >> 10u) & 0x1Fu) - 15
        var hv = 1.0 + float(h & 0x3FFu) / 1024.0
        for (_ in range(abs(he))) {
            hv *= he < 0 ? 0.5 : 2.0
        }
        misses += (hv == v && e4m3_to_f16(uint(b) | 0x80u) == (h | 0x8000u)) ? 0 : 1
    }
    t |> equal(misses, 0, "0x01 .. 0x7E: each byte's value as a half, negated under the sign bit")
    t |> equal(e4m3_to_f16(0x00u), 0x0000u, "zero")
    t |> equal(e4m3_to_f16(0x80u), 0x8000u, "the negative zero keeps its sign")
    t |> equal(e4m3_to_f16(0x01u), 0x1800u, "code 1 is the subnormal 2^-9")
    t |> equal(e4m3_to_f16(0x38u), 0x3C00u, "0x38 is 1.0")
    t |> equal(e4m3_to_f16(0x7Eu), 0x5F00u, "0x7E is 448, the largest finite byte")
    t |> equal(e4m3_to_f16(0x7Fu), 0x7FFFu, "the NaN code")
    t |> equal(e4m3_to_f16(0xFFu), 0x7FFFu, "the NaN code under the sign bit: the same word")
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
    t |> equal(f32_to_ue4m3(uint_bits_to_float(0x7F800001u)), 0u, "the lowest NaN")
    t |> equal(f32_to_ue4m3(uint_bits_to_float(0x7F800000u)), 0x7Eu,
               "an infinity saturates at 0x7E")
}
