options gen2
options indenting = 4

module jit_x64_intrin_cmp shared public

require asm/asm_x64 // nolint:STYLE030 the Asm its rows are emitted into
require asm/asm_x64_vec
require asm/jit_x64_frame
require daslib/ast_boost

//! the lane compares and select of the lane lattice. Each works 16
//! bytes at a time in xmm0 and xmm1, once for every 16 bytes of a
//! wide vector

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
