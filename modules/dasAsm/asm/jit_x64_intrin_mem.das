options gen2
options indenting = 4

module jit_x64_intrin_mem shared public

require asm/asm_x64
require asm/jit_x64_frame
require daslib/ast_boost

//! the intrinsics of memory: pointer arithmetic, copies and fills,
//! the length and emptiness of strings and containers, and a
//! variant's case

//! `value * stride` into rcx, as the runtime's function computes it:
//! a product in the width of `value`, then widened by the sign of its
//! type
def private pointer_bytes(var f : JitFrame; value, stride : Expression const?) {
    let v = f->take(value)
    let s = f->take(stride)
    let count = gp(v.bits, 1)
    f->load(count, v)
    if (v.bits == 64 && s.kind != LocKind.imm) {
        f->load(Reg.edx, s)
        f.prog.a |> movsxd(Reg.rdx, Reg.edx)
        f.prog.a |> imul(Reg.rcx, Reg.rdx)
    } elif (s.kind != LocKind.imm || s.imm != 1l) {
        f->imul_loc(count, s)
    }
    if (v.bits == 32 && is_signed(value._type)) {
        f.prog.a |> movsxd(Reg.rcx, Reg.ecx)
    }
    f->release(v)
    f->release(s)
}

//! the place of the pointer a builtin changes: the register it lives
//! in, or memory; none with the function failed when it has no such
//! place
def private pointer_target(var f : JitFrame; expr : ExprCall const?) : Loc {
    let held = f->take_loc(expr.arguments[0])
    return held if (held.homed)
    let target = f->direct(held)
    if (target.kind != LocKind.mem) {
        f->fail("{expr.name} of a pointer with no place in memory", expr.at)
        return Loc()
    }
    return target
}

//! `p + n` and `p - n`: the pointer moved by `n` elements of `stride`
//! bytes
def pointer_step(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (length(expr.arguments) != 3 || !is_whole(expr.arguments[1]._type)
                     || scalar_bits(expr.arguments[2]._type) != 32)
    let d = f->own_reg(f->take(expr.arguments[0]))
    pointer_bytes(f, expr.arguments[1], expr.arguments[2])
    f.prog.a |> alu(expr.func.name == "i_das_ptr_sub" ? Alu.sub : Alu.add, d, Reg.rcx)
    f->finish(expr, d, 64)
    return true
}

//! `p += n` and `p -= n`: the pointer in memory moves by `n`
//! elements. The bytes are computed first: reaching the pointer may
//! go through ADDR, which the next value read would take
def pointer_move(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (length(expr.arguments) != 3 || !is_whole(expr.arguments[1]._type)
                     || scalar_bits(expr.arguments[2]._type) != 32)
    pointer_bytes(f, expr.arguments[1], expr.arguments[2])
    let target = pointer_target(f, expr)
    return true if (target.kind == LocKind.none)
    move_pointer(f, target, expr.func.name == "i_das_ptr_set_sub" ? Alu.sub : Alu.add,
                 Loc(kind = LocKind.reg, reg = Reg.rcx, bits = 64))
    f->done(expr)
    return true
}

//! the pointer at `target` moves by `by`: a constant number of bytes,
//! or the bytes in rcx
def private move_pointer(var f : JitFrame; target : Loc; op : Alu; by : Loc) {
    let fixed = by.kind == LocKind.imm
    if (target.homed && fixed) {
        f.prog.a |> alu(op, target.reg, int(by.imm))
    } elif (target.homed) {
        f.prog.a |> alu(op, target.reg, Reg.rcx)
    } elif (fixed) {
        f.prog.a |> alu(op, sized(target.mem, 64), int(by.imm))
    } else {
        f.prog.a |> alu(op, target.mem, Reg.rcx)
    }
    f->release(target)
}

//! `p++` and `p--`: the pointer in memory moves by `stride` bytes
def pointer_bump(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (length(expr.arguments) != 2 || scalar_bits(expr.arguments[1]._type) != 32)
    let s = f->take(expr.arguments[1])
    if (s.kind != LocKind.imm) {
        f->load(Reg.ecx, s)
        f.prog.a |> movsxd(Reg.rcx, Reg.ecx)
    }
    f->release(s)
    let target = pointer_target(f, expr)
    return true if (target.kind == LocKind.none)
    move_pointer(f, target, expr.func.name == "i_das_ptr_dec" ? Alu.sub : Alu.add, s)
    f->done(expr)
    return true
}

//! `p - q`: the bytes between two pointers divided by `stride`, a
//! signed division as the runtime's function does it
def pointer_distance(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (length(expr.arguments) != 3 || scalar_bits(expr.arguments[2]._type) != 32)
    let a = f->take(expr.arguments[0])
    let b = f->take(expr.arguments[1])
    let s = f->take(expr.arguments[2])
    f->load(Reg.rax, a)
    f->alu_loc(Alu.sub, Reg.rax, b)
    if (s.kind != LocKind.imm || s.imm != 1l) {
        f->load(Reg.ecx, s)
        f.prog.a |> movsxd(Reg.rcx, Reg.ecx)
        f.prog.a |> cqo()
        f.prog.a |> unary(Unary.idiv, Reg.rcx)
    }
    f->release(a)
    f->release(b)
    f->release(s)
    f->result(expr, Reg.rax, 64)
    return true
}

//! `length` of a dynamic array: the size field of its header
def array_length(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (length(expr.arguments) != 1 || expr.arguments[0]._type.baseType != Type.tArray)
    let l = f->take_ref(expr.arguments[0])
    let d = f->alloc(32, false)
    f->address(Reg.rax, l)
    f->release(l)
    f.prog.a |> mov(d, mem(Reg.rax, ARRAY_SIZE))
    f->finish(expr, d, 32)
    return true
}
