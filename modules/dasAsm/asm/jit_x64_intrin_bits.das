options gen2
options indenting = 4

module jit_x64_intrin_bits shared public

require asm/asm_x64
require asm/jit_x64_frame
require daslib/ast_boost

//! the intrinsics of bits: scans for the lowest and the highest set
//! bit, the count of set bits, the full product of two 64-bit
//! numbers, and the runtime's hashes of strings and numbers

//! `ctz` and `clz` of a 32- or 64-bit number: the bit scans the
//! runtime's functions are. They leave zero undefined, and so does
//! this
def bit_scan(var f : JitFrame; expr : ExprCall const?) : bool {
    return false if (length(expr.arguments) != 1)
    let bits = scalar_bits(expr.arguments[0]._type)
    return false if (bits != 32 && bits != 64)
    let d = f->own_reg(f->take(expr.arguments[0]))
    let r = gp(bits, index_of(d))
    if (expr.func.name == "ctz") {
        f.prog.a |> bsf(r, r)
    } else {
        f.prog.a |> bsr(r, r)
        f.prog.a |> alu(Alu.xor, r, bits - 1)
    }
    f->finish(expr, d, bits)
    return true
}
