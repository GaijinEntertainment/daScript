options gen2
options indenting = 4

module jit_x64_intrin_common shared public

require asm/asm_x64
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

