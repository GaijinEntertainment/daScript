options gen2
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
    packuswb = 0x006667u
    cvtps2dq = 0x00665bu
}

//! a 66-prefixed row of opcode map 0F38, SSSE3 and SSE4.1, by its
//! opcode
enum Sse38 : uint {
    pshufb = 0x00u
    phaddd = 0x02u
    pabsb = 0x1cu
    pabsw = 0x1du
    pabsd = 0x1eu
    pmovsxbw = 0x20u
    pmovzxbw = 0x30u
    pminsd = 0x39u
    pminuw = 0x3au
    pminud = 0x3bu
    pmaxsd = 0x3du
    pmaxuw = 0x3eu
    pmaxud = 0x3fu
}

//! `op dst, src` in the register form; a 64-bit general register on
//! either side sets REX.W
def sse(var a : Asm; op : Sse; dst, src : Reg) {
    let v = uint(op)
    let w = cls_of(dst) == 3u || cls_of(src) == 3u
    head(a, (v >> 8u) & 0xff, w, idx_of(dst), 0u, idx_of(src), false, 1u, v & 0xff)
    modrm_reg(a, idx_of(dst), idx_of(src))
}

//! an instruction of two xmm registers outside the `Sse` rows: its
//! prefix, opcode map and opcode
def private xmm_pair(var a : Asm; prefix, map, opcode : uint; dst, src : Reg) {
    head(a, prefix, false, xmm_idx(dst), 0u, xmm_idx(src), false, map, opcode)
    modrm_reg(a, idx_of(dst), idx_of(src))
}

//! `shufps dst, src, imm`: lanes 0 and 1 picked from dst, lanes 2 and
//! 3 from src, two bits of imm each
def shufps(var a : Asm; dst, src : Reg; imm : int) {
    xmm_pair(a, 0u, 1u, 0xc6, dst, src)
    db(a, uint(imm))
}

//! `cmpps dst, src, imm`: each lane of dst becomes all ones when the
//! comparison `imm` names holds, 0 for equal
def cmpps(var a : Asm; dst, src : Reg; imm : int) {
    xmm_pair(a, 0u, 1u, 0xc2, dst, src)
    db(a, uint(imm))
}

//! `op dst, src` of an `Sse38` row
def sse38(var a : Asm; op : Sse38; dst, src : Reg) {
    xmm_pair(a, 0x66, 2u, uint(op), dst, src)
}

//! `cmppd dst, src, imm`: `cmpps` of the two doubles of each register
def cmppd(var a : Asm; dst, src : Reg; imm : int) {
    xmm_pair(a, 0x66, 1u, 0xc2, dst, src)
    db(a, uint(imm))
}

//! `roundps dst, src, imm`: every float lane of src rounded to a
//! whole number, the mode in the low two bits of imm; 8 keeps the
//! inexact flag clear
def roundps(var a : Asm; dst, src : Reg; imm : int) {
    xmm_pair(a, 0x66, 3u, 0x08, dst, src)
    db(a, uint(imm))
}

//! `roundsd dst, src, imm`: `roundps` of the low double
def roundsd(var a : Asm; dst, src : Reg; imm : int) {
    xmm_pair(a, 0x66, 3u, 0x0b, dst, src)
    db(a, uint(imm))
}

//! `pshufd dst, src, imm`: each 32-bit lane of dst picked from src,
//! two bits of imm a lane
def pshufd(var a : Asm; dst, src : Reg; imm : int) {
    xmm_pair(a, 0x66, 1u, 0x70, dst, src)
    db(a, uint(imm))
}

//! `pmulld dst, src`: the low 32 bits of each lane's product
def pmulld(var a : Asm; dst, src : Reg) {
    xmm_pair(a, 0x66, 2u, 0x40, dst, src)
}

//! `pslld`, `psrld` or `psrad` of every 32-bit lane of dst by a
//! constant
def pshift(var a : Asm; op : Sse; dst : Reg; imm : int) {
    let ext = op == Sse.pslld ? 6u : (op == Sse.psrld ? 2u : 4u)
    if (op != Sse.pslld && op != Sse.psrld && op != Sse.psrad) {
        panic("asm_x64: {op} is not a lane shift")
    }
    head(a, 0x66, false, ext, 0u, xmm_idx(dst), false, 1u, 0x72)
    modrm_reg(a, ext, idx_of(dst))
    db(a, uint(imm))
}

//! `op dst, [rip + target]`: an operand kept in the blob
def sse(var a : Asm; op : Sse; dst : Reg; target : Label) {
    let v = uint(op)
    head(a, (v >> 8u) & 0xff, cls_of(dst) == 3u, idx_of(dst), 0u, 0u, false, 1u, v & 0xff)
    db(a, ((idx_of(dst) & 7u) << 3u) | 5u)
    rel32(a, target)
}

def sse(var a : Asm; op : Sse; dst : Reg; src : Mem) {
    let v = uint(op)
    head(a, (v >> 8u) & 0xff, cls_of(dst) == 3u, idx_of(dst), ridx(src.index), ridx(src.base),
         false, 1u, v & 0xff)
    modrm_mem(a, idx_of(dst), src)
}

//! the store direction of a move row, `op [dst], src`
def sse_store(var a : Asm; op : Sse; dst : Mem; src : Reg) {
    let v = uint(op)
    let opcode = (v >> 16u) & 0xff
    if (opcode == 0u) {
        panic("asm_x64: {op} has no store form")
    }
    head(a, (v >> 8u) & 0xff, false, xmm_idx(src), ridx(dst.index), ridx(dst.base), false, 1u,
         opcode)
    modrm_mem(a, idx_of(src), dst)
}

//! moves 32 or 64 bits between a general register and an xmm
//! register; the general register gives the width
def movd(var a : Asm; dst, src : Reg) {
    if (cls_of(dst) == 4u) {
        head(a, 0x66, gp_class(src) == 3u, idx_of(dst), 0u, idx_of(src), false, 1u, 0x6e)
        modrm_reg(a, idx_of(dst), idx_of(src))
    } else {
        head(a, 0x66, gp_class(dst) == 3u, xmm_idx(src), 0u, idx_of(dst), false, 1u, 0x7e)
        modrm_reg(a, idx_of(src), idx_of(dst))
    }
}
