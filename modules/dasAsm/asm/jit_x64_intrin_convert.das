options gen2
options no_aliasing = false
options indenting = 4

module jit_x64_intrin_convert shared public

require asm/asm_x64
require asm/asm_x64_vec
require asm/jit_x64_frame
require asm/jit_x64_intrin_common
require daslib/ast_boost
require daslib/rtti
require daslib/math_bits
require daslib/strings_boost
require strings

//! the intrinsics that convert: numbers to numbers, scalars and
//! vectors to vectors, ranges and wide vectors built from their parts

//! one lane of a vector constructor from the scalar `arg`, in an xmm
//! register the caller may write: for a vector of floats a float as
//! it is and a whole number converted, for a vector of integers the
//! integer's bits
def private lane(var f : JitFrame; arg : Expression const?; ints : bool) : Reg {
    let l = f->take(arg)
    return f->own_reg(l) if (!ints && arg._type.baseType == Type.tFloat)
    var d = Reg.none
    if (ints) {
        d = f->alloc(32, true)
        f->load_integer(l, is_signed(arg._type))
        f.prog.a |> movd(d, Reg.eax)
    } else {
        d = float_of(f, l, arg._type, 32)
    }
    f->release(l)
    return d
}

//! floats to unsigned lanes, read from the 16 bytes at `at` into
//! xmm0. The processor converts to signed lanes only and answers
//! 0x80000000 for a lane out of range, so a lane of 2^31 and up is
//! converted less 2^31 and gets its top bit from the first answer.
//! Only the two scratch registers are used: the first answer waits in
//! the memory the floats came from
def private floats_to_unsigned(var f : JitFrame; at : Mem) {
    f->spread(Reg.xmm1, f->every(uint(float_bits_to_int(2147483648.0))))
    f.prog.a |> sse(Sse.movups, Reg.xmm0, at)
    f.prog.a |> sse(Sse.subps, Reg.xmm0, Reg.xmm1)
    f.prog.a |> sse(Sse.cvttps2dq, Reg.xmm0, Reg.xmm0)
    f.prog.a |> sse(Sse.movups, Reg.xmm1, at)
    f.prog.a |> sse(Sse.cvttps2dq, Reg.xmm1, Reg.xmm1)
    f.prog.a |> sse_store(Sse.movups, at, Reg.xmm1)
    f.prog.a |> pshift(Sse.psrad, Reg.xmm1, 31)
    f.prog.a |> sse(Sse.pand, Reg.xmm0, Reg.xmm1)
    f.prog.a |> sse(Sse.movups, Reg.xmm1, at)
    f.prog.a |> sse(Sse.por, Reg.xmm0, Reg.xmm1)
}

//! unsigned lanes to floats, read from the 16 bytes at `at` into
//! xmm0: the high and the low 16 bits of a lane each convert exactly
//! as a signed lane, and their sum rounds once
def private unsigned_to_floats(var f : JitFrame; at : Mem) {
    f.prog.a |> sse(Sse.movups, Reg.xmm0, at)
    f.prog.a |> pshift(Sse.psrld, Reg.xmm0, 16)
    f.prog.a |> sse(Sse.cvtdq2ps, Reg.xmm0, Reg.xmm0)
    f->spread(Reg.xmm1, f->every(uint(float_bits_to_int(65536.0))))
    f.prog.a |> sse(Sse.mulps, Reg.xmm0, Reg.xmm1)
    f.prog.a |> sse(Sse.movups, Reg.xmm1, at)
    f.prog.a |> pshift(Sse.pslld, Reg.xmm1, 16)
    f.prog.a |> pshift(Sse.psrld, Reg.xmm1, 16)
    f.prog.a |> sse(Sse.cvtdq2ps, Reg.xmm1, Reg.xmm1)
    f.prog.a |> sse(Sse.addps, Reg.xmm0, Reg.xmm1)
}

//! a vector of floats or of integers from that many scalars, from one
//! scalar for every lane, or from a vector of the other kind with as
//! many lanes, converted lane by lane. unpcklps interleaves the low
//! lanes of two registers whatever they hold: x with z, y with w,
//! then the two pairs give x y z w
def private make_vector(var f : JitFrame; expr : ExprCall const?) : bool {
    let lanes = lanes_of(expr._type)
    let count = length(expr.arguments)
    let ints = is_int_vector(expr._type)
    if (count == 1 && lanes_of(expr.arguments[0]._type) == lanes) {
        let from_ints = is_int_vector(expr.arguments[0]._type)
        let to_unsigned = ints && !from_ints && !signed_lanes(expr._type)
        if (to_unsigned || (!ints && from_ints && !signed_lanes(expr.arguments[0]._type))) {
            //! the unsigned conversions work in the two scratch registers, from
            //! the vector's bytes in a slot
            let v = f->take(expr.arguments[0])
            f->load(Reg.xmm0, v)
            f->release(v)
            let held = f->alloc_slot()
            f.prog.a |> sse_store(Sse.movups, f->slot_mem(held), Reg.xmm0)
            if (to_unsigned) {
                floats_to_unsigned(f, f->slot_mem(held))
            } else {
                unsigned_to_floats(f, f->slot_mem(held))
            }
            f.slots[held] = false
            f->result(expr, Reg.xmm0, scalar_bits(expr._type), lanes)
            return true
        }
        let d = f->own_reg(f->take(expr.arguments[0]))
        if (ints != from_ints) {
            f.prog.a |> sse(ints ? Sse.cvttps2dq : Sse.cvtdq2ps, d, d)
        }
        f->finish(expr, d, scalar_bits(expr._type), lanes)
        return true
    }
    return false if (count != lanes && count != 1)
    for (arg in expr.arguments) {
        return false if (!is_integer(arg._type) && (ints || arg._type.baseType != Type.tFloat))
    }
    let regs <- [for (i in range(count)); lane(f, expr.arguments[count - 1 - i], ints)]
    let d = regs[count - 1]
    if (count == 1) {
        f.prog.a |> shufps(d, d, 0)
    } elif (count == 2) {
        f.prog.a |> sse(Sse.unpcklps, d, regs[0])
    } else {
        f.prog.a |> sse(Sse.unpcklps, d, regs[count - 3])
        if (count == 4) {
            f.prog.a |> sse(Sse.unpcklps, regs[2], regs[0])
        }
        f.prog.a |> sse(Sse.unpcklps, d, regs[count == 4 ? 2 : 1])
    }
    for (i in range(count - 1)) {
        f->release_reg(regs[i])
    }
    f->finish(expr, d, scalar_bits(expr._type), lanes)
    return true
}

//! any type that holds a whole number: the integers of every width,
//! the bitfields and the enumerations
def private is_integer(t : TypeDeclPtr) : bool {
    let b = integer_base(t)
    return (t.isBitfield || t.isEnum || b == Type.tInt || b == Type.tUInt || b == Type.tInt64
            || b == Type.tUInt64
        || b == Type.tInt8 || b == Type.tUInt8 || b == Type.tInt16 || b == Type.tUInt16)
}

//! the form a constant of `bits` bits is kept in: a value narrower
//! than 32 bits zero-extended, a 32-bit one as its bit pattern
//! sign-extended
def private constant_form(value : int64; bits : int) : int64 {
    return value if (bits == 64)
    return int64(int(value)) if (bits == 32)
    return value & ((1l << int64(bits)) - 1l)
}

//! one integer type from another. A value narrower than 32 bits lives
//! zero-extended in a 32-bit register, so only widening from a signed
//! type, and narrowing a value held in a register, take an
//! instruction
def private integer_convert(var f : JitFrame; expr : ExprCall const?) {
    let source = expr.arguments[0]._type
    var l = f->take(expr.arguments[0])
    let to = scalar_bits(expr._type)
    let from = l.bits
    let sx = is_signed(source)
    if (l.kind == LocKind.imm) {
        f->set_loc(expr,
                   Loc(kind = LocKind.imm, imm = constant_form(constant_value(l.imm, from, sx), to),
                       bits = to))
    } elif (to == from) {
        f->set_loc(expr, l)
    } elif (to < from && (l.kind == LocKind.mem || to == 32)) {
        if (l.kind == LocKind.reg) {
            l.reg = gp(32, index_of(l.reg))
        }
        l.bits = to
        f->set_loc(expr, l)
    } elif (to < from) {
        let d = gp(32, index_of(f->own_reg(l)))
        f.prog.a |> movzx(d, gp(to, index_of(d)))
        f->finish(expr, d, to)
    } elif (to == 64 && from == 32) {
        let d = f->alloc(64, false)
        if (!sx) {
            f->load(gp(32, index_of(d)), l)
        } elif (l.kind == LocKind.reg) {
            f.prog.a |> movsxd(d, l.reg)
        } else {
            f.prog.a |> movsxd(d, l.mem)
        }
        f->release(l)
        f->finish(expr, d, 64)
    } else {
        let r = f->own_reg(l)
        let d = gp(to == 64 ? 64 : 32, index_of(r))
        if (sx) {
            f.prog.a |> movsx(d, gp(from, index_of(r)))
        }
        if (to == 16) {
            f.prog.a |> movzx(d, gp(16, index_of(r)))
        }
        f->finish(expr, d, to)
    }
}

//! the float or the double (`bits`) of the integer `l` of type
//! `source`, in a fresh xmm register. An unsigned 32-bit value
//! converts as the 64-bit one it zero-extends to; an unsigned 64-bit
//! one with its top bit set is halved with its lowest bit kept,
//! converted, and doubled, which rounds the way the C conversion does
def private float_of(var f : JitFrame; l : Loc; source : TypeDeclPtr; bits : int) : Reg {
    let op = sized_sse(Sse.cvtsi2ss, bits)
    let sx = is_signed(source)
    let d = f->alloc(bits, true)
    f->load_integer(l, sx)
    f->fresh(d)
    if (l.bits < 64) {
        f.prog.a |> sse(op, d, sx || l.bits < 32 ? Reg.eax : Reg.rax)
    } elif (sx) {
        f.prog.a |> sse(op, d, Reg.rax)
    } else {
        let big = new_label(f.prog.a)
        let done = new_label(f.prog.a)
        f.prog.a |> test(Reg.rax, Reg.rax)
        f.prog.a |> jcc(Cond.s, big)
        f.prog.a |> sse(op, d, Reg.rax)
        f.prog.a |> jmp(done)
        f.prog.a |> bind(big)
        f.prog.a |> mov(Reg.rcx, Reg.rax)
        f.prog.a |> shift(Shift.shr, Reg.rcx, 1)
        f.prog.a |> alu(Alu.and, Reg.eax, 1)
        f.prog.a |> alu(Alu.or, Reg.rcx, Reg.rax)
        f.prog.a |> sse(op, d, Reg.rcx)
        f.prog.a |> sse(sized_sse(Sse.addss, bits), d, d)
        f.prog.a |> bind(done)
    }
    return d
}

//! an integer of a float or a double: the conversion truncates. An
//! unsigned 32-bit target takes the low half of the 64-bit
//! conversion; an unsigned 64-bit one adds the conversion of the
//! value less 2^63 when the first conversion overflowed
def private float_to_integer(var f : JitFrame; expr : ExprCall const?) {
    let l = f->take(expr.arguments[0])
    let to = scalar_bits(expr._type)
    let sx = is_signed(expr._type)
    let op = sized_sse(Sse.cvttss2si, l.bits)
    f->load(Reg.xmm0, l)
    f->release(l)
    f.prog.a |> sse(op, to == 64 || (to == 32 && !sx) ? Reg.rax : Reg.eax, Reg.xmm0)
    if (to == 64 && !sx) {
        let two63 = l.bits == 32 ? 1593835520l : 4890909195324358656l
        f->load(Reg.xmm1, Loc(kind = LocKind.imm, imm = two63, bits = l.bits, fp = true))
        f.prog.a |> sse(sized_sse(Sse.subss, l.bits), Reg.xmm0, Reg.xmm1)
        f.prog.a |> sse(op, Reg.rdx, Reg.xmm0)
        f.prog.a |> mov(Reg.rcx, Reg.rax)
        f.prog.a |> shift(Shift.sar, Reg.rcx, 63)
        f.prog.a |> alu(Alu.and, Reg.rdx, Reg.rcx)
        f.prog.a |> alu(Alu.or, Reg.rax, Reg.rdx)
    }
    if (to < 32) {
        f.prog.a |> movzx(Reg.eax, gp(to, 0))
    }
    let d = f->alloc(to, false)
    f.prog.a |> mov(d, gp(to == 64 ? 64 : 32, 0))
    f->finish(expr, d, to)
}

//! `float`, `double`, the integers of every width and the bitfields
//! of a number: one conversion picked by the two types
def convert(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (length(expr.arguments) != 1 || is_small(expr.arguments[0]._type)
                     || is_small(expr._type))
    let source = expr.arguments[0]._type
    let to_float = expr._type.baseType == Type.tFloat || expr._type.baseType == Type.tDouble
    let from_float = source.baseType == Type.tFloat || source.baseType == Type.tDouble
    if (is_integer(expr._type) && is_integer(source)) {
        integer_convert(f, expr)
    } elif (to_float && is_integer(source)) {
        let l = f->take(expr.arguments[0])
        let bits = scalar_bits(expr._type)
        let d = float_of(f, l, source, bits)
        f->release(l)
        f->finish(expr, d, bits)
    } elif (is_integer(expr._type) && from_float) {
        float_to_integer(f, expr)
    } elif (to_float && from_float && expr._type.baseType == source.baseType) {
        f->set_loc(expr, f->take(expr.arguments[0]))
    } elif (to_float && from_float) {
        one_instruction(f, expr, source.baseType == Type.tFloat ? Sse.cvtss2sd : Sse.cvtsd2ss)
    } else {
        return false
    }
    return true
}

//! one end of a range in rax: an integer widened to the end's width,
//! a float or a double cut to a whole number
def private range_end(var f : JitFrame; arg : Expression const?; long_ends : bool) {
    let l = f->take(arg)
    let t = arg._type
    if (t.baseType == Type.tFloat || t.baseType == Type.tDouble) {
        f->load(Reg.xmm0, l)
        f.prog.a |> sse(sized_sse(Sse.cvttss2si, l.bits), Reg.rax, Reg.xmm0)
    } else {
        f->load_integer(l, is_signed(t))
        if (long_ends && l.bits < 64 && is_signed(t)) {
            f.prog.a |> movsxd(Reg.rax, Reg.eax)
        }
    }
    f->release(l)
}

//! `range` and its three siblings as a value: from one number a range
//! that starts at zero, from two its two ends. The ends go to memory
//! side by side and are read back as one value
def make_range(var f : JitFrame; expr : ExprCall const?) : bool {
    let count = length(expr.arguments)
    return false if (count != 1 && count != 2)
    if (count == 1 && expr.arguments[0]._type.baseType == expr._type.baseType) {
        f->set_loc(expr, f->take(expr.arguments[0]))
        return true
    }
    for (arg in expr.arguments) {
        return false if (!is_integer(arg._type) && arg._type.baseType != Type.tFloat
                         && arg._type.baseType != Type.tDouble)
    }
    let long_ends = is_range64(expr._type)
    let bits = long_ends ? 64 : 32
    let s = f->alloc_slot()
    let home = f->slot_mem(s)
    if (count == 1) {
        f.prog.a |> mov(sized(home, bits), 0)
    }
    for (arg, i in expr.arguments, count()) {
        range_end(f, arg, long_ends)
        let at = (count == 1 ? 1 : i) * bits / 8
        f.prog.a |> mov(sized(mem(home.base, home.disp + at), bits), gp(bits, 0))
    }
    let d = f->alloc(32, true)
    if (long_ends) {
        f.prog.a |> sse(Sse.movups, d, home)
    } else {
        f->load(d, Loc(kind = LocKind.mem, mem = home, bits = 64, fp = true, lanes = 2))
    }
    f.slots[s] = false
    f->finish(expr, d, long_ends ? 128 : 64, long_ends ? 4 : 2)
    return true
}

//! the 16 bytes of xmm0 over and over into the `bytes` bytes at `at`,
//! 16 or more: 32 bytes a store where the code is built for AVX, so
//! that a wide vector made this way is read back in one piece
def private store_every(var f : JitFrame; at : Mem; bytes : int) {
    let step = bytes >= 32 ? f->wide_step(true) : 16
    f->both_halves(Reg.xmm0, step)
    for (k in range(bytes / step)) {
        f.prog.a |> sse_store(Sse.movups, shifted(at, step * k), vec_of(Reg.xmm0, 8 * step))
    }
}

//! a wide vector from no scalars, which is zero, from one scalar for
//! every lane, or from one a lane. The scalars are of the lane's
//! type; any other constructor is a function of the runtime
def private make_wide(var f : JitFrame; expr : ExprCall const?) : bool {
    let t = expr._type
    let lanes = t.sizeOf / 4
    let count = length(expr.arguments)
    let floats = wide_floats(t)
    let lane = floats ? Type.tFloat : (wide_signed(t) ? Type.tInt : Type.tUInt)
    return false if (!isWideValue(t) || (count > 1 && count != lanes))
    for (arg in expr.arguments) {
        return false if (arg._type.baseType != lane || arg._type.flags.ref)
    }
    if (count <= 1 && f->rides(t) && f->made(expr).kind == LocKind.none) {
        if (count == 0) {
            f.prog.a |> sse(Sse.xorps, Reg.xmm0, Reg.xmm0)
        } else {
            let l = f->take(expr.arguments[0])
            f->spread(Reg.xmm0, l)
            f->release(l)
            f->both_halves(Reg.xmm0, 32)
        }
        f->wide_result(expr, vec_of(Reg.xmm0, 256))
        return true
    }
    let home = f->wide_home(expr)
    if (count == 0) {
        f->zero_bytes(home, t.sizeOf)
    } elif (count == 1) {
        let l = f->take(expr.arguments[0])
        f->spread(Reg.xmm0, l)
        f->release(l)
        f->address(Reg.rax, home)
        store_every(f, mem(Reg.rax), t.sizeOf)
    } else {
        for (arg, i in expr.arguments, count()) {
            let l = f->take(arg)
            if (floats) {
                f->load(Reg.xmm0, l)
                f.prog.a |> movd(Reg.eax, Reg.xmm0)
            } else {
                f->load(Reg.eax, l)
            }
            f->release(l)
            f->address(Reg.rcx, home)
            f.prog.a |> mov(dword_ptr(mem(Reg.rcx, 4 * i)), Reg.eax)
        }
    }
    f->set_loc(expr, home)
    return true
}

//! how many lanes a value of `t` has, one for a scalar
def private lane_count(t : TypeDeclPtr; k : LaneKind) : int => t.sizeOf / k.bytes

//! the lane at `m` of kind `k` into rax, an integer widened to 64
//! bits by its sign, or into xmm0, a float
def private lane_in(var f : JitFrame; m : Mem; k : LaneKind) {
    assume a = f.prog.a
    if (k.fp) {
        a |> sse(k.bytes == 8 ? Sse.movsd : Sse.movss, Reg.xmm0, m)
    } elif (k.bytes == 4) {
        if (k.signed) {
            a |> movsxd(Reg.rax, dword_ptr(m))
        } else {
            a |> mov(Reg.eax, dword_ptr(m))
        }
    } else {
        let at = sized(m, 8 * k.bytes)
        if (k.signed) {
            a |> movsx(Reg.eax, at)
            a |> movsxd(Reg.rax, Reg.eax)
        } else {
            a |> movzx(Reg.eax, at)
        }
    }
}

//! the scalar `l` of kind `k` into rax or xmm0, as `lane_in` leaves a
//! lane
def private scalar_in(var f : JitFrame; l : Loc; k : LaneKind) {
    if (k.fp) {
        f->load(Reg.xmm0, l)
    } else {
        f->load(Reg.eax, l)
        if (k.signed) {
            f.prog.a |> movsxd(Reg.rax, Reg.eax)
        }
    }
}

//! the lane `lane_in` left, of kind `from`, made a lane of kind `to`
//! as C converts it, in rax or xmm0. A saturating conversion clamps
//! the whole number to the range of the lane first
def private lane_convert(var f : JitFrame; from, to : LaneKind; sat : bool) {
    assume a = f.prog.a
    if (!from.fp && !to.fp) {
        if (sat && to.bytes < 4) {
            let hi = to.signed ? (1 << (8 * to.bytes - 1)) - 1 : (1 << (8 * to.bytes)) - 1
            let lo = to.signed ? -(1 << (8 * to.bytes - 1)) : 0
            a |> mov(Reg.rcx, int64(lo))
            a |> alu(Alu.cmp, Reg.rax, Reg.rcx)
            a |> cmov(Cond.l, Reg.rax, Reg.rcx)
            a |> mov(Reg.rcx, int64(hi))
            a |> alu(Alu.cmp, Reg.rax, Reg.rcx)
            a |> cmov(Cond.g, Reg.rax, Reg.rcx)
        }
    } elif (!from.fp) {
        a |> sse(Sse.cvtsi2ss, Reg.xmm0, Reg.rax)
    } elif (!to.fp) {
        let op = sized_sse(Sse.cvttss2si, 8 * from.bytes)
        a |> sse(op, to.bytes == 4 && !to.signed ? Reg.rax : Reg.eax, Reg.xmm0)
    } elif (from.bytes == 8) {
        a |> sse(Sse.cvtsd2ss, Reg.xmm0, Reg.xmm0)
    }
}

//! the lane `lane_convert` made, stored at `m`
def private lane_out(var f : JitFrame; m : Mem; k : LaneKind) {
    if (k.fp) {
        f.prog.a |> sse_store(Sse.movss, m, Reg.xmm0)
    } else {
        f.prog.a |> mov(sized(m, 8 * k.bytes), gp(8 * k.bytes, 0))
    }
}

//! how a vector constructor's lanes come: the kind of the result's
//! lanes, how many it has, whether one scalar fills them all, and
//! whether each lane is a half float the runtime rounds a scalar to.
//! No lane bytes when the arguments are not lanes that add up to the
//! result's, or are lanes this JIT does not convert
struct LaneShape {
    to : LaneKind
    total : int
    splat : bool
    rounds : bool
}

def private lane_shape(expr : ExprCall const?; f16c : bool) : LaneShape {
    let to = lane_kind(expr._type)
    return LaneShape() if (to.bytes == 0 || to.bytes == 8)
    let total = lane_count(expr._type, to)
    return LaneShape(to = to, total = total) if (empty(expr.arguments))
    let rounds = to.half && halves_of_scalars(expr, f16c)
    var given = 0
    for (arg in expr.arguments) {
        let k = lane_kind(arg._type)
        return LaneShape() if (k.bytes == 0 || (k.bytes == 8 && !k.fp)
                               || (k.half != to.half && !rounds))
        given += lane_count(arg._type, k)
    }
    let splat = length(expr.arguments) == 1 && given == 1
    return LaneShape() if (!splat && given != total)
    return LaneShape(to = to, total = total, splat = splat, rounds = rounds)
}

//! a vector of half floats up to 16 bytes from scalars the runtime
//! rounds to half floats one at a time: floats, doubles, ints, uints
//! and half floats. A wide one is rounded here from a float or a
//! double alone, and only with `f16c`, by an instruction: its half
//! float scalars are lanes as they are
def private halves_of_scalars(expr : ExprCall const?; f16c : bool) : bool {
    let wide = isWideValue(expr._type)
    return false if (wide && !f16c)
    for (arg in expr.arguments) {
        let a = value_base(arg._type)
        return false if (a != Type.tFloat && a != Type.tDouble
                         && (wide || (a != Type.tInt && a != Type.tUInt && a != Type.tFloat16)))
    }
    return true
}

//! the scalar `scalar_in` left, of kind `k`, as a half float's bits
//! in eax: the runtime's rounding of it as a float, or of a half
//! float its trip through a float and back, which keeps every value
//! but sets the lowest bit of a NaN
def private half_lane(var f : JitFrame; k : LaneKind) {
    assume a = f.prog.a
    if (k.half) {
        let number = new_label(a)
        a |> mov(Reg.ecx, Reg.eax)
        a |> alu(Alu.and, Reg.ecx, 32767)
        a |> alu(Alu.cmp, Reg.ecx, 31744)
        a |> jcc(Cond.be, number)
        a |> alu(Alu.or, Reg.eax, 1)
        a |> bind(number)
        return
    }
    lane_convert(f, k, LaneKind(bytes = 4, fp = true), false)
    if (f.prog.features.f16c) {
        a |> vcvtps2ph(Reg.xmm0, Reg.xmm0, 0)
        a |> movd(Reg.eax, Reg.xmm0)
    } else {
        f->call_runtime(runtime_extern("jit_float_to_half"))
    }
}

//! the conversions between vectors of half floats and of floats, lane
//! for lane, where the code is built for F16C: vcvtps2ph, rounded to
//! the nearest with ties to even, and vcvtph2ps, four lanes in xmm
//! registers and eight with the floats in a ymm one. `half8(lo, hi)`
//! rounds two vectors of four floats as one of eight, `half8_lo` and
//! `half8_hi` widen four of eight half floats, and vectors of sixteen
//! lanes go eight at a time through memory. The runtime's own
//! conversion gives the same bits for every number. False for any
//! other call, and where the code is not built for F16C
def half_vectors(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (!f.prog.features.f16c || empty(expr.arguments))
    assume a = f.prog.a
    let name = string(expr.func.name)
    let first = expr.arguments[0]._type
    if (name == "half8_lo" || name == "half8_hi") {
        let v = f->take(expr.arguments[0])
        f->load(Reg.xmm0, v)
        f->release(v)
        if (name == "half8_hi") {
            a |> pshufd(Reg.xmm0, Reg.xmm0, 238)
        }
        a |> vcvtph2ps(Reg.xmm0, Reg.xmm0)
        f->result(expr, Reg.xmm0, 128, 4)
        return true
    }
    if (length(expr.arguments) == 2) {
        return false if (value_base(expr._type) != Type.tHalf8 || value_base(first) != Type.tFloat4
                         || value_base(expr.arguments[1]._type) != Type.tFloat4)
        let hi = f->take(expr.arguments[1])
        let lo = f->take(expr.arguments[0])
        f->load(Reg.xmm1, hi)
        f->load(Reg.xmm0, lo)
        f->release(hi)
        f->release(lo)
        a |> vinsertf128(Reg.ymm0, Reg.xmm1, 1)
        a |> vcvtps2ph(Reg.xmm0, Reg.ymm0, 0)
        f->scratch_ymm_done()
        f->result(expr, Reg.xmm0, 128, 4)
        return true
    }
    let to = lane_kind(expr._type)
    let from = lane_kind(first)
    return false if (length(expr.arguments) != 1 || to.bytes == 0 || from.bytes == 0)
    let lanes = lane_count(expr._type, to)
    let narrow = to.half && from.fp && from.bytes == 4
    return false if (lanes == 1 || lane_count(first, from) != lanes
                     || (!narrow && !(from.half && to.fp && to.bytes == 4)))
    if (lanes == 16) {
        half_steps(f, expr, narrow)
    } elif (lanes == 8 && narrow) {
        let src = f->take_loc(expr.arguments[0])
        let floats = is_ymm_value(src) ? src.reg : Reg.ymm0
        f->load_wide(floats, src)
        f->release(src)
        a |> vcvtps2ph(Reg.xmm0, floats, 0)
        f->result(expr, Reg.xmm0, 128, 4)
    } elif (lanes == 8) {
        let v = f->take(expr.arguments[0])
        f->load(Reg.xmm0, v)
        f->release(v)
        a |> vcvtph2ps(Reg.ymm0, Reg.xmm0)
        if (f->rides(expr._type) && f->made(expr).kind == LocKind.none) {
            f->wide_result(expr, Reg.ymm0)
        } else {
            let home = f->wide_home(expr)
            a |> sse_store(Sse.movups, f->direct(home).mem, Reg.ymm0)
            f->set_loc(expr, home)
        }
    } elif (narrow) {
        let v = f->take(expr.arguments[0])
        f->load(Reg.xmm0, v)
        f->release(v)
        a |> vcvtps2ph(Reg.xmm0, Reg.xmm0, 0)
        if (lanes < 4) {
            f->keep_half_lanes(lanes)
        }
        f->lanes_out(expr, Reg.xmm0)
    } else {
        let o = f->lane_operand(expr.arguments[0])
        f->read_lanes(o, 0, Reg.xmm0)
        f->release(o.l)
        a |> vcvtph2ps(Reg.xmm0, Reg.xmm0)
        f->result(expr, Reg.xmm0, scalar_bits(expr._type), lanes_of(expr._type))
    }
    return true
}

//! sixteen lanes between half floats and floats, eight a step: the
//! source is read where it lies and the result written to its home,
//! each behind a scratch register of its own when it is behind a
//! pointer
def private half_steps(var f : JitFrame; expr : ExprCall const?; narrow : bool) {
    assume a = f.prog.a
    var src = f->take_loc(expr.arguments[0])
    if (is_ymm_value(src)) {
        src = f->wide_parked(src)
    }
    let home = f->wide_home(expr)
    var from = Mem()
    var into = Mem()
    f->wide_at(from, src, Reg.rax, expr.at)
    f->wide_at(into, home, Reg.rcx, expr.at)
    for (k in range(2)) {
        if (narrow) {
            a |> sse(Sse.movups, Reg.ymm0, shifted(from, 32 * k))
            a |> vcvtps2ph(Reg.xmm0, Reg.ymm0, 0)
            a |> sse_store(Sse.movups, shifted(into, 16 * k), Reg.xmm0)
        } else {
            a |> sse(Sse.movups, Reg.xmm0, shifted(from, 16 * k))
            a |> vcvtph2ps(Reg.ymm0, Reg.xmm0)
            a |> sse_store(Sse.movups, shifted(into, 32 * k), Reg.ymm0)
        }
    }
    f->release(src)
    f->set_loc(expr, home)
}

//! where a vector is built: a slot of zeros, or a wide vector's home;
//! `into` is that memory, through `base`, a register of the pool,
//! when the home is behind a pointer. No scratch use of a register
//! touches the pool
struct VectorHome {
    home : Loc = Loc()
    laid : int
    into : Mem = Mem()
    base : Reg
}

def private vector_home(var f : JitFrame; expr : ExprCall const?) : VectorHome {
    var res = VectorHome(laid = -1, base = Reg.none)
    if (isWideValue(expr._type)) {
        res.home = f->wide_home(expr)
    } else {
        f->spill_pool()
        res.laid = f->zeroed_slot()
        res.home = Loc(kind = LocKind.mem, mem = f->slot_mem(res.laid))
    }
    res.into = res.home.mem
    if (res.home.kind != LocKind.mem) {
        res.base = f->pool_reg(64, false)
        f->address(res.base, res.home)
        res.into = mem(res.base, 0)
    }
    return res
}

//! the vector built at `at` becomes the value of `expr`: a wide one
//! where it is, three small lanes in bytes of the frame, any other
//! read from its slot
def private vector_done(var f : JitFrame; expr : ExprCall const?; at : VectorHome) {
    if (at.base != Reg.none) {
        f->release_reg(at.base)
    }
    if (isWideValue(expr._type)) {
        f->set_loc(expr, at.home)
    } elif (is_small3(expr._type)) {
        f.prog.a |> sse(Sse.movups, Reg.xmm0, at.home.mem)
        f.slots[at.laid] = false
        f->small3_place(expr)
    } else {
        f->set_loc(expr, typed(Loc(kind = LocKind.mem, mem = at.home.mem, slot = at.laid),
                               expr._type))
    }
}

//! true for a vector made from one vector of as many integer lanes
//! of the same width: its lanes under the other sign, the same bits
def private same_bits(expr : ExprCall const?; shape : LaneShape) : bool {
    return false if (length(expr.arguments) != 1 || shape.to.fp || shape.to.half
                     || ends_with(string(expr.func.name), "_sat"))
    let from = expr.arguments[0]._type
    let k = lane_kind(from)
    return (from.sizeOf == expr._type.sizeOf && !from.flags.ref && k.bytes == shape.to.bytes
        && !k.fp && !k.half)
}

//! a vector of 16 bytes or more of 8-bit or 16-bit lanes with one
//! scalar in every lane: the scalar's lane in every lane of xmm0,
//! then stored whole. A constant is 16 bytes of the blob. A half
//! float lane is rounded from a float or a double where the code is
//! built for F16C. False for a shape this does not lay
def private splat_lanes(var f : JitFrame; expr : ExprCall const?; shape : LaneShape) : bool {
    let bytes = expr._type.sizeOf
    let rounds = shape.rounds && f.prog.features.f16c
    return false if (!shape.splat || shape.rounds != rounds || shape.to.fp || shape.to.bytes > 2
                     || bytes < 16)
    let k = lane_kind(expr.arguments[0]._type)
    return false if (!rounds && (k.fp || (k.half != shape.to.half)))
    let sat = ends_with(string(expr.func.name), "_sat")
    let l = f->take(expr.arguments[0])
    let rides = f->rides(expr._type) && f->made(expr).kind == LocKind.none
    let at = rides ? VectorHome(laid = -1, base = Reg.none) : vector_home(f, expr)
    let lane_bits = 8 * shape.to.bytes
    if (l.kind == LocKind.imm && !sat && !rounds) {
        let lane = uint(l.imm) & ((1u << uint(lane_bits)) - 1u)
        f->spread(Reg.xmm0, f->every(shape.to.bytes == 1 ? lane * 0x01010101u : lane * 0x00010001u))
    } else {
        scalar_in(f, l, k)
        if (rounds) {
            half_lane(f, k)
        } else {
            lane_convert(f, k, shape.to, sat)
        }
        f->lane_in_every(Reg.xmm0, shape.to.bytes)
    }
    f->release(l)
    if (rides) {
        f->both_halves(Reg.xmm0, 32)
        f->wide_result(expr, vec_of(Reg.xmm0, 256))
        return true
    }
    store_every(f, at.into, bytes)
    vector_done(f, expr, at)
    return true
}

//! a vector from scalars and vectors whose lanes add up to its own,
//! or from one scalar for every lane, each lane converted as C
//! converts it: the integers of the narrower lanes keep their low
//! bits, or with `_sat` in the name are clamped to the lane's range,
//! the floats are cut toward zero. The lanes are laid in memory - a
//! slot, or a wide vector's home - and the vector is read from there.
//! A half float lane moves from a half float - a vector of them, or a
//! wide vector's one scalar - as it is, or is the runtime's rounding
//! of a scalar, whose operands wait in slots across its calls
def lane_vector(var f : JitFrame; expr : ExprCall const?) : bool {
    return true if (half_vectors(f, expr))
    if (length(expr.arguments) == 1 && expr.arguments[0]._type.baseType == expr._type.baseType) {
        same_vector(f, expr)
        return true
    }
    let shape = lane_shape(expr, f.prog.features.f16c)
    return false if (shape.to.bytes == 0)
    if (same_bits(expr, shape)) {
        same_vector(f, expr)
        return true
    }
    return true if (splat_lanes(f, expr, shape))
    if (empty(expr.arguments)) {
        let at = vector_home(f, expr)
        if (isWideValue(expr._type)) {
            f->zero_bytes(at.home, expr._type.sizeOf)
        }
        vector_done(f, expr, at)
        return true
    }
    let sat = ends_with(string(expr.func.name), "_sat")
    let calls = shape.rounds && !f.prog.features.f16c
    var froms <- [for (arg in expr.arguments); lane_count(arg._type, lane_kind(arg._type)) != 1
        ? f->in_memory(f->take_ref(arg)) : (calls ? f->parked(f->take(arg)) : f->take(arg))]
    let at = vector_home(f, expr)
    var lane = 0
    for (arg, l in expr.arguments, froms) {
        let k = lane_kind(arg._type)
        let n = lane_count(arg._type, k)
        if (n == 1) {
            scalar_in(f, l, k)
            if (shape.rounds) {
                half_lane(f, k)
            } else {
                lane_convert(f, k, shape.to, sat)
            }
            for (i in range(shape.splat ? shape.total : 1)) {
                lane_out(f, shifted(at.into, (lane + i) * shape.to.bytes), shape.to)
            }
        } else {
            let src = f->direct(l)
            for (i in range(n)) {
                lane_in(f, shifted(src.mem, i * k.bytes), k)
                lane_convert(f, k, shape.to, sat)
                lane_out(f, shifted(at.into, (lane + i) * shape.to.bytes), shape.to)
            }
        }
        f->release(l)
        lane += n
    }
    vector_done(f, expr, at)
    return true
}

//! a vector of 32-bit lanes from the shapes `make_vector` lays
//! itself, or else lane by lane
def vector_of(var f : JitFrame; expr : ExprCall const?) : bool =>
    half_vectors(f, expr) || make_vector(f, expr) || lane_vector(f, expr)

//! a wide vector from the shapes `make_wide` lays itself, or else
//! lane by lane
def wide_of(var f : JitFrame; expr : ExprCall const?) : bool =>
    half_vectors(f, expr) || make_wide(f, expr) || lane_vector(f, expr)
