options gen2
options indenting = 4
options _comment_hygiene = true
options _dasllama_internal = true
options _cyclomatic_complexity = 0   // a superblock fold is one body with an arm a format and a width
options _function_length = 0   // same

module dasllama_gemm_rows_sb shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_kqformat
require dasllama/dasllama_gemm_schema
require dasllama/dasllama_gemm_rows_rm
require daslib/f16_cvt
require daslib/x64_avx
require math

//! whether `fmt`'s superblock is eight nibble blocks through a table, a scale a block
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_block_scaled(fmt : auto(F)) : bool => fmt == KqFmt.q40 || fmt == KqFmt.iq4nl

//! whether `fmt`'s weights are a nibble through a sixteen-entry table
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_table_fmt(fmt : auto(F)) : bool => (fmt == KqFmt.q40 || fmt == KqFmt.iq4nl || fmt == KqFmt.iq4xs || fmt == KqFmt.iq3s4
    || fmt == KqFmt.nv4)

//! NVFP4's scales off their UE4M3 bytes `v`, a byte a lane, each at half its value: seven magnitude bits, the
//! exponent's zero a subnormal, 0x7F the nan code that reads as zero. The vector is the caller's width, so a kernel
//! narrower than 512 bits decodes a superblock's sixteen in two halves and holds no 512-bit register.
[unsafe_deref, hint(alwaysinline, unsafe_range_check), arch(at = "../ARCHITECTURE_CPU_KERNELS_TEMPLATES.md#template-perm-width")]
def sb_ue4m3_halves(v : auto(VI); _f : type<auto(VF)>) : VF {
    unsafe {
        let mag = v & VI(127)
        let normal = reinterpret<VF>((mag << 20) + VI(998244352))   // 0x3B800000: 2^-8
        let value = select(cmp_lt(mag, VI(8)), mad(normal, VF(2.0), VF(-0.0078125)), normal)
        return select(cmp_eq(v, VI(127)), VF(0.0), value)
    }
}

//! whether `fmt`'s weights come eight at a time off a codebook grid, a sign bit a weight
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_grid_fmt(fmt : auto(F)) : bool => (fmt == KqFmt.iq3s || fmt == KqFmt.iq3xxs || fmt == KqFmt.iq2s
    || fmt == KqFmt.iq2xs || fmt == KqFmt.iq2xxs)

//! whether `fmt` takes a minimum off the activation sums
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_min_term(fmt : auto(F)) : bool => (fmt == KqFmt.k2 || fmt == KqFmt.tq2 || fmt == KqFmt.tq1 || fmt == KqFmt.k4
    || fmt == KqFmt.k5)

//! whether `fmt` is a 1-bit grid format: an octet of 2-bit codes a grid entry, a delta of an eighth
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_iq1_fmt(fmt : auto(F)) : bool => fmt == KqFmt.iq1s || fmt == KqFmt.iq1m

//! Q5_K's fifth bits of a block as 0x10 where set, off the block's fifth-bit word `word`: byte i of the block's 32
//! reads bit i % 4 of word byte i % 16 / 4, and its high sixteen read four bits up. `VU` is the whole block or, from
//! byte `at`, a half.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_k5_fifth_bits(word : uint; at : int64; _u : type<auto(VU)>) : VU {
    let picks = ubyte16(0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3)
    let low = ubyte16(1, 2, 4, 8, 1, 2, 4, 8, 1, 2, 4, 8, 1, 2, 4, 8)
    let high = ubyte16(16, 32, 64, 128, 16, 32, 64, 128, 16, 32, 64, 128, 16, 32, 64, 128)
    unsafe {
        static_if (typeinfo sizeof(type<VU>) == 16) {
            let bit = at == 0l ? low : high
            return select(cmp_eq(ubyte16(shuffle(reinterpret<byte16>(uint4(word)), picks)) & bit, ubyte16(0)), ubyte16(0), ubyte16(16))
        } else {
            let bit = ubyte32(low, high)
            return select(cmp_eq(ubyte32(shuffle(reinterpret<byte32>(vuint8(word)), ubyte32(picks, picks))) & bit, bit), ubyte32(16), ubyte32(0))
        }
    }
}

//! what a code of `fmt` stands above its level: the fold takes it off as sub-scale times activation sum
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_code_offset(fmt : auto(F)) : int => fmt == KqFmt.k6 ? 32 : (fmt == KqFmt.k3 ? 4 : (sb_iq1_fmt(fmt) ? IQ1_EIGHTHS_BIAS : 0))

//! the f16 at byte `off` of a scale row
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_f16(s : auto(ST) const?; off : int64) : float {
    unsafe {
        return f16_to_f32(uint(vload(s + off, type<uint16>)))
    }
}

//! a block's 32 sign bits in every 32-bit lane, off its four 7-bit sign codes: a code's sign byte is read straight
//! into its byte of the vector, so the four never meet in a general register
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_sign_codes(c0, c1, c2, c3 : int; signs : auto(ST) const?) : byte16 {
    unsafe {
        let bytes = ubyte16(int(signs[c0]), int(signs[c1]), int(signs[c2]), int(signs[c3]), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        return reinterpret<byte16>(uint4(reinterpret<uint4>(bytes).x))
    }
}

//! where byte `pos` of a row's record sits when the record's four-byte columns are `stride` bytes apart: four in a
//! plane of whole rows, four times the group's rows in a plane that keeps a group's rows side by side
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_at(q : auto(QT) const?; pos, stride : int) : QT const? => unsafe(q + int64((pos / 4) * stride + pos % 4))

//! the eight bytes at `pos` of a row's record, a multiple of eight, as one word: two columns of the record
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_word64(q : auto(QT) const?; pos, stride : int) : uint64 {
    unsafe {
        if (stride == 4) return vload(q + int64(pos), type<uint64>)
        return uint64(vload(sb_at(q, pos, stride), type<uint>)) | (uint64(vload(sb_at(q, pos + 4, stride), type<uint>)) << 32ul)
    }
}

//! the 32 sign bits of grid block `jj` of superblock `q` in every 32-bit lane: stored, or looked up in `signs` off
//! 7-bit codes - four in a word, or one atop each of IQ2_XS's four 16-bit words
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def sb_grid_signs(q, signs : uint8 const?; jj, stride : int; fmt : auto(F)) : byte16 {
    unsafe {
        if (fmt == KqFmt.iq3s) {
            return reinterpret<byte16>(uint4(vload(sb_at(q, 72 + 4 * jj, stride), type<uint>)))
        } elif (fmt == KqFmt.iq2s) {
            return reinterpret<byte16>(uint4(vload(sb_at(q, 32 + 4 * jj, stride), type<uint>)))
        } elif (fmt == KqFmt.iq2xs) {
            let words = sb_word64(q, 8 * jj, stride)
            return sb_sign_codes(int((words >> 9ul) & 127ul), int((words >> 25ul) & 127ul), int((words >> 41ul) & 127ul),
                int((words >> 57ul) & 127ul), signs)
        }
        let codes = vload(sb_at(q, fmt == KqFmt.iq3xxs ? 64 + 4 * jj : 8 * jj + 4, stride), type<uint>)
        return sb_sign_codes(int(codes & 127u), int((codes >> 7u) & 127u), int((codes >> 14u) & 127u), int((codes >> 21u) & 127u), signs)
    }
}

//! the 7-bit sign code of grid group `l` of block `jj`, for the formats that keep one: four in a word, or one atop
//! each of IQ2_XS's four 16-bit words
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def sb_sign_code(q : auto(QT) const?; jj, l, stride : int; fmt : auto(F)) : int {
    unsafe {
        if (fmt == KqFmt.iq2xs) return int((sb_word64(q, 8 * jj, stride) >> uint64(16 * l + 9)) & 127ul)
        let codes = vload(sb_at(q, fmt == KqFmt.iq3xxs ? 64 + 4 * jj : 8 * jj + 4, stride), type<uint>)
        return int((codes >> uint(7 * l)) & 127u)
    }
}

//! grid word `l` of block `jj`: four magnitudes. IQ3_S's index is a byte and a ninth bit off the block's high byte.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def sb_grid_word(q : uint8 const?; grid : uint const?; jj, l, stride : int; fmt : auto(F)) : uint {
    unsafe {
        let low = int(sb_at(q, 8 * jj + l, stride)[0])
        return fmt == KqFmt.iq3s ? grid[low | ((int(sb_at(q, 64 + jj, stride)[0]) << (8 - l)) & 256)] : grid[low]
    }
}

//! where grid entry `l` of block `jj` (eight magnitudes) sits in the grid. IQ2_S: a byte and two bits off the block's
//! high byte, its four bytes read as one word - a byte at a time, the compiler round-trips them through a vector;
//! IQ2_XS: the low nine bits of a 16-bit word, the block's four read as one to stay in a register; IQ2_XXS: a byte.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def sb_grid_entry(q : uint8 const?; jj, l, stride : int; fmt : auto(F)) : int {
    unsafe {
        if (fmt == KqFmt.iq2s) {
            let low = int((vload(sb_at(q, 4 * jj, stride), type<uint>) >> uint(8 * l)) & 255u)
            return low | ((int(sb_at(q, 64 + jj, stride)[0]) << (8 - 2 * l)) & 0x300)
        } elif (fmt == KqFmt.iq2xs) {
            return int((sb_word64(q, 8 * jj, stride) >> uint64(16 * l)) & 511ul)
        }
        return int(sb_at(q, 8 * jj + l, stride)[0])
    }
}

//! grid entry `l` of block `jj` as two words
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def sb_grid_pair(q : uint8 const?; grid : uint const?; jj, l, stride : int; fmt : auto(F)) : uint2 {
    unsafe {
        let at = sb_grid_entry(q, jj, l, stride, fmt)
        return uint2(grid[2 * at], grid[2 * at + 1])
    }
}

//! sixteen magnitudes of grid block `jj` from its weight `at`, 0 or 16
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_grid_half(q : uint8 const?; grid : uint const?; jj, stride : int; at : int64; fmt : auto(F)) : uint4 {
    let h = int(at) / 16
    if (fmt == KqFmt.iq3s || fmt == KqFmt.iq3xxs) {
        return uint4(sb_grid_word(q, grid, jj, 4 * h, stride, fmt), sb_grid_word(q, grid, jj, 4 * h + 1, stride, fmt),
            sb_grid_word(q, grid, jj, 4 * h + 2, stride, fmt), sb_grid_word(q, grid, jj, 4 * h + 3, stride, fmt))
    }
    let a = sb_grid_pair(q, grid, jj, 2 * h, stride, fmt)
    let b = sb_grid_pair(q, grid, jj, 2 * h + 1, stride, fmt)
    return uint4(a.x, a.y, b.x, b.y)
}

//! the tables a grid format's blocks read: the format's grid and the sign bytes of the 7-bit sign codes
struct SbTables {
    grid : uint const?
    signs : uint8 const?
    picks : uint8 const?    //! `SB_LANE_WORD_PICKS`, for a format whose sub-scales are lanes of a vector
}

//! where a 256-bit vector of 16-bit lanes reads a block's two sub-scales off sixteen bytes repeated in both halves:
//! 32 bytes a block of a half superblock, the low half taking lane 2 b and the high 2 b + 1. A table, not a constant:
//! off a constant the compiler makes the pick three shuffles, one across the halves, where this is one.
let shared SB_LANE_WORD_PICKS <- [for (i in range(128)); uint8(2 * (2 * (i / 32) + (i % 32) / 16) + i % 2)]

//! the tables `fmt` reads, taken once a kernel call: a shared global's address costs a lookup
[unsafe_deref, hint(alwaysinline, unsafe_range_check), arch(at = "../ARCHITECTURE_CPU_KERNELS_TEMPLATES.md#template-shared-tables")]
def sb_tables(fmt : auto(F)) : SbTables {
    var tables : SbTables
    unsafe {
        if (fmt == KqFmt.iq3s) {
            tables.grid = addr(IQ3S_GRID[0])
        } elif (fmt == KqFmt.iq3xxs) {
            tables.grid = addr(IQ3XXS_GRID[0])
        } elif (fmt == KqFmt.iq2s) {
            tables.grid = addr(IQ2S_GRID[0])
        } elif (fmt == KqFmt.iq2xs) {
            tables.grid = addr(IQ2XS_GRID[0])
        } elif (fmt == KqFmt.iq2xxs) {
            tables.grid = addr(IQ2XXS_GRID[0])
        } elif (sb_iq1_fmt(fmt)) {
            tables.grid = addr(IQ1_EIGHTHS_GRID[0])
        }
        if (fmt == KqFmt.iq3xxs || fmt == KqFmt.iq2xs || fmt == KqFmt.iq2xxs) {
            tables.signs = addr(KSIGNS_IQ2XS[0])
        }
        if (sb_iq1_fmt(fmt) || fmt == KqFmt.iq2s) {
            tables.picks = addr(SB_LANE_WORD_PICKS[0])
        }
    }
    return tables
}

//! grid block `jj` of superblock `q` from byte `at` (four-byte columns `stride` apart) as signed weights: grid
//! magnitudes negated where the sign bit is set. `signs_by_code` reads each eight weights' sign byte off its 7-bit code
//! into their lanes, for a 128-bit block of a code-keeping format; without it the four sign bytes are one word shuffled.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def sb_grid_weights(q : uint8 const?; tables : SbTables; jj, stride : int; at : int64; fmt : auto(F); _b : type<auto(VB)>; signs_by_code : bool) : VB {
    unsafe {
        static_if (typeinfo sizeof(type<VB>) == 16) {
            let mag = reinterpret<byte16>(sb_grid_half(q, tables.grid, jj, stride, at, fmt))
            var neg : byte16
            if (!signs_by_code) {
                neg = byte16(rm_bit_mask(sb_grid_signs(q, tables.signs, jj, stride, fmt), rm_bit_picks(int(at) / 16)))
            } else {
                let a = int(tables.signs[sb_sign_code(q, jj, int(at) / 8, stride, fmt)])
                let b = int(tables.signs[sb_sign_code(q, jj, int(at) / 8 + 1, stride, fmt)])
                let bit = ubyte16(1, 2, 4, 8, 16, 32, 64, 128, 1, 2, 4, 8, 16, 32, 64, 128)
                neg = byte16(cmp_eq(ubyte16(a, a, a, a, a, a, a, a, b, b, b, b, b, b, b, b) & bit, bit))
            }
            return (mag ^ neg) - neg
        } else {
            let signs = sb_grid_signs(q, tables.signs, jj, stride, fmt)
            let mag = reinterpret<byte32>(vuint8(sb_grid_half(q, tables.grid, jj, stride, 0l, fmt), sb_grid_half(q, tables.grid, jj, stride, 16l, fmt)))
            let neg = byte32(rm_bit_mask(byte32(signs, signs), ubyte32(rm_bit_picks(0), rm_bit_picks(1))))
            return (mag ^ neg) - neg
        }
    }
}

//! sixteen source bytes of TQ1_0 block `jj`, half `h`: blocks 0..4 read the superblock's first 32 bytes, five trits a
//! byte and trit `jj` this block's; blocks 5..7 the next sixteen, a trit a half; and the last half the four bytes
//! after those, four trits a byte, a trit a dword
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_tq1_bytes(q : auto(QT) const?; jj, h : int) : ubyte16 {
    unsafe {
        if (jj < 5) {
            return vload(q + int64(16 * h), type<ubyte16>)
        } elif (jj == 7 && h == 1) {
            return reinterpret<ubyte16>(uint4(vload(q + int64(TQ1_QH_BYTE), type<uint>)))
        }
        return vload(q + 32l, type<ubyte16>)
    }
}

//! the power of three that brings those bytes' trit to the top
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_tq1_powers(jj, h : auto(HT)) : ubyte16 {
    if (jj < 5) {
        return ubyte16(tq1_pow3(jj))
    } elif (jj == 7 && h == 1) {
        return ubyte16(1, 1, 1, 1, 3, 3, 3, 3, 9, 9, 9, 9, 27, 27, 27, 27)
    }
    return ubyte16(tq1_pow3(2 * (jj - 5) + h))
}

//! a trit a byte, 0..2: the byte times its power of three wraps to eight bits, and three times that over 256 is the
//! trit - at 128 bits the high bytes of the product widened and tripled, wider two rounding averages of the
//! product less one
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_trits(bytes, powers : auto(VU)) : VU {
    static_if (typeinfo sizeof(type<VU>) == 16) {
        let tripled = ushort16(bytes * powers) * ushort16(3)
        unsafe {
            return reinterpret<ubyte16>(unzip_odd(reinterpret<byte16>(tripled.lo), reinterpret<byte16>(tripled.hi)))
        }
    } else {
        let scaled = sub_sat(bytes * powers, VU(1))
        return avg(scaled, avg(scaled, VU(0))) >> 6
    }
}

//! the table index of each of sixteen octets of a 1-bit superblock's half `h`: the octet's byte under its block's bits.
//! IQ1_S: three bits an octet off the block's word, the table's delta-free half, the block's delta added after - folded
//! in, the lookups would span both halves, twice the table in cache. IQ1_M: a nibble an octet, its top bit the delta.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def sb_iq1_indices(q : uint8 const?; h : int; fmt : auto(F)) : ushort16 {
    unsafe {
        let low = ushort16(vload(q + int64(16 * h), type<ubyte16>))
        let high = q + IQ1_QS_BYTES + int64(8 * h)
        if (fmt == KqFmt.iq1s) {
            let words = reinterpret<byte32>(vuint8(uint4(vload(high, type<uint>)), uint4(vload(high + 4l, type<uint>))))
            let each = ubyte16(0, 1, 0, 1, 0, 1, 0, 1, 2, 3, 2, 3, 2, 3, 2, 3)
            let fields = ushort8(512, 64, 8, 1, 512, 64, 8, 1)
            let bits = ((reinterpret<ushort16>(shuffle(words, ubyte32(each, each))) * ushort16(fields, fields)) >> 9) & ushort16(7)
            return low | (bits << 8) | ushort16(0x800)
        }
        let bytes = reinterpret<byte32>(vuint8(uint4(vload(high, type<uint>), 0u, 0u, 0u), uint4(vload(high + 4l, type<uint>), 0u, 0u, 0u)))
        let each = ubyte16(0, 4, 0, 4, 1, 4, 1, 4, 2, 4, 2, 4, 3, 4, 3, 4)
        let pairs = reinterpret<vuint8>(shuffle(bytes, ubyte32(each, each)))
        let nibbles = reinterpret<ushort16>((pairs & vuint8(0x0000000Fu)) | ((pairs >> 4) & vuint8(0x000F0000u)))
        return low | (nibbles << 8)
    }
}

//! the eight sub-scales, 2 s + 1, of half `h` of a 1-bit superblock's sixteen sixteens, a 16-bit lane each. IQ1_S
//! keeps three bits a block atop the block's word, both its sixteens'; IQ1_M three bits a sixteen, four a scale word.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def sb_iq1_strip_scales(q, s : uint8 const?; h : int; fmt : auto(F)) : ushort8 {
    unsafe {
        if (fmt == KqFmt.iq1s) {
            let high = q + IQ1_QS_BYTES + int64(8 * h)
            let words = reinterpret<byte16>(uint4(vload(high, type<uint>), vload(high + 4l, type<uint>), 0u, 0u))
            let each = reinterpret<ushort8>(shuffle(words, ubyte16(0, 1, 0, 1, 2, 3, 2, 3, 4, 5, 4, 5, 6, 7, 6, 7)))
            return (((each >> 12) & ushort8(7)) << 1) | ushort8(1)
        }
        let words = reinterpret<byte16>(uint4(vload(s + int64(4 * h), type<uint>)))
        let each = reinterpret<ushort8>(shuffle(words, ubyte16(0, 1, 0, 1, 0, 1, 0, 1, 2, 3, 2, 3, 2, 3, 2, 3)))
        return ((((each * ushort8(512, 64, 8, 1, 512, 64, 8, 1)) >> 9) & ushort8(7)) << 1) | ushort8(1)
    }
}

//! where a 16-bit lane of sixteen bytes reads 16-bit lane `w`
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_lane_word_picks(w : auto(HT)) : ubyte16 {
    let a = 2 * w
    return ubyte16(a, a + 1, a, a + 1, a, a + 1, a, a + 1, a, a + 1, a, a + 1, a, a + 1, a, a + 1)
}

//! where a 32-bit lane of sixteen bytes reads 16-bit lane `w` widened by its high byte: a sub-scale fits a byte,
//! so that byte is its sign
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_lane_dword_picks(w : auto(HT)) : ubyte16 {
    let a = 2 * w
    return ubyte16(a, a + 1, a + 1, a + 1, a, a + 1, a + 1, a + 1, a, a + 1, a + 1, a + 1, a, a + 1, a + 1, a + 1)
}

//! the 256-bit dot of a block under its two sixteens' sub-scales, 16-bit lanes `at` and `at + 1` of `scales` -
//! eight sub-scales in each 128-bit lane - picked by one byte shuffle, the byte-pair form's by the mask at `picks`
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_lane_scaled_dot(w, x : byte32; scales : byte32; picks : uint8 const?; at : auto(HT); signed_w, maddubs_form : bool) : vint8 {
    unsafe {
        if (maddubs_form) {
            var uw = ubyte32(w)
            var sx = x
            if (signed_w) {
                sx = sign_apply(x, w)
                uw = ubyte32(abs(w))
            }
            return idot2(maddubs(uw, sx), reinterpret<short16>(shuffle(scales, vload(picks + int64(16 * at), type<ubyte32>))))
        }
        let sc = reinterpret<vint8>(shuffle(scales, ubyte32(sb_lane_dword_picks(at), sb_lane_dword_picks(at + 1))))
        return rm_dot(vint8(0), w, x, type<ubyte32>, signed_w, false) * sc
    }
}

//! the grid index of each of sixteen entries of half `h` of an IQ2_S superblock, four a block: an entry's byte under
//! its two bits of the block's high byte. All sixteen are worked as one vector here, a superblock's in two steps:
//! left to the compiler, each block's four are a vector of their own, widened, shifted and narrowed a block.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_iq2s_indices(q : uint8 const?; h : auto(HT)) : ushort16 {
    unsafe {
        let low = ushort16(vload(q + int64(16 * h), type<ubyte16>))
        let bytes = reinterpret<byte16>(uint4(vload(q + int64(64 + 4 * h), type<uint>), 0u, 0u, 0u))
        let first = ubyte16(0, 4, 0, 4, 0, 4, 0, 4, 1, 4, 1, 4, 1, 4, 1, 4)
        let second = ubyte16(2, 4, 2, 4, 2, 4, 2, 4, 3, 4, 3, 4, 3, 4, 3, 4)
        let highs = reinterpret<ushort16>(shuffle(byte32(bytes, bytes), ubyte32(first, second)))
        let fields = ushort8(256, 64, 16, 4, 256, 64, 16, 4)
        return low | ((highs * ushort16(fields, fields)) & ushort16(0x300))
    }
}

//! the table index of entry `l` of block `jj` of the superblock at `q`, through general registers: what
//! `sb_iq1_indices` and `sb_iq2s_indices` work as vectors. The 128-bit kernel's: there a lane taken out of a
//! vector costs more than the index does.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_table_entry(q : uint8 const?; jj, l : int; fmt : auto(F)) : int {
    unsafe {
        let low = int(q[4 * jj + l])
        if (fmt == KqFmt.iq2s) return low | ((int(q[64 + jj]) << (8 - 2 * l)) & 0x300)
        let high = int(vload(q + IQ1_QS_BYTES + int64(2 * jj), type<uint16>))
        if (fmt == KqFmt.iq1s) return low | (((high >> (3 * l)) & 7) << 8) | 0x800
        return low | (((high >> (4 * l)) & 15) << 8)
    }
}

//! sixteen weights of block `jj` of the superblock at `q` from entry `l`, two table entries joined: the 128-bit
//! kernel's, an entry one eight-byte load into its half of the vector
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_entry_pair(q : uint8 const?; grid : auto(GT) const?; jj, l : int; fmt : auto(F)) : byte16 {
    unsafe {
        let wide = reinterpret<uint64 const?>(grid)
        return reinterpret<byte16>(urange64(wide[sb_table_entry(q, jj, l, fmt)], wide[sb_table_entry(q, jj, l + 1, fmt)]))
    }
}

//! the eight weights of entry `l` of block `jj`, as two words off the shared table `grid`: the entry's index is a
//! lane of `octets`, sixteen a half superblock
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_iq1_octet(grid : auto(GT) const?; octets : ushort16[2]; jj, l : int) : uint2 {
    unsafe {
        let at = int(octets[jj / 4][4 * (jj % 4) + l])
        return uint2(grid[2 * at], grid[2 * at + 1])
    }
}

//! IQ2_S's block `jj` of superblock `q` from weight `at` as signed weights: the magnitudes off the grid at the
//! indices `octets`, negated where the block's sign bit is set
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_indexed_weights(q : uint8 const?; tables : SbTables; octets : ushort16[2]; jj : int; at : int64; fmt : auto(F); _b : type<auto(VB)>) : VB {
    unsafe {
        let signs = sb_grid_signs(q, tables.signs, jj, 4, fmt)
        static_if (typeinfo sizeof(type<VB>) == 16) {
            let mag = sb_entry_pair(q, tables.grid, jj, int(at) / 8, fmt)
            let neg = byte16(rm_bit_mask(signs, rm_bit_picks(int(at) / 16)))
            return (mag ^ neg) - neg
        } else {
            let a = sb_iq1_octet(tables.grid, octets, jj, 0)
            let b = sb_iq1_octet(tables.grid, octets, jj, 1)
            let c = sb_iq1_octet(tables.grid, octets, jj, 2)
            let e = sb_iq1_octet(tables.grid, octets, jj, 3)
            let mag = reinterpret<byte32>(vuint8(uint4(a.x, a.y, b.x, b.y), uint4(c.x, c.y, e.x, e.y)))
            let neg = byte32(rm_bit_mask(byte32(signs, signs), ubyte32(rm_bit_picks(0), rm_bit_picks(1))))
            return (mag ^ neg) - neg
        }
    }
}

//! 1-bit block `jj` from byte `at` as unsigned weights in eighths, 8 x code + 1 + delta. IQ1_M's delta is the table's;
//! IQ1_S's the block's, 2 where its word's top bit is clear, one byte from a general register: off a vector it costs a
//! shuffle a block. `by_entry` takes the 256-bit indices in general registers: on the byte-pair perm's targets a lane out of a vector costs more.
[unsafe_deref, hint(alwaysinline, unsafe_range_check), arch(at = "../ARCHITECTURE_ENGINE_FORMATS_IQ1.md#iq1-delta-fold")]
def sb_iq1_weights(q : uint8 const?; grid : uint const?; octets : ushort16[2]; jj : int; at : int64; fmt : auto(F); _b : type<auto(VB)>; by_entry : bool) : VB {
    unsafe {
        var plus = 0
        if (fmt == KqFmt.iq1s) {
            plus = ((int(vload(q + IQ1_QS_BYTES + int64(2 * jj), type<uint16>)) ^ 0x8000) >> 14) & 2
        }
        static_if (typeinfo sizeof(type<VB>) == 16) {
            return sb_entry_pair(q, grid, jj, int(at) / 8, fmt) | byte16(plus)
        } else {
            if (by_entry) {
                return byte32(sb_entry_pair(q, grid, jj, 0, fmt), sb_entry_pair(q, grid, jj, 2, fmt)) | byte32(plus)
            }
            let a = sb_iq1_octet(grid, octets, jj, 0)
            let b = sb_iq1_octet(grid, octets, jj, 1)
            let c = sb_iq1_octet(grid, octets, jj, 2)
            let e = sb_iq1_octet(grid, octets, jj, 3)
            return reinterpret<byte32>(vuint8(uint4(a.x, a.y, b.x, b.y), uint4(c.x, c.y, e.x, e.y))) | byte32(plus)
        }
    }
}

//! block `jj` of superblock `q` from byte `at` of its 16 or 32 (`VB` a half or a whole block) as the dot's weights: low
//! nibbles weights 0..15, high 16..31 (NVFP4's low 0..7 and 16..23, high 8..15 and 24..31), through the table where one
//! exists; a 2-bit field one of four in a byte of 32; Q6_K's, Q3_K's and Q5_K's high bits deposited from their planes.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_weights(q : uint8 const?; tables : SbTables; octets : ushort16[2]; jj : int; at : int64; fmt : auto(F); _b : type<auto(VB)>; _u : type<auto(VU)>; by_entry, signs_by_code : bool) : VB {
    unsafe {
        if (fmt == KqFmt.iq2s) {
            return sb_indexed_weights(q, tables, octets, jj, at, fmt, type<VB>)
        } elif (sb_grid_fmt(fmt)) {
            return sb_grid_weights(q, tables, jj, 4, at, fmt, type<VB>, signs_by_code)
        } elif (sb_iq1_fmt(fmt)) {
            return sb_iq1_weights(q, tables.grid, octets, jj, at, fmt, type<VB>, by_entry)
        } elif (fmt == KqFmt.tq1) {
            static_if (typeinfo sizeof(type<VB>) == 16) {
                return byte16(sb_trits(sb_tq1_bytes(q, jj, int(at) / 16), sb_tq1_powers(jj, int(at) / 16)))
            } else {
                return byte32(sb_trits(ubyte32(sb_tq1_bytes(q, jj, 0), sb_tq1_bytes(q, jj, 1)), ubyte32(sb_tq1_powers(jj, 0), sb_tq1_powers(jj, 1))))
            }
        }
        let field = int64((jj / 4) * 32) + at
        let shift = 2 * (jj % 4)
        if (fmt == KqFmt.k2 || fmt == KqFmt.tq2) {
            return VB((vload(q + field, type<VU>) >> shift) & VU(3))
        } elif (fmt == KqFmt.k3) {
            let low = (vload(q + field, type<VU>) >> shift) & VU(3)
            return VB(low | (((vload(q + 64l + at, type<VU>) >> jj) & VU(1)) << 2))
        }
        var nib : VU
        let nv = vload(q + int64(16 * jj), type<ubyte16>)
        if (fmt == KqFmt.nv4) {
            let low = reinterpret<uint4>(nv & ubyte16(15))
            let high = reinterpret<uint4>(nv >> 4)
            static_if (typeinfo sizeof(type<VB>) == 16) {
                nib = reinterpret<ubyte16>(at == 0l ? uint4(low.x, low.y, high.x, high.y) : uint4(low.z, low.w, high.z, high.w))
            } else {
                nib = reinterpret<ubyte32>(vuint8(uint4(low.x, low.y, high.x, high.y), uint4(low.z, low.w, high.z, high.w)))
            }
        } else {
            static_if (typeinfo sizeof(type<VB>) == 16) {
                nib = at == 0l ? (nv & ubyte16(15)) : (nv >> 4)
            } else {
                nib = ubyte32(nv & ubyte16(15), nv >> 4)
            }
        }
        if (fmt == KqFmt.k6) {
            return VB(nib | (((vload(q + 128l + field, type<VU>) >> shift) & VU(3)) << 4))
        } elif (fmt == KqFmt.k5) {
            return VB(nib | sb_k5_fifth_bits(vload(q + K4_QSB + int64(4 * jj), type<uint>), at, type<VU>))
        } elif (fmt == KqFmt.k4) {
            return VB(nib)
        }
        return shuffle(rm_lanes16(rm_levels16(fmt), type<VB>), nib)
    }
}

//! the dot of a vector of weights and activations under an integer sub-scale a sixteen: `s0` and `s1` the first
//! block's, `s2` and `s3` the second's where the vector holds two. The byte-pair form scales its 16-bit pair sums in
//! the word-pair multiply-add; the others scale the dot's lanes.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_scaled_dot(w, x : auto(VB); s0, s1, s2, s3 : int; signed_w : bool; _u : type<auto(VU)>; _i : type<auto(VI)>; maddubs_form : bool) : VI {
    static_if (typeinfo sizeof(type<VB>) == 32) {
        if (maddubs_form) {
            var uw = VU(w)
            var sx = x
            if (signed_w) {
                sx = sign_apply(x, w)
                uw = VU(abs(w))
            }
            return idot2(maddubs(uw, sx), short16(short8(s0), short8(s1)))
        }
        return rm_dot(VI(0), w, x, type<VU>, signed_w, false) * vint8(int4(s0), int4(s1))
    } static_elif (typeinfo sizeof(type<VB>) == 64) {
        return rm_dot(VI(0), w, x, type<VU>, signed_w, false) * vint16(vint8(int4(s0), int4(s1)), vint8(int4(s2), int4(s3)))
    } else {
        return rm_dot(VI(0), w, x, type<VU>, signed_w, false) * int4(s0)
    }
}

//! the two sub-scales and two minimums of block `jj` of scale row `s`, a pair a sixteen; a format with one scale a
//! block gives it to both sixteens. IQ3_S, its served form, IQ3_XXS, IQ2_XXS and the 1-bit formats keep a field `s`
//! for 2 s + 1, IQ4_XS one 32 above its scale; TQ2_0 and TQ1_0 take the one constant pair.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_sub_scales(q, s : uint8 const?; jj : int; fmt : auto(F)) : int4 {
    unsafe {
        if (fmt == KqFmt.iq1s) {
            let scale = 2 * ((int(vload(q + IQ1_QS_BYTES + int64(2 * jj), type<uint16>)) >> 12) & 7) + 1
            return int4(scale, scale, 0, 0)
        } elif (fmt == KqFmt.iq1m) {
            let word = int(vload(s + int64(2 * (jj / 2)), type<uint16>))
            return int4(2 * ((word >> (3 * ((2 * jj) % 4))) & 7) + 1, 2 * ((word >> (3 * ((2 * jj + 1) % 4))) & 7) + 1, 0, 0)
        }
        if (fmt == KqFmt.k6 || fmt == KqFmt.k3) {
            return int4(int(int8(s[2 * jj])), int(int8(s[2 * jj + 1])), 0, 0)
        } elif (fmt == KqFmt.k2) {
            let p0 = int(s[4 + 2 * jj])
            let p1 = int(s[4 + 2 * jj + 1])
            return int4(p0 & 15, p1 & 15, p0 >> 4, p1 >> 4)
        } elif (fmt == KqFmt.k4 || fmt == KqFmt.k5) {
            return int4(int(s[4 + jj]), int(s[4 + jj]), int(s[12 + jj]), int(s[12 + jj]))
        } elif (fmt == KqFmt.iq4xs) {
            let low = (vload(s + 4l, type<uint>) >> uint(4 * jj)) & 15u
            let high = (vload(s, type<uint>) >> uint(16 + 2 * jj)) & 3u
            let scale = int(low | (high << 4u)) - 32
            return int4(scale, scale, 0, 0)
        } elif (fmt == KqFmt.iq3s4 || fmt == KqFmt.iq3s || fmt == KqFmt.iq3xxs || fmt == KqFmt.iq2xxs) {
            let scale = int((vload(s + 4l, type<uint>) >> uint(4 * jj)) & 15u) * 2 + 1
            return int4(scale, scale, 0, 0)
        } elif (fmt == KqFmt.iq2s || fmt == KqFmt.iq2xs) {
            return int4(int(s[4 + 2 * jj]), int(s[4 + 2 * jj + 1]), 0, 0)
        }
        return int4(TQ2_K2_PAIR & 15, TQ2_K2_PAIR & 15, TQ2_K2_PAIR >> 4, TQ2_K2_PAIR >> 4)
    }
}

//! IQ4_XS's eight block sub-scales of scale row `s`, a 32-bit lane each, for the 128-bit tile: off scalar six-bit fields
//! the compiler defers every block's scale multiply past all four tokens' dots and spills the sums. One token's kernel
//! keeps the scalars (`sb_sub_scales`): it has the registers, and the fields cost less there.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_block_scales(s : uint8 const?; fmt : auto(F)) : vint8 {
    unsafe {
        let bytes = reinterpret<byte16>(uint4(vload(s + 4l, type<uint>), 0u, 0u, 0u))
        let each = reinterpret<ushort8>(shuffle(bytes, ubyte16(0, 4, 0, 4, 1, 4, 1, 4, 2, 4, 2, 4, 3, 4, 3, 4)))
        let low = (each * ushort8(4096, 256, 4096, 256, 4096, 256, 4096, 256)) >> 12
        if (fmt == KqFmt.iq4xs) {
            let word = reinterpret<byte16>(uint4(vload(s, type<uint>), 0u, 0u, 0u))
            let own = reinterpret<ushort8>(shuffle(word, ubyte16(2, 3, 2, 3, 2, 3, 2, 3, 2, 3, 2, 3, 2, 3, 2, 3)))
            let high = (own * ushort8(16384, 4096, 1024, 256, 64, 16, 4, 1)) >> 14
            return vint8(low | (high << 4)) - vint8(32)
        }
        return vint8(0)
    }
}

//! four bytes of `bytes`, `step` apart from byte `from`, each widened to a 32-bit lane by a shuffle off the zero byte at
//! `zero`: the 128-bit kernel's sub-scales. Widened as a conversion, the compiler splats and widens a scale every sixteen.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_dword_quad(bytes : byte16; from, step, zero : auto(HT)) : int4 {
    let b = from + step
    let c = from + 2 * step
    let d = from + 3 * step
    return unsafe(reinterpret<int4>(shuffle(bytes, ubyte16(from, zero, zero, zero, b, zero, zero, zero, c, zero, zero, zero, d, zero, zero, zero))))
}

//! the scale of a superblock whose dots sum as integers: an f16, at the head of the scale row or after Q6_K's and
//! Q3_K's sixteen sub-scales. A 1-bit format's is an eighth of its f16, which IQ1_M keeps a nibble atop each of its
//! four scale words.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_scale(s : uint8 const?; fmt : auto(F)) : float {
    unsafe {
        if (fmt == KqFmt.k6 || fmt == KqFmt.k3) {
            return sb_f16(s, 16l)
        } elif (fmt == KqFmt.iq1s) {
            return sb_f16(s, 0l) * IQ1_DELTA
        } elif (fmt == KqFmt.iq1m) {
            let tops = vload(s, type<uint64>) & 0xF000F000F000F000ul
            let bits = uint((tops >> 12ul) | (tops >> 24ul) | (tops >> 36ul) | (tops >> 48ul)) & 0xFFFFu
            return f16_to_f32(bits) * IQ1_DELTA
        }
        return sb_f16(s, 0l)
    }
}

//! `v` with `x` taken off its first lane
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_less_first(v : auto(VF); x : float) : VF {
    var first : VF
    first[0] = x
    return v - first
}

//! where a 16-bit lane of sixteen bytes reads byte `j` under a zero byte, at byte 8
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_word_picks(j : auto(HT)) : ubyte16 => ubyte16(j, 8, j, 8, j, 8, j, 8, j, 8, j, 8, j, 8, j, 8)

//! where a 32-bit lane of sixteen bytes reads byte `j` under three zero bytes
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private sb_dword_picks(j : auto(HT)) : ubyte16 => ubyte16(j, 8, 8, 8, j, 8, 8, 8, j, 8, 8, 8, j, 8, 8, 8)

//! a Q4_K or Q5_K superblock on the 256-bit vector, two blocks a step: the pair's low sixteens in one vector and high in
//! another off one 32-byte nibble load; the minimums against each block's two sixteens' sums, a minimum over two
//! neighbour lanes and half a superblock's sums a vector, so no load is wider than the kernel's 256 bits
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = q, noalias = s, noalias = xq, noalias = xsp, noalias = xbsp)]
def private sb_pair_fold(var f : vfloat8[]; set : int; q, s : uint8 const?; xq : int8 const?; xsp : float const?; xbsp : int const?;
                         n, nb, sb : int64; nt : int; fmt : auto(F); maddubs_form : bool) {
    unsafe {
        var dot_sum : vint8[4]
        let scale_bytes = reinterpret<byte16>(uint4(vload(s + 4l, type<uint>), vload(s + 8l, type<uint>), 0u, 0u))
        let scales = byte32(scale_bytes, scale_bytes)
        for [unroll_full] (jh in range(4)) {
            let jp = 2 * jh
            let v = vload(q + int64(16 * jp), type<ubyte32>)
            var lo = v & ubyte32(15)
            var hi = v >> 4
            if (fmt == KqFmt.k5) {
                let both = vload(q + K4_QSB + int64(4 * jp), type<uint64>)
                let words = vuint8(reinterpret<uint4>(urange64(both, both)), reinterpret<uint4>(urange64(both, both)))
                let first = ubyte16(0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3)
                let second = ubyte16(4, 4, 4, 4, 5, 5, 5, 5, 6, 6, 6, 6, 7, 7, 7, 7)
                let bytes = ubyte32(shuffle(reinterpret<byte32>(words), ubyte32(first, second)))
                let low = ubyte16(1, 2, 4, 8, 1, 2, 4, 8, 1, 2, 4, 8, 1, 2, 4, 8)
                let high = ubyte16(16, 32, 64, 128, 16, 32, 64, 128, 16, 32, 64, 128, 16, 32, 64, 128)
                lo |= select(cmp_eq(bytes & ubyte32(low, low), ubyte32(low, low)), ubyte32(16), ubyte32(0))
                hi |= select(cmp_eq(bytes & ubyte32(high, high), ubyte32(high, high)), ubyte32(16), ubyte32(0))
            }
            for (t in range(nt)) {
                let x = xq + int64(t) * n + sb * 256l + int64(32 * jp)
                let xlo = byte32(vload(x, type<byte16>), vload(x + 32l, type<byte16>))
                let xhi = byte32(vload(x + 16l, type<byte16>), vload(x + 48l, type<byte16>))
                if (maddubs_form) {
                    let sc = reinterpret<short16>(shuffle(scales, ubyte32(sb_word_picks(jp), sb_word_picks(jp + 1))))
                    dot_sum[t] += idot2(maddubs(lo, xlo) + maddubs(hi, xhi), sc)
                } else {
                    let sc = reinterpret<vint8>(shuffle(scales, ubyte32(sb_dword_picks(jp), sb_dword_picks(jp + 1))))
                    dot_sum[t] += idot4(idot4(vint8(0), lo, xlo), hi, xhi) * sc
                }
            }
        }
        let d = sb_f16(s, 0l)
        let dmin = sb_f16(s, 2l)
        let mins = reinterpret<vint8>(vuint8(vload(s + 12l, type<ubyte8>)))
        let mins_first = mins.s00112233
        let mins_second = mins.s44556677
        for (t in range(nt)) {
            let xs = xsp[int64(t) * nb + sb]
            let xb = xbsp + int64(t) * (n / 16l) + sb * 16l
            let by_min = vload(xb, type<vint8>) * mins_first + vload(xb + 8l, type<vint8>) * mins_second
            f[set + t] = mad(vfloat8(dot_sum[t]), vfloat8(d * xs), f[set + t])
            f[set + t] = mad(vfloat8(by_min), vfloat8(0.0 - dmin * xs), f[set + t])
        }
    }
}

//! superblock `sb` of a row (quants at `q`, its scale row at `s`) against `nt` activation rows, folded into
//! accumulator set `set`; `xbsp` is the activations' sums a sixteen, which carry the code offset and minimum terms.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = q, noalias = s, noalias = xq, noalias = xsp, noalias = xbsp), arch(at = "../ARCHITECTURE_CPU_KERNELS_TEMPLATES.md#sb-sub-scale-forms")]
def private sb_fold(var f : auto(VF)[]; set : int; q, s : uint8 const?; tables : SbTables; xq : int8 const?; xsp : float const?; xbsp : int const?;
                    n, nb, sb : int64; nt : int; fmt : auto(F);
                    _b : type<auto(VB)>; _u : type<auto(VU)>; _i : type<auto(VI)>; maddubs_form : bool) {
    let width = typeinfo sizeof(type<VB>)
    let bpv = width == 64 ? 2 : 1
    let block_scaled = sb_block_scaled(fmt)
    let strip_scaled = fmt == KqFmt.nv4
    let signed_w = sb_table_fmt(fmt) || sb_grid_fmt(fmt)
    let min_term = sb_min_term(fmt)
    let offset = sb_code_offset(fmt)
    let one_scale = (fmt == KqFmt.iq1s || fmt == KqFmt.iq4xs || fmt == KqFmt.iq3s4 || fmt == KqFmt.iq3s || fmt == KqFmt.iq3xxs
        || fmt == KqFmt.iq2xxs || fmt == KqFmt.k4 || fmt == KqFmt.k5)
    static_if (typeinfo sizeof(type<VB>) == 32) {
        if (fmt == KqFmt.k4 || fmt == KqFmt.k5) {
            sb_pair_fold(f, set, q, s, xq, xsp, xbsp, n, nb, sb, nt, fmt, maddubs_form)
            return
        }
    }
    unsafe {
        var dot_sum : VI[4]
        var min_sum, offset_sum : int[4]
        var strip_scales : vfloat16[4]
        var strip_halves : vfloat8[8]
        var octets : ushort16[2]
        var lane_scales : ushort8[2]
        var lane_scale_bytes : byte32[2]
        if (fmt == KqFmt.iq2s) {
            octets[0] = sb_iq2s_indices(q, 0)
            octets[1] = sb_iq2s_indices(q, 1)
        } elif (sb_iq1_fmt(fmt)) {
            octets[0] = sb_iq1_indices(q, 0, fmt)
            octets[1] = sb_iq1_indices(q, 1, fmt)
        }
        var block_ints : vint8
        var quads : int4[4]
        let narrow = typeinfo sizeof(type<VB>) == 16
        let lanes_tile = fmt == KqFmt.iq4xs && nt != 1 && narrow
        if (lanes_tile) {
            block_ints = sb_block_scales(s, fmt)
        }
        let by_entry = maddubs_form || (fmt == KqFmt.iq1s && typeinfo sizeof(type<VB>) == 32)
        let signs_by_code = narrow && (fmt == KqFmt.iq3xxs || (fmt == KqFmt.iq2xxs && nt != 1))
        let byte_scaled = fmt == KqFmt.iq2s
        let lane_scaled = fmt == KqFmt.iq1m || byte_scaled || (fmt == KqFmt.iq1s && typeinfo sizeof(type<VB>) != 32)
        if (byte_scaled) {
            let all = ushort16(vload(s + 4l, type<ubyte16>))
            lane_scales[0] = all.lo
            lane_scales[1] = all.hi
            for (h in range(2)) {
                lane_scale_bytes[h] = byte32(reinterpret<byte16>(lane_scales[h]), reinterpret<byte16>(lane_scales[h]))
            }
        } elif (lane_scaled) {
            for (h in range(2)) {
                lane_scales[h] = sb_iq1_strip_scales(q, s, h, fmt)
                lane_scale_bytes[h] = byte32(reinterpret<byte16>(lane_scales[h]), reinterpret<byte16>(lane_scales[h]))
            }
        }
        if (lane_scaled && narrow) {
            for [unroll_full] (h in range(2)) {
                if (byte_scaled) {
                    let bytes = reinterpret<byte16>(uint4(vload(s + int64(4 + 8 * h), type<uint>), vload(s + int64(8 + 8 * h), type<uint>), 0u, 0u))
                    quads[2 * h] = sb_dword_quad(bytes, 0, 1, 8)
                    quads[2 * h + 1] = sb_dword_quad(bytes, 4, 1, 8)
                } else {
                    let bytes = reinterpret<byte16>(lane_scales[h])
                    quads[2 * h] = sb_dword_quad(bytes, 0, 2, 1)
                    quads[2 * h + 1] = sb_dword_quad(bytes, 8, 2, 1)
                }
            }
        }
        if (strip_scaled) {
            let site = reinterpret<float>(vload(s, type<uint>))
            static_if (typeinfo sizeof(type<VB>) == 64) {
                let halves = sb_ue4m3_halves(vint16(vload(q + NV4_QSB, type<ubyte16>)), type<vfloat16>)
                for (t in range(nt)) {
                    strip_scales[t] = halves * vfloat16(site * xsp[int64(t) * nb + sb])
                }
            } else {
                for [unroll_full] (h in range(2)) {
                    let halves = sb_ue4m3_halves(reinterpret<vint8>(vuint8(vload(q + NV4_QSB + int64(8 * h), type<ubyte8>))), type<vfloat8>)
                    for (t in range(nt)) {
                        strip_halves[2 * t + h] = halves * vfloat8(site * xsp[int64(t) * nb + sb])
                    }
                }
            }
        }
        for [unroll_full] (jv in range(8 / bpv)) {
            let j = jv * bpv
            static_if (typeinfo sizeof(type<VB>) == 16) {
                let w0 = sb_weights(q, tables, octets, j, 0l, fmt, type<VB>, type<VU>, by_entry, signs_by_code)
                let w1 = sb_weights(q, tables, octets, j, 16l, fmt, type<VB>, type<VU>, by_entry, signs_by_code)
                let sc = block_scaled || strip_scaled || lane_scaled || lanes_tile ? int4(0) : sb_sub_scales(q, s, j, fmt)
                for (t in range(nt)) {
                    let x = xq + int64(t) * n + sb * 256l + int64(32 * j)
                    let x0 = vload(x, type<byte16>)
                    let x1 = vload(x + 16l, type<byte16>)
                    if (block_scaled) {
                        let a = rm_dot(rm_dot(int4(0), w0, x0, type<VU>, true, false), w1, x1, type<VU>, true, false)
                        f[set + t] = mad(float4(a), float4(sb_f16(s, int64(2 * j)) * xsp[int64(t) * nb + sb]), f[set + t])
                    } elif (strip_scaled) {
                        f[set + t] = mad(float4(rm_dot(int4(0), w0, x0, type<VU>, true, false)), float4(strip_halves[2 * t + j / 4][(2 * j) % 8]), f[set + t])
                        f[set + t] = mad(float4(rm_dot(int4(0), w1, x1, type<VU>, true, false)), float4(strip_halves[2 * t + j / 4][(2 * j) % 8 + 1]), f[set + t])
                    } elif (one_scale) {
                        let both = rm_dot(rm_dot(int4(0), w0, x0, type<VU>, signed_w, false), w1, x1, type<VU>, signed_w, false)
                        if (lane_scaled) {
                            dot_sum[t] += both * int4(quads[j / 2][(2 * j) % 4])
                        } elif (lanes_tile) {
                            dot_sum[t] += both * int4(block_ints[j])
                        } else {
                            dot_sum[t] += both * int4(sc.x)
                        }
                    } elif (lane_scaled) {
                        dot_sum[t] += rm_dot(int4(0), w0, x0, type<VU>, signed_w, false) * int4(quads[j / 2][(2 * j) % 4])
                        dot_sum[t] += rm_dot(int4(0), w1, x1, type<VU>, signed_w, false) * int4(quads[j / 2][(2 * j) % 4 + 1])
                    } else {
                        dot_sum[t] += sb_scaled_dot(w0, x0, sc.x, 0, 0, 0, signed_w, type<VU>, type<VI>, false)
                        dot_sum[t] += sb_scaled_dot(w1, x1, sc.y, 0, 0, 0, signed_w, type<VU>, type<VI>, false)
                    }
                }
            } static_elif (typeinfo sizeof(type<VB>) == 32) {
                let w = sb_weights(q, tables, octets, j, 0l, fmt, type<VB>, type<VU>, by_entry, signs_by_code)
                let sc = block_scaled || strip_scaled || lane_scaled ? int4(0) : sb_sub_scales(q, s, j, fmt)
                for (t in range(nt)) {
                    let xv = vload(xq + int64(t) * n + sb * 256l + int64(32 * j), type<byte32>)
                    if (block_scaled) {
                        let a = rm_dot(vint8(0), w, xv, type<VU>, true, maddubs_form)
                        f[set + t] = mad(vfloat8(a), vfloat8(sb_f16(s, int64(2 * j)) * xsp[int64(t) * nb + sb]), f[set + t])
                    } elif (strip_scaled) {
                        let a = rm_dot(vint8(0), w, xv, type<VU>, true, maddubs_form)
                        let strips = strip_halves[2 * t + j / 4]
                        f[set + t] = mad(vfloat8(a), vfloat8(float4(strips[(2 * j) % 8]), float4(strips[(2 * j) % 8 + 1])), f[set + t])
                    } elif (lane_scaled) {
                        dot_sum[t] += sb_lane_scaled_dot(w, xv, lane_scale_bytes[j / 4], tables.picks, (2 * j) % 8, signed_w, maddubs_form)
                    } else {
                        dot_sum[t] += sb_scaled_dot(w, xv, sc.x, sc.y, 0, 0, signed_w, type<VU>, type<VI>, maddubs_form)
                    }
                }
            } else {
                let w = byte64(sb_weights(q, tables, octets, j, 0l, fmt, type<byte32>, type<ubyte32>, by_entry, signs_by_code), sb_weights(q, tables, octets, j + 1, 0l, fmt, type<byte32>, type<ubyte32>, by_entry, signs_by_code))
                let sc = block_scaled || strip_scaled || lane_scaled ? int4(0) : sb_sub_scales(q, s, j, fmt)
                let sc2 = block_scaled || strip_scaled || lane_scaled ? int4(0) : sb_sub_scales(q, s, j + 1, fmt)
                for (t in range(nt)) {
                    let xv = vload(xq + int64(t) * n + sb * 256l + int64(32 * j), type<byte64>)
                    if (block_scaled) {
                        let xs = xsp[int64(t) * nb + sb]
                        let a = rm_dot(vint16(0), w, xv, type<VU>, true, false)
                        f[set + t] = mad(vfloat16(a), vfloat16(vfloat8(sb_f16(s, int64(2 * j)) * xs), vfloat8(sb_f16(s, int64(2 * j + 2)) * xs)), f[set + t])
                    } elif (strip_scaled) {
                        let a = rm_dot(vint16(0), w, xv, type<VU>, true, false)
                        let strips = strip_scales[t]
                        f[set + t] = mad(vfloat16(a), vfloat16(vfloat8(float4(strips[2 * j]), float4(strips[2 * j + 1])), vfloat8(float4(strips[2 * j + 2]), float4(strips[2 * j + 3]))), f[set + t])
                    } elif (lane_scaled) {
                        let at = (2 * j) % 8
                        let scales = byte64(lane_scale_bytes[j / 4], lane_scale_bytes[j / 4])
                        let picks = ubyte64(ubyte32(sb_lane_dword_picks(at), sb_lane_dword_picks(at + 1)), ubyte32(sb_lane_dword_picks(at + 2), sb_lane_dword_picks(at + 3)))
                        dot_sum[t] += rm_dot(vint16(0), w, xv, type<VU>, signed_w, false) * reinterpret<vint16>(shuffle(scales, picks))
                    } else {
                        dot_sum[t] += sb_scaled_dot(w, xv, sc.x, sc.y, sc2.x, sc2.y, signed_w, type<VU>, type<VI>, false)
                    }
                }
            }
            if (min_term || offset != 0) {
                for (jj in range(j, j + bpv)) {
                    let sc = lane_scaled ? int4(int(lane_scales[jj / 4][(2 * jj) % 8]), int(lane_scales[jj / 4][(2 * jj) % 8 + 1]), 0, 0) : sb_sub_scales(q, s, jj, fmt)
                    for (t in range(nt)) {
                        let xb = xbsp + int64(t) * (n / 16l) + sb * 16l + int64(2 * jj)
                        if (min_term) {
                            min_sum[t] += sc.z * xb[0] + sc.w * xb[1]
                        } else {
                            offset_sum[t] += sc.x * xb[0] + sc.y * xb[1]
                        }
                    }
                }
            }
        }
        if (!block_scaled && !strip_scaled) {
            let d = sb_scale(s, fmt)
            let dmin = (fmt == KqFmt.k2 || fmt == KqFmt.k4 || fmt == KqFmt.k5) ? sb_f16(s, 2l) : d
            for (t in range(nt)) {
                let xs = xsp[int64(t) * nb + sb]
                let dq = d * xs
                f[set + t] = mad(VF(dot_sum[t]), VF(dq), f[set + t])
                if (offset != 0) {
                    f[set + t] = sb_less_first(f[set + t], (float(offset_sum[t]) * dq) * float(offset))
                }
                if (min_term) {
                    f[set + t] = sb_less_first(f[set + t], float(min_sum[t]) * (dmin * xs))
                }
            }
        }
    }
}

//! one row: a superblock a step on `nacc` accumulator sets abreast, the superblocks past the last whole group on the
//! first set, then the sets added and the lanes summed in order
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = y, noalias = qrow, noalias = srow, noalias = xq, noalias = xsp, noalias = xbsp)]
def private sb_row(var y : float?; qrow, srow : uint8 const?; tables : SbTables; xq : int8 const?; xsp : float const?; xbsp : int const?;
                   n, nb, qsb, ssb, tstride : int64; fmt : auto(F);
                   _b : type<auto(VB)>; _u : type<auto(VU)>; _i : type<auto(VI)>; _f : type<auto(VF)>;
                   maddubs_form : bool; nt, nacc : int) {
    unsafe {
        var f : VF[16]
        let abreast = nb - nb % int64(nacc)
        var sb = 0l
        while (sb < abreast) {
            for [unroll_full] (u in range(nacc)) {
                let at = sb + int64(u)
                sb_fold(f, u * nt, qrow + at * qsb, srow + at * ssb, tables, xq, xsp, xbsp, n, nb, at, nt, fmt, type<VB>, type<VU>, type<VI>, maddubs_form)
            }
            sb += int64(nacc)
        }
        while (sb < nb) {
            sb_fold(f, 0, qrow + sb * qsb, srow + sb * ssb, tables, xq, xsp, xbsp, n, nb, sb, nt, fmt, type<VB>, type<VU>, type<VI>, maddubs_form)
            sb ++
        }
        for (t in range(nt)) {
            y[int64(t) * tstride] = rm_row_sum(f, t, nt, nacc)
        }
    }
}

//! rows [rb, re) of a row-major plane of `fmt` (256 weights a superblock: quants at `qp`, scale rows at `sp`) against
//! `nt` activation rows, their scales a superblock at `xsp` and their sums a sixteen at `xbsp`; token t's row r lands
//! at `yp[t * tstride + r]`. A generic over its vector types: a copy a stamp.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = yp, noalias = qp, noalias = sp, noalias = xq, noalias = xsp, noalias = xbsp), arch(at = "../ARCHITECTURE_CPU_KERNELS.md#row-major-walk")]
def sb_rows(var yp : float?; qp, sp : uint8 const?; xq : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re, tstride : int64; fmt : auto(F);
            _b : type<auto(VB)>; _u : type<auto(VU)>; _i : type<auto(VI)>; _f : type<auto(VF)>;
            maddubs_form : bool; nt, accs : int) : void {
    let width = typeinfo sizeof(type<VB>)
    let nb = n / KQ_SB_ELEMS
    var qsb = 0l
    var ssb = KQ_DEV_SSB
    if (fmt == KqFmt.k4) {
        qsb = K4_QSB
    } elif (fmt == KqFmt.q40 || fmt == KqFmt.iq4nl) {
        qsb = Q40_QSB
    } elif (fmt == KqFmt.k6) {
        qsb = K6_QSB
    } elif (fmt == KqFmt.k3) {
        qsb = K3_QSB
    } elif (fmt == KqFmt.k2) {
        qsb = K2_QSB
    } elif (fmt == KqFmt.tq2) {
        qsb = TQ2_QSB
        ssb = TQ2_SSB
    } elif (fmt == KqFmt.k5) {
        qsb = K5_QSB
    } elif (fmt == KqFmt.iq4xs || fmt == KqFmt.iq3s4) {
        qsb = IQ4XS_QSB
        ssb = 8l
    } elif (fmt == KqFmt.iq3s) {
        qsb = IQ3S_QSB
        ssb = 8l
    } elif (fmt == KqFmt.iq3xxs) {
        qsb = IQ3XXS_QSB
        ssb = 8l
    } elif (fmt == KqFmt.iq2xxs) {
        qsb = IQ2XXS_QSB
        ssb = 8l
    } elif (fmt == KqFmt.iq2s) {
        qsb = IQ2S_QSB
    } elif (fmt == KqFmt.iq2xs) {
        qsb = IQ2XS_QSB
    } elif (fmt == KqFmt.nv4) {
        qsb = NV4_DEV_QSB
        ssb = NV4_DEV_SSB
    } elif (fmt == KqFmt.tq1) {
        qsb = TQ1_QSB
        ssb = TQ1_SSB
    } elif (fmt == KqFmt.iq1s) {
        qsb = IQ1S_QSB
        ssb = IQ1S_SSB
    } elif (fmt == KqFmt.iq1m) {
        qsb = IQ1M_QSB
        ssb = IQ1M_SSB
    } else {
        qsb = int64(kq_ladder_unnamed(fmt))
    }
    let qrow = nb * qsb
    let srow = nb * ssb
    let picked = nt == 1 ? 4 : (width == 16 ? 1 : 2)
    let nacc = accs <= 0 || (nt != 1 && width == 16) ? picked : (nt == 1 || accs < 2 ? accs : 2)
    unsafe {
        let tables = sb_tables(fmt)
        static_if (typeinfo sizeof(type<VB>) == 16) {
            for (row in range64(rb, re)) {
                sb_row(yp + row, qp + row * qrow, sp + row * srow, tables, xq, xsp, xbsp, n, nb, qsb, ssb, tstride, fmt, type<VB>, type<VU>, type<VI>, type<VF>, maddubs_form, nt, nacc)
            }
        } else {
            for [unroll_and_jam_disable] (row in range64(rb, re)) {
                sb_row(yp + row, qp + row * qrow, sp + row * srow, tables, xq, xsp, xbsp, n, nb, qsb, ssb, tstride, fmt, type<VB>, type<VU>, type<VI>, type<VF>, maddubs_form, nt, nacc)
            }
        }
    }
}

//! the bodies a perm of a superblock row-major family stamps (the family's annotation binds `fmt`): `sb_rows` on the
//! vector types the perm's `width` names (none names the 128-bit one), `dot` picking the 256-bit multiply-add form. A
//! GEMV walks rows [rb, re) for one token; a four-token tile walks every row, token t's rows at yp + t * d.

def template sb_rm_gemv_template(var yp : float ?; qp : uint8 const ?; sp : uint8 const ?; xqp : int8 const ?; xsp : float const ?; xbsp : int const ?; n, rb, re : int64;
        fmt : KqFmt = KqFmt.k6; dot : string = ""; width : int = 128; accs : int = 0) : void {
    static_if (width == 512) {
        sb_rows(yp, qp, sp, xqp, xsp, xbsp, n, rb, re, 0l, fmt, type<byte64>, type<ubyte64>, type<vint16>, type<vfloat16>, false, 1, accs)
    } static_elif (width == 256) {
        sb_rows(yp, qp, sp, xqp, xsp, xbsp, n, rb, re, 0l, fmt, type<byte32>, type<ubyte32>, type<vint8>, type<vfloat8>, dot == "maddubs", 1, accs)
    } else {
        sb_rows(yp, qp, sp, xqp, xsp, xbsp, n, rb, re, 0l, fmt, type<byte16>, type<ubyte16>, type<int4>, type<float4>, false, 1, accs)
    }
}

def template sb_rm_tile4_template(var yp : float ?; qp : uint8 const ?; sp : uint8 const ?; xqp : int8 const ?; xsp : float const ?; xbsp : int const ?; n, d : int64;
        fmt : KqFmt = KqFmt.k6; dot : string = ""; width : int = 128; accs : int = 0) : void {
    static_if (width == 512) {
        sb_rows(yp, qp, sp, xqp, xsp, xbsp, n, 0l, d, d, fmt, type<byte64>, type<ubyte64>, type<vint16>, type<vfloat16>, false, 4, accs)
    } static_elif (width == 256) {
        sb_rows(yp, qp, sp, xqp, xsp, xbsp, n, 0l, d, d, fmt, type<byte32>, type<ubyte32>, type<vint8>, type<vfloat8>, dot == "maddubs", 4, accs)
    } else {
        sb_rows(yp, qp, sp, xqp, xsp, xbsp, n, 0l, d, d, fmt, type<byte16>, type<ubyte16>, type<int4>, type<float4>, false, 4, accs)
    }
}
