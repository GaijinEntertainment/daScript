options gen2
options indenting = 4

module jit_x64_intrin_simd shared public

require asm/asm_x64
require asm/jit_x64_frame
require daslib/ast_boost

//! the intrinsics of the lane lattice: lane compares and select, the
//! unsigned average and saturating difference, the integer dots, the
//! byte shuffle and the byte interleaves. Each works 16 bytes at a
//! time in xmm0 and xmm1, once for every 16 bytes of a wide vector

//! the row that compares lanes of `bytes` bytes for equality
def private equal_row(bytes : int) : Sse =>
    bytes == 1 ? Sse.pcmpeqb : (bytes == 2 ? Sse.pcmpeqw : Sse.pcmpeqd)

//! float lanes compared as C compares them, a NaN unequal to
//! everything: `b < a` for gt and `b <= a` for ge
def private compare_floats(var f : JitFrame; name : string) : Reg {
    if (name == "cmp_gt" || name == "cmp_ge") {
        f.prog.a |> cmpps(Reg.xmm1, Reg.xmm0, name == "cmp_gt" ? 1 : 2)
        return Reg.xmm1
    }
    let pred = name == "cmp_eq" ? 0 : (name == "cmp_ne" ? 4 : (name == "cmp_lt" ? 1 : 2))
    f.prog.a |> cmpps(Reg.xmm0, Reg.xmm1, pred)
    return Reg.xmm0
}

//! signed lanes ordered: `a > b` for gt, `b > a` for lt, and le and
//! ge as the other two inverted
def private compare_signed(var f : JitFrame; name : string; bytes : int) : Reg {
    let gt = bytes == 1 ? Sse.pcmpgtb : (bytes == 2 ? Sse.pcmpgtw : Sse.pcmpgtd)
    let over = name == "cmp_gt" || name == "cmp_le"
    let d = over ? Reg.xmm0 : Reg.xmm1
    let s = over ? Reg.xmm1 : Reg.xmm0
    f.prog.a |> sse(gt, d, s)
    if (name == "cmp_le" || name == "cmp_ge") {
        f->invert(d, s)
    }
    return d
}

//! unsigned lanes ordered by the least or the greatest of the two:
//! `a <= b` where min(a, b) is a, `a >= b` where max(a, b) is a, and
//! gt and lt as those inverted
def private compare_unsigned(var f : JitFrame; name : string; bytes : int) : Reg {
    assume a = f.prog.a
    let least = name == "cmp_le" || name == "cmp_gt"
    if (bytes == 1) {
        a |> sse(least ? Sse.pminub : Sse.pmaxub, Reg.xmm1, Reg.xmm0)
    } elif (bytes == 2) {
        a |> sse38(least ? Sse38.pminuw : Sse38.pmaxuw, Reg.xmm1, Reg.xmm0)
    } else {
        a |> sse38(least ? Sse38.pminud : Sse38.pmaxud, Reg.xmm1, Reg.xmm0)
    }
    a |> sse(equal_row(bytes), Reg.xmm1, Reg.xmm0)
    if (name == "cmp_gt" || name == "cmp_lt") {
        f->invert(Reg.xmm1, Reg.xmm0)
    }
    return Reg.xmm1
}

//! lanes of kind `k` compared, `a` in xmm0 and `b` in xmm1, into a
//! mask of the same lanes, all ones where the comparison holds: the
//! register that holds the mask. SSE orders only signed integers, so
//! an unsigned lane is ordered by its least or greatest with the
//! other
def private compare_lanes(var f : JitFrame; name : string; k : LaneKind) : Reg {
    return compare_floats(f, name) if (k.fp)
    if (name == "cmp_eq" || name == "cmp_ne") {
        f.prog.a |> sse(equal_row(k.bytes), Reg.xmm0, Reg.xmm1)
        if (name == "cmp_ne") {
            f->invert(Reg.xmm0, Reg.xmm1)
        }
        return Reg.xmm0
    }
    return k.signed ? compare_signed(f, name, k.bytes) : compare_unsigned(f, name, k.bytes)
}

//! `cmp_eq`, `cmp_ne`, `cmp_lt`, `cmp_le`, `cmp_gt` and `cmp_ge` of
//! two vectors: a mask of lanes as wide as theirs, -1 where the
//! comparison holds and 0 where it does not, as the runtime's
//! `das_vcmp` makes it. Half float lanes are the runtime's
def lane_compare(var f : JitFrame; expr : ExprCall const?) : bool {
    let k = lane_kind(expr.arguments[0]._type)
    return false if (k.bytes == 0 || k.bytes == 8 || k.half)
    let name = string(expr.func.name)
    return f->lanewise(expr, false, 0u) $(ops, c, _t) {
        f->read_lanes(ops[0], c, Reg.xmm0)
        f->read_lanes(ops[1], c, Reg.xmm1)
        return compare_lanes(f, name, k)
    }
}

//! `select(mask, a, b)`: each byte of a where the mask's byte is set,
//! of b where it is clear, `(mask & a) | (~mask & b)` as the
//! runtime's `das_vselect` takes it a byte at a time; any lanes, half
//! floats too
def lane_select(var f : JitFrame; expr : ExprCall const?) : bool {
    return f->lanewise(expr, true, 0u) $(ops, c, t) {
        assume a = f.prog.a
        f->read_lanes(ops[0], c, Reg.xmm0)
        f->read_lanes(ops[1], c, Reg.xmm1)
        a |> sse(Sse.pand, Reg.xmm1, Reg.xmm0)
        f->read_lanes(ops[2], c, t)
        a |> sse(Sse.pandn, Reg.xmm0, t)
        a |> sse(Sse.por, Reg.xmm0, Reg.xmm1)
        return Reg.xmm0
    }
}

//! `avg` and `sub_sat` of unsigned 8-bit and 16-bit lanes: `(a + b +
//! 1) >> 1`, and `a - b` where a > b and 0 otherwise, each one
//! instruction a lane
def unsigned_lanes(var f : JitFrame; expr : ExprCall const?) : bool {
    let k = lane_kind(expr.arguments[0]._type)
    return false if (k.fp || k.half || k.signed || (k.bytes != 1 && k.bytes != 2))
    let avg = expr.func.name == "avg"
    let op = (avg ? (k.bytes == 1 ? Sse.pavgb : Sse.pavgw)
        : (k.bytes == 1 ? Sse.psubusb : Sse.psubusw))
    return f->lanewise(expr, false, 0u) $(ops, c, _t) {
        f->read_lanes(ops[0], c, Reg.xmm0)
        f->read_lanes(ops[1], c, Reg.xmm1)
        f.prog.a |> sse(op, Reg.xmm0, Reg.xmm1)
        return Reg.xmm0
    }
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
        return f->lanewise(expr, false, 0u) $(ops, c, _t) {
            f->read_lanes(ops[first], c, Reg.xmm0)
            f->read_lanes(ops[first + 1], c, Reg.xmm1)
            f.prog.a |> sse(Sse.pmaddwd, Reg.xmm0, Reg.xmm1)
            if (first == 1) {
                f->read_lanes(ops[0], c, Reg.xmm1)
                f.prog.a |> sse(Sse.paddd, Reg.xmm0, Reg.xmm1)
            }
            return Reg.xmm0
        }
    }
    let whole = expr.func.name == "idot"
    return f->lanewise(expr, true, 0u) $(ops, c, t) {
        dot_quads(f, ops[first], ops[first + 1], c, t, !ka.signed)
        if (whole) {
            f.prog.a |> sse38(Sse38.phaddd, t, t)
            f.prog.a |> sse38(Sse38.phaddd, t, t)
        } elif (first == 1) {
            f->read_lanes(ops[0], c, Reg.xmm0)
            f.prog.a |> sse(Sse.paddd, Reg.xmm0, t)
            return Reg.xmm0
        }
        return t
    }
}

//! `shuffle(lut, idx)`: byte i is the byte of its 16 of lut that the
//! low four bits of idx's byte i pick, as the runtime's
//! `das_wshuffle` masks it; pshufb on the masked index
def byte_shuffle(var f : JitFrame; expr : ExprCall const?) : bool {
    return f->lanewise(expr, true, 0x0f0f0f0fu) $(ops, c, t) {
        f->read_lanes(ops[1], c, Reg.xmm1)
        f.prog.a |> sse(Sse.pand, Reg.xmm1, t)
        f->read_lanes(ops[0], c, Reg.xmm0)
        f.prog.a |> sse38(Sse38.pshufb, Reg.xmm0, Reg.xmm1)
        return Reg.xmm0
    }
}

//! `zip_low` and `zip_high` interleave the bytes of a half of a and
//! b, `unzip_even` and `unzip_odd` put the even or the odd bytes of a
//! before those of b. An unzip keeps the bytes it wants in the low
//! halves of 16-bit lanes and packs them, which never saturates
def byte_interleave(var f : JitFrame; expr : ExprCall const?) : bool {
    let name = string(expr.func.name)
    let zip = name == "zip_low" || name == "zip_high"
    return f->lanewise(expr, !zip, zip ? 0u : 0x00ff00ffu) $(ops, c, t) {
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
