options gen2
options force_inscope_pod
options indenting = 4

module jit_x64_intrin_mem shared public

require asm/asm_x64
require asm/asm_x64_vec
require asm/jit_x64_frame
require daslib/ast_boost
require daslib/rtti

//! the intrinsics of memory: pointer arithmetic, copies and fills,
//! the length and emptiness of strings and containers, and a
//! variant's case

//! `value * stride` as the runtime has it, in `value`'s width and
//! widened by the sign of its type: in rcx, or in the register
//! `value` lives in when that is the product already
def private pointer_bytes(var f : JitFrame; value, stride : Expression const?) : Reg {
    let v = f->take_operand(value)
    let s = f->take(stride)
    if (v.homed && v.bits == 64 && s.kind == LocKind.imm && s.imm == 1l) {
        f->release(s)
        return v.reg
    }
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
    return Reg.rcx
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
    let by = pointer_bytes(f, expr.arguments[1], expr.arguments[2])
    f.prog.a |> alu(expr.func.name == "i_das_ptr_sub" ? Alu.sub : Alu.add, d, by)
    f->finish(expr, d, 64)
    return true
}

//! `p += n` and `p -= n`: the pointer moves by `n` elements. Bytes
//! not constant are computed first: reaching the pointer may go
//! through ADDR, which the next value read would take
def pointer_move(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (length(expr.arguments) != 3 || !is_whole(expr.arguments[1]._type)
                     || scalar_bits(expr.arguments[2]._type) != 32)
    let v = f->peek(expr.arguments[1])
    let s = f->peek(expr.arguments[2])
    let bytes = v.imm * s.imm
    let fixed = (v.kind == LocKind.imm && s.kind == LocKind.imm && fits32(v.imm) && fits32(bytes)
                 && (v.imm >= 0l || is_signed(expr.arguments[1]._type)))
    var by = Loc(kind = LocKind.reg, reg = Reg.rcx, bits = 64)
    if (fixed) {
        f->release(f->take(expr.arguments[1]))
        f->release(f->take(expr.arguments[2]))
        by = Loc(kind = LocKind.imm, imm = bytes, bits = 64)
    } else {
        by.reg = pointer_bytes(f, expr.arguments[1], expr.arguments[2])
    }
    let target = pointer_target(f, expr)
    return true if (target.kind == LocKind.none)
    move_pointer(f, target, expr.func.name == "i_das_ptr_set_sub" ? Alu.sub : Alu.add, by)
    f->done(expr)
    return true
}

//! the pointer at `target` moves by `by`: a constant number of bytes,
//! or the bytes in a register
def private move_pointer(var f : JitFrame; target : Loc; op : Alu; by : Loc) {
    let fixed = by.kind == LocKind.imm
    if (target.homed && fixed) {
        f.prog.a |> alu(op, target.reg, int(by.imm))
    } elif (target.homed) {
        f.prog.a |> alu(op, target.reg, by.reg)
    } elif (fixed) {
        f.prog.a |> alu(op, sized(target.mem, 64), int(by.imm))
    } else {
        f.prog.a |> alu(op, target.mem, by.reg)
    }
    f->release(target)
}

//! `p++` and `p--`: the pointer moves by `stride` bytes
def pointer_bump(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (length(expr.arguments) != 2 || scalar_bits(expr.arguments[1]._type) != 32)
    var s = f->take(expr.arguments[1])
    f->release(s)
    if (s.kind != LocKind.imm) {
        f->load(Reg.ecx, s)
        f.prog.a |> movsxd(Reg.rcx, Reg.ecx)
        s = Loc(kind = LocKind.reg, reg = Reg.rcx, bits = 64)
    }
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

//! `length` of a dynamic array or a table: the size field of the
//! header a table shares with an array. Of a string: `string_length`
def length_of(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (empty(expr.arguments))
    let t = expr.arguments[0]._type.baseType
    if (t == Type.tString) {
        string_length(f, expr)
        return true
    }
    return false if (length(expr.arguments) != 1 || (t != Type.tArray && t != Type.tTable))
    let l = f->take_ref(expr.arguments[0])
    let d = f->alloc(32, false)
    f->address(Reg.rax, l)
    f->release(l)
    f.prog.a |> mov(d, mem(Reg.rax, ARRAY_SIZE))
    f->finish(expr, d, 32)
    return true
}

//! the bytes of a string before its zero, as strlen counts them, and
//! none for a null string. Each 16 bytes are read whole from a
//! 16-byte boundary, which never crosses into the next page
def private string_length(var f : JitFrame; expr : ExprCall const?) {
    for (i in range(1, length(expr.arguments))) {
        f->release(f->take(expr.arguments[i]))
    }
    let s = f->take(expr.arguments[0])
    f->load(Reg.rax, s)
    f->release(s)
    scan_for_zero(f.prog.a)
    f->result(expr, Reg.ecx, 32)
}

//! the length of the string at rax into ecx: zero for null, else the
//! bytes up to the first zero one, found 16 aligned bytes at a time
def private scan_for_zero(var a : Asm) {
    let next = new_label(a)
    let first = new_label(a)
    let done = new_label(a)
    let mask = gp(32, index_of(ADDR))
    a |> alu(Alu.xor, Reg.ecx, Reg.ecx)
    a |> test(Reg.rax, Reg.rax)
    a |> jcc(Cond.e, done)
    a |> mov(Reg.rdx, Reg.rax)
    a |> alu(Alu.and, Reg.rdx, -16)
    a |> sse(Sse.pxor, Reg.xmm0, Reg.xmm0)
    zero_bytes_mask(a, mask)
    a |> mov(Reg.ecx, Reg.eax)
    a |> alu(Alu.and, Reg.ecx, 15)
    a |> shift(Shift.shr, mask, Reg.cl)
    a |> test(mask, mask)
    a |> jcc(Cond.ne, first)
    a |> bind(next)
    a |> alu(Alu.add, Reg.rdx, 16)
    zero_bytes_mask(a, mask)
    a |> test(mask, mask)
    a |> jcc(Cond.e, next)
    a |> bsf(mask, mask)
    a |> alu(Alu.sub, Reg.rdx, Reg.rax)
    a |> alu(Alu.add, Reg.edx, mask)
    a |> mov(Reg.ecx, Reg.edx)
    a |> jmp(done)
    a |> bind(first)
    a |> bsf(Reg.ecx, mask)
    a |> bind(done)
}

//! a bit in `mask` for each zero byte of the 16 at the address in
//! rdx, with xmm0 zero
def private zero_bytes_mask(var a : Asm; mask : Reg) {
    a |> sse(Sse.movdqa, Reg.xmm1, mem(Reg.rdx))
    a |> sse(Sse.pcmpeqb, Reg.xmm1, Reg.xmm0)
    a |> sse(Sse.pmovmskb, mask, Reg.xmm1)
}

//! `empty` of a string: null, or a zero first byte. Of a dynamic
//! array or a table: a size of zero
def is_empty(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (length(expr.arguments) != 1)
    let t = expr.arguments[0]._type.baseType
    if (t == Type.tString) {
        let s = f->take(expr.arguments[0])
        f->load(Reg.rax, s)
        f->release(s)
        let done = new_label(f.prog.a)
        f.prog.a |> test(Reg.rax, Reg.rax)
        f.prog.a |> jcc(Cond.e, done)
        f.prog.a |> alu(Alu.cmp, byte_ptr(mem(Reg.rax)), 0)
        f.prog.a |> bind(done)
    } elif (t == Type.tArray || t == Type.tTable) {
        let l = f->take_ref(expr.arguments[0])
        f->address(Reg.rax, l)
        f->release(l)
        f.prog.a |> alu(Alu.cmp, qword_ptr(mem(Reg.rax, ARRAY_SIZE)), 0)
    } else {
        return false
    }
    f.prog.a |> setcc(Cond.e, Reg.al)
    f.prog.a |> movzx(Reg.eax, Reg.al)
    f->result(expr, Reg.eax, 8)
    return true
}

//! the byte count of a copy when the call names it as a constant, and
//! -1 when it does not
def private constant_bytes(var f : JitFrame; size : Expression const?) : int64 {
    let l = f->peek(size)
    return -1l if (l.kind != LocKind.imm)
    return constant_value(l.imm, scalar_bits(size._type), is_signed(size._type))
}

//! true for a `memcpy`, a `memmove` or a `memset8` of the constant
//! size `bytes`, -1 for none, that is copied or filled in place: up
//! to 32 bytes of a memmove, 128 of the other two
def copies_in_place(name : string; bytes : int64) : bool =>
    bytes >= 0l && bytes <= (name == "memmove" ? 32l : 128l)

//! `memcpy` and `memmove` of a constant size: the moves the runtime's
//! memcpy and memmove make, inline. Up to 32 bytes every byte is read
//! before the first is written, so the two places may overlap; a
//! memcpy goes on to 128 bytes. Any other size is the runtime's call
def mem_copy(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (length(expr.arguments) != 3)
    let n = constant_bytes(f, expr.arguments[2])
    return false if (!copies_in_place(string(expr.func.name), n))
    let size = f->take(expr.arguments[2])
    let dst = f->take(expr.arguments[0])
    let src = f->take(expr.arguments[1])
    f->load(Reg.rax, src)
    f->load(ADDR, dst)
    f->release(size)
    f->release(dst)
    f->release(src)
    if (n <= 32l) {
        copy_through_registers(f.prog.a, int(n))
    } else {
        f->copy_bytes(Loc(kind = LocKind.ind, reg = ADDR), Loc(kind = LocKind.ind, reg = Reg.rax),
                      int(n))
    }
    f->done(expr)
    return true
}

//! `n` bytes, 32 at most, from the address in rax to the address in
//! ADDR, read whole before the first is written: one move of the
//! widest piece that fits, or two that overlap when `n` is not one
def private copy_through_registers(var a : Asm; n : int) {
    return if (n == 0)
    var w = 16
    while (w > n) {
        w /= 2
    }
    let tail = n - w
    if (w == 16) {
        a |> sse(Sse.movups, Reg.xmm0, mem(Reg.rax))
        if (tail != 0) {
            a |> sse(Sse.movups, Reg.xmm1, mem(Reg.rax, tail))
        }
        a |> sse_store(Sse.movups, mem(ADDR), Reg.xmm0)
        if (tail != 0) {
            a |> sse_store(Sse.movups, mem(ADDR, tail), Reg.xmm1)
        }
        return
    }
    let bits = w * 8
    a |> mov(gp(bits, 1), mem(Reg.rax))
    if (tail != 0) {
        a |> mov(gp(bits, 2), mem(Reg.rax, tail))
    }
    a |> mov(mem(ADDR), gp(bits, 1))
    if (tail != 0) {
        a |> mov(mem(ADDR, tail), gp(bits, 2))
    }
}

//! `memset8` to `memset128`: `count` copies of the value at the
//! pointer, as the runtime's fills leave them. The value is repeated
//! across xmm0 and written 16 bytes at a time, then the tail. A
//! memset8 is inline only for a constant count up to 128 bytes, as
//! the runtime's is libc's memset
def mem_fill(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (length(expr.arguments) != 3 || scalar_bits(expr.arguments[2]._type) != 32)
    let width = expr.arguments[1]._type.sizeOf
    let c = f->peek(expr.arguments[2])
    return false if (c.kind == LocKind.imm && c.imm < 0l)
    let fixed = c.kind == LocKind.imm && copies_in_place("memset8", c.imm * int64(width))
    return false if (width == 1 && !fixed)
    let count = f->take(expr.arguments[2])
    let value = f->take(expr.arguments[1])
    let dst = f->take(expr.arguments[0])
    splat(f, value, width)
    f->load(ADDR, dst)
    if (fixed) {
        var whole : array<int>
        f->fill_bytes(Loc(kind = LocKind.ind, reg = ADDR), Loc(), int(c.imm) * width, whole)
    } else {
        f->load(Reg.ecx, count)
        f.prog.a |> movsxd(Reg.rcx, Reg.ecx)
        f.prog.a |> shift(Shift.shl, Reg.rcx, int(ctz(uint(width))))
        fill_loop(f.prog.a, width)
    }
    f->release(count)
    f->release(value)
    f->release(dst)
    f->done(expr)
    return true
}

//! the value of a fill repeated across xmm0; one of 8 or 16 bits
//! stays repeated across eax as well, for the tail, as `fill_bytes`
//! takes it
def private splat(var f : JitFrame; value : Loc; width : int) {
    if (width == 16) {
        f->load(Reg.xmm0, value)
        return
    }
    let r = gp(width == 8 ? 64 : 32, 0)
    f->load(r, value)
    if (width <= 2) {
        f->lane_in_every(Reg.xmm0, width)
        return
    }
    f.prog.a |> movd(Reg.xmm0, r)
    f.prog.a |> pshufd(Reg.xmm0, Reg.xmm0, width == 8 ? 68 : 0)
}

//! the bytes counted in rcx of the repeated value at the address in
//! ADDR: 16 at a time, then the pieces of the tail a value `width`
//! bytes wide can leave
def private fill_loop(var a : Asm; width : int) {
    let top = new_label(a)
    let tail = new_label(a)
    a |> alu(Alu.cmp, Reg.rcx, 16)
    a |> jcc(Cond.b, tail)
    a |> bind(top)
    a |> sse_store(Sse.movups, mem(ADDR), Reg.xmm0)
    a |> alu(Alu.add, ADDR, 16)
    a |> alu(Alu.sub, Reg.rcx, 16)
    a |> alu(Alu.cmp, Reg.rcx, 16)
    a |> jcc(Cond.ae, top)
    a |> bind(tail)
    var piece = 8
    while (piece >= width) {
        let skip = new_label(a)
        a |> test(Reg.ecx, piece)
        a |> jcc(Cond.e, skip)
        if (piece == 8) {
            a |> sse_store(Sse.movsd, mem(ADDR), Reg.xmm0)
        } elif (piece == 4) {
            a |> sse_store(Sse.movss, mem(ADDR), Reg.xmm0)
        } else {
            a |> mov(mem(ADDR), gp(piece * 8, 0))
        }
        if (piece > 1) {
            a |> alu(Alu.add, ADDR, piece)
        }
        a |> bind(skip)
        piece /= 2
    }
}

//! `prefetch`: a hint to bring the line at the pointer into the
//! caches; the runtime's function does nothing, and neither does the
//! hint to any value the program sees
def prefetch_line(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (length(expr.arguments) != 1)
    let p = f->take(expr.arguments[0])
    var base = ADDR
    if (p.kind == LocKind.reg && !is_xmm(p.reg)) {
        base = gp(64, index_of(p.reg))
    } else {
        f->load(ADDR, p)
    }
    f.prog.a |> prefetcht0(mem(base))
    f->release(p)
    f->done(expr)
    return true
}

//! `is_standalone_exe`: false, as the runtime's function answers;
//! code this JIT makes runs inside the host's context
def standalone_exe(var f : JitFrame; expr : ExprCall const?) : bool {
    f->set_loc(expr, Loc(kind = LocKind.imm, imm = 0l, bits = 8))
    return true
}

//! `jit_converts_halves()`: true in code built for F16C, where a half
//! float and a float convert in one instruction
def converts_halves(var f : JitFrame; expr : ExprCall const?) : bool {
    f->set_loc(expr, Loc(kind = LocKind.imm, imm = f.prog.features.f16c ? 1l : 0l, bits = 8))
    return true
}

//! `jit_asm_features()`: the features this JIT has encodings for
def asm_features(var f : JitFrame; expr : ExprCall const?) : bool {
    f->set_loc(expr, Loc(kind = LocKind.imm, imm = int64(uint(ASM_JIT_FEATURES)), bits = 32))
    return true
}

//! `variant_index`: the 32-bit number of the case, which starts a
//! variant's memory
def variant_number(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (length(expr.arguments) != 1)
    let l = f->take_ref(expr.arguments[0])
    if (!is_place(l)) {
        f->fail("variant_index of a variant with no place in memory", expr.at)
        return true
    }
    let m = f->direct(l)
    f.prog.a |> mov(Reg.eax, dword_ptr(m.mem))
    f->release(m)
    f->result(expr, Reg.eax, 32)
    return true
}

//! `set_variant_index`: the 32-bit number of the case is written; the
//! rest of the variant stays as it was. The number is read first:
//! reaching the variant may go through ADDR
def set_variant_number(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (length(expr.arguments) != 2 || scalar_bits(expr.arguments[1]._type) != 32)
    let n = f->take(expr.arguments[1])
    let l = f->take_ref(expr.arguments[0])
    if (!is_place(l)) {
        f->fail("set_variant_index of a variant with no place in memory", expr.at)
        return true
    }
    let m = f->direct(l)
    f->store(m.mem, n, 32)
    f->release(n)
    f->release(m)
    f->done(expr)
    return true
}

//! `vload(p, type<T>)`: the value of type `T` at `p`, which needs no
//! alignment - a wide vector that rides into a ymm register, any
//! other wide vector copied to where its consumer wants it, a
//! narrower vector or a scalar into a register. False for a pointer
//! that is a constant
def unaligned_load(var f : JitFrame; expr : ExprCall const?) : bool {
    let t = expr._type
    let bits = scalar_bits(t)
    return false if (f->peek(expr.arguments[0]).kind == LocKind.imm
                     || (bits == 0 && !isWideValue(t)) || is_small3(t))
    f->release(f->take_loc(expr.arguments[1]))
    let at = f->pointed_place(f->take(expr.arguments[0]))
    if (bits != 0) {
        f->set_loc(expr, f->valued(typed(at, t)))
    } elif (f->rides(t) && f->made(expr).kind == LocKind.none) {
        f->load_wide(vec_of(Reg.xmm0, 256), at)
        f->release(at)
        f->wide_result(expr, vec_of(Reg.xmm0, 256))
    } else {
        let home = f->wide_home(expr)
        f->copy_bytes(home, at, t.sizeOf)
        f->release(at)
        f->set_loc(expr, home)
    }
    return true
}

//! `vstore(p, v)`: the value `v` written at `p`, which needs no
//! alignment. False for a pointer that is a constant
def unaligned_store(var f : JitFrame; expr : ExprCall const?) : bool {
    let t = expr.arguments[1]._type
    let bits = scalar_bits(t)
    return false if (f->peek(expr.arguments[0]).kind == LocKind.imm
                     || (bits == 0 && !isWideValue(t)) || is_small3(t) || t.flags.ref)
    let v = bits != 0 ? f->take(expr.arguments[1]) : f->take_loc(expr.arguments[1])
    let at = f->pointed_place(f->take(expr.arguments[0]))
    if (bits != 0) {
        f->store(f->direct(at).mem, v, bits)
    } else {
        f->wide_put(at, v, t)
    }
    f->release(v)
    f->release(at)
    f->done(expr)
    return true
}
