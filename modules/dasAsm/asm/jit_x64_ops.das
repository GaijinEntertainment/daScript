options gen2
options force_inscope_pod
options indenting = 4

module jit_x64_ops shared public

require asm/asm_x64
require asm/asm_x64_vec

//! the operators of the language as rows: what each one does, and the
//! instruction, the condition or the shift that does it

enum Do2 {
    none
    arith
    assign
    compare
    multiply
    divide
    logic
    shift
    assign_multiply
    assign_divide
    assign_shift
    assign_logic
}

struct Op2 {
    what : Do2 = Do2.none
    alu : Alu = Alu.add
    cond : Cond = Cond.e        //! of a signed comparison
    ucond : Cond = Cond.e       //! of an unsigned one
    rem : bool = false
    is_or : bool = false
    sse : Sse = Sse.movss       //! the float form; movss marks an operator floats do not have
    stores : bool = false       //! a compound assignment
    fcond : Cond = Cond.e       //! of a float comparison, read after ucomiss
    //! ucomiss takes the operands swapped, so that unordered compares
    //! false
    fswap : bool = false
    shift : Shift = Shift.shl   //! of an unsigned left operand
    sshift : Shift = Shift.shl  //! of a signed one
}

let OP2 <- {
    "+" => Op2(what = Do2.arith, alu = Alu.add, sse = Sse.addss),
    "-" => Op2(what = Do2.arith, alu = Alu.sub, sse = Sse.subss),
    "&" => Op2(what = Do2.arith, alu = Alu.and),
    "|" => Op2(what = Do2.arith, alu = Alu.or),
    "^" => Op2(what = Do2.arith, alu = Alu.xor),
    "+=" => Op2(what = Do2.assign, alu = Alu.add, sse = Sse.addss, stores = true),
    "-=" => Op2(what = Do2.assign, alu = Alu.sub, sse = Sse.subss, stores = true),
    "*=" => Op2(what = Do2.assign_multiply, sse = Sse.mulss, stores = true),
    "/=" => Op2(what = Do2.assign_divide, sse = Sse.divss, stores = true),
    "%=" => Op2(what = Do2.assign_divide, rem = true),
    "<<=" => Op2(what = Do2.assign_shift, shift = Shift.shl, sshift = Shift.shl),
    ">>=" => Op2(what = Do2.assign_shift, shift = Shift.shr, sshift = Shift.sar),
    "<<<=" => Op2(what = Do2.assign_shift, shift = Shift.rol, sshift = Shift.rol),
    ">>>=" => Op2(what = Do2.assign_shift, shift = Shift.ror, sshift = Shift.ror),
    "&=" => Op2(what = Do2.assign, alu = Alu.and),
    "|=" => Op2(what = Do2.assign, alu = Alu.or),
    "^=" => Op2(what = Do2.assign, alu = Alu.xor),
    "&&=" => Op2(what = Do2.assign_logic),
    "||=" => Op2(what = Do2.assign_logic, is_or = true),
    "^^=" => Op2(what = Do2.assign, alu = Alu.xor),
    "^^" => Op2(what = Do2.arith, alu = Alu.xor),
    "==" => Op2(what = Do2.compare, cond = Cond.e, ucond = Cond.e, fcond = Cond.e),
    "!=" => Op2(what = Do2.compare, cond = Cond.ne, ucond = Cond.ne, fcond = Cond.ne),
    "<" => Op2(what = Do2.compare, cond = Cond.l, ucond = Cond.b, fcond = Cond.a, fswap = true),
    "<=" => Op2(what = Do2.compare, cond = Cond.le, ucond = Cond.be, fcond = Cond.ae, fswap = true),
    ">" => Op2(what = Do2.compare, cond = Cond.g, ucond = Cond.a, fcond = Cond.a),
    ">=" => Op2(what = Do2.compare, cond = Cond.ge, ucond = Cond.ae, fcond = Cond.ae),
    "*" => Op2(what = Do2.multiply, sse = Sse.mulss),
    "/" => Op2(what = Do2.divide, sse = Sse.divss),
    "%" => Op2(what = Do2.divide, rem = true),
    "<<" => Op2(what = Do2.shift, shift = Shift.shl, sshift = Shift.shl),
    ">>" => Op2(what = Do2.shift, shift = Shift.shr, sshift = Shift.sar),
    "<<<" => Op2(what = Do2.shift, shift = Shift.rol, sshift = Shift.rol),
    ">>>" => Op2(what = Do2.shift, shift = Shift.ror, sshift = Shift.ror),
    "&&" => Op2(what = Do2.logic),
    "||" => Op2(what = Do2.logic, is_or = true)
}

enum Do1 {
    none
    step
    negate
    complement
    invert
}

struct Op1 {
    what : Do1 = Do1.none
    alu : Alu = Alu.add
    post : bool = false
}

let OP1 <- {
    "++" => Op1(what = Do1.step, alu = Alu.add),
    "--" => Op1(what = Do1.step, alu = Alu.sub),
    "+++" => Op1(what = Do1.step, alu = Alu.add, post = true),
    "---" => Op1(what = Do1.step, alu = Alu.sub, post = true),
    "-" => Op1(what = Do1.negate),
    "~" => Op1(what = Do1.complement),
    "!" => Op1(what = Do1.invert)
}

//! what an operator does to each lane of a vector
enum LaneDo {
    none
    add
    sub
    mul
    div
    bit_and
    bit_or
    bit_xor
    shl
    shr
}

//! what the operator `op` of the row `row` does to the lanes of a
//! vector; none for one that is not a lane at a time: a comparison, a
//! remainder, a rotation, an operator of bools
def lane_do(op : string; row : Op2) : LaneDo {
    return LaneDo.none if (op == "^^" || op == "^^=")
    if (row.what == Do2.arith || row.what == Do2.assign) {
        return LaneDo.add if (row.alu == Alu.add)
        return LaneDo.sub if (row.alu == Alu.sub)
        return LaneDo.bit_and if (row.alu == Alu.and)
        return row.alu == Alu.or ? LaneDo.bit_or : LaneDo.bit_xor
    }
    return LaneDo.mul if (row.what == Do2.multiply || row.what == Do2.assign_multiply)
    return LaneDo.div if ((row.what == Do2.divide || row.what == Do2.assign_divide) && !row.rem)
    if (row.what == Do2.shift || row.what == Do2.assign_shift) {
        return LaneDo.shl if (row.shift == Shift.shl)
        return LaneDo.shr if (row.shift == Shift.shr)
    }
    return LaneDo.none
}
