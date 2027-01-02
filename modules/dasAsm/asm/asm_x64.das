options gen2
options indenting = 4

module asm_x64 shared public

require daslib/cpu_class public
require daslib/jit_cli
require daslib/jit_env
require daslib/math_boost
require daslib/rtti
require jit

//! a register: class in bits 5..7 (0 gp8, 1 gp16, 2 gp32, 3 gp64, 4
//! xmm, 5 ymm), index in bits 0..3. A ymm register is the xmm
//! register of its index with 16 more bytes above it
enum Reg : uint8 {
    al = 0x00
    cl = 0x01
    dl = 0x02
    bl = 0x03
    spl = 0x04
    bpl = 0x05
    sil = 0x06
    dil = 0x07
    r8b = 0x08
    r9b = 0x09
    r10b = 0x0a
    r11b = 0x0b
    r12b = 0x0c
    r13b = 0x0d
    r14b = 0x0e
    r15b = 0x0f
    ax = 0x20
    cx = 0x21
    dx = 0x22
    bx = 0x23
    sp = 0x24
    bp = 0x25
    si = 0x26
    di = 0x27
    r8w = 0x28
    r9w = 0x29
    r10w = 0x2a
    r11w = 0x2b
    r12w = 0x2c
    r13w = 0x2d
    r14w = 0x2e
    r15w = 0x2f
    eax = 0x40
    ecx = 0x41
    edx = 0x42
    ebx = 0x43
    esp = 0x44
    ebp = 0x45
    esi = 0x46
    edi = 0x47
    r8d = 0x48
    r9d = 0x49
    r10d = 0x4a
    r11d = 0x4b
    r12d = 0x4c
    r13d = 0x4d
    r14d = 0x4e
    r15d = 0x4f
    rax = 0x60
    rcx = 0x61
    rdx = 0x62
    rbx = 0x63
    rsp = 0x64
    rbp = 0x65
    rsi = 0x66
    rdi = 0x67
    r8 = 0x68
    r9 = 0x69
    r10 = 0x6a
    r11 = 0x6b
    r12 = 0x6c
    r13 = 0x6d
    r14 = 0x6e
    r15 = 0x6f
    xmm0 = 0x80
    xmm1 = 0x81
    xmm2 = 0x82
    xmm3 = 0x83
    xmm4 = 0x84
    xmm5 = 0x85
    xmm6 = 0x86
    xmm7 = 0x87
    xmm8 = 0x88
    xmm9 = 0x89
    xmm10 = 0x8a
    xmm11 = 0x8b
    xmm12 = 0x8c
    xmm13 = 0x8d
    xmm14 = 0x8e
    xmm15 = 0x8f
    ymm0 = 0xa0
    ymm1 = 0xa1
    ymm2 = 0xa2
    ymm3 = 0xa3
    ymm4 = 0xa4
    ymm5 = 0xa5
    ymm6 = 0xa6
    ymm7 = 0xa7
    ymm8 = 0xa8
    ymm9 = 0xa9
    ymm10 = 0xaa
    ymm11 = 0xab
    ymm12 = 0xac
    ymm13 = 0xad
    ymm14 = 0xae
    ymm15 = 0xaf
    //! not a register. As the base of an address it is rbp with a 32-bit
    //! displacement whose place in the code is noted, for the owner of
    //! the frame to add to once the frame is laid out
    frame = 0xe5
    none = 0xff
}

//! add-family row: the value is the /ext of 80/81/83 and the opcode
//! base shifted right by 3
enum Alu {
    add = 0
    or = 1
    adc = 2
    sbb = 3
    and = 4
    sub = 5
    xor = 6
    cmp = 7
}

//! shift-family row: the value is the /ext of C0/C1/D0/D1/D2/D3
enum Shift {
    rol = 0
    ror = 1
    rcl = 2
    rcr = 3
    shl = 4
    shr = 5
    sar = 7
}

//! one-operand row: 8-bit opcode shifted left by 3, /ext in bits 0..2
enum Unary {
    not = 0x7b2
    neg = 0x7b3
    mul = 0x7b4
    imul = 0x7b5
    div = 0x7b6
    idiv = 0x7b7
    inc = 0x7f0
    dec = 0x7f1
}

//! condition code of jcc, setcc and cmovcc
enum Cond {
    o = 0
    no = 1
    b = 2
    ae = 3
    e = 4
    ne = 5
    be = 6
    a = 7
    s = 8
    ns = 9
    p = 10
    np = 11
    l = 12
    ge = 13
    le = 14
    g = 15
}

//! a jump target inside one `Asm`
struct Label {
    id : int = -1
}

//! a memory operand `[base + index * scale + disp]`, or with `anchor`
//! set `[rip + anchor + disp]`; `bits` is the operand size when no
//! register gives it
struct Mem {
    base : Reg = Reg.none
    index : Reg = Reg.none
    scale : int = 1
    disp : int = 0
    bits : int = 0
    anchor : Label = Label()
}


//! code under construction: bytes, and per label its offset once
//! bound, else the head of its fixup chain
struct Asm {
    code : array<uint8>
    //! a vector instruction takes the VEX encoding: the host has AVX. A
    //! ymm register has no other encoding
    vex : bool
    labels : array<int>
    //! where each displacement off `Reg.frame` is in `code`, for the
    //! owner of the frame to complete and clear
    frame_disps : array<int>
    bound_last : int    //! the furthest offset a label was bound to
    call_end : int      //! the offset after the last call, 0 before one
    //! the offset of the `nop` that parts the latest jump from a call,
    //! 0 when none does
    parted_at : int
    //! a label numbered below this has the state it had noted in
    //! `undo` before it changes
    undo_below : int
    undo : array<tuple<id : int; state : int>>
    //! by the offset of a displacement off a label, what it adds to the
    //! label's distance from the end of its 4 bytes: the operand's own
    //! displacement less the immediate that follows it
    rel_adjust : table<int; int>
    //! 8-byte words that hold the address of a label once the code is
    //! in its memory: where each is, and the label
    label_addresses : array<tuple<at : int; target : Label>>
}

//! executable memory holding finished code: `code_size` bytes of code
//! the processor runs, then from the next page the writable data the
//! code reads
struct NativeCode {
    code : void?
    size : int
    code_size : int
}

//! the general register of `bits` (8, 16, 32 or 64) and index 0..15
def gp(bits : int; index : int) : Reg {
    let cls = bits == 8 ? 0 : (bits == 16 ? 1 : (bits == 32 ? 2 : 3))
    if ((bits != 64 && cls == 3) || index < 0 || index > 15) {
        panic("asm_x64: no general register of {bits} bits and index {index}")
    }
    return unsafe(reinterpret<Reg>(uint8((cls << 5) | index)))
}

//! the xmm register of index 0..15
def xmm(index : int) : Reg {
    if (index < 0 || index > 15) {
        panic("asm_x64: no xmm register of index {index}")
    }
    return unsafe(reinterpret<Reg>(uint8(0x80 | uint(index))))
}

//! the ymm register of index 0..15
def ymm(index : int) : Reg {
    if (index < 0 || index > 15) {
        panic("asm_x64: no ymm register of index {index}")
    }
    return unsafe(reinterpret<Reg>(uint8(0xa0 | uint(index))))
}

def mem(base : Reg; disp : int = 0) : Mem => Mem(base = base, disp = disp)

def mem(base : Reg; index : Reg; scale : int; disp : int = 0) : Mem =>
    Mem(base = base, index = index, scale = scale, disp = disp)

//! `[rip + l + disp]`: memory kept in the blob at the label `l`
def mem(l : Label; disp : int = 0) : Mem => Mem(anchor = l, disp = disp)

//! `m` as an operand of `bits` bits
def sized(m : Mem; bits : int) : Mem {
    var s = m
    s.bits = bits
    return s
}

//! true on an x86-64 host under the Windows calling convention
def host_is_win64() : bool =>
    get_architecture_name() == "x86_64" && get_platform_name() == "windows"

//! true on an x86-64 host under either calling convention, whatever
//! its instruction set
def host_is_x64_abi() : bool => host_is_sysv_x64() || host_is_win64()

//! true on an x86-64 host this JIT's code can run on: one of the two
//! calling conventions, and the x86-64-v2 level the code is written
//! for - SSSE3, SSE4.1, SSE4.2 and POPCNT - which every CPU with
//! SSE4.2 has
def host_is_x64() : bool => host_is_x64_abi() && cpu_supports("sse4.2")

//! `set` with the AVX that AVX2, FMA and F16C extend, where it names
//! one of them: a CPU class may name them and leave AVX out
def with_implied_avx(set : CpuFeatures) : CpuFeatures =>
    (set.avx2 || set.fma || set.f16c) ? set | CpuFeatures.avx : set

//! the features the code may use
def host_features() : CpuFeatures =>
    with_implied_avx(asm_jit_build_features(jit_cli_options_or_default(),
                                            g_env_jit.jit_baseline,
                                            g_env_jit.jit_x64_force_features))

//! true on an x86-64 host under the System V calling convention
def host_is_sysv_x64() : bool =>
    get_architecture_name() == "x86_64" && get_platform_name() != "windows"

def byte_ptr(m : Mem) : Mem => sized(m, 8)

def word_ptr(m : Mem) : Mem => sized(m, 16)

def dword_ptr(m : Mem) : Mem => sized(m, 32)

def qword_ptr(m : Mem) : Mem => sized(m, 64)

def db(var a : Asm; v : uint) {
    a.code |> push(uint8(v & 0xff))
}

def dw(var a : Asm; v : uint) {
    db(a, v)
    db(a, v >> 8u)
}

//! writes the bytes of `v` over the code at offset `at`
def private store(var a : Asm; at : int; v : auto(TT)) {
    if (at + typeinfo sizeof(type<TT>) > length(a.code)) {
        panic("asm_x64: a store at {at} runs past the code")
    }
    *unsafe(addr<TT -const?>(a.code[at])) = v
}

def dd(var a : Asm; v : uint) {
    let at = length(a.code)
    a.code |> resize(at + 4)
    store(a, at, v)
}

def dq(var a : Asm; v : uint64) {
    let at = length(a.code)
    a.code |> resize(at + 8)
    store(a, at, v)
}

//! the bytes of `text` and the zero that ends it
def dz(var a : Asm; text : string) {
    let at = length(a.code)
    let n = length(text)
    a.code |> resize(at + n + 1)
    if (n > 0) {
        unsafe {
            memcpy(addr(a.code[at]), reinterpret<void?>(text), n)
        }
    }
}

def private fits8(v : int) : bool => v >= -128 && v <= 127

def fits32(v : int64) : bool => v >= -2147483648l && v <= 2147483647l

def is_xmm(r : Reg) : bool => (int(r) >> 5) == 4

def is_ymm(r : Reg) : bool => (int(r) >> 5) == 5

//! true for a vector register of either width
def is_vec(r : Reg) : bool => is_xmm(r) || is_ymm(r)

//! the vector register of `bits` bits, 128 or 256, with the index of
//! `r`
def vec_of(r : Reg; bits : int) : Reg => bits == 256 ? ymm(index_of(r)) : xmm(index_of(r))

def index_of(r : Reg) : int => int(r) & 15

def bits_of(r : Reg) : int => 8 << (int(r) >> 5)

def cls_of(r : Reg) : uint => uint(r) >> 5u

def idx_of(r : Reg) : uint => uint(r) & 15u

def ridx(r : Reg) : uint => r == Reg.none ? 0u : idx_of(r)

def gp_class(r : Reg) : uint {
    let c = cls_of(r)
    if (c > 3u) {
        panic("asm_x64: {r} is not a general purpose register")
    }
    return c
}

def xmm_idx(r : Reg) : uint {
    if (cls_of(r) != 4u) {
        panic("asm_x64: {r} is not an xmm register")
    }
    return idx_of(r)
}

def vec_idx(r : Reg) : uint {
    if (!is_vec(r)) {
        panic("asm_x64: {r} is not a vector register")
    }
    return idx_of(r)
}

def private pair_class(dst, src : Reg) : uint {
    let c = gp_class(dst)
    if (gp_class(src) != c) {
        panic("asm_x64: operand size mismatch {dst}, {src}")
    }
    return c
}

def private mem_class(m : Mem) : uint {
    return 0u if (m.bits == 8)
    return 1u if (m.bits == 16)
    return 2u if (m.bits == 32)
    return 3u if (m.bits == 64)
    panic("asm_x64: memory operand needs a size")
}

//! spl, bpl, sil and dil exist only under a REX prefix
def private rex8(r : Reg) : bool => uint(r) >= 4u && uint(r) <= 7u

def private wop(opcode : uint; cls : uint) : uint => cls == 0u ? opcode : (opcode | 1u)

def head(var a : Asm; prefix : uint; rexw : bool; reg, index, rm : uint; force_rex : bool;
         map : uint; opcode : uint) {
    if (prefix != 0u) {
        db(a, prefix)
    }
    let rex = (0x40 | (rexw ? 8u : 0u) | (((reg >> 3u) & 1u) << 2u) | (((index >> 3u) & 1u) << 1u)
        | ((rm >> 3u) & 1u))
    if (rex != 0x40 || force_rex) {
        db(a, rex)
    }
    if (map != 0u) {
        db(a, 0x0f)
    }
    if (map == 2u) {
        db(a, 0x38)
    } elif (map == 3u) {
        db(a, 0x3a)
    }
    db(a, opcode)
}

def private scale_bits(scale : int) : uint {
    return 0u if (scale == 1)
    return 1u if (scale == 2)
    return 2u if (scale == 4)
    return 3u if (scale == 8)
    panic("asm_x64: scale {scale} is not 1, 2, 4 or 8")
}

def modrm_reg(var a : Asm; reg, rm : uint) {
    db(a, 0xc0 | ((reg & 7u) << 3u) | (rm & 7u))
}

def modrm_mem(var a : Asm; reg : uint; m : Mem; trailing_imm_bytes : int = 0) {
    if (m.anchor.id >= 0) {
        if (m.base != Reg.none || m.index != Reg.none) {
            panic("asm_x64: an address off a label has no registers")
        }
        db(a, ((reg & 7u) << 3u) | 5u)
        rel32_adjusted(a, m.anchor, m.disp - trailing_imm_bytes)
        return
    }
    let has_base = m.base != Reg.none
    let has_index = m.index != Reg.none
    let late = m.base == Reg.frame
    if ((has_base && !late && cls_of(m.base) != 3u) || (has_index && cls_of(m.index) != 3u)) {
        panic("asm_x64: an address is built of 64-bit registers")
    }
    if (has_index && idx_of(m.index) == 4u) {
        panic("asm_x64: rsp can not be an index")
    }
    let sib_index = has_index ? (uint(m.index) & 7u) : 4u
    let reg_bits = (reg & 7u) << 3u
    if (!has_base) {
        db(a, reg_bits | 4u)
        db(a, (scale_bits(m.scale) << 6u) | (sib_index << 3u) | 5u)
        dd(a, uint(m.disp))
        return
    }
    let base = uint(m.base) & 7u
    let mod = late ? 2u : ((m.disp == 0 && base != 5u) ? 0u : (fits8(m.disp) ? 1u : 2u))
    if (has_index || base == 4u) {
        db(a, (mod << 6u) | reg_bits | 4u)
        db(a, (scale_bits(m.scale) << 6u) | (sib_index << 3u) | base)
    } else {
        db(a, (mod << 6u) | reg_bits | base)
    }
    if (mod == 1u) {
        db(a, uint(m.disp))
    } elif (mod == 2u) {
        if (late) {
            a.frame_disps |> push(length(a.code))
        }
        dd(a, uint(m.disp))
    }
}

def private gp_head(var a : Asm; cls : uint; reg, index, rm : uint; force : bool; map : uint;
                    opcode : uint) {
    head(a, cls == 1u ? 0x66 : 0u, cls == 3u, reg, index, rm, force, map, opcode)
}

def private gp_reg(var a : Asm; map : uint; opcode : uint; cls : uint; reg : uint; rm : Reg;
                   force : bool = false) {
    gp_head(a, cls, reg, 0u, idx_of(rm), force || rex8(rm), map, opcode)
    modrm_reg(a, reg, idx_of(rm))
}

def private gp_mem(var a : Asm; map : uint; opcode : uint; cls : uint; reg : uint; m : Mem;
                   force : bool = false; trailing_imm_bytes : int = 0) {
    gp_head(a, cls, reg, ridx(m.index), ridx(m.base), force, map, opcode)
    modrm_mem(a, reg, m, trailing_imm_bytes)
}

//! how many bytes `imm_cls` lays for an operand of class `cls`
def private imm_cls_bytes(cls : uint) : int => cls == 0u ? 1 : (cls == 1u ? 2 : 4)

def private imm_cls(var a : Asm; cls : uint; imm : int) {
    if (cls == 0u) {
        db(a, uint(imm))
    } elif (cls == 1u) {
        dw(a, uint(imm))
    } else {
        dd(a, uint(imm))
    }
}

//! `op dst, src` over two registers of one size
def alu(var a : Asm; op : Alu; dst, src : Reg) {
    let c = pair_class(dst, src)
    gp_reg(a, 0u, wop(uint(op) << 3u, c), c, idx_of(src), dst, rex8(src))
}

def alu(var a : Asm; op : Alu; dst : Reg; src : Mem) {
    let c = gp_class(dst)
    gp_mem(a, 0u, wop((uint(op) << 3u) | 2u, c), c, idx_of(dst), src, rex8(dst))
}

def alu(var a : Asm; op : Alu; dst : Mem; src : Reg) {
    let c = gp_class(src)
    gp_mem(a, 0u, wop(uint(op) << 3u, c), c, idx_of(src), dst, rex8(src))
}

//! picks the sign-extended 8-bit immediate when it fits, then the
//! short accumulator form
def alu(var a : Asm; op : Alu; dst : Reg; imm : int) {
    let c = gp_class(dst)
    if (c != 0u && fits8(imm)) {
        gp_reg(a, 0u, 0x83, c, uint(op), dst)
        db(a, uint(imm))
    } elif (idx_of(dst) == 0u) {
        gp_head(a, c, 0u, 0u, 0u, false, 0u, wop((uint(op) << 3u) | 4u, c))
        imm_cls(a, c, imm)
    } else {
        gp_reg(a, 0u, wop(0x80, c), c, uint(op), dst)
        imm_cls(a, c, imm)
    }
}

//! `op dst, imm` in the 32-bit immediate form whatever the value;
//! answers the offset of the immediate for `patch32`
def alu_wide(var a : Asm; op : Alu; dst : Reg; imm : int) : int {
    let c = gp_class(dst)
    if (c < 2u) {
        panic("asm_x64: {dst} takes no 32-bit immediate")
    }
    gp_reg(a, 0u, 0x81, c, uint(op), dst)
    let at = length(a.code)
    dd(a, uint(imm))
    return at
}

def alu(var a : Asm; op : Alu; dst : Mem; imm : int) {
    let c = mem_class(dst)
    if (c != 0u && fits8(imm)) {
        gp_mem(a, 0u, 0x83, c, uint(op), dst, false, 1)
        db(a, uint(imm))
    } else {
        gp_mem(a, 0u, wop(0x80, c), c, uint(op), dst, false, imm_cls_bytes(c))
        imm_cls(a, c, imm)
    }
}

def mov(var a : Asm; dst, src : Reg) {
    let c = pair_class(dst, src)
    gp_reg(a, 0u, wop(0x88, c), c, idx_of(src), dst, rex8(src))
}

def mov(var a : Asm; dst : Reg; src : Mem) {
    let c = gp_class(dst)
    gp_mem(a, 0u, wop(0x8a, c), c, idx_of(dst), src, rex8(dst))
}

def mov(var a : Asm; dst : Mem; src : Reg) {
    let c = gp_class(src)
    gp_mem(a, 0u, wop(0x88, c), c, idx_of(src), dst, rex8(src))
}

//! a 64-bit register takes the sign-extended 32-bit form when the
//! value fits, the 10-byte form otherwise
def mov(var a : Asm; dst : Reg; imm : int64) {
    let c = gp_class(dst)
    let idx = idx_of(dst)
    if (c == 3u && fits32(imm)) {
        gp_reg(a, 0u, 0xc7, c, 0u, dst)
        dd(a, uint(imm))
    } elif (c == 3u) {
        gp_head(a, c, 0u, 0u, idx, false, 0u, 0xb8 | (idx & 7u))
        dq(a, uint64(imm))
    } else {
        gp_head(a, c, 0u, 0u, idx, rex8(dst), 0u, (c == 0u ? 0xb0 : 0xb8) | (idx & 7u))
        imm_cls(a, c, int(imm))
    }
}

def mov(var a : Asm; dst : Reg; imm : int) {
    mov(a, dst, int64(imm))
}

def mov(var a : Asm; dst : Reg; imm : uint64) {
    mov(a, dst, int64(imm))
}

def mov(var a : Asm; dst : Mem; imm : int) {
    let c = mem_class(dst)
    gp_mem(a, 0u, wop(0xc6, c), c, 0u, dst, false, imm_cls_bytes(c))
    imm_cls(a, c, imm)
}

def lea(var a : Asm; dst : Reg; src : Mem) {
    let c = gp_class(dst)
    if (c == 0u) {
        panic("asm_x64: lea takes no 8-bit destination")
    }
    gp_mem(a, 0u, 0x8d, c, idx_of(dst), src)
}

def test(var a : Asm; dst, src : Reg) {
    let c = pair_class(dst, src)
    gp_reg(a, 0u, wop(0x84, c), c, idx_of(src), dst, rex8(src))
}

def test(var a : Asm; dst : Reg; imm : int) {
    let c = gp_class(dst)
    if (idx_of(dst) == 0u) {
        gp_head(a, c, 0u, 0u, 0u, false, 0u, wop(0xa8, c))
    } else {
        gp_reg(a, 0u, wop(0xf6, c), c, 0u, dst)
    }
    imm_cls(a, c, imm)
}

//! two-operand signed multiply, `dst *= src`
def imul(var a : Asm; dst, src : Reg) {
    let c = pair_class(dst, src)
    gp_reg(a, 1u, 0xaf, c, idx_of(dst), src)
}

def imul(var a : Asm; dst : Reg; src : Mem) {
    gp_mem(a, 1u, 0xaf, gp_class(dst), idx_of(dst), src)
}

//! the index of the lowest set bit of `src` into `dst`, and of the
//! highest; of zero the answer is undefined
def bsf(var a : Asm; dst, src : Reg) {
    let c = pair_class(dst, src)
    gp_reg(a, 1u, 0xbc, c, idx_of(dst), src)
}

def bsr(var a : Asm; dst, src : Reg) {
    let c = pair_class(dst, src)
    gp_reg(a, 1u, 0xbd, c, idx_of(dst), src)
}

def private cnt_reg(var a : Asm; name : string; opcode : uint; dst, src : Reg) {
    let c = pair_class(dst, src)
    if (c < 2u) {
        panic("asm_x64: {name} is of 32 or 64 bits")
    }
    head(a, 0xf3, c == 3u, idx_of(dst), 0u, idx_of(src), false, 1u, opcode)
    modrm_reg(a, idx_of(dst), idx_of(src))
}

//! the number of set bits of `src` into `dst`, both 32 or both 64
//! bits
def popcnt(var a : Asm; dst, src : Reg) {
    cnt_reg(a, "popcnt", 0xb8, dst, src)
}

//! the number of zero bits below the lowest set bit of `src` into
//! `dst`, both 32 or both 64 bits; the width for zero. A CPU without
//! BMI1 runs it as `bsf`
def tzcnt(var a : Asm; dst, src : Reg) {
    cnt_reg(a, "tzcnt", 0xbc, dst, src)
}

//! the number of zero bits above the highest set bit of `src` into
//! `dst`, both 32 or both 64 bits; the width for zero. A CPU without
//! LZCNT runs it as `bsr`
def lzcnt(var a : Asm; dst, src : Reg) {
    cnt_reg(a, "lzcnt", 0xbd, dst, src)
}

//! three-operand signed multiply, `dst = src * imm`
def imul(var a : Asm; dst, src : Reg; imm : int) {
    let c = pair_class(dst, src)
    if (fits8(imm)) {
        gp_reg(a, 0u, 0x6b, c, idx_of(dst), src)
        db(a, uint(imm))
    } else {
        gp_reg(a, 0u, 0x69, c, idx_of(dst), src)
        imm_cls(a, c, imm)
    }
}

def unary(var a : Asm; op : Unary; dst : Reg) {
    let c = gp_class(dst)
    gp_reg(a, 0u, wop(uint(op) >> 3u, c), c, uint(op) & 7u, dst)
}

def unary(var a : Asm; op : Unary; dst : Mem) {
    let c = mem_class(dst)
    gp_mem(a, 0u, wop(uint(op) >> 3u, c), c, uint(op) & 7u, dst)
}

def shift(var a : Asm; op : Shift; dst : Reg; imm : int) {
    let c = gp_class(dst)
    if (imm == 1) {
        gp_reg(a, 0u, wop(0xd0, c), c, uint(op), dst)
    } else {
        gp_reg(a, 0u, wop(0xc0, c), c, uint(op), dst)
        db(a, uint(imm))
    }
}

//! shift by a register count, which x86 takes in `cl` only
def shift(var a : Asm; op : Shift; dst : Reg; count : Reg) {
    if (count != Reg.cl) {
        panic("asm_x64: a shift count register is cl")
    }
    let c = gp_class(dst)
    gp_reg(a, 0u, wop(0xd2, c), c, uint(op), dst)
}

def private movx(var a : Asm; opcode : uint; dst : Reg; src : Reg) {
    let sc = gp_class(src)
    if (sc > 1u || gp_class(dst) <= sc) {
        panic("asm_x64: {dst}, {src} is not a widening move")
    }
    gp_reg(a, 1u, opcode | sc, gp_class(dst), idx_of(dst), src)
}

def private movx(var a : Asm; opcode : uint; dst : Reg; src : Mem) {
    let sc = mem_class(src)
    if (sc > 1u || gp_class(dst) <= sc) {
        panic("asm_x64: {dst} from {src.bits} bits is not a widening move")
    }
    gp_mem(a, 1u, opcode | sc, gp_class(dst), idx_of(dst), src)
}

def movzx(var a : Asm; dst, src : Reg) {
    movx(a, 0xb6, dst, src)
}

def movzx(var a : Asm; dst : Reg; src : Mem) {
    movx(a, 0xb6, dst, src)
}

def movsx(var a : Asm; dst, src : Reg) {
    movx(a, 0xbe, dst, src)
}

def movsx(var a : Asm; dst : Reg; src : Mem) {
    movx(a, 0xbe, dst, src)
}

//! sign-extend a 32-bit register into a 64-bit one
def movsxd(var a : Asm; dst, src : Reg) {
    if (gp_class(dst) != 3u || gp_class(src) != 2u) {
        panic("asm_x64: movsxd takes a 64-bit destination and a 32-bit source")
    }
    gp_reg(a, 0u, 0x63, 3u, idx_of(dst), src)
}

def movsxd(var a : Asm; dst : Reg; src : Mem) {
    if (gp_class(dst) != 3u) {
        panic("asm_x64: movsxd takes a 64-bit destination")
    }
    gp_mem(a, 0u, 0x63, 3u, idx_of(dst), src)
}

def setcc(var a : Asm; cond : Cond; dst : Reg) {
    if (gp_class(dst) != 0u) {
        panic("asm_x64: setcc takes an 8-bit register")
    }
    gp_reg(a, 1u, 0x90 | uint(cond), 0u, 0u, dst)
}

def cmov(var a : Asm; cond : Cond; dst, src : Reg) {
    let c = pair_class(dst, src)
    gp_reg(a, 1u, 0x40 | uint(cond), c, idx_of(dst), src)
}

def cmov(var a : Asm; cond : Cond; dst : Reg; src : Mem) {
    gp_mem(a, 1u, 0x40 | uint(cond), gp_class(dst), idx_of(dst), src)
}

def private gp64_idx(r : Reg) : uint {
    if (gp_class(r) != 3u) {
        panic("asm_x64: {r} is not a 64-bit register")
    }
    return idx_of(r)
}

def push(var a : Asm; src : Reg) {
    let idx = gp64_idx(src)
    head(a, 0u, false, 0u, 0u, idx, false, 0u, 0x50 | (idx & 7u))
}

def pop(var a : Asm; dst : Reg) {
    let idx = gp64_idx(dst)
    head(a, 0u, false, 0u, 0u, idx, false, 0u, 0x58 | (idx & 7u))
}

def ret(var a : Asm) {
    db(a, 0xc3)
}

def nop(var a : Asm) {
    db(a, 0x90)
}

def int3(var a : Asm) {
    db(a, 0xcc)
}

//! sign-extend eax into edx:eax
def cdq(var a : Asm) {
    db(a, 0x99)
}

//! sign-extend rax into rdx:rax
def cqo(var a : Asm) {
    db(a, 0x48)
    db(a, 0x99)
}

def call(var a : Asm; target : Reg) {
    let idx = gp64_idx(target)
    head(a, 0u, false, 0u, 0u, idx, false, 0u, 0xff)
    modrm_reg(a, 2u, idx)
    a.call_end = length(a.code)
}

//! `call [m]`: a call through an address kept in memory
def call(var a : Asm; target : Mem) {
    gp_mem(a, 0u, 0xff, 2u, 2u, target)
    a.call_end = length(a.code)
}

def jmp(var a : Asm; target : Reg) {
    let idx = gp64_idx(target)
    head(a, 0u, false, 0u, 0u, idx, false, 0u, 0xff)
    modrm_reg(a, 4u, idx)
}

def new_label(var a : Asm) : Label {
    a.labels |> push(-1)
    return Label(id = length(a.labels) - 1)
}

//! from here on, a change to a label that exists now is noted, so
//! `restore_labels` can take it back
def note_labels(var a : Asm) {
    a.undo_below = length(a.labels)
    a.undo |> clear()
}

//! drops every label made since `note_labels` and gives every earlier
//! one the state it had then
def restore_labels(var a : Asm) {
    var at = length(a.undo) - 1
    while (at >= 0) {
        a.labels[a.undo[at].id] = a.undo[at].state
        at --
    }
    a.labels |> resize(a.undo_below)
    a.undo |> clear()
}

def private set_label(var a : Asm; id, state : int) {
    if (id < a.undo_below) {
        a.undo |> push((id = id, state = a.labels[id]))
    }
    a.labels[id] = state
}

def private read32(a : Asm; at : int) : int =>
    int(uint(a.code[at]) | (uint(a.code[at + 1]) << 8u) | (uint(a.code[at + 2]) << 16u)
        | (uint(a.code[at + 3]) << 24u))

//! the instructions that do nothing, by length: one of each is how
//! the processor's makers pad code
let private NOPS = fixed_array(
    fixed_array(0x90, 0, 0, 0, 0, 0, 0, 0, 0),
    fixed_array(0x66, 0x90, 0, 0, 0, 0, 0, 0, 0),
    fixed_array(0x0f, 0x1f, 0x00, 0, 0, 0, 0, 0, 0),
    fixed_array(0x0f, 0x1f, 0x40, 0x00, 0, 0, 0, 0, 0),
    fixed_array(0x0f, 0x1f, 0x44, 0x00, 0x00, 0, 0, 0, 0),
    fixed_array(0x66, 0x0f, 0x1f, 0x44, 0x00, 0x00, 0, 0, 0),
    fixed_array(0x0f, 0x1f, 0x80, 0x00, 0x00, 0x00, 0x00, 0, 0),
    fixed_array(0x0f, 0x1f, 0x84, 0x00, 0x00, 0x00, 0x00, 0x00, 0),
    fixed_array(0x66, 0x0f, 0x1f, 0x84, 0x00, 0x00, 0x00, 0x00, 0x00))

//! pads the code until its length is a multiple of `to`, a power of
//! two: with instructions that do nothing, or with `int3` where the
//! padding is never `reached`
def align(var a : Asm; to : int; reached : bool = true) {
    var left = (to - (length(a.code) & (to - 1))) & (to - 1)
    if (!reached) {
        let at = length(a.code)
        a.code |> resize(at + left)
        for (i in range(left)) {
            a.code[at + i] = 0xccu8
        }
        return
    }
    while (left > 0) {
        let n = min(left, 9)
        for (i in range(n)) {
            db(a, NOPS[n - 1][i])
        }
        left -= n
    }
}

//! adds `by` to the 32-bit value at `at`
def shift32(var a : Asm; at : int; by : int) {
    patch32(a, at, read32(a, at) + by)
}

//! overwrites the 32-bit value at offset `at`
def patch32(var a : Asm; at : int; v : int) {
    store(a, at, v)
}

//! places the label at the current offset and patches every jump
//! already emitted to it
def bind(var a : Asm; l : Label) {
    bind_to(a, l, length(a.code))
}

//! binds a label to an offset already emitted: for code whose label
//! is only safe to resolve once the code is known to stay
def bind_to(var a : Asm; l : Label; at : int) {
    let state = a.labels[l.id]
    if (state >= 0) {
        panic("asm_x64: label {l.id} is bound twice")
    }
    var fix = -state - 2
    while (fix >= 0) {
        let next = read32(a, fix)
        patch32(a, fix, at - (fix + 4) + (a.rel_adjust?[fix] ?? 0))
        fix = next
    }
    set_label(a, l.id, at)
    if (at > a.bound_last) {
        a.bound_last = at
    }
}

//! takes back a near jump to `target`, and the `nop` that parts it
//! from a call, when it is the last thing in the code, `target` is
//! not bound yet and no label is bound after the jump; true when it
//! did
def drop_jump(var a : Asm; target : Label) : bool {
    let state = a.labels[target.id]
    let field = length(a.code) - 4
    return false if (state >= 0 || field < 1 || -state - 2 != field || a.code[field - 1] != 0xe9u8
                     || a.bound_last > field - 1)
    set_label(a, target.id, -read32(a, field) - 2)
    let parted = a.parted_at != 0 && a.parted_at == field - 2
    a.code |> resize(parted ? field - 2 : field - 1)
    return true
}

//! the offset a bound label sits at
def label_offset(a : Asm; l : Label) : int {
    let state = a.labels[l.id]
    if (state < 0) {
        panic("asm_x64: label {l.id} is not bound")
    }
    return state
}

//! the label's distance from the end of the 4 bytes, plus `adjust`
def private rel32_adjusted(var a : Asm; l : Label; adjust : int) {
    let state = a.labels[l.id]
    let at = length(a.code)
    if (adjust != 0) {
        a.rel_adjust |> insert(at, adjust)
    } elif (!empty(a.rel_adjust)) {
        a.rel_adjust |> erase(at)
    }
    if (state >= 0) {
        dd(a, uint(state - (at + 4) + adjust))
    } else {
        dd(a, uint(-state - 2))
        set_label(a, l.id, -(at + 2))
    }
}

def rel32(var a : Asm; l : Label) {
    rel32_adjusted(a, l, 0)
}


//! true when the label is bound within reach of a 2-byte short jump
//! emitted here
def private short_reach(a : Asm; l : Label) : bool {
    let state = a.labels[l.id]
    return state >= 0 && fits8(state - (length(a.code) + 2))
}

//! a jump back to a bound label in reach takes the 2-byte form,
//! `short_op` and a rel8; every other jump is `near`, one or two
//! opcode bytes, and a rel32
def private branch(var a : Asm; short_op, near : uint; target : Label) {
    if (short_reach(a, target)) {
        let disp = a.labels[target.id] - (length(a.code) + 2)
        db(a, short_op)
        db(a, uint(disp))
    } else {
        if (near > 0xffu) {
            db(a, near >> 8u)
        }
        db(a, near & 0xffu)
        rel32(a, target)
    }
}

//! a jump that starts at the return address of a call reads as the
//! end of a function to the unwinder of Windows, which then takes the
//! wrong frame, so a `nop` parts the two
def jmp(var a : Asm; target : Label) {
    let parted = a.call_end != 0 && a.call_end == length(a.code)
    a.parted_at = parted ? a.call_end : 0
    if (parted) {
        nop(a)
    }
    branch(a, 0xebu, 0xe9u, target)
}

def jcc(var a : Asm; cond : Cond; target : Label) {
    branch(a, 0x70u | uint(cond), 0x0f80u | uint(cond), target)
}

def call(var a : Asm; target : Label) {
    db(a, 0xe8)
    rel32(a, target)
    a.call_end = length(a.code)
}

//! `lea dst, [rip + target]`: the address of a label, which is how
//! code reaches data kept in the blob
def lea(var a : Asm; dst : Reg; target : Label) {
    if (gp_class(dst) != 3u) {
        panic("asm_x64: lea of a label takes a 64-bit destination")
    }
    head(a, 0u, true, idx_of(dst), 0u, 0u, false, 0u, 0x8d)
    db(a, ((idx_of(dst) & 7u) << 3u) | 5u)
    rel32(a, target)
}

def is_bound(a : Asm; l : Label) : bool => a.labels[l.id] >= 0

//! the old floating point stack, kept for the one thing no SSE
//! instruction does: an exact remainder. `fld m` pushes the float or
//! the double at `m`
def fld(var a : Asm; src : Mem) {
    gp_mem(a, 0u, src.bits == 64 ? 0xdd : 0xd9, 2u, 0u, src)
}

//! `fstp m` pops the top of the stack into the float or the double at
//! `m`
def fstp(var a : Asm; dst : Mem) {
    gp_mem(a, 0u, dst.bits == 64 ? 0xdd : 0xd9, 2u, 3u, dst)
}

//! `fprem`: the top of the stack becomes its remainder by the one
//! under it, or a part of the way there: the C2 flag of the status
//! word stays set until it is the remainder
def fprem(var a : Asm) {
    db(a, 0xd9)
    db(a, 0xf8)
}

//! `fnstsw ax`: the status word into ax; C2 is bit 10
def fnstsw_ax(var a : Asm) {
    db(a, 0xdf)
    db(a, 0xe0)
}

//! `fstp st(1)`: pops the top of the stack over the one under it
def fstp_st1(var a : Asm) {
    db(a, 0xdd)
    db(a, 0xd9)
}

//! `prefetcht0`: a hint to bring the line at `src` into every cache
//! level; it never faults
def prefetcht0(var a : Asm; src : Mem) {
    head(a, 0u, false, 1u, ridx(src.index), ridx(src.base), false, 1u, 0x18)
    modrm_mem(a, 1u, src)
}


//! code and the data after it never share a page, the unit the
//! system protects
let PAGE_BYTES = 4096

//! 8 bytes that hold the address of the label `l` once the code is
//! in its memory
def dq_address(var a : Asm; l : Label) {
    a.label_addresses |> push((at = length(a.code), target = l))
    dq(a, 0ul)
}

//! where the data after `code_size` bytes of code starts: the next
//! page
def data_start(code_size : int) : int => round_up(code_size, PAGE_BYTES)

def data_bytes(n : NativeCode) : int => n.code_size < n.size ? n.size - data_start(n.code_size) : 0

//! makes the first `code_size` bytes (0: all) executable; from the
//! next page the data stays writable
def make_native(a : Asm; var ctx : Context; code_size : int = 0) : NativeCode {
    for (state in a.labels) {
        if (state < -1) {
            panic("asm_x64: a jump names a label that was never bound")
        }
    }
    let size = length(a.code)
    if (size == 0) {
        panic("asm_x64: no code to make native")
    }
    var code = alloc_jit_code(uint64(size), ctx)
    if (code == null) {
        panic("asm_x64: no executable memory on this platform")
    }
    let text = code_size == 0 ? size : code_size
    if (text < 0 || text > size || (text < size && data_start(text) > size)) {
        panic("asm_x64: the code ends at {text} of {size} bytes, with no page after it")
    }
    unsafe {
        memcpy(code, addr(a.code[0]), size)
        for (w in a.label_addresses) {
            var word = reinterpret<uint64?>(intptr(code) + uint64(w.at))
            *word = intptr(code) + uint64(label_offset(a, w.target))
        }
        if (!protect_jit_code(code, uint64(text < size ? data_start(text) : size))) {
            panic("asm_x64: can not make the code executable")
        }
    }
    return NativeCode(code = code, size = size, code_size = text)
}

def add_unwind(n : NativeCode; offset : int; count : int; var ctx : Context) : bool {
    unsafe {
        let frames = reinterpret<void?>(intptr(n.code) + uint64(offset))
        return add_jit_unwind(n.code, frames, uint(count), ctx)
    }
}
