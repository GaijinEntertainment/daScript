options gen2
options force_inscope_pod
options indenting = 4

module asm_x64_vec shared public

require asm/asm_x64

//! legacy-encoded SSE row in map 0F: opcode in bits 0..7, mandatory
//! prefix in bits 8..15, store opcode in bits 16..23
enum Sse : uint {
    movups = 0x110010u
    movaps = 0x290028u
    movss = 0x11f310u
    movsd = 0x11f210u
    movlps = 0x130012u
    movdqa = 0x7f666fu
    movdqu = 0x7ff36fu
    addss = 0x00f358u
    subss = 0x00f35cu
    mulss = 0x00f359u
    divss = 0x00f35eu
    minss = 0x00f35du
    maxss = 0x00f35fu
    sqrtss = 0x00f351u
    rsqrtss = 0x00f352u
    rcpss = 0x00f353u
    addsd = 0x00f258u
    subsd = 0x00f25cu
    mulsd = 0x00f259u
    divsd = 0x00f25eu
    minsd = 0x00f25du
    maxsd = 0x00f25fu
    sqrtsd = 0x00f251u
    addps = 0x000058u
    subps = 0x00005cu
    mulps = 0x000059u
    divps = 0x00005eu
    minps = 0x00005du
    maxps = 0x00005fu
    sqrtps = 0x000051u
    andps = 0x000054u
    andnps = 0x000055u
    orps = 0x000056u
    xorps = 0x000057u
    unpcklps = 0x000014u
    ucomiss = 0x00002eu
    ucomisd = 0x00662eu
    cvtsi2ss = 0x00f32au
    cvtsi2sd = 0x00f22au
    cvttss2si = 0x00f32cu
    cvttsd2si = 0x00f22cu
    cvtss2sd = 0x00f35au
    cvtsd2ss = 0x00f25au
    paddd = 0x0066feu
    psubd = 0x0066fau
    pand = 0x0066dbu
    por = 0x0066ebu
    pxor = 0x0066efu
    pcmpeqd = 0x006676u
    pslld = 0x0066f2u
    psrld = 0x0066d2u
    psrad = 0x0066e2u
    cvtdq2ps = 0x00005bu
    cvttps2dq = 0x00f35bu
    movmskps = 0x000050u
    pcmpeqb = 0x006674u
    pmovmskb = 0x0066d7u
    pcmpeqw = 0x006675u
    pcmpgtb = 0x006664u
    pcmpgtw = 0x006665u
    pcmpgtd = 0x006666u
    pandn = 0x0066dfu
    pminub = 0x0066dau
    pmaxub = 0x0066deu
    pavgb = 0x0066e0u
    pavgw = 0x0066e3u
    psubusb = 0x0066d8u
    psubusw = 0x0066d9u
    pmaddwd = 0x0066f5u
    punpcklbw = 0x006660u
    punpckhbw = 0x006668u
    punpcklqdq = 0x00666cu
    packuswb = 0x006667u
    packsswb = 0x006663u
    packssdw = 0x00666bu
    cvtps2dq = 0x00665bu
    paddb = 0x0066fcu
    paddw = 0x0066fdu
    psubb = 0x0066f8u
    psubw = 0x0066f9u
    pmullw = 0x0066d5u
    psllw = 0x0066f1u
    psrlw = 0x0066d1u
    psraw = 0x0066e1u
}

//! a 66-prefixed row of opcode map 0F38, SSSE3 and SSE4.1, by its
//! opcode
enum Sse38 : uint {
    pshufb = 0x00u
    phaddd = 0x02u
    pmaddubsw = 0x04u
    psignb = 0x08u
    pabsb = 0x1cu
    pabsw = 0x1du
    pabsd = 0x1eu
    pmovsxbw = 0x20u
    pmovsxbd = 0x21u
    pmovsxwd = 0x23u
    packusdw = 0x2bu
    pmovzxbw = 0x30u
    pmovzxbd = 0x31u
    pmovzxwd = 0x33u
    pminsd = 0x39u
    pminuw = 0x3au
    pminud = 0x3bu
    pmaxsd = 0x3du
    pmaxuw = 0x3eu
    pmaxud = 0x3fu
    pmulld = 0x40u
    //! each 32-bit lane shifted by the lane of the source: these three
    //! have the VEX encoding alone, and need AVX2
    psrlvd = 0x45u
    psravd = 0x46u
    psllvd = 0x47u
}

//! true for a row that has no legacy encoding
def is_vex_only(op : Sse38) : bool =>
    op == Sse38.psrlvd || op == Sse38.psravd || op == Sse38.psllvd

def private reads_source_alone(map, opcode : int) : bool {
    if (map == 1) {
        return (opcode == 0x28 || opcode == 0x29 || (opcode >= 0x2c && opcode <= 0x2f)
            || opcode == 0x50 || opcode == 0x5b || opcode == 0x6e || opcode == 0x6f
            || opcode == 0x70 || opcode == 0x7e || opcode == 0x7f || opcode == 0xd7
            || opcode == 0xe6)
    }
    if (map == 2) {
        return (opcode == 0x13 || (opcode >= 0x17 && opcode <= 0x1a)
            || (opcode >= 0x1c && opcode <= 0x1e) || (opcode >= 0x20 && opcode <= 0x25)
            || opcode == 0x2a || (opcode >= 0x30 && opcode <= 0x35)
            || (opcode >= 0x58 && opcode <= 0x5a) || opcode == 0x78 || opcode == 0x79)
    }
    return (opcode == 0x00 || opcode == 0x01 || opcode == 0x04 || opcode == 0x05
        || opcode == 0x08 || opcode == 0x09 || (opcode >= 0x14 && opcode <= 0x17)
        || opcode == 0x19 || opcode == 0x1d || opcode == 0x39)
}

//! the vector instructions that read their source alone - a move, a
//! conversion, a root or an estimate of every lane, a mask of signs,
//! a pick of lanes by a constant - by opcode map and opcode
let private SOURCE_ALONE <- [for (code in range(3 * 256));
    reads_source_alone(code / 256 + 1, code % 256)]

//! true for a vector instruction whose VEX form names a register it
//! reads beside its source; the emitters put the destination there,
//! which keeps the meaning of the two-operand form. In map 0F a root,
//! an estimate and a float conversion of every lane read the source
//! alone and their one-lane forms do not; a move of one lane reads
//! the source alone when that is memory
def takes_first(map, prefix, opcode : uint; from_memory : bool) : bool {
    let one_lane = prefix == 0xf3 || prefix == 0xf2
    return one_lane && !from_memory if (map == 1u && (opcode == 0x10 || opcode == 0x11))
    return one_lane if (map == 1u && (opcode == 0x51 || opcode == 0x52 || opcode == 0x53
                                      || opcode == 0x5a))
    return !SOURCE_ALONE[int((map - 1u) * 256u + opcode)]
}

//! `takes_first` of an `Sse` row
def takes_first(op : Sse; from_memory : bool) : bool =>
    takes_first(1u, (uint(op) >> 8u) & 0xff, uint(op) & 0xff, from_memory)

def private first_source(map, prefix, opcode : uint; dst : Reg; from_memory : bool) : uint =>
    takes_first(map, prefix, opcode, from_memory) ? idx_of(dst) : 0u

//! what goes ahead of the ModRM byte of a vector instruction: the
//! prefix, REX, map and opcode of the legacy encoding, or with
//! `a.vex` the VEX prefix and the opcode. `first` is the register the
//! instruction reads beside its source, 0 for none; `wide` asks for
//! 256 bits. The VEX prefix is two bytes for an instruction of map 0F
//! with no W whose `index` and `rm` are below 8, three bytes
//! otherwise
def private vec_head(var a : Asm; prefix, map, opcode : uint; w, wide : bool;
                     reg, first, index, rm : uint) {
    if (!a.vex) {
        if (wide) {
            panic("asm_x64: a ymm register takes the VEX encoding")
        }
        head(a, prefix, w, reg, index, rm, false, map, opcode)
        return
    }
    let pp = prefix == 0x66 ? 1u : (prefix == 0xf3 ? 2u : (prefix == 0xf2 ? 3u : 0u))
    let tail = (((first ^ 15u) & 15u) << 3u) | (wide ? 4u : 0u) | pp
    let not_r = ((reg >> 3u) & 1u) ^ 1u
    let not_x = ((index >> 3u) & 1u) ^ 1u
    let not_b = ((rm >> 3u) & 1u) ^ 1u
    if (map == 1u && !w && not_x == 1u && not_b == 1u) {
        db(a, 0xc5)
        db(a, (not_r << 7u) | tail)
    } else {
        db(a, 0xc4)
        db(a, (not_r << 7u) | (not_x << 6u) | (not_b << 5u) | map)
        db(a, (w ? 0x80 : 0u) | tail)
    }
    db(a, opcode)
}

def private either_wide(dst, src : Reg) : bool => is_ymm(dst) || is_ymm(src)

//! the opcodes of map 0F whose every-lane form gives the same bits
//! with its two sources exchanged. A sum or a product of floats is
//! not one: of two NaNs it answers the first
let private EITHER_ORDER <- [for (opcode in range(256)); (opcode == 0x54
    || opcode == 0x56 || opcode == 0x57 || (opcode >= 0x74 && opcode <= 0x76)
    || opcode == 0xd5 || opcode == 0xda || opcode == 0xdb || opcode == 0xde || opcode == 0xe0
    || opcode == 0xe3 || opcode == 0xeb || opcode == 0xef || opcode == 0xf5
    || (opcode >= 0xfc && opcode <= 0xfe))]

//! `op dst, dst, src` of map 0F in the VEX encoding with the sources
//! exchanged, which makes the prefix the short one: for an
//! instruction that allows it, with `src` above 7 and `dst` below.
//! Answers whether it was laid
def private exchanged(var a : Asm; prefix, opcode : uint; dst, src : Reg) : bool {
    return false if (!a.vex || idx_of(src) < 8u || idx_of(dst) > 7u)
    vec_head(a, prefix, 1u, opcode, false, either_wide(dst, src), idx_of(dst), idx_of(src), 0u,
             idx_of(dst))
    modrm_reg(a, idx_of(dst), idx_of(dst))
    return true
}

//! `op dst, src` in the register form; a 64-bit general register on
//! either side sets W. Under VEX a move from a register above 7 to
//! one below takes its store form, whose prefix is the short one
def sse(var a : Asm; op : Sse; dst, src : Reg) {
    let v = uint(op)
    let prefix = (v >> 8u) & 0xff
    let store = (v >> 16u) & 0xff
    let w = cls_of(dst) == 3u || cls_of(src) == 3u
    let first = first_source(1u, prefix, v & 0xff, dst, false)
    if (a.vex && store != 0u && idx_of(src) > 7u && idx_of(dst) < 8u) {
        vec_head(a, prefix, 1u, store, w, either_wide(dst, src), idx_of(src), first, 0u,
                 idx_of(dst))
        modrm_reg(a, idx_of(src), idx_of(dst))
        return
    }
    let every_lane = prefix == 0u || prefix == 0x66
    return if (every_lane && EITHER_ORDER[int(v & 0xff)]
               && exchanged(a, prefix, v & 0xff, dst, src))
    vec_head(a, prefix, 1u, v & 0xff, w, either_wide(dst, src), idx_of(dst), first, 0u, idx_of(src))
    modrm_reg(a, idx_of(dst), idx_of(src))
}

//! the VEX head and the ModRM byte of an instruction of three vector
//! registers, `dst` made of `first` and `src`
def private vec_three(var a : Asm; prefix, map, opcode : uint; w : bool; dst, first, src : Reg) {
    vec_head(a, prefix, map, opcode, w, is_ymm(dst) || is_ymm(first) || is_ymm(src), vec_idx(dst),
             vec_idx(first), 0u, vec_idx(src))
    modrm_reg(a, idx_of(dst), idx_of(src))
}

//! `op dst, first, src` of an `Sse` row that reads two sources, in
//! the VEX encoding: `dst` takes the row of `first` and `src`, and
//! neither is changed. Where the row gives the same bits either way
//! round the two are exchanged for the short prefix, as in the
//! two-register form
def sse(var a : Asm; op : Sse; dst, first, src : Reg) {
    let v = uint(op)
    let prefix = (v >> 8u) & 0xff
    let opcode = v & 0xff
    if (!a.vex || !takes_first(1u, prefix, opcode, false)) {
        panic("asm_x64: {op} has no form of three registers here")
    }
    let every_lane = prefix == 0u || prefix == 0x66
    if (every_lane && EITHER_ORDER[int(opcode)] && idx_of(src) > 7u && idx_of(first) < 8u) {
        vec_three(a, prefix, 1u, opcode, false, dst, src, first)
        return
    }
    vec_three(a, prefix, 1u, opcode, false, dst, first, src)
}

//! `op dst, first, [src]`: the three-operand form with its second
//! source in memory
def sse(var a : Asm; op : Sse; dst, first : Reg; src : Mem) {
    let v = uint(op)
    let prefix = (v >> 8u) & 0xff
    let opcode = v & 0xff
    if (!a.vex || !takes_first(1u, prefix, opcode, true)) {
        panic("asm_x64: {op} has no form of two registers and memory here")
    }
    vec_head(a, prefix, 1u, opcode, false, is_ymm(dst) || is_ymm(first), idx_of(dst),
             idx_of(first), ridx(src.index), ridx(src.base))
    modrm_mem(a, idx_of(dst), src)
}

//! `op dst, first, src` of an `Sse38` row that reads two sources, in
//! the VEX encoding
def sse38(var a : Asm; op : Sse38; dst, first, src : Reg) {
    if (!a.vex || !takes_first(2u, 0x66, uint(op), false)) {
        panic("asm_x64: {op} has no form of three registers here")
    }
    vec_three(a, 0x66, 2u, uint(op), false, dst, first, src)
}

//! an instruction of two vector registers outside the `Sse` rows: its
//! prefix, opcode map and opcode, and the W bit of its VEX form
def private vec_pair(var a : Asm; prefix, map, opcode : uint; dst, src : Reg; w : bool = false) {
    vec_head(a, prefix, map, opcode, w, either_wide(dst, src), vec_idx(dst),
             first_source(map, prefix, opcode, dst, false), 0u, vec_idx(src))
    modrm_reg(a, idx_of(dst), idx_of(src))
}

//! `shufps dst, src, imm`: lanes 0 and 1 picked from dst, lanes 2 and
//! 3 from src, two bits of imm each
def shufps(var a : Asm; dst, src : Reg; imm : int) {
    vec_pair(a, 0u, 1u, 0xc6, dst, src)
    db(a, uint(imm))
}

//! `cmpps dst, src, imm`: each lane of dst becomes all ones when the
//! comparison `imm` names holds, 0 for equal
def cmpps(var a : Asm; dst, src : Reg; imm : int) {
    if (!((imm & 3) == 0 || (imm & 3) == 3) || !exchanged(a, 0u, 0xc2, dst, src)) {
        vec_pair(a, 0u, 1u, 0xc2, dst, src)
    }
    db(a, uint(imm))
}

//! `op dst, src` of an `Sse38` row
def sse38(var a : Asm; op : Sse38; dst, src : Reg) {
    if (!a.vex && is_vex_only(op)) {
        panic("asm_x64: {op} takes the VEX encoding")
    }
    vec_pair(a, 0x66, 2u, uint(op), dst, src)
}

//! `op dst, [src]` of an `Sse38` row
def sse38(var a : Asm; op : Sse38; dst : Reg; src : Mem) {
    if (!a.vex && is_vex_only(op)) {
        panic("asm_x64: {op} takes the VEX encoding")
    }
    vec_head(a, 0x66, 2u, uint(op), false, is_ymm(dst), vec_idx(dst),
             first_source(2u, 0x66, uint(op), dst, true), ridx(src.index), ridx(src.base))
    modrm_mem(a, idx_of(dst), src)
}

//! `cmppd dst, src, imm`: `cmpps` of the two doubles of each register
def cmppd(var a : Asm; dst, src : Reg; imm : int) {
    if (!((imm & 3) == 0 || (imm & 3) == 3) || !exchanged(a, 0x66, 0xc2, dst, src)) {
        vec_pair(a, 0x66, 1u, 0xc2, dst, src)
    }
    db(a, uint(imm))
}

//! `roundps dst, src, imm`: every float lane of src rounded to a
//! whole number, the mode in the low two bits of imm; 8 keeps the
//! inexact flag clear
def roundps(var a : Asm; dst, src : Reg; imm : int) {
    vec_pair(a, 0x66, 3u, 0x08, dst, src)
    db(a, uint(imm))
}

//! `roundsd dst, src, imm`: `roundps` of the low double
def roundsd(var a : Asm; dst, src : Reg; imm : int) {
    vec_pair(a, 0x66, 3u, 0x0b, dst, src)
    db(a, uint(imm))
}

//! `pshufd dst, src, imm`: each 32-bit lane of dst picked from src,
//! two bits of imm a lane
def pshufd(var a : Asm; dst, src : Reg; imm : int) {
    vec_pair(a, 0x66, 1u, 0x70, dst, src)
    db(a, uint(imm))
}

//! `pshuflw dst, src, imm`: each of the low four 16-bit lanes of dst
//! picked from the low four of src, two bits of imm a lane; the high
//! four are src's
def pshuflw(var a : Asm; dst, src : Reg; imm : int) {
    vec_pair(a, 0xf2, 1u, 0x70, dst, src)
    db(a, uint(imm))
}

//! what `pinsr` and `insertps` of an operand in memory end with: the
//! address and the constant after it
def private lane_from(var a : Asm; dst : Reg; src : Mem; imm : int) {
    modrm_mem(a, xmm_idx(dst), src, 1)
    db(a, uint(imm))
}

//! map and opcode of the insert of a whole number of `bits` bits
def private pinsr_row(bits : int) : tuple<map : uint; opcode : uint> =>
    bits == 16 ? (map = 1u, opcode = 0xc4u) : (map = 3u, opcode = bits == 8 ? 0x20u : 0x22u)

//! `pinsrb`, `pinsrw`, `pinsrd` or `pinsrq dst, src, lane`: the low
//! `bits` bits of the general register `src` become that lane of
//! `dst`, whose other lanes stay
def pinsr(var a : Asm; dst, src : Reg; bits, lane : int) {
    let row = pinsr_row(bits)
    vec_head(a, 0x66, row.map, row.opcode, bits == 64, false, xmm_idx(dst), idx_of(dst), 0u,
             idx_of(src))
    modrm_reg(a, idx_of(dst), idx_of(src))
    db(a, uint(lane))
}

//! `pinsr` of the `bits` bits at `src`
def pinsr(var a : Asm; dst : Reg; src : Mem; bits, lane : int) {
    let row = pinsr_row(bits)
    vec_head(a, 0x66, row.map, row.opcode, bits == 64, false, xmm_idx(dst), idx_of(dst),
             ridx(src.index), ridx(src.base))
    lane_from(a, dst, src, lane)
}

//! `insertps dst, src, imm`: 32-bit lane `from` of `src` becomes lane
//! `lane` of `dst`, whose other lanes stay
def insertps(var a : Asm; dst, src : Reg; lane, from : int) {
    vec_pair(a, 0x66, 3u, 0x21, dst, src)
    db(a, uint((from << 6) | (lane << 4)))
}

//! `insertps` of the 32 bits at `src`
def insertps(var a : Asm; dst : Reg; src : Mem; lane : int) {
    vec_head(a, 0x66, 3u, 0x21, false, false, xmm_idx(dst), idx_of(dst), ridx(src.index),
             ridx(src.base))
    lane_from(a, dst, src, lane << 4)
}

//! a shift of every 16-bit or 32-bit lane of dst by a constant: `op`
//! is the row that shifts by a register
def pshift(var a : Asm; op : Sse; dst : Reg; imm : int) {
    let left = op == Sse.pslld || op == Sse.psllw
    let logical = op == Sse.psrld || op == Sse.psrlw
    let words = op == Sse.psllw || op == Sse.psrlw || op == Sse.psraw
    if (!left && !logical && op != Sse.psrad && op != Sse.psraw) {
        panic("asm_x64: {op} is not a lane shift")
    }
    let ext = left ? 6u : (logical ? 2u : 4u)
    vec_head(a, 0x66, 1u, words ? 0x71 : 0x72, false, is_ymm(dst), ext, vec_idx(dst), 0u,
             vec_idx(dst))
    modrm_reg(a, ext, idx_of(dst))
    db(a, uint(imm))
}

//! `op dst, [rip + target]`: an operand kept in the blob
def sse(var a : Asm; op : Sse; dst : Reg; target : Label) {
    let v = uint(op)
    let prefix = (v >> 8u) & 0xff
    vec_head(a, prefix, 1u, v & 0xff, cls_of(dst) == 3u, is_ymm(dst), idx_of(dst),
             first_source(1u, prefix, v & 0xff, dst, true), 0u, 0u)
    db(a, ((idx_of(dst) & 7u) << 3u) | 5u)
    rel32(a, target)
}

def sse(var a : Asm; op : Sse; dst : Reg; src : Mem) {
    let v = uint(op)
    let prefix = (v >> 8u) & 0xff
    vec_head(a, prefix, 1u, v & 0xff, cls_of(dst) == 3u, is_ymm(dst), idx_of(dst),
             first_source(1u, prefix, v & 0xff, dst, true), ridx(src.index), ridx(src.base))
    modrm_mem(a, idx_of(dst), src)
}

//! the store direction of a move row, `op [dst], src`
def sse_store(var a : Asm; op : Sse; dst : Mem; src : Reg) {
    let v = uint(op)
    let opcode = (v >> 16u) & 0xff
    if (opcode == 0u) {
        panic("asm_x64: {op} has no store form")
    }
    vec_head(a, (v >> 8u) & 0xff, 1u, opcode, false, is_ymm(src), vec_idx(src), 0u,
             ridx(dst.index), ridx(dst.base))
    modrm_mem(a, idx_of(src), dst)
}

//! moves 32 or 64 bits between a general register and an xmm
//! register; the general register gives the width
def movd(var a : Asm; dst, src : Reg) {
    if (cls_of(dst) == 4u) {
        vec_head(a, 0x66, 1u, 0x6e, gp_class(src) == 3u, false, idx_of(dst), 0u, 0u, idx_of(src))
        modrm_reg(a, idx_of(dst), idx_of(src))
    } else {
        vec_head(a, 0x66, 1u, 0x7e, gp_class(dst) == 3u, false, xmm_idx(src), 0u, 0u, idx_of(dst))
        modrm_reg(a, idx_of(src), idx_of(dst))
    }
}

//! `vinsertf128 dst, dst, src, imm`: the xmm register `src` becomes
//! the low 16 bytes of the ymm register `dst` for imm 0, the high 16
//! for imm 1; the other half of `dst` stays
def vinsertf128(var a : Asm; dst, src : Reg; imm : int) {
    vinsertf128(a, dst, dst, src, imm)
}

//! `vinsertf128 dst, first, src, imm`: `dst` takes the ymm register
//! `first` with the 16 bytes of `src` in place of one half
def vinsertf128(var a : Asm; dst, first, src : Reg; imm : int) {
    if (!is_ymm(dst) || !is_ymm(first) || !is_xmm(src)) {
        panic("asm_x64: vinsertf128 puts an xmm register into a ymm one")
    }
    vec_three(a, 0x66, 3u, 0x18, false, dst, first, src)
    db(a, uint(imm))
}

//! `vextractf128 dst, src, imm`: the low 16 bytes of the ymm register
//! `src` for imm 0, the high 16 for imm 1, into the xmm register
//! `dst`
def vextractf128(var a : Asm; dst, src : Reg; imm : int) {
    if (!is_xmm(dst) || !is_ymm(src)) {
        panic("asm_x64: vextractf128 takes an xmm register out of a ymm one")
    }
    vec_pair(a, 0x66, 3u, 0x19, src, dst)
    db(a, uint(imm))
}

//! `vpermq dst, src, imm`: each of the four 64-bit lanes of the ymm
//! register `dst` picked from `src`, two bits of imm a lane. AVX2
def vpermq(var a : Asm; dst, src : Reg; imm : int) {
    if (!is_ymm(dst) || !is_ymm(src)) {
        panic("asm_x64: vpermq picks the lanes of ymm registers")
    }
    vec_pair(a, 0x66, 3u, 0x00, dst, src, true)
    db(a, uint(imm))
}

//! `vcvtph2ps dst, src`: the half floats in the xmm register `src`
//! as floats in `dst` - the four of its low 8 bytes for an xmm
//! register, all eight for a ymm one. F16C
def vcvtph2ps(var a : Asm; dst, src : Reg) {
    if (!is_vec(dst) || !is_xmm(src)) {
        panic("asm_x64: vcvtph2ps takes half floats from an xmm register")
    }
    vec_pair(a, 0x66, 2u, 0x13, dst, src)
}

//! `vcvtps2ph dst, src, imm`: the floats of `src` - four of an xmm
//! register, eight of a ymm one - as half floats in the xmm register
//! `dst`, four in its low 8 bytes with the rest zero or eight,
//! rounded the way the low two bits of imm say - 0 to the nearest,
//! ties to even. F16C
def vcvtps2ph(var a : Asm; dst, src : Reg; imm : int) {
    if (!is_xmm(dst) || !is_vec(src)) {
        panic("asm_x64: vcvtps2ph leaves half floats in an xmm register")
    }
    vec_pair(a, 0x66, 3u, 0x1d, src, dst)
    db(a, uint(imm))
}

//! a fused multiply-add of floats: the product of two of its three
//! operands plus the third, rounded once. 213 is `second * dst +
//! third`, 231 `second * third + dst`; `ps` works every lane, `ss`
//! the low one; `nmadd` takes the product away from the third
//! instead. FMA, in the VEX encoding alone
enum Fma : uint {
    madd213ps = 0xa8u
    madd213ss = 0xa9u
    madd231ps = 0xb8u
    nmadd231ps = 0xbcu
}

//! `op dst, second, third` of an `Fma` row; with `doubles` the lanes
//! are doubles
def fma(var a : Asm; op : Fma; dst, second, third : Reg; doubles : bool = false) {
    if (!a.vex) {
        panic("asm_x64: {op} takes the VEX encoding")
    }
    vec_three(a, 0x66, 2u, uint(op), doubles, dst, second, third)
}

//! `op dst, second, [third]` of an `Fma` row
def fma(var a : Asm; op : Fma; dst, second : Reg; third : Mem; doubles : bool = false) {
    if (!a.vex) {
        panic("asm_x64: {op} takes the VEX encoding")
    }
    vec_head(a, 0x66, 2u, uint(op), doubles, is_ymm(dst), vec_idx(dst), vec_idx(second),
             ridx(third.index), ridx(third.base))
    modrm_mem(a, idx_of(dst), third)
}

//! `vzeroupper`: the upper 16 bytes of every ymm register become
//! zero. Code of the legacy encoding runs slower while they hold
//! anything
def vzeroupper(var a : Asm) {
    db(a, 0xc5)
    db(a, 0xf8)
    db(a, 0x77)
}
