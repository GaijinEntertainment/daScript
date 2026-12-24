options gen2
options indenting = 4
options _comment_hygiene = true
options _dasllama_internal = true
options _cyclomatic_complexity = 0   // a row walk is one body with an arm a format and a width
options _function_length = 0   // same

module dasllama_gemm_rows_rm shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_kqformat
require dasllama/dasllama_gemm_schema
require daslib/f16_cvt
require daslib/x64_avx
require daslib/aarch64_neon
require math

//! whether `fmt`'s weights are a nibble through a sixteen-entry table
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private rm_lut_fmt(fmt : auto(F)) : bool => fmt == KqFmt.q4032 || fmt == KqFmt.iq4nl32 || fmt == KqFmt.mx4

//! whether `fmt`'s weights are five-bit codes: a nibble and a bit of the block's fifth-bit word
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def rm_q5_fmt(fmt : auto(F)) : bool => fmt == KqFmt.q5032 || fmt == KqFmt.q51

//! the scale at byte `off` of a row's scale plane: an f16; MXFP4's E8M0 exponent as the halved power of two; or the
//! bf16 an MLX member whose name ends in b keeps
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private rm_scale_at(srow : uint8 const?; off : int64; fmt : auto(F)) : float {
    unsafe {
        if (fmt == KqFmt.mx4) {
            let e = uint(srow[off])
            return reinterpret<float>(e < 2u ? (0x00200000u << e) : ((e - 1u) << 23u))
        }
        let half = uint(vload(srow + off, type<uint16>))
        return reinterpret<float>(half << 16u) if (kq_mlx_bf16(fmt))
        return f16_to_f32(half)
    }
}

//! an affine block pair's scale and bias at byte `off` of a row's scale plane: two f16 off one load, widened as one
//! vector - a scalar f16 load merges into whatever register is at hand, a row's sum among them, and the next
//! block's scale then waits on it - or two bf16
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private rm_scale_pair(srow : uint8 const?; off : int64; fmt : auto(F)) : float2 {
    unsafe {
        if (kq_mlx_bf16(fmt)) {
            return float2(rm_scale_at(srow, off, fmt), rm_scale_at(srow, off + 2l, fmt))
        }
        return float4(reinterpret<half4>(uint2(vload(srow + off, type<uint>), 0u))).xy
    }
}

//! sixteen bytes in every 128-bit lane
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def rm_lanes16(v : byte16; _b : type<auto(VB)>) : VB {
    static_if (typeinfo sizeof(type<VB>) == 16) {
        return v
    } static_elif (typeinfo sizeof(type<VB>) == 32) {
        return byte32(v, v)
    } else {
        return byte64(byte32(v, v), byte32(v, v))
    }
}

//! the sixteen levels of a nibble-codebook format, the table a kernel shuffles its nibbles through: Q4_0's q - 8,
//! IQ4_NL's codebook (IQ4_XS's too), MXFP4's and NVFP4's doubled e2m1 values, the odd values of IQ3_S's served form
[unsafe_deref, hint(alwaysinline, unsafe_range_check), arch(at = "../ARCHITECTURE_CPU_KERNELS_TEMPLATES.md#template-nibble-levels")]
def rm_levels16(fmt : auto(F)) : byte16 {
    return byte16(-8, -7, -6, -5, -4, -3, -2, -1, 0, 1, 2, 3, 4, 5, 6, 7) if (fmt == KqFmt.q40 || fmt == KqFmt.q4032)
    if (fmt == KqFmt.iq4nl || fmt == KqFmt.iq4xs || fmt == KqFmt.iq4nl32) {
        return byte16(-127, -104, -83, -65, -49, -35, -22, -10, 1, 13, 25, 38, 53, 69, 89, 113)
    }
    return byte16(0, 1, 2, 3, 4, 6, 8, 12, 0, -1, -2, -3, -4, -6, -8, -12) if (fmt == KqFmt.mx4 || fmt == KqFmt.nv4)
    return byte16(-15, -13, -11, -9, -7, -5, -3, -1, 1, 3, 5, 7, 9, 11, 13, 15) if (fmt == KqFmt.iq3s4)
    return byte16(kq_ladder_unnamed(fmt))
}

//! the weight bytes the dot reads off codes `c`: the format's table entry a nibble, or the codes themselves
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def rm_weights(c : auto(VU); fmt : auto(F); _b : type<auto(VB)>) : VB {
    return shuffle(rm_lanes16(rm_levels16(fmt), type<VB>), c) if (rm_lut_fmt(fmt))
    return VB(c)
}

//! the word bytes half `h` of a block's bits reads: byte i takes its bit, 16h + i, from word byte 2h + i / 8
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def rm_bit_picks(h : auto(HT)) : ubyte16 {
    let a = 2 * h
    return ubyte16(a, a, a, a, a, a, a, a, a + 1, a + 1, a + 1, a + 1, a + 1, a + 1, a + 1, a + 1)
}

//! a block's bits as bytes, all ones where set: `words` holds the block's 32-bit word at the head of each 128-bit
//! lane, and byte i reads bit i % 8 of the word byte `picks` names for it
[unsafe_deref, hint(alwaysinline, unsafe_range_check), arch(at = "../ARCHITECTURE_CPU_KERNELS.md#q10-sign-tests")]
def rm_bit_mask(words : auto(VB); picks : auto(VU)) : VU {
    let bit = VU(rm_lanes16(byte16(1, 2, 4, 8, 16, 32, 64, -128, 1, 2, 4, 8, 16, 32, 64, -128), type<VB>))
    return cmp_eq(VU(shuffle(words, picks)) & bit, bit)
}

//! a five-bit format's fifth bits as 0x10 where set
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private rm_fifth_bits(words : auto(VB); picks : auto(VU)) : VU => select(rm_bit_mask(words, picks), VU(16), VU(0))

//! whether `fmt` on this vector is Q2_0 with its codes by a shift a dword, transposed in each sixteen - the 256-bit
//! vector's
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private rm_q20_shifted(fmt : auto(F); _b : type<auto(VB)>) : bool => fmt == KqFmt.q20 && typeinfo sizeof(type<VB>) == 32

//! Q2_0's sixteen levels a 128-bit lane off `words`, a block half's 32-bit word in each of the lane's four dwords:
//! dword t shifted down 2t bits leaves code 4s + t in its byte s, and a level is its code less one
[unsafe_deref, hint(alwaysinline, unsafe_range_check), arch(at = "../ARCHITECTURE_CPU_KERNELS.md#q20-code-spreads")]
def private rm_q20_shift_levels(words : auto(VB)) : VB {
    unsafe {
        static_if (typeinfo sizeof(type<VB>) == 16) {
            return reinterpret<byte16>((reinterpret<uint4>(words) >> uint4(0u, 2u, 4u, 6u)) & uint4(0x03030303u)) - byte16(1)
        } static_elif (typeinfo sizeof(type<VB>) == 32) {
            let counts = vuint8(uint4(0u, 2u, 4u, 6u), uint4(0u, 2u, 4u, 6u))
            return reinterpret<byte32>((reinterpret<vuint8>(words) >> counts) & vuint8(0x03030303u)) - byte32(1)
        } else {
            let counts = vuint8(uint4(0u, 2u, 4u, 6u), uint4(0u, 2u, 4u, 6u))
            return reinterpret<byte64>((reinterpret<vuint16>(words) >> vuint16(counts, counts)) & vuint16(0x03030303u)) - byte64(1)
        }
    }
}

//! where the multishift reads half `h` of a Q2_0 block's codes: byte i takes the two bits from bit 2 (16h + i)
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private rm_q20_bit_starts(h : auto(HT)) : ubyte16 {
    let a = 32 * h
    return ubyte16(a, a + 2, a + 4, a + 6, a + 8, a + 10, a + 12, a + 14, a + 16, a + 18, a + 20, a + 22, a + 24, a + 26, a + 28, a + 30)
}

//! the eight bytes at `q` in both quadwords of a 128-bit lane
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private rm_quad_pair(q : auto(QT) const?) : uint4 {
    unsafe {
        let lo = vload(q, type<uint>)
        let hi = vload(q + 4l, type<uint>)
        return uint4(lo, hi, lo, hi)
    }
}

//! the order Q2_0's shifted codes take a sixteen's activations in: byte 4t + s reads element 4s + t
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private rm_q20_order(x : auto(VB); _u : type<auto(VU)>) : VB =>
    shuffle(x, VU(rm_lanes16(byte16(0, 4, 8, 12, 1, 5, 9, 13, 2, 6, 10, 14, 3, 7, 11, 15), type<VB>)))

//! sixteen 6-bit codes off `triples`, each of whose dwords holds three bytes of codes in its low 24 bits: code r of
//! a dword is its bits 6r .. 6r + 5
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private rm_sextets(triples : auto(VB)) : VB {
    unsafe {
        static_if (typeinfo sizeof(type<VB>) == 16) {
            let d = reinterpret<uint4>(triples)
            return reinterpret<byte16>((d & uint4(0x3Fu)) | ((d << 2) & uint4(0x3F00u)) | ((d << 4) & uint4(0x3F0000u)) | ((d << 6) & uint4(0x3F000000u)))
        } else {
            let d = reinterpret<vuint8>(triples)
            return reinterpret<byte32>((d & vuint8(0x3Fu)) | ((d << 2) & vuint8(0x3F00u)) | ((d << 4) & vuint8(0x3F0000u)) | ((d << 6) & vuint8(0x3F000000u)))
        }
    }
}

//! the bytes of sixteen that hold four 6-bit code triples from byte `from`, a triple a dword
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private rm_triple_picks(from : auto(HT)) : ubyte16 {
    let a = from
    return ubyte16(a, a + 1, a + 2, a + 2, a + 3, a + 4, a + 5, a + 5, a + 6, a + 7, a + 8, a + 8, a + 9, a + 10, a + 11, a + 11)
}

//! half `h` of the affine block at `q` as weight bytes: 8-bit codes as levels (the code less 128); 4-bit codes two a
//! byte, low and high nibbles interleaved; 6-bit codes four a three-byte triple, read so no byte lies past the block -
//! a code is one byte's end shifted down under the next byte's start shifted up, each byte by its own count
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private rm_affine_half(q : uint8 const?; h : int; fmt : auto(F)) : byte16 {
    unsafe {
        if (fmt == KqFmt.mlx8 || fmt == KqFmt.mlx8b) {
            return byte16(ubyte16(vload(q + int64(16 * h), type<byte16>)) ^ ubyte16(128))
        } elif (fmt == KqFmt.mlx6b) {
            let a = 4 * h
            let bytes = vload(q + int64(8 * h), type<byte16>)
            let ends = ubyte16(a, a, a + 1, a + 2, a + 3, a + 3, a + 4, a + 5, a + 6, a + 6, a + 7, a + 8, a + 9, a + 9, a + 10, a + 11)
            let starts = ubyte16(a, a + 1, a + 2, a + 2, a + 3, a + 4, a + 5, a + 5, a + 6, a + 7, a + 8, a + 8, a + 9, a + 10, a + 11, a + 11)
            let down = ushl(ubyte16(shuffle(bytes, ends)), byte16(0, -6, -4, -2, 0, -6, -4, -2, 0, -6, -4, -2, 0, -6, -4, -2))
            let up = ushl(ubyte16(shuffle(bytes, starts)), byte16(8, 2, 4, 8, 8, 2, 4, 8, 8, 2, 4, 8, 8, 2, 4, 8))
            return byte16((down | up) & ubyte16(63))
        }
        let codes = ubyte16(vload(q, type<byte16>))
        let low = codes & ubyte16(15)
        let high = codes >> 4
        return byte16(h == 0 ? zip_low(low, high) : zip_high(low, high))
    }
}

//! half `h` of the block at `q` as the weight bytes of a 128-bit dot: Q8_0's bytes; a nibble block's low nibbles are
//! weights 0..15 and the high ones 16..31, a five-bit format adding its fifth bits from the word after them; Q2_0's
//! levels in weight order; Q1_0's bits as +1 where set and -1 where clear, so the token's dot needs no select
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private rm_half_weights(q : uint8 const?; h : int; fmt : auto(F)) : byte16 {
    unsafe {
        return vload(q + int64(16 * h), type<byte16>) if (fmt == KqFmt.q8)
        if (fmt == KqFmt.q20) {
            let bytes = reinterpret<byte16>(uint4(vload(q + int64(4 * h), type<uint>), 0u, 0u, 0u))
            let fours = ubyte16(shuffle(bytes, ubyte16(0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3)))
            return byte16(ushl(fours, byte16(0, -2, -4, -6, 0, -2, -4, -6, 0, -2, -4, -6, 0, -2, -4, -6)) & ubyte16(3)) - byte16(1)
        } elif (fmt == KqFmt.q10) {
            let clear = byte16(rm_bit_mask(reinterpret<byte16>(uint4(vload(q, type<uint>))), rm_bit_picks(h))) ^ byte16(-1)
            return clear | byte16(1)
        }
        return rm_affine_half(q, h, fmt) if (kq_mlx_affine(fmt))
        let nv = ubyte16(vload(q, type<byte16>))
        var c = h == 0 ? (nv & ubyte16(15)) : (nv >> 4)
        if (rm_q5_fmt(fmt)) {
            c |= rm_fifth_bits(reinterpret<byte16>(uint4(vload(q + 16l, type<uint>))), rm_bit_picks(h))
        }
        return rm_weights(c, fmt, type<byte16>)
    }
}

//! the 32 codes of the Q8_0, nibble or affine block at `q` in weight order; a 4-bit affine block's are its low
//! nibbles and its high ones interleaved
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private rm_block_codes(q : uint8 const?; fmt : auto(F)) : ubyte32 {
    unsafe {
        return ubyte32(vload(q, type<byte32>)) if (fmt == KqFmt.q8)
        if (fmt == KqFmt.mlx8 || fmt == KqFmt.mlx8b) {
            return ubyte32(vload(q, type<byte32>)) ^ ubyte32(128)
        } elif (fmt == KqFmt.mlx6b) {
            let bytes = byte32(vload(q, type<byte16>), vload(q + 8l, type<byte16>))
            return ubyte32(rm_sextets(shuffle(bytes, ubyte32(rm_triple_picks(0), rm_triple_picks(4)))))
        } elif (fmt == KqFmt.mlx4 || fmt == KqFmt.mlx4b) {
            let codes = ubyte16(vload(q, type<byte16>))
            let low = codes & ubyte16(15)
            let high = codes >> 4
            return ubyte32(zip_low(low, high), zip_high(low, high))
        }
        let nv = ubyte16(vload(q, type<byte16>))
        var c = ubyte32(nv & ubyte16(15), nv >> 4)
        if (rm_q5_fmt(fmt)) {
            c |= rm_fifth_bits(reinterpret<byte32>(vuint8(vload(q + 16l, type<uint>))), ubyte32(rm_bit_picks(0), rm_bit_picks(1)))
        }
        return c
    }
}

//! the block at `q` as the weight bytes of a 256-bit dot
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private rm_block_weights(q : uint8 const?; fmt : auto(F)) : byte32 {
    unsafe {
        if (fmt == KqFmt.q20) {
            return rm_q20_shift_levels(reinterpret<byte32>(vuint8(uint4(vload(q, type<uint>)), uint4(vload(q + 4l, type<uint>)))))
        } elif (fmt == KqFmt.q10) {
            return byte32(rm_bit_mask(reinterpret<byte32>(vuint8(vload(q, type<uint>))), ubyte32(rm_bit_picks(0), rm_bit_picks(1))))
        }
        return rm_weights(rm_block_codes(q, fmt), fmt, type<byte32>)
    }
}

//! the block at `q` and, where `two`, the next one `qsb` bytes on as the weight bytes of a 512-bit dot; a lone block
//! meets zero activations in the upper half
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private rm_block_pair_weights(q : uint8 const?; qsb : int64; two : bool; fmt : auto(F)) : byte64 {
    unsafe {
        if (fmt == KqFmt.q20) {
            let b0 = rm_quad_pair(q)
            let b1 = two ? rm_quad_pair(q + qsb) : b0
            let starts = ubyte32(rm_q20_bit_starts(0), rm_q20_bit_starts(1))
            return byte64(multishift(ubyte64(starts, starts), reinterpret<ubyte64>(vuint16(vuint8(b0, b0), vuint8(b1, b1)))) & ubyte64(3))
        } elif (fmt == KqFmt.q10) {
            let w0 = vload(q, type<uint>)
            let w1 = two ? vload(q + qsb, type<uint>) : w0
            let picks = ubyte32(rm_bit_picks(0), rm_bit_picks(1))
            return byte64(rm_bit_mask(reinterpret<byte64>(vuint16(vuint8(w0), vuint8(w1))), ubyte64(picks, picks)))
        }
        let c0 = rm_block_codes(q, fmt)
        let c1 = two ? rm_block_codes(q + qsb, fmt) : ubyte32()
        return rm_weights(ubyte64(c0, c1), fmt, type<byte64>)
    }
}

//! sixteen bytes at `off` of each of the vector's rows from `q0`, `qrow` bytes a row: a 128-bit lane a row
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private rm_rows16(q0 : uint8 const?; qrow, off : int64; _b : type<auto(VB)>) : VB {
    unsafe {
        let lo = byte32(vload(q0 + off, type<byte16>), vload(q0 + qrow + off, type<byte16>))
        static_if (typeinfo sizeof(type<VB>) == 32) {
            return lo
        } else {
            return byte64(lo, byte32(vload(q0 + 2l * qrow + off, type<byte16>), vload(q0 + 3l * qrow + off, type<byte16>)))
        }
    }
}

//! the word at `off` of each of the vector's rows from `q0` in every dword of that row's 128-bit lane
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private rm_rows_words(q0 : uint8 const?; qrow, off : int64; _b : type<auto(VB)>) : VB {
    unsafe {
        let lo = vuint8(uint4(vload(q0 + off, type<uint>)), uint4(vload(q0 + qrow + off, type<uint>)))
        static_if (typeinfo sizeof(type<VB>) == 32) {
            return reinterpret<byte32>(lo)
        } else {
            return reinterpret<byte64>(vuint16(lo, vuint8(uint4(vload(q0 + 2l * qrow + off, type<uint>)), uint4(vload(q0 + 3l * qrow + off, type<uint>)))))
        }
    }
}

//! half `h` of the block at byte `off` of each of the vector's rows from `q0`, `qrow` bytes a row, as weight bytes: a
//! 128-bit lane a row
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private rm_rows_weights(q0 : uint8 const?; qrow, off : int64; h : int; fmt : auto(F); _b : type<auto(VB)>; _u : type<auto(VU)>) : VB {
    unsafe {
        return rm_rows16(q0, qrow, off + int64(16 * h), type<VB>) if (fmt == KqFmt.q8)
        if (fmt == KqFmt.q20) {
            static_if (typeinfo sizeof(type<VB>) == 64) {
                let quads = vuint16(vuint8(rm_quad_pair(q0 + off), rm_quad_pair(q0 + qrow + off)),
                    vuint8(rm_quad_pair(q0 + 2l * qrow + off), rm_quad_pair(q0 + 3l * qrow + off)))
                let starts = ubyte32(rm_q20_bit_starts(h), rm_q20_bit_starts(h))
                return byte64(multishift(ubyte64(starts, starts), reinterpret<ubyte64>(quads)) & ubyte64(3))
            } else {
                return rm_q20_shift_levels(rm_rows_words(q0, qrow, off + int64(4 * h), type<VB>))
            }
        } elif (fmt == KqFmt.q10) {
            return VB(rm_bit_mask(rm_rows_words(q0, qrow, off, type<VB>), VU(rm_lanes16(byte16(rm_bit_picks(h)), type<VB>))))
        }
        let nv = VU(rm_rows16(q0, qrow, off, type<VB>))
        var c = h == 0 ? (nv & VU(15)) : (nv >> 4)
        if (rm_q5_fmt(fmt)) {
            c |= rm_fifth_bits(rm_rows_words(q0, qrow, off + 16l, type<VB>), VU(rm_lanes16(byte16(rm_bit_picks(h)), type<VB>)))
        }
        return rm_weights(c, fmt, type<VB>)
    }
}

//! the scale at byte `off` of each of the vector's rows from `s0`, `srow` bytes a row, over that row's four float lanes
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private rm_rows_scales(s0 : uint8 const?; srow, off : int64; fmt : auto(F); _f : type<auto(VF)>) : VF {
    unsafe {
        let lo = vfloat8(float4(rm_scale_at(s0, off, fmt)), float4(rm_scale_at(s0 + srow, off, fmt)))
        static_if (typeinfo sizeof(type<VF>) == 32) {
            return lo
        } else {
            return vfloat16(lo, vfloat8(float4(rm_scale_at(s0 + 2l * srow, off, fmt)), float4(rm_scale_at(s0 + 3l * srow, off, fmt))))
        }
    }
}

//! `acc` plus the dot of weight bytes `w` and activation bytes `x`, summed in fours: the 128-bit vector's signed dot
//! as it is; on the wider ones unsigned weights against signed activations (`signed_w` weights as |w| against x
//! under w's sign) by the one dot or, where `maddubs_form` says, the byte-pair and word-pair multiply-adds
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def rm_dot(acc : auto(VI); w, x : auto(VB); _u : type<auto(VU)>; signed_w, maddubs_form : bool) : VI {
    static_if (typeinfo sizeof(type<VB>) == 16) {
        return idot4(acc, w, x)
    } else {
        var uw = VU(w)
        var sx = x
        if (signed_w) {
            static_if (typeinfo sizeof(type<VB>) == 32) {
                sx = sign_apply(x, w)
            } else {
                sx = select(cmp_lt(w, VB(0)), -x, x)
            }
            uw = VU(abs(w))
        }
        static_if (typeinfo sizeof(type<VB>) == 32) {
            if (maddubs_form) {
                return acc + idot2(maddubs(uw, sx), short16(1))
            }
        }
        return idot4(acc, uw, sx)
    }
}

//! what a format's weight bytes are to the dot on vector type `VB`
struct RmDot {
    signed_w : bool     //! signed weights; otherwise unsigned codes
    masked : bool       //! Q1_0: a mask, all ones where the weight is +1 and zero where it is -1
    activation_sum : bool   //! the fold wants the block's activation sum beside the dot
    q20_order : bool    //! the activations in the order of Q2_0's shifted codes
}

[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private rm_dot_of(fmt : auto(F); _b : type<auto(VB)>) : RmDot {
    let shifted = rm_q20_shifted(fmt, type<VB>)
    let narrow = typeinfo sizeof(type<VB>) == 16
    return RmDot(signed_w = fmt == KqFmt.q8 || rm_lut_fmt(fmt) || shifted || fmt == KqFmt.mlx8 || fmt == KqFmt.mlx8b, masked = fmt == KqFmt.q10 && !narrow,
        activation_sum = rm_q5_fmt(fmt) || (fmt == KqFmt.q20 && !shifted && !narrow) || kq_mlx_affine(fmt), q20_order = shifted)
}

//! the dot of a block's weights and a token's activations: one vector each, or two (`two`) for the block's halves
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private rm_block_dot(wlo, whi, xlo, xhi : auto(VB); two, signed_w, masked : bool; _u : type<auto(VU)>; _i : type<auto(VI)>; maddubs_form : bool) : VI {
    if (masked) {
        let lo = rm_dot(VI(0), VB(1), select(wlo, xlo, -xlo), type<VU>, false, maddubs_form)
        return two ? rm_dot(lo, VB(1), select(whi, xhi, -xhi), type<VU>, false, maddubs_form) : lo
    }
    let lo = rm_dot(VI(0), wlo, xlo, type<VU>, signed_w, maddubs_form)
    return two ? rm_dot(lo, whi, xhi, type<VU>, signed_w, maddubs_form) : lo
}

//! whether `fmt` keeps a second scale two bytes after a block's first: Q5_1's minimum, an affine member's bias
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private rm_two_scales(fmt : auto(F)) : bool => fmt == KqFmt.q51 || kq_mlx_affine(fmt)

//! `f` plus one token's share of a block: dot `isum` under scale `dv`, `xsum` the block's activation sum. Five-bit
//! codes are levels plus 16: Q5_0 takes 16 sums off the dot, Q5_1 folds the sum under its minimum `mv`; an affine
//! member folds it under its bias `mv`, its 8-bit levels first given back their 128; Q2_0's unshifted codes are levels plus one.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private rm_fold(f : auto(VF); isum, xsum : auto(VI); dv, mv : VF; fmt : auto(F)) : VF {
    if (fmt == KqFmt.q5032) {
        return mad(VF(isum - (xsum << 4)), dv, f)
    } elif (fmt == KqFmt.mlx8 || fmt == KqFmt.mlx8b) {
        return mad(VF(xsum), mv, mad(VF(isum + (xsum << 7)), dv, f))
    } elif (rm_two_scales(fmt)) {
        return mad(VF(xsum), mv, mad(VF(isum), dv, f))
    } elif (fmt == KqFmt.q20 && typeinfo sizeof(type<VF>) == 64) {
        return mad(VF(isum - xsum), dv, f)
    }
    return mad(VF(isum), dv, f)
}

//! block `bi` of the rows a vector holds side by side, from the row at `q0` / `s0`: each row's two halves against the
//! token's, folded under the row's scale times the token's into accumulator set `set`
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = q0, noalias = s0, noalias = xq, noalias = xsp)]
def private rm_rows_block(var f : auto(VF)[]; set : int; q0, s0 : uint8 const?; xq : int8 const?; xsp : float const?;
                          n, nb, qrow, srow, qsb, ssb, sgroup, bi : int64; nt : int; fmt : auto(F);
                          _b : type<auto(VB)>; _u : type<auto(VU)>; _i : type<auto(VI)>; maddubs_form : bool) {
    unsafe {
        let dot = rm_dot_of(fmt, type<VB>)
        let wlo = rm_rows_weights(q0, qrow, bi * qsb, 0, fmt, type<VB>, type<VU>)
        let whi = rm_rows_weights(q0, qrow, bi * qsb, 1, fmt, type<VB>, type<VU>)
        let soff = (bi / sgroup) * ssb
        let dsv = rm_rows_scales(s0, srow, soff, fmt, type<VF>)
        var msv = dsv
        if (rm_two_scales(fmt)) {
            msv = rm_rows_scales(s0, srow, soff + 2l, fmt, type<VF>)
        }
        for (t in range(nt)) {
            let xrow = xq + int64(t) * n + bi * 32l
            var xlo = rm_lanes16(vload(xrow, type<byte16>), type<VB>)
            var xhi = rm_lanes16(vload(xrow + 16l, type<byte16>), type<VB>)
            if (dot.q20_order) {
                xlo = rm_q20_order(xlo, type<VU>)
                xhi = rm_q20_order(xhi, type<VU>)
            }
            let xs = VF(xsp[int64(t) * nb + bi])
            let isum = rm_block_dot(wlo, whi, xlo, xhi, true, dot.signed_w, dot.masked, type<VU>, type<VI>, maddubs_form)
            let xsum = dot.activation_sum ? rm_block_dot(VB(1), VB(1), xlo, xhi, true, false, false, type<VU>, type<VI>, maddubs_form) : isum
            f[set + t] = rm_fold(f[set + t], isum, xsum, dsv * xs, msv * xs, fmt)
        }
    }
}

//! `nblk` blocks of one row from block `bi` - a whole vector of them, or one block with the rest of the vector
//! zero - against the token's, folded under each block's scale times the token's into accumulator set `set`
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = qrow, noalias = srow, noalias = xq, noalias = xsp)]
def private rm_block(var f : auto(VF)[]; set : int; qrow, srow : uint8 const?; xq : int8 const?; xsp : float const?;
                     n, nb, qsb, ssb, sgroup, bi : int64; nblk, nt : int; fmt : auto(F);
                     _b : type<auto(VB)>; _u : type<auto(VU)>; _i : type<auto(VI)>; maddubs_form : bool) {
    unsafe {
        let dot = rm_dot_of(fmt, type<VB>)
        let two_scales = rm_two_scales(fmt)
        let soff = (bi / sgroup) * ssb
        var d0, m0 : float
        if (two_scales) {
            let pair = rm_scale_pair(srow, soff, fmt)
            d0 = pair.x
            m0 = pair.y
        } else {
            d0 = rm_scale_at(srow, soff, fmt)
            m0 = d0
        }
        static_if (typeinfo sizeof(type<VB>) == 16) {
            let w0 = rm_half_weights(qrow + bi * qsb, 0, fmt)
            let w1 = rm_half_weights(qrow + bi * qsb, 1, fmt)
            for (t in range(nt)) {
                let xrow = xq + int64(t) * n + bi * 32l
                let xs = xsp[int64(t) * nb + bi]
                var x0 = vload(xrow, type<byte16>)
                var x1 = vload(xrow + 16l, type<byte16>)
                if (dot.q20_order) {
                    x0 = rm_q20_order(x0, type<VU>)
                    x1 = rm_q20_order(x1, type<VU>)
                }
                let isum = rm_block_dot(w0, w1, x0, x1, true, dot.signed_w, dot.masked, type<VU>, type<VI>, maddubs_form)
                let xsum = dot.activation_sum ? rm_block_dot(byte16(1), byte16(1), x0, x1, true, false, false, type<VU>, type<VI>, maddubs_form) : isum
                f[set + t] = rm_fold(f[set + t], isum, xsum, float4(d0 * xs), float4(m0 * xs), fmt)
            }
        } static_elif (typeinfo sizeof(type<VB>) == 32) {
            let wv = rm_block_weights(qrow + bi * qsb, fmt)
            for (t in range(nt)) {
                var xv = vload(xq + int64(t) * n + bi * 32l, type<byte32>)
                if (dot.q20_order) {
                    xv = rm_q20_order(xv, type<VU>)
                }
                let xs = xsp[int64(t) * nb + bi]
                let isum = rm_block_dot(wv, wv, xv, xv, false, dot.signed_w, dot.masked, type<VU>, type<VI>, maddubs_form)
                let xsum = dot.activation_sum ? rm_block_dot(byte32(1), byte32(1), xv, xv, false, false, false, type<VU>, type<VI>, maddubs_form) : isum
                f[set + t] = rm_fold(f[set + t], isum, xsum, vfloat8(d0 * xs), vfloat8(m0 * xs), fmt)
            }
        } else {
            let two = nblk == 2
            let wv = rm_block_pair_weights(qrow + bi * qsb, qsb, two, fmt)
            let next_scale = two && sgroup % 2l != 0l
            let d1 = next_scale ? rm_scale_at(srow, ((bi + 1l) / sgroup) * ssb, fmt) : d0
            let m1 = next_scale && two_scales ? rm_scale_at(srow, ((bi + 1l) / sgroup) * ssb + 2l, fmt) : m0
            for (t in range(nt)) {
                let xrow = xq + int64(t) * n + bi * 32l
                let xv = two ? vload(xrow, type<byte64>) : byte64(vload(xrow, type<byte32>), byte32())
                let xs0 = xsp[int64(t) * nb + bi]
                let xs1 = two ? xsp[int64(t) * nb + bi + 1l] : xs0
                let isum = rm_block_dot(wv, wv, xv, xv, false, dot.signed_w, dot.masked, type<VU>, type<VI>, maddubs_form)
                let xsum = dot.activation_sum ? rm_block_dot(byte64(1), byte64(1), xv, xv, false, false, false, type<VU>, type<VI>, maddubs_form) : isum
                f[set + t] = rm_fold(f[set + t], isum, xsum, vfloat16(vfloat8(d0 * xs0), vfloat8(d1 * xs1)), vfloat16(vfloat8(m0 * xs0), vfloat8(m1 * xs1)), fmt)
            }
        }
    }
}

//! token `t`'s row sum out of `nt` tokens' accumulators: its `nacc` sets added, then the lanes summed in order
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def rm_row_sum(f : auto(VF)[]; t, nt, nacc : int) : float {
    var sum = f[t]
    for [unroll_full] (u in range(1, nacc)) {
        sum += f[u * nt + t]
    }
    var total = sum[0]
    for (l in range(1, typeinfo sizeof(type<VF>) / 4)) {
        total += sum[l]
    }
    return total
}

//! one row on its own: a vector of its blocks at a time on `nacc` accumulator sets abreast, the blocks past the last
//! whole group one set at a time, the odd block of a two-block vector alone with the rest zero, then the sets added
//! and the lanes summed in order
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = y, noalias = qrow, noalias = srow, noalias = xq, noalias = xsp)]
def private rm_row(var y : float?; qrow, srow : uint8 const?; xq : int8 const?; xsp : float const?; n, nb, qsb, ssb, sgroup, tstride : int64; fmt : auto(F);
                   _b : type<auto(VB)>; _u : type<auto(VU)>; _i : type<auto(VI)>; _f : type<auto(VF)>;
                   maddubs_form : bool; nt, nacc : int) {
    let bpv = typeinfo sizeof(type<VB>) == 64 ? 2 : 1
    unsafe {
        var f : VF[16]
        let abreast = nb - nb % int64(bpv * nacc)
        var bi = 0l
        while (bi < abreast) {
            for [unroll_full] (u in range(nacc)) {
                rm_block(f, u * nt, qrow, srow, xq, xsp, n, nb, qsb, ssb, sgroup, bi + int64(u * bpv), bpv, nt, fmt, type<VB>, type<VU>, type<VI>, maddubs_form)
            }
            bi += int64(bpv * nacc)
        }
        let whole = nb - nb % int64(bpv)
        while (bi < whole) {
            rm_block(f, 0, qrow, srow, xq, xsp, n, nb, qsb, ssb, sgroup, bi, bpv, nt, fmt, type<VB>, type<VU>, type<VI>, maddubs_form)
            bi += int64(bpv)
        }
        if (bi < nb) {
            rm_block(f, 0, qrow, srow, xq, xsp, n, nb, qsb, ssb, sgroup, bi, 1, nt, fmt, type<VB>, type<VU>, type<VI>, maddubs_form)
        }
        for (t in range(nt)) {
            y[int64(t) * tstride] = rm_row_sum(f, t, nt, nacc)
        }
    }
}

//! rows [rb, re) of a row-major plane of `fmt` (32 weights a block: quants at `qp`, scales at `sp`) against `nt`
//! activation rows; token t's row r lands at `yp[t * tstride + r]`.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = yp, noalias = qp, noalias = sp, noalias = xq, noalias = xsp), arch(at = "../ARCHITECTURE_CPU_KERNELS.md#row-major-walk"), arch(at = "../ARCHITECTURE_CPU_KERNELS_TEMPLATES.md#template-kernel-body")]
def rm_rows(var yp : float?; qp, sp : uint8 const?; xq : int8 const?; xsp : float const?; n, rb, re, tstride : int64; fmt : auto(F);
            _b : type<auto(VB)>; _u : type<auto(VU)>; _i : type<auto(VI)>; _f : type<auto(VF)>;
            maddubs_form : bool; nt, accs : int) : void {
    let width = typeinfo sizeof(type<VB>)
    let rpv = width == 16 ? 0 : width / 16
    let nb = n / 32l
    var qsb = 0l
    var ssb = 0l
    var sgroup = 1l
    if (fmt == KqFmt.q8) {
        qsb = Q8_QPB
        ssb = Q8_SPB
    } elif (fmt == KqFmt.q4032) {
        qsb = Q4032_QB
        ssb = Q4032_SB
    } elif (fmt == KqFmt.iq4nl32) {
        qsb = IQ4NL32_QB
        ssb = IQ4NL32_SB
    } elif (fmt == KqFmt.mx4) {
        qsb = MX4_QB
        ssb = MX4_SB
    } elif (fmt == KqFmt.q5032) {
        qsb = Q5032_QB
        ssb = Q5032_SB
    } elif (fmt == KqFmt.q51) {
        qsb = Q51_QB
        ssb = Q51_SB
    } elif (fmt == KqFmt.q20) {
        qsb = Q20_QB
        ssb = Q20_SB
        sgroup = Q20_SGROUP
    } elif (fmt == KqFmt.q10) {
        qsb = Q10_QB
        ssb = Q10_SB
        sgroup = Q10_SGROUP
    } elif (kq_mlx_affine(fmt)) {
        qsb = MLX4_QB
        if (fmt == KqFmt.mlx8 || fmt == KqFmt.mlx8b) {
            qsb = MLX8_QB
        } elif (fmt == KqFmt.mlx6b) {
            qsb = MLX6_QB
        }
        ssb = MLX_PAIR_BYTES
        sgroup = 2l
    } else {
        qsb = int64(kq_ladder_unnamed(fmt))
    }
    let qrow = nb * qsb
    let srow = (nb / sgroup) * ssb
    let picked = nt == 1 ? 4 : (width == 16 ? 1 : 2)
    let nacc = accs <= 0 || (nt != 1 && width == 16) ? picked : (nt == 1 || accs < 2 ? accs : 2)
    var paired_end = rb
    unsafe {
        static_if (typeinfo sizeof(type<VB>) != 16) {
            let groups = kq_mlx_affine(fmt) ? 0l : (re - rb) / int64(rpv)
            paired_end = rb + groups * int64(rpv)
            for [unroll_and_jam_disable] (g in range64(groups)) {
                let r0 = rb + g * int64(rpv)
                let q0 = qp + r0 * qrow
                let s0 = sp + r0 * srow
                var f : VF[16]
                let abreast = nb - nb % int64(nacc)
                var bi = 0l
                while (bi < abreast) {
                    for [unroll_full] (u in range(nacc)) {
                        rm_rows_block(f, u * nt, q0, s0, xq, xsp, n, nb, qrow, srow, qsb, ssb, sgroup, bi + int64(u), nt, fmt, type<VB>, type<VU>, type<VI>, maddubs_form)
                    }
                    bi += int64(nacc)
                }
                while (bi < nb) {
                    rm_rows_block(f, 0, q0, s0, xq, xsp, n, nb, qrow, srow, qsb, ssb, sgroup, bi, nt, fmt, type<VB>, type<VU>, type<VI>, maddubs_form)
                    bi ++
                }
                for (t in range(nt)) {
                    var sum = f[t]
                    for [unroll_full] (u in range(1, nacc)) {
                        sum += f[u * nt + t]
                    }
                    for (i in range(rpv)) {
                        yp[int64(t) * tstride + r0 + int64(i)] = sum[i * 4] + sum[i * 4 + 1] + sum[i * 4 + 2] + sum[i * 4 + 3]
                    }
                }
            }
        }
        static_if (typeinfo sizeof(type<VB>) == 16) {
            for (row in range64(paired_end, re)) {
                rm_row(yp + row, qp + row * qrow, sp + row * srow, xq, xsp, n, nb, qsb, ssb, sgroup, tstride, fmt, type<VB>, type<VU>, type<VI>, type<VF>, maddubs_form, nt, nacc)
            }
        } else {
            for [unroll_and_jam_disable] (row in range64(paired_end, re)) {
                rm_row(yp + row, qp + row * qrow, sp + row * srow, xq, xsp, n, nb, qsb, ssb, sgroup, tstride, fmt, type<VB>, type<VU>, type<VI>, type<VF>, maddubs_form, nt, nacc)
            }
        }
    }
}

//! the elements the plane GEMV keeps its activation planes for; a longer row takes the block walk
let RM_PLANE_CAP = 16384l

//! the activation row at `xq` as `np` byte planes, a span of 16 x `np` elements at a time: plane k of a span is its
//! bytes `np` j + k, so byte j of the span's quant bytes meets its element k in plane k; log2(`np`) even/odd byte
//! splits of neighbouring vectors build them. Beside them go the span's four sums, one a quarter span.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = planes, noalias = sums, noalias = xq)]
def private rm_planes_of(var planes : int8?; var sums : int?; xq : auto(XT) const?; n : int64; np : int) {
    let half = np / 2
    unsafe {
        for (si in range64(n / int64(16 * np))) {
            let base = si * int64(16 * np)
            var v : byte16[8]
            for [unroll_full] (i in range(np)) {
                v[i] = vload(xq + base + int64(16 * i), type<byte16>)
            }
            for [unroll_full] (_round in range(np == 8 ? 3 : 2)) {
                var next : byte16[8]
                for [unroll_full] (i in range(half)) {
                    next[i] = unzip_even(v[2 * i], v[2 * i + 1])
                    next[half + i] = unzip_odd(v[2 * i], v[2 * i + 1])
                }
                for [unroll_full] (i in range(np)) {
                    v[i] = next[i]
                }
            }
            var acc = int4(0)
            for [unroll_full] (k in range(np)) {
                vstore(planes + base + int64(16 * k), v[k])
                acc = idot4(acc, byte16(1), v[k])
            }
            vstore(sums + si * 4l, acc)
        }
    }
}

//! `f` plus span `bi` of the row at `q` / `s` against the activation planes. Q2_0: code k of each byte against plane
//! k, the fold the dot less the span's sums (a level is its code less one). Q1_0: bit k of each sign byte a mask over
//! plane k, so a lane of the dot is minus the set bits' sum, and the fold takes twice it less the span's sums.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = q, noalias = s, noalias = planes, noalias = sums, noalias = xsp)]
def private rm_plane_span(f : float4; q, s : uint8 const?; planes : int8 const?; sums : int const?; xsp : float const?; bi : int64; fmt : auto(F)) : float4 {
    unsafe {
        let w = vload(q + bi * 16l, type<ubyte16>)
        let d = float4(rm_scale_at(s, bi * 2l, fmt))
        let xsum = vload(sums + bi * 4l, type<int4>)
        var acc = int4(0)
        if (fmt == KqFmt.q10) {
            for [unroll_full] (k in range(8)) {
                let bit = ubyte16(1 << k)
                acc = idot4(acc, byte16(cmp_eq(w & bit, bit)), vload(planes + bi * 128l + int64(16 * k), type<byte16>))
            }
            return mad(-float4((acc << 1) + xsum), vload(xsp + bi * 4l, type<float4>) * d, f)
        }
        for [unroll_full] (k in range(4)) {
            acc = idot4(acc, byte16((w >> (2 * k)) & ubyte16(3)), vload(planes + bi * 64l + int64(16 * k), type<byte16>))
        }
        let scales = float4(xsp[bi * 2l], xsp[bi * 2l], xsp[bi * 2l + 1l], xsp[bi * 2l + 1l])
        return mad(float4(acc - xsum), scales * d, f)
    }
}

//! rows [rb, re) of a Q2_0 or Q1_0 row-major plane against one activation row, spans on `accs` accumulators abreast
//! (0 picks four). `PT` and `ST` hold the planes and the spans' sums: a local is zeroed where it is declared, so the
//! caller picks the smallest that holds the row.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = yp, noalias = qp, noalias = sp, noalias = xq, noalias = xsp), arch(at = "../ARCHITECTURE_CPU_KERNELS.md#plane-gemv")]
def rm_plane_rows(var yp : float?; qp, sp : uint8 const?; xq : int8 const?; xsp : float const?; n, rb, re : int64; fmt : auto(F); accs : int;
                  _p : type<auto(PT)>; _s : type<auto(ST)>) : void {
    let np = fmt == KqFmt.q10 ? 8 : 4
    let nspan = n / int64(16 * np)
    let nacc = accs <= 0 ? 4 : accs
    var plane_bytes : PT -const
    var span_sums : ST -const
    unsafe {
        var planes = addr(plane_bytes[0])
        var sums = addr(span_sums[0])
        rm_planes_of(planes, sums, xq, n, np)
        for (row in range64(rb, re)) {
            let q = qp + row * nspan * 16l
            let s = sp + row * nspan * 2l
            var f : float4[4]
            let abreast = nspan - nspan % int64(nacc)
            var bi = 0l
            while (bi < abreast) {
                for [unroll_full] (u in range(nacc)) {
                    f[u] = rm_plane_span(f[u], q, s, planes, sums, xsp, bi + int64(u), fmt)
                }
                bi += int64(nacc)
            }
            while (bi < nspan) {
                f[0] = rm_plane_span(f[0], q, s, planes, sums, xsp, bi, fmt)
                bi ++
            }
            yp[row] = rm_row_sum(f, 0, 1, nacc)
        }
    }
}

//! the bodies a perm of a row-major family stamps: `rm_rows` on the vector types the perm's `width` names (a perm that
//! names no width is the 128-bit one), `dot` picking the multiply-add form of the 256-bit one. A GEMV walks rows
//! [rb, re) for one token; a four-token tile walks every row, token t's rows at yp + t * d.

def template q8q8_rm_gemv_template(var yp : float ?; wp : int8 const ?; sp : uint16 const ?; xqp : int8 const ?; xsp : float const ?; n, rb, re : int64;
        dot : string = ""; width : int = 128; accs : int = 0) : void {
    static_if (width == 512) {
        rm_rows(yp, unsafe(reinterpret<uint8 const?>(wp)), unsafe(reinterpret<uint8 const?>(sp)), xqp, xsp, n, rb, re, 0l, KqFmt.q8, type<byte64>, type<ubyte64>, type<vint16>, type<vfloat16>, false, 1, accs)
    } static_elif (width == 256) {
        rm_rows(yp, unsafe(reinterpret<uint8 const?>(wp)), unsafe(reinterpret<uint8 const?>(sp)), xqp, xsp, n, rb, re, 0l, KqFmt.q8, type<byte32>, type<ubyte32>, type<vint8>, type<vfloat8>, dot == "maddubs", 1, accs)
    } else {
        rm_rows(yp, unsafe(reinterpret<uint8 const?>(wp)), unsafe(reinterpret<uint8 const?>(sp)), xqp, xsp, n, rb, re, 0l, KqFmt.q8, type<byte16>, type<ubyte16>, type<int4>, type<float4>, false, 1, accs)
    }
}

def template q8q8_rm_tile4_template(var yp : float ?; wp : int8 const ?; sp : uint16 const ?; xqp : int8 const ?; xsp : float const ?; n, d : int64;
        dot : string = ""; width : int = 128; accs : int = 0) : void {
    static_if (width == 512) {
        rm_rows(yp, unsafe(reinterpret<uint8 const?>(wp)), unsafe(reinterpret<uint8 const?>(sp)), xqp, xsp, n, 0l, d, d, KqFmt.q8, type<byte64>, type<ubyte64>, type<vint16>, type<vfloat16>, false, 4, accs)
    } static_elif (width == 256) {
        rm_rows(yp, unsafe(reinterpret<uint8 const?>(wp)), unsafe(reinterpret<uint8 const?>(sp)), xqp, xsp, n, 0l, d, d, KqFmt.q8, type<byte32>, type<ubyte32>, type<vint8>, type<vfloat8>, dot == "maddubs", 4, accs)
    } else {
        rm_rows(yp, unsafe(reinterpret<uint8 const?>(wp)), unsafe(reinterpret<uint8 const?>(sp)), xqp, xsp, n, 0l, d, d, KqFmt.q8, type<byte16>, type<ubyte16>, type<int4>, type<float4>, false, 4, accs)
    }
}

//! the bodies of the formats whose quants and scales are two byte planes; the family's annotation binds `fmt`. A
//! perm whose `spread` is "plane" - Q2_0's and Q1_0's 128-bit GEMV - walks the activation's byte planes.
def template b32_rm_gemv_template(var yp : float ?; qp : uint8 const ?; sp : uint8 const ?; xqp : int8 const ?; xsp : float const ?; xbsp : int const ?; n, rb, re : int64;
        fmt : KqFmt = KqFmt.q4032; dot : string = ""; width : int = 128; accs : int = 0; spread : string = "") : void {
    if (spread == "plane" && n <= RM_PLANE_CAP) {
        if (n <= 1024l) {
            rm_plane_rows(yp, qp, sp, xqp, xsp, n, rb, re, fmt, accs, type<int8[1024]>, type<int[64]>)
        } elif (n <= 2048l) {
            rm_plane_rows(yp, qp, sp, xqp, xsp, n, rb, re, fmt, accs, type<int8[2048]>, type<int[128]>)
        } elif (n <= 4096l) {
            rm_plane_rows(yp, qp, sp, xqp, xsp, n, rb, re, fmt, accs, type<int8[4096]>, type<int[256]>)
        } elif (n <= 8192l) {
            rm_plane_rows(yp, qp, sp, xqp, xsp, n, rb, re, fmt, accs, type<int8[8192]>, type<int[512]>)
        } else {
            rm_plane_rows(yp, qp, sp, xqp, xsp, n, rb, re, fmt, accs, type<int8[16384]>, type<int[1024]>)
        }
        return
    }
    static_if (width == 512) {
        rm_rows(yp, qp, sp, xqp, xsp, n, rb, re, 0l, fmt, type<byte64>, type<ubyte64>, type<vint16>, type<vfloat16>, false, 1, accs)
    } static_elif (width == 256) {
        rm_rows(yp, qp, sp, xqp, xsp, n, rb, re, 0l, fmt, type<byte32>, type<ubyte32>, type<vint8>, type<vfloat8>, dot == "maddubs", 1, accs)
    } else {
        rm_rows(yp, qp, sp, xqp, xsp, n, rb, re, 0l, fmt, type<byte16>, type<ubyte16>, type<int4>, type<float4>, false, 1, accs)
    }
}

def template b32_rm_tile4_template(var yp : float ?; qp : uint8 const ?; sp : uint8 const ?; xqp : int8 const ?; xsp : float const ?; xbsp : int const ?; n, d : int64;
        fmt : KqFmt = KqFmt.q4032; dot : string = ""; width : int = 128; accs : int = 0) : void {
    static_if (width == 512) {
        rm_rows(yp, qp, sp, xqp, xsp, n, 0l, d, d, fmt, type<byte64>, type<ubyte64>, type<vint16>, type<vfloat16>, false, 4, accs)
    } static_elif (width == 256) {
        rm_rows(yp, qp, sp, xqp, xsp, n, 0l, d, d, fmt, type<byte32>, type<ubyte32>, type<vint8>, type<vfloat8>, dot == "maddubs", 4, accs)
    } else {
        rm_rows(yp, qp, sp, xqp, xsp, n, 0l, d, d, fmt, type<byte16>, type<ubyte16>, type<int4>, type<float4>, false, 4, accs)
    }
}

//! the witness of a stamped row-major or 16-bit rows family; the reference body answers false
def template rm_witness_template() : bool => true
