options gen2
options indenting = 4

module jit_x64_intrin shared public

require asm/asm_x64
require asm/jit_x64_frame
require daslib/ast_boost
require daslib/rtti
require daslib/math_bits

//! a builtin lowered to instructions instead of a call. The table
//! names each by module and name, the way the LLVM JIT's does; a
//! handler looks at the argument types and answers false when the
//! call is not one it lowers, which sends the call to the builtin's C
//! address
typedef IntrinsicFn = function<(var f : JitFrame; expr : ExprCall const?) : bool>

def private intrinsic_key(mod, name : string) : uint64 => hash_combine64(hash(mod), hash(name))

//! a builtin that is one instruction: `op result, argument`
def private one_instruction(var f : JitFrame; expr : ExprCall const?; op : Sse) {
    let l = f->take(expr.arguments[0])
    let bits = scalar_bits(expr._type)
    let d = f->alloc(bits, is_fp(expr._type))
    f->fresh(d)
    f->sse_loc(op, d, l)
    f->release(l)
    f->finish(expr, d, bits)
}

//! the interpreter's estimate is rcpss refined once: `y * (2 - a *
//! y)`
def private rcp_est(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (expr.arguments[0]._type.baseType != Type.tFloat)
    let l = f->take(expr.arguments[0])
    let d = f->alloc(32, true)
    f->fresh(Reg.xmm0)
    f->sse_loc(Sse.rcpss, Reg.xmm0, l)
    f->load(Reg.xmm1, l)
    f.prog.a |> sse(Sse.mulss, Reg.xmm1, Reg.xmm0)
    f->load(d, Loc(kind = LocKind.imm, imm = 1073741824l, bits = 32, fp = true))
    f.prog.a |> sse(Sse.subss, d, Reg.xmm1)
    f.prog.a |> sse(Sse.mulss, d, Reg.xmm0)
    f->release(l)
    f->finish(expr, d, 32)
    return true
}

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

//! every lane of `d` holds the float whose bits are `bits`, left in
//! xmm1
def private splat_float(var f : JitFrame; bits : int64) {
    f->load(Reg.xmm1, Loc(kind = LocKind.imm, imm = bits, bits = 32, fp = true))
    f.prog.a |> shufps(Reg.xmm1, Reg.xmm1, 0)
}

//! floats to unsigned lanes, read from the 16 bytes at `at` into
//! xmm0. The processor converts to signed lanes only and answers
//! 0x80000000 for a lane out of range, so a lane of 2^31 and up is
//! converted less 2^31 and gets its top bit from the first answer.
//! Only the two scratch registers are used: the first answer waits in
//! the memory the floats came from
def private floats_to_unsigned(var f : JitFrame; at : Mem) {
    splat_float(f, int64(float_bits_to_int(2147483648.0)))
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
    splat_float(f, int64(float_bits_to_int(65536.0)))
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
        f->release(Loc(kind = LocKind.reg, reg = regs[i], bits = 32, fp = true))
    }
    f->finish(expr, d, scalar_bits(expr._type), lanes)
    return true
}

//! the interpreter's order: square both lanes, add lane 1 to lane 0,
//! take the root
def private vector_length(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (expr.arguments[0]._type.baseType != Type.tFloat2)
    let l = f->take(expr.arguments[0])
    let d = f->alloc(32, true)
    f->load(Reg.xmm0, l)
    f.prog.a |> sse(Sse.mulps, Reg.xmm0, Reg.xmm0)
    f.prog.a |> sse(Sse.movaps, Reg.xmm1, Reg.xmm0)
    f.prog.a |> shufps(Reg.xmm1, Reg.xmm1, 85)
    f.prog.a |> sse(Sse.addss, Reg.xmm0, Reg.xmm1)
    f->fresh(d)
    f.prog.a |> sse(Sse.sqrtss, d, Reg.xmm0)
    f->release(l)
    f->finish(expr, d, 32)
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

//! the number an integer constant of `bits` bits stands for, and the
//! form a constant of `bits` bits is kept in: a value narrower than
//! 32 bits is kept zero-extended, a 32-bit one as its bit pattern
//! sign-extended
def private constant_value(imm : int64; bits : int; sx : bool) : int64 {
    return imm if (bits == 64)
    return (sx ? int64(int(imm)) : int64(uint(imm))) if (bits == 32)
    let cut = 64 - bits
    return sx ? (imm << int64(cut)) >> int64(cut) : imm
}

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
def private convert(var f : JitFrame; expr : ExprCall const?) : bool {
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

def private square_root(var f : JitFrame; expr : ExprCall const?) : bool {
    let t = expr.arguments[0]._type.baseType
    return false if (t != Type.tFloat && t != Type.tDouble)
    one_instruction(f, expr, t == Type.tFloat ? Sse.sqrtss : Sse.sqrtsd)
    return true
}

//! `length` of a dynamic array: the size field of its header
def private array_length(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (length(expr.arguments) != 1 || expr.arguments[0]._type.baseType != Type.tArray)
    let l = f->take_ref(expr.arguments[0])
    let d = f->alloc(32, false)
    f->address(Reg.rax, l)
    f->release(l)
    f.prog.a |> mov(d, mem(Reg.rax, ARRAY_SIZE))
    f->finish(expr, d, 32)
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
def private make_range(var f : JitFrame; expr : ExprCall const?) : bool {
    let count = length(expr.arguments)
    return false if (count != 1 && count != 2)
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
    let home = f->wide_home(expr)
    if (count == 0) {
        f->zero_bytes(home, t.sizeOf)
    } elif (count == 1) {
        let l = f->take(expr.arguments[0])
        if (floats) {
            f->load(Reg.xmm0, l)
            f.prog.a |> pshufd(Reg.xmm0, Reg.xmm0, 0)
        } else {
            f->broadcast(Reg.xmm0, l)
        }
        f->release(l)
        f->address(Reg.rax, home)
        for (k in range(lanes / 4)) {
            f.prog.a |> sse_store(Sse.movups, mem(Reg.rax, 16 * k), Reg.xmm0)
        }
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

let private INTRINSICS <- {
    intrinsic_key("$", "range") => @@make_range,
    intrinsic_key("$", "urange") => @@make_range,
    intrinsic_key("$", "range64") => @@make_range,
    intrinsic_key("$", "urange64") => @@make_range,
    intrinsic_key("$", "vfloat8") => @@make_wide,
    intrinsic_key("$", "vfloat16") => @@make_wide,
    intrinsic_key("$", "vint8") => @@make_wide,
    intrinsic_key("$", "vint16") => @@make_wide,
    intrinsic_key("$", "vuint8") => @@make_wide,
    intrinsic_key("$", "vuint16") => @@make_wide,
    intrinsic_key("$", "float") => @@convert,
    intrinsic_key("$", "double") => @@convert,
    intrinsic_key("$", "int") => @@convert,
    intrinsic_key("$", "int64") => @@convert,
    intrinsic_key("$", "uint") => @@convert,
    intrinsic_key("$", "uint64") => @@convert,
    intrinsic_key("$", "int8") => @@convert,
    intrinsic_key("$", "uint8") => @@convert,
    intrinsic_key("$", "int16") => @@convert,
    intrinsic_key("$", "uint16") => @@convert,
    intrinsic_key("$", "bitfield") => @@convert,
    intrinsic_key("$", "bitfield8") => @@convert,
    intrinsic_key("$", "bitfield16") => @@convert,
    intrinsic_key("$", "bitfield64") => @@convert,
    intrinsic_key("$", "float2") => @@make_vector,
    intrinsic_key("$", "float3") => @@make_vector,
    intrinsic_key("$", "float4") => @@make_vector,
    intrinsic_key("$", "int2") => @@make_vector,
    intrinsic_key("$", "int3") => @@make_vector,
    intrinsic_key("$", "int4") => @@make_vector,
    intrinsic_key("$", "uint2") => @@make_vector,
    intrinsic_key("$", "uint3") => @@make_vector,
    intrinsic_key("$", "uint4") => @@make_vector,
    intrinsic_key("$", "length") => @@array_length,
    intrinsic_key("math", "sqrt") => @@square_root,
    intrinsic_key("math", "rcp_est") => @@rcp_est,
    intrinsic_key("math", "length") => @@vector_length
}

//! lowers a call of a builtin that has a handler; the answer is
//! whether one took it
def jit_intrinsic(var f : JitFrame; expr : ExprCall const?) : bool {
    var taken = false
    INTRINSICS |> get(
                      intrinsic_key(string(expr.func._module.name),
                                    string(expr.func.name))) $(handler) {
        taken = invoke(handler, f, expr)
    }
    return taken
}
