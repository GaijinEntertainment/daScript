options gen2
options force_inscope_pod
options no_aliasing = false
options indenting = 4

module jit_x64_intrin_build shared public

require asm/asm_x64
require asm/asm_x64_vec
require asm/jit_x64_frame
require daslib/ast_boost
require daslib/rtti
require math
require daslib/strings_boost
require strings

//! the constructors of vectors made in vector registers: pieces laid
//! end to end, lanes widened, narrowed and converted, and constants

//! how many lanes a value of `t` has, one for a scalar
def lane_count(t : TypeDeclPtr; k : LaneKind) : int => t.sizeOf / k.bytes

//! the form a constant of `bits` bits is kept in: a value narrower
//! than 32 bits zero-extended, a 32-bit one as its bit pattern
//! sign-extended
def constant_form(value : int64; bits : int) : int64 {
    return value if (bits == 64)
    return int64(int(value)) if (bits == 32)
    return value & ((1l << int64(bits)) - 1l)
}

//! what a vector is made of: values whose lanes lie end to end in it
struct Parts {
    ops : array<Lanes>
    kinds : array<LaneKind>
    bytes : array<int>      //! how many bytes of the vector each value fills
    to : LaneKind           //! the lanes the values are made
    t : Reg                 //! a register of the pool the conversions may use
}

//! the memory an instruction reads the value `l` at: its slot, or its
//! bytes in the blob
def private readable(l : Loc) : Mem =>
    l.kind == LocKind.place ? Mem(anchor = Label(id = l.then_id)) : l.mem

//! true for a scalar whose low bytes are the lane of kind `to` it
//! becomes: a whole number no narrower, or a number of that very kind
def is_lane(k, to : LaneKind) : bool =>
    k.fp == to.fp && k.half == to.half && (k.fp ? k.bytes == to.bytes : k.bytes >= to.bytes)

//! the scalar `l` of kind `k` as the lane of kind `to` it becomes:
//! itself when its low bytes are that lane, else a float cut to a
//! whole number in eax, or a double as a float in `t`
def private as_lane(var f : JitFrame; l : Loc; k, to : LaneKind; t : Reg) : Loc {
    return l if (is_lane(k, to))
    var from = l
    if (l.kind == LocKind.imm) {
        f->load(t, l)
        from = Loc(kind = LocKind.reg, reg = t, bits = l.bits, fp = true)
    }
    if (to.fp) {
        if (from.reg != t) {
            f->fresh(t)
        }
        f->sse_loc(Sse.cvtsd2ss, t, from)
        return Loc(kind = LocKind.reg, reg = t, bits = 32, fp = true)
    }
    cut_to_lane(f, from, k, to)
    return Loc(kind = LocKind.reg, reg = Reg.eax, bits = 32)
}

//! the float or double `from` of kind `k` cut toward zero to a lane
//! of kind `to`, in eax: a 32-bit unsigned one is the low half of 64
//! bits
def cut_to_lane(var f : JitFrame; from : Loc; k, to : LaneKind) {
    f->sse_loc(sized_sse(Sse.cvttss2si, 8 * k.bytes),
               to.bytes == 4 && !to.signed ? Reg.rax : Reg.eax, from)
}

//! the low `n` bytes of `l` become the bytes from `by` on of the xmm
//! register `x`. Those at the bottom come first, and leave the rest
//! of `x` to the ones that follow
def private put_piece(var f : JitFrame; x : Reg; l : Loc; by, n : int) {
    assume a = f.prog.a
    var from = l
    if (l.kind == LocKind.imm) {
        let r = gp(n == 8 ? 64 : 32, 0)
        f->load(r, l)
        from = Loc(kind = LocKind.reg, reg = r, bits = 8 * max(n, 4))
    }
    if (by == 0) {
        f->in_xmm(x, from, from.fp)
        return
    }
    let in_reg = from.kind == LocKind.reg
    let in_vec = in_reg && is_xmm(from.reg)
    if (in_vec && n == 8 && by == 8) {
        a |> sse(Sse.punpcklqdq, x, from.reg)
    } elif (n < 4 || (n == 8 && by == 8) || (in_reg && !in_vec)) {
        if (in_reg) {
            a |> pinsr(x, from.reg, 8 * n, by / n)
        } else {
            a |> pinsr(x, readable(from), 8 * n, by / n)
        }
    } else {
        for (i in range(n / 4)) {
            if (in_vec) {
                a |> insertps(x, from.reg, by / 4 + i, i)
            } else {
                a |> insertps(x, shifted(readable(from), 4 * i), by / 4 + i)
            }
        }
    }
}

//! the 16 bytes from `start` on of the parts laid end to end, in an
//! xmm register: the one that holds them already, or `x`
def private joined(var f : JitFrame; p : Parts; start : int; x : Reg) : Reg {
    var at = -start
    for (o, k, n in p.ops, p.kinds, p.bytes) {
        let by = at
        at += n
        continue if (at <= 0)
        break if (by >= 16)
        return f->bytes_at(o, -by, x) if (by <= 0 && at >= 16)
        put_piece(f, x, n == p.to.bytes ? as_lane(f, o.l, k, p.to, p.t) : o.l, by, n)
    }
    return x
}

//! step `k` of the parts laid end to end
def private joined_step(var f : JitFrame; p : Parts; k : int) : Reg {
    return joined(f, p, 16 * k, f.x0) if (f.lane_step == 16)
    return f->lane_reg(p.ops[k], 0, f.x0) if (p.bytes[0] == 32)
    let low = joined(f, p, 32 * k, vec_of(f.x0, 128))
    let high = joined(f, p, 32 * k + 16, Reg.xmm1)
    f.prog.a |> vinsertf128(f.x0, vec_of(low, 256), high, 1)
    return f.x0
}

//! `bits` in every 32-bit lane of `t`, at the width of a step
def private every_lane_of(var f : JitFrame; t : Reg; bits : uint) {
    f->spread(vec_of(t, 128), f->every(bits))
    f->both_halves(t, f.lane_step)
}

let private FLOAT_2_31 = 0x4f000000u
let private FLOAT_2_16 = 0x47800000u

//! the lanes of `from` made lanes of the other kind, in `x`: floats
//! cut toward zero to whole numbers, or whole numbers rounded to
//! floats. Unsigned lanes spend `x1` and `t`
[arch(at = "../ARCHITECTURE.md#built-vectors")]
def private convert_lanes(var f : JitFrame; x, from : Reg; to_ints, signed : bool; t : Reg) {
    assume a = f.prog.a
    if (signed) {
        a |> sse(to_ints ? Sse.cvttps2dq : Sse.cvtdq2ps, x, from)
        return
    }
    let tt = f->stepped(t)
    if (to_ints) {
        every_lane_of(f, t, FLOAT_2_31)
        f->lane_op(Sse.subps, f.x1, from, tt)
        a |> sse(Sse.cvttps2dq, f.x1, f.x1)
        a |> sse(Sse.cvttps2dq, x, from)
        a |> sse(Sse.movaps, tt, x)
        a |> pshift(Sse.psrad, tt, 31)
        a |> sse(Sse.pand, f.x1, tt)
        a |> sse(Sse.por, x, f.x1)
        return
    }
    every_lane_of(f, t, FLOAT_2_16)
    a |> sse(Sse.movaps, f.x1, from)
    a |> pshift(Sse.psrld, f.x1, 16)
    a |> sse(Sse.cvtdq2ps, f.x1, f.x1)
    a |> sse(Sse.mulps, f.x1, tt)
    if (x != from) {
        a |> sse(Sse.movaps, x, from)
    }
    a |> pshift(Sse.pslld, x, 16)
    a |> pshift(Sse.psrld, x, 16)
    a |> sse(Sse.cvtdq2ps, x, x)
    a |> sse(Sse.addps, x, f.x1)
}

//! a vector of floats from one of as many 32-bit integers, or the
//! other way round
def private converted_vector(var f : JitFrame; expr : ExprCall const?; from, to : LaneKind) : bool {
    let signed = to.fp ? from.signed : to.signed
    let t = signed ? Reg.none : f->pool_reg(128, true)
    return false if (!signed && t == Reg.none)
    var ops <- [f->lane_operand(expr.arguments[0])]
    f->at_step(isWideValue(expr._type) ? f->wide_step(to.fp && signed) : 16) {
        f->lane_results(expr, ops, true) $(o, k) {
            let given = f->lane_reg(o[0], k, f.x0)
            convert_lanes(f, f.x0, given, !to.fp, signed, t)
            return f.x0
        }
    }
    if (t != Reg.none) {
        f->release_reg(t)
    }
    return true
}

//! the instruction that widens lanes of kind `from` to `bytes` bytes
def private widening_row(from : LaneKind; bytes : int) : Sse38 {
    if (from.bytes == 2) {
        return from.signed ? Sse38.pmovsxwd : Sse38.pmovzxwd
    }
    if (bytes == 2) {
        return from.signed ? Sse38.pmovsxbw : Sse38.pmovzxbw
    }
    return from.signed ? Sse38.pmovsxbd : Sse38.pmovzxbd
}

//! a vector of integers from one of as many narrower ones, each
//! widened by its sign: one instruction a step
def private widened_vector(var f : JitFrame; expr : ExprCall const?; from, to : LaneKind) : bool {
    let row = widening_row(from, to.bytes)
    var ops <- [f->lane_operand(expr.arguments[0])]
    f->at_step(isWideValue(expr._type) ? f->wide_step(false) : 16) {
        let read = f.lane_step / (to.bytes / from.bytes)
        f->lane_results(expr, ops, true) $(o, k) {
            f->widened_bytes(row, f.x0, o[0], read * k, read, Reg.xmm1)
            return f.x0
        }
    }
    return true
}

//! what brings a lane into the narrow range before a pack: `limit`
//! masks it, or with `clamps` is the most it may be; 0 for neither
struct Narrowing {
    from : LaneKind
    ratio : int
    limit : uint
    clamps : bool
    packs_signed : bool
}

def private narrowing_of(from, to : LaneKind; sat : bool) : Narrowing {
    var res = Narrowing(from = from, ratio = from.bytes / to.bytes, packs_signed = sat && to.signed,
                        clamps = sat)
    if (!sat || !from.signed) {
        let most = (1u << uint(8 * to.bytes - (res.packs_signed ? 1 : 0))) - 1u
        res.limit = from.bytes == 2 ? most * 0x10001u : most
    }
    return res
}

//! step `k` of the operand `o` with its lanes in the narrow range, in
//! the register it is in or in `x`; `t` holds the limit
def private in_range(var f : JitFrame; n : Narrowing; o : Lanes; k : int; x, t : Reg) : Reg {
    let from = f->lane_reg(o, k, x)
    return from if (n.limit == 0u)
    if (n.clamps) {
        f->lane_op38(n.from.bytes == 2 ? Sse38.pminuw : Sse38.pminud, x, from, f->stepped(t))
    } else {
        f->lane_op(Sse.pand, x, from, f->stepped(t))
    }
    return x
}

//! the lanes of `a` and then of `b` at half their `bytes`, into `d`:
//! in each 16 bytes of the registers on its own
def private packed(var f : JitFrame; n : Narrowing; bytes : int; d, a, b : Reg) {
    if (bytes == 2) {
        f->lane_op(n.packs_signed ? Sse.packsswb : Sse.packuswb, d, a, b)
    } elif (n.packs_signed || n.ratio == 4) {
        f->lane_op(Sse.packssdw, d, a, b)
    } else {
        f->lane_op38(Sse38.packusdw, d, a, b)
    }
}

//! a vector of integers from one of as many wider ones, each keeping
//! its low bits, or with `sat` clamped to the range of the narrow
//! lane. A 32-byte result is packed 32 bytes a step and its middle
//! quarters exchanged; any other is packed 16 bytes a step
def private narrowed_vector(var f : JitFrame; expr : ExprCall const?; from, to : LaneKind;
                            sat : bool) : bool {
    let n = narrowing_of(from, to, sat)
    let source = expr.arguments[0]._type.sizeOf
    let wide = isWideValue(expr._type)
    let steps = wide ? n.ratio : max(source / 16, 1)
    let t = n.limit != 0u ? f->pool_reg(128, true) : Reg.none
    let u = steps == 4 ? f->pool_reg(128, true) : Reg.none
    let ready = (n.limit == 0u || t != Reg.none) && (steps != 4 || u != Reg.none)
    if (ready) {
        var ops <- [f->lane_operand(expr.arguments[0])]
        f->at_step(wide ? f->wide_step(false) : 16) {
            if (n.limit != 0u) {
                every_lane_of(f, t, n.limit)
            }
            f->lane_results(expr, ops, true) $(o, k) {
                let low = in_range(f, n, o[0], steps * k, f.x0, t)
                let high = steps > 1 ? in_range(f, n, o[0], steps * k + 1, f.x1, t) : low
                packed(f, n, from.bytes, f.x0, low, high)
                if (steps == 4) {
                    let third = in_range(f, n, o[0], 4 * k + 2, u, t)
                    packed(f, n, 4, u, third, in_range(f, n, o[0], 4 * k + 3, f.x1, t))
                    packed(f, n, 2, f.x0, f.x0, u)
                } elif (n.ratio == 4) {
                    packed(f, n, 2, f.x0, f.x0, f.x0)
                }
                if (f.lane_step == 32) {
                    f.prog.a |> vpermq(f.x0, f.x0, 216)
                }
                return f.x0
            }
        }
    }
    for (r in fixed_array(t, u)) {
        if (r != Reg.none) {
            f->release_reg(r)
        }
    }
    return ready
}

//! the 32-bit words of the vector `expr` builds when every value it
//! is built of is a constant whose low bytes are its lane; none
//! otherwise
def private constant_words(var f : JitFrame; expr : ExprCall const?; to : LaneKind) : array<uint> {
    var words : array<uint>
    let bytes = expr._type.sizeOf
    return <- words if (to.half || length(expr.arguments) * to.bytes != bytes)
    for (arg in expr.arguments) {
        let k = lane_kind(arg._type)
        return <- words if (f->peek(arg).kind != LocKind.imm || !is_lane(k, to)
                            || arg._type.sizeOf != k.bytes)
    }
    words |> resize((bytes + 15) / 16 * 4)
    let keep = to.bytes == 4 ? 0xffffffffu : (1u << uint(8 * to.bytes)) - 1u
    for (arg, i in expr.arguments, count()) {
        let at = i * to.bytes
        words[at / 4] |= (uint(f->peek(arg).imm) & keep) << uint(8 * (at % 4))
    }
    return <- words
}

//! a vector of constants: a number of up to 8 bytes, 16 bytes of the
//! blob, or the bytes of a wide one there, loaded a step at a time
def private constant_vector(var f : JitFrame; expr : ExprCall const?; words : array<uint>) {
    let t = expr._type
    for (arg in expr.arguments) {
        f->take_loc(arg)
    }
    let bits = scalar_bits(t)
    if (bits != 0 && bits <= 64) {
        let value = int64(uint64(words[0]) | (uint64(words[1]) << 32ul))
        f->set_loc(expr, Loc(kind = LocKind.imm, imm = constant_form(value, bits), bits = bits,
                             fp = is_fp(t), lanes = lanes_of(t)))
        return
    }
    let first = f->blob(words[0], words[1], words[2], words[3], lanes_of(t))
    if (bits != 0) {
        f->set_loc(expr, first)
        return
    }
    for (i in range(1, length(words) / 4)) {
        f->blob(words[4 * i], words[4 * i + 1], words[4 * i + 2], words[4 * i + 3], 4)
    }
    var ops : array<Lanes>
    f->at_step(isWideValue(t) ? f->wide_step(lane_kind(t).fp) : 16) {
        f->lane_results(expr, ops, true) $(_o, k) {
            f.prog.a |> sse(Sse.movups, f.x0, shifted(readable(first), f.lane_step * k))
            return f.x0
        }
    }
}

//! the values `expr` is built of, taken. The scalars become lanes of
//! kind `to`
def private parts_of(var f : JitFrame; expr : ExprCall const?; to : LaneKind; t : Reg) : Parts {
    return <- Parts(ops <- [for (arg in expr.arguments); f->lane_operand(arg)],
                    kinds <- [for (arg in expr.arguments); lane_kind(arg._type)],
                    bytes <- [for (arg in expr.arguments);
                              to.bytes * lane_count(arg._type, lane_kind(arg._type))],
                    to = to, t = t)
}

//! true when each value `expr` is built of is a scalar of kind `k`
def private all_scalars(expr : ExprCall const?; k : LaneKind) : bool {
    let first = value_base(expr.arguments[0]._type)
    for (arg in expr.arguments) {
        return false if (arg._type.sizeOf != k.bytes || value_base(arg._type) != first)
    }
    return true
}

let private HALF_NO_SIGN = 0x7fff7fffu
let private HALF_INFINITY = 0x7c007c00u

//! a vector of half floats up to 16 bytes from scalars: of half
//! floats each keeps its bits, but for the lowest one of a NaN, which
//! the runtime's trip through a float and back sets; of numbers each
//! is made a float and rounded, which takes F16C
def private half_lanes_of_scalars(var f : JitFrame; expr : ExprCall const?; k : LaneKind) : bool {
    assume a = f.prog.a
    let lanes = length(expr.arguments)
    let eight = lanes == 8 && !k.half
    return false if (!k.half && (!f.prog.features.f16c || k.bytes < 4
                                 || (eight && !k.fp && !k.signed && !f.prog.features.avx2)))
    let t = f->pool_reg(128, true)
    return false if (t == Reg.none)
    let to = k.half || k.bytes != 8 ? k : LaneKind(bytes = 4, fp = true)
    let p <- parts_of(f, expr, to, t)
    f->at_step(eight ? 32 : 16) {
        joined(f, p, 0, Reg.xmm0)
        if (eight) {
            let high = joined(f, p, 16, Reg.xmm1)
            a |> vinsertf128(f.x0, f.x0, high, 1)
        }
        if (k.half) {
            f->load(Reg.xmm1, f->every(HALF_NO_SIGN))
            a |> sse(Sse.pand, Reg.xmm1, Reg.xmm0)
            f->load(t, f->every(HALF_INFINITY))
            a |> sse(Sse.pcmpgtw, Reg.xmm1, t)
            a |> pshift(Sse.psrlw, Reg.xmm1, 15)
            a |> sse(Sse.por, Reg.xmm0, Reg.xmm1)
        } else {
            if (!to.fp) {
                convert_lanes(f, f.x0, f.x0, false, k.signed, t)
            }
            a |> vcvtps2ph(Reg.xmm0, f.x0, 0)
        }
    }
    if (eight) {
        f->scratch_ymm_done()
    }
    for (o in p.ops) {
        f->release(o.l)
    }
    f->release_reg(t)
    if (lanes == 3) {
        f->keep_half_lanes(3)
    }
    f->lanes_out(expr, Reg.xmm0)
    return true
}

//! a vector from values whose lanes lie end to end in it: vectors and
//! scalars of its own lanes, or scalars of one type that become them.
//! Floats to ints, and 32-bit integers to floats, are laid as they
//! are and converted together
def private joined_vector(var f : JitFrame; expr : ExprCall const?; to : LaneKind) : bool {
    let k = lane_kind(expr.arguments[0]._type)
    let scalars = all_scalars(expr, k)
    return half_lanes_of_scalars(f, expr, k) if (to.half && scalars && !isWideValue(expr._type))
    var given = 0
    for (arg in expr.arguments) {
        let own = lane_kind(arg._type)
        return false if (own.bytes == 0 || is_small3(arg._type))
        let as_is = own.bytes == to.bytes && own.fp == to.fp && own.half == to.half
        return false if (!as_is && (!scalars || own.half || to.half))
        given += arg._type.sizeOf / own.bytes
    }
    return false if (given * to.bytes != expr._type.sizeOf)
    let together = (scalars && k.bytes == 4 && to.bytes == 4
        && (k.fp ? !to.fp && to.signed : to.fp))
    return false if (together ? isWideValue(expr._type) : scalars && !k.fp && !is_lane(k, to))
    let signed = k.fp || k.signed
    let spends = scalars && (together ? !signed : k.fp && !is_lane(k, to))
    let t = spends ? f->pool_reg(128, true) : Reg.none
    return false if (spends && t == Reg.none)
    var p <- parts_of(f, expr, together ? k : to, t)
    f->at_step(isWideValue(expr._type) ? f->wide_step(to.fp) : 16) {
        f->lane_results(expr, p.ops, true) $(_o, i) {
            let x = joined_step(f, p, i)
            return x if (!together)
            convert_lanes(f, f.x0, x, !to.fp, signed, t)
            return f.x0
        }
    }
    if (spends) {
        f->release_reg(t)
    }
    return true
}

//! a vector from two or more scalars or shorter vectors, or from one
//! vector of as many lanes of another kind, made in vector registers.
//! False, with nothing taken, for any other constructor and where the
//! pool has no register to give
[arch(at = "../ARCHITECTURE.md#built-vectors")]
def built_vector(var f : JitFrame; expr : ExprCall const?) : bool {
    let to = lane_kind(expr._type)
    return false if (to.bytes == 0 || to.bytes == 8 || empty(expr.arguments))
    let sat = ends_with(string(expr.func.name), "_sat")
    if (length(expr.arguments) > 1) {
        return false if (sat)
        let words <- constant_words(f, expr, to)
        if (!empty(words)) {
            constant_vector(f, expr, words)
            return true
        }
        return joined_vector(f, expr, to)
    }
    let t = expr.arguments[0]._type
    let from = lane_kind(t)
    return false if (from.bytes == 0 || from.bytes == 8 || from.half || to.half
                     || lane_count(t, from) == 1
                     || lane_count(t, from) != lane_count(expr._type, to))
    if (from.fp != to.fp) {
        return from.bytes == to.bytes && converted_vector(f, expr, from, to)
    }
    return false if (from.bytes == to.bytes)
    return (from.bytes < to.bytes ? widened_vector(f, expr, from, to)
        : narrowed_vector(f, expr, from, to, sat))
}
