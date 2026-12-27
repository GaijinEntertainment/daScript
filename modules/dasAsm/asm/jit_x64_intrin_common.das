options gen2
options force_inscope_pod
options indenting = 4

module jit_x64_intrin_common shared public

require asm/asm_x64_vec
require asm/jit_x64_frame
require daslib/ast_boost

//! the helpers every family of intrinsics shares

//! a builtin that is one instruction: `op result, argument`
def one_instruction(var f : JitFrame; expr : ExprCall const?; op : Sse) {
    let l = f->take(expr.arguments[0])
    let bits = scalar_bits(expr._type)
    let d = f->alloc(bits, is_fp(expr._type))
    f->fresh(d)
    f->sse_loc(op, d, l)
    f->release(l)
    f->finish(expr, d, bits)
}

//! a vector of its own type: the same value, a wide one in its
//! register as it is, one in memory copied to where its consumer
//! wants it. So is `abs` of unsigned lanes
def same_vector(var f : JitFrame; expr : ExprCall const?) {
    if (!isWideValue(expr._type)) {
        f->set_loc(expr, f->take(expr.arguments[0]))
        return
    }
    var from = f->take_loc(expr.arguments[0])
    if (is_ymm_value(from) && f->made(expr).kind == LocKind.none) {
        //! a variable read from its register stays a read of it
        from.stores = false
        f->set_loc(expr, from)
        return
    }
    let home = f->wide_home(expr)
    f->wide_put(home, from, expr._type)
    f->release(from)
    f->set_loc(expr, home)
}

//! a builtin that is one instruction of the lanes of its two
//! operands, the row `row`, a step at a time
def binary_lanes(var f : JitFrame; expr : ExprCall const?; row : Sse) : bool {
    return f->lanewise(expr, false, 0u, f->wide_step(false)) $(ops, c, _t) {
        let a = f->lane_reg(ops[0], c, f.x0)
        let b = f->lane_reg(ops[1], c, f.x1)
        f->lane_op(row, f.x0, a, b)
        return f.x0
    }
}

//! `binary_lanes` of an `Sse38` row
def binary_lanes(var f : JitFrame; expr : ExprCall const?; row : Sse38) : bool {
    return f->lanewise(expr, false, 0u, f->wide_step(false)) $(ops, c, _t) {
        let a = f->lane_reg(ops[0], c, f.x0)
        let b = f->lane_reg(ops[1], c, f.x1)
        f->lane_op38(row, f.x0, a, b)
        return f.x0
    }
}
