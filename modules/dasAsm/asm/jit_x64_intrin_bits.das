options gen2
options indenting = 4

module jit_x64_intrin_bits shared public

require asm/asm_x64
require asm/asm_x64_vec
require asm/jit_x64_frame
require daslib/ast_boost
require daslib/rtti

//! the intrinsics of bits: scans for the lowest and the highest set
//! bit, the count of set bits, the full product of two 64-bit
//! numbers, and the runtime's hashes of strings and numbers

//! goes right after `bsf` or `bsr`: a scan of zero sets ZF and leaves
//! `r` undefined
def private scan_of_zero_gives(var f : JitFrame; r : Reg; bits, value : int) {
    let if_zero = gp(bits, index_of(Reg.rcx))
    f.prog.a |> mov(if_zero, value)
    f.prog.a |> cmov(Cond.e, r, if_zero)
}

//! `ctz`, `clz` and `popcnt` of a 32- or 64-bit number; of zero,
//! `ctz` and `clz` give the width
def bit_scan(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (length(expr.arguments) != 1)
    let bits = scalar_bits(expr.arguments[0]._type)
    return false if (bits != 32 && bits != 64)
    let d = f->own_reg(f->take(expr.arguments[0]))
    let r = gp(bits, index_of(d))
    if (expr.func.name == "ctz") {
        if (f.prog.features.bmi) {
            f.prog.a |> tzcnt(r, r)
        } else {
            f.prog.a |> bsf(r, r)
            f |> scan_of_zero_gives(r, bits, bits)
        }
    } elif (expr.func.name == "clz") {
        if (f.prog.features.lzcnt) {
            f.prog.a |> lzcnt(r, r)
        } else {
            f.prog.a |> bsr(r, r)
            f |> scan_of_zero_gives(r, bits, bits ^ (bits - 1))
            f.prog.a |> alu(Alu.xor, r, bits - 1)
        }
    } else {
        f.prog.a |> popcnt(r, r)
    }
    f->finish(expr, d, bits)
    return true
}

//! `mul128`: the 128-bit product of two 64-bit numbers, its low half
//! in the first lane of the range and its high half in the second
def wide_product(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (length(expr.arguments) != 2 || scalar_bits(expr.arguments[0]._type) != 64
                     || scalar_bits(expr.arguments[1]._type) != 64)
    let a = f->take(expr.arguments[0])
    let b = f->take(expr.arguments[1])
    f->load(Reg.rax, a)
    f->load(Reg.rcx, b)
    f->release(a)
    f->release(b)
    f.prog.a |> unary(Unary.mul, Reg.rcx)
    let d = f->alloc(32, true)
    f.prog.a |> movd(d, Reg.rax)
    f.prog.a |> movd(Reg.xmm1, Reg.rdx)
    f.prog.a |> shufps(d, Reg.xmm1, 68)
    f->finish(expr, d, 128, 4)
    return true
}

let private FNV_BASIS = 14695981039346656037ul
let private FNV_PRIME = 1099511628211ul
let private WY_P0 = 0xa0761d6478bd642ful
let private WY_P1 = 0xe7037ed1a0b428dbul
let private WY_SEED = 0x1234567890abcdeful

def private wymix(a, b : uint64) : uint64 {
    let r = mul128(a, b)
    return r.x ^ r.y
}

//! the seed the runtime's hash of a number starts its last round from
let private WY_SEEDED = WY_SEED ^ wymix(WY_SEED ^ WY_P0, WY_P1)

//! the bytes the runtime's hash of a number reads, none for a type it
//! does not hash that way
def private hashed_bytes(t : TypeDeclPtr) : int {
    let b = t.baseType
    return 1 if (b == Type.tInt8 || b == Type.tUInt8)
    return 2 if (b == Type.tInt16 || b == Type.tUInt16)
    return 4 if (b == Type.tInt || b == Type.tUInt || b == Type.tFloat)
    return 8 if (b == Type.tInt64 || b == Type.tUInt64 || b == Type.tDouble || b == Type.tPointer)
    return 0
}

//! `hash` of a string or a number, as the runtime computes it: the
//! string's FNV-1a over pairs of bytes, the number's wyhash of its
//! bytes. das_string and the hash of any value stay calls. Told by
//! the overload's parameter, not the argument: a pointer the caller
//! may write through goes to the overload that hashes what it points
//! at
def hash_of(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (length(expr.arguments) != 1)
    let taken = expr.func.arguments[0]._type
    let len = hashed_bytes(taken)
    return false if (len == 0 && taken.baseType != Type.tString)
    let v = f->take(expr.arguments[0])
    if (len == 0) {
        f->load(ADDR, v)
        string_hash(f.prog.a)
    } else {
        f->load(gp(len == 8 ? 64 : 32, 0), v)
        number_rounds(f.prog.a, len)
    }
    f->release(v)
    f->result(expr, Reg.rax, 64)
    return true
}

//! the hash of the string at ADDR into rax: FNV-1a over its bytes in
//! pairs, the pair holding the zero last, the basis for null. Each
//! byte is read alone, so nothing past the zero is read
def private string_hash(var a : Asm) {
    let next = new_label(a)
    let done = new_label(a)
    a |> mov(Reg.rax, FNV_BASIS)
    a |> test(ADDR, ADDR)
    a |> jcc(Cond.e, done)
    a |> mov(Reg.rdx, FNV_PRIME)
    a |> bind(next)
    a |> movzx(Reg.ecx, byte_ptr(mem(ADDR)))
    a |> test(Reg.ecx, Reg.ecx)
    a |> jcc(Cond.e, done)
    a |> alu(Alu.xor, Reg.rax, Reg.rcx)
    a |> movzx(Reg.ecx, byte_ptr(mem(ADDR, 1)))
    a |> shift(Shift.shl, Reg.ecx, 8)
    a |> alu(Alu.xor, Reg.rax, Reg.rcx)
    a |> imul(Reg.rax, Reg.rdx)
    a |> test(Reg.ecx, Reg.ecx)
    a |> jcc(Cond.e, done)
    a |> alu(Alu.add, ADDR, 2)
    a |> jmp(next)
    a |> bind(done)
    never_0_or_1(a)
}

//! the runtime's hash of the `len` low bytes of rax, into rax: wyhash
//! of them with the runtime's seed, 0 or 1 replaced by the prime
def private number_rounds(var a : Asm; len : int) {
    if (len == 1) {
        a |> movzx(Reg.eax, Reg.al)
        a |> imul(Reg.ecx, Reg.eax, 65793)
    } elif (len == 2) {
        a |> movzx(Reg.eax, Reg.ax)
        a |> mov(Reg.ecx, Reg.eax)
        a |> shift(Shift.shr, Reg.ecx, 8)
        a |> imul(Reg.ecx, Reg.ecx, 257)
        a |> movzx(Reg.edx, Reg.al)
        a |> shift(Shift.shl, Reg.edx, 16)
        a |> alu(Alu.or, Reg.ecx, Reg.edx)
    } elif (len == 4) {
        a |> mov(Reg.rcx, Reg.rax)
        a |> shift(Shift.shl, Reg.rcx, 32)
        a |> alu(Alu.or, Reg.rax, Reg.rcx)
        a |> mov(Reg.rcx, Reg.rax)
    } else {
        a |> mov(Reg.rcx, Reg.rax)
        a |> shift(Shift.rol, Reg.rcx, 32)
    }
    if (len <= 2) {
        a |> mov(Reg.rax, WY_SEEDED)
    } else {
        a |> mov(Reg.rdx, WY_SEEDED)
        a |> alu(Alu.xor, Reg.rax, Reg.rdx)
    }
    a |> mov(Reg.rdx, WY_P1)
    a |> alu(Alu.xor, Reg.rcx, Reg.rdx)
    a |> unary(Unary.mul, Reg.rcx)
    a |> mov(Reg.rcx, WY_P0 ^ uint64(len))
    a |> alu(Alu.xor, Reg.rax, Reg.rcx)
    a |> mov(Reg.rcx, WY_P1)
    a |> alu(Alu.xor, Reg.rcx, Reg.rdx)
    a |> unary(Unary.mul, Reg.rcx)
    a |> alu(Alu.xor, Reg.rax, Reg.rdx)
    never_0_or_1(a)
}

//! the hash in rax as the runtime answers it: never 0 or 1, which it
//! keeps for itself, but the prime in their place
def private never_0_or_1(var a : Asm) {
    let kept = new_label(a)
    a |> alu(Alu.cmp, Reg.rax, 1)
    a |> jcc(Cond.a, kept)
    a |> mov(Reg.rax, FNV_PRIME)
    a |> bind(kept)
}
