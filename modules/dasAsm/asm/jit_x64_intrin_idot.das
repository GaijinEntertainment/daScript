options gen2
options indenting = 4

module jit_x64_intrin_idot shared public

require asm/asm_x64
require asm/asm_x64_vec
require asm/jit_x64_frame
require asm/jit_x64_intrin_common
require daslib/ast_boost

//! the integer lattice: the unsigned average and saturating
//! difference, the integer dots, the byte shuffle and the byte
//! interleaves. Each works a step at a time in the frame's two
//! scratch registers, once for every step of a wide vector

//! `avg` and `sub_sat` of unsigned 8-bit and 16-bit lanes: `(a + b +
//! 1) >> 1`, and `a - b` where a > b and 0 otherwise, each one
//! instruction a lane
def unsigned_lanes(var f : JitFrame; expr : ExprCall const?) : bool {
    let k = lane_kind(expr.arguments[0]._type)
    return false if (k.fp || k.half || k.signed || (k.bytes != 1 && k.bytes != 2))
    let avg = expr.func.name == "avg"
    let op = (avg ? (k.bytes == 1 ? Sse.pavgb : Sse.pavgw)
        : (k.bytes == 1 ? Sse.psubusb : Sse.psubusw))
    return binary_lanes(f, expr, op)
}

//! the four sums of four products of 16 8-bit lanes `a` and `b`, each
//! product exact in 32 bits, into `t`: the halves of each widen to
//! 16-bit lanes, a of its sign or with `zero_a` of none and b of its
//! sign, pmaddwd adds the products in pairs and phaddd the pairs
def private dot_quads(var f : JitFrame; a, b : Lanes; c : int; t : Reg; zero_a : bool) {
    assume s = f.prog.a
    let widen_a = zero_a ? Sse38.pmovzxbw : Sse38.pmovsxbw
    f->read_lanes(a, c, Reg.xmm0)
    s |> sse38(widen_a, t, Reg.xmm0)
    f->read_lanes(b, c, Reg.xmm1)
    s |> sse38(Sse38.pmovsxbw, Reg.xmm1, Reg.xmm1)
    s |> sse(Sse.pmaddwd, t, Reg.xmm1)
    s |> pshufd(Reg.xmm0, Reg.xmm0, 238)
    s |> sse38(widen_a, Reg.xmm0, Reg.xmm0)
    f->read_lanes(b, c, Reg.xmm1)
    s |> pshufd(Reg.xmm1, Reg.xmm1, 238)
    s |> sse38(Sse38.pmovsxbw, Reg.xmm1, Reg.xmm1)
    s |> sse(Sse.pmaddwd, Reg.xmm0, Reg.xmm1)
    s |> sse38(Sse38.phaddd, t, Reg.xmm0)
}

//! the low or the `high` 16 bytes of step `c` of the operand `o`,
//! each byte widened by `op` to a 16-bit lane of the ymm register
//! `d`: from memory, or from the ymm register the operand is in,
//! whose high half goes through the low half of `d` itself
def private widened_half(var f : JitFrame; op : Sse38; d : Reg; o : Lanes; c : int; high : bool) {
    if (o.placed) {
        f.prog.a |> sse38(op, d, shifted(o.at, 32 * c + (high ? 16 : 0)))
    } elif (high) {
        f.prog.a |> vextractf128(vec_of(d, 128), o.l.reg, 1)
        f.prog.a |> sse38(op, d, vec_of(d, 128))
    } else {
        f.prog.a |> sse38(op, d, vec_of(o.l.reg, 128))
    }
}

//! the eight sums of four products of 32 8-bit lanes of `a` and `b`,
//! each exact in 32 bits, into `t`, with AVX2: each 16 bytes widen to
//! 16-bit lanes straight from where the operand is, vpmaddwd adds the
//! products in pairs, vphaddd the pairs within each half of the
//! register, and vpermq puts the sums of the second 16 bytes after
//! those of the first
def private dot_quads_wide(var f : JitFrame; a, b : Lanes; c : int; t : Reg; zero_a : bool) {
    assume s = f.prog.a
    let widen_a = zero_a ? Sse38.pmovzxbw : Sse38.pmovsxbw
    widened_half(f, widen_a, t, a, c, false)
    widened_half(f, Sse38.pmovsxbw, f.x1, b, c, false)
    s |> sse(Sse.pmaddwd, t, f.x1)
    widened_half(f, widen_a, f.x0, a, c, true)
    widened_half(f, Sse38.pmovsxbw, f.x1, b, c, true)
    s |> sse(Sse.pmaddwd, f.x0, f.x1)
    s |> sse38(Sse38.phaddd, t, f.x0)
    s |> vpermq(t, t, 216)
}

//! `idot4`, `idot` and `idot2`: integer dot products, exact and
//! wrapping in 32 bits. idot4 sums each four products of 8-bit lanes
//! - a signed or unsigned, b signed - into a 32-bit lane, idot the
//! sixteen of them into one number, idot2 each two products of 16-bit
//! lanes; with three arguments the first is added to the lanes
def integer_dot(var f : JitFrame; expr : ExprCall const?) : bool {
    let first = length(expr.arguments) - 2
    let ka = lane_kind(expr.arguments[first]._type)
    let kb = lane_kind(expr.arguments[first + 1]._type)
    return false if (ka.fp || kb.fp || !kb.signed || ka.bytes != kb.bytes
                     || (ka.bytes != 1 && ka.bytes != 2))
    if (ka.bytes == 2) {
        return false if (!ka.signed)
        return f->lanewise(expr, false, 0u, f->wide_step(false)) $(ops, c, _t) {
            let a = f->lane_reg(ops[first], c, f.x0)
            let b = f->lane_reg(ops[first + 1], c, f.x1)
            f->lane_op(Sse.pmaddwd, f.x0, a, b)
            if (first == 1) {
                f->lane_op(Sse.paddd, f.x0, f.x0, f->lane_reg(ops[0], c, f.x1))
            }
            return f.x0
        }
    }
    let whole = expr.func.name == "idot"
    let step = whole || !isWideValue(expr._type) ? 16 : f->wide_step(false)
    return f->lanewise(expr, true, 0u, step) $(ops, c, t) {
        if (step == 32) {
            dot_quads_wide(f, ops[first], ops[first + 1], c, t, !ka.signed)
        } else {
            dot_quads(f, ops[first], ops[first + 1], c, t, !ka.signed)
        }
        if (whole) {
            f.prog.a |> sse38(Sse38.phaddd, t, t)
            f.prog.a |> sse38(Sse38.phaddd, t, t)
        } elif (first == 1) {
            f->lane_op(Sse.paddd, f.x0, f->lane_reg(ops[0], c, f.x0), t)
            return f.x0
        }
        return t
    }
}

//! `shuffle(lut, idx)`: byte i is the byte of its 16 of lut that the
//! low four bits of idx's byte i pick, as the runtime's
//! `das_wshuffle` masks it; pshufb on the masked index
def byte_shuffle(var f : JitFrame; expr : ExprCall const?) : bool {
    return f->lanewise(expr, true, 0x0f0f0f0fu, f->wide_step(false)) $(ops, c, t) {
        f->read_lanes(ops[1], c, f.x1)
        f.prog.a |> sse(Sse.pand, f.x1, t)
        f->read_lanes(ops[0], c, f.x0)
        f.prog.a |> sse38(Sse38.pshufb, f.x0, f.x1)
        return f.x0
    }
}

//! `zip_low` and `zip_high` interleave the bytes of a half of a and
//! b, `unzip_even` and `unzip_odd` put the even or the odd bytes of a
//! before those of b. An unzip keeps the bytes it wants in the low
//! halves of 16-bit lanes and packs them, which never saturates
def byte_interleave(var f : JitFrame; expr : ExprCall const?) : bool {
    let name = string(expr.func.name)
    let zip = name == "zip_low" || name == "zip_high"
    return f->lanewise(expr, !zip, zip ? 0u : 0x00ff00ffu, 16) $(ops, c, t) {
        assume a = f.prog.a
        f->read_lanes(ops[0], c, Reg.xmm0)
        f->read_lanes(ops[1], c, Reg.xmm1)
        if (zip) {
            a |> sse(name == "zip_low" ? Sse.punpcklbw : Sse.punpckhbw, Reg.xmm0, Reg.xmm1)
            return Reg.xmm0
        }
        if (name == "unzip_odd") {
            a |> pshift(Sse.psrld, Reg.xmm0, 8)
            a |> pshift(Sse.psrld, Reg.xmm1, 8)
        }
        a |> sse(Sse.pand, Reg.xmm0, t)
        a |> sse(Sse.pand, Reg.xmm1, t)
        a |> sse(Sse.packuswb, Reg.xmm0, Reg.xmm1)
        return Reg.xmm0
    }
}
