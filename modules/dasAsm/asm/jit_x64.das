options gen2
options indenting = 4

module jit_x64 shared public

require asm/asm_x64
require asm/jit_x64_frame public
require asm/jit_x64_intrin
require asm/jit_x64_plan
require daslib/ast_boost
require daslib/rtti
require daslib/math_bits
require daslib/try_exits
require jit
require math
require strings

enum private Do2 {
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

struct private Op2 {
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

//! a goto through a finally section is told apart by its label's
//! index
//! in one 64-bit mask
let private MAX_GOTO_LABELS = 64

let private OP2 <- {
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

enum private Do1 {
    none
    step
    negate
    complement
    invert
}

struct private Op1 {
    what : Do1 = Do1.none
    alu : Alu = Alu.add
    post : bool = false
}

let private OP1 <- {
    "++" => Op1(what = Do1.step, alu = Alu.add),
    "--" => Op1(what = Do1.step, alu = Alu.sub),
    "+++" => Op1(what = Do1.step, alu = Alu.add, post = true),
    "---" => Op1(what = Do1.step, alu = Alu.sub, post = true),
    "-" => Op1(what = Do1.negate),
    "~" => Op1(what = Do1.complement),
    "!" => Op1(what = Do1.invert)
}

//! the System V integer argument registers, in order: rdi, rsi, rdx,
//! rcx, r8, r9

class JitVisitor : JitFrame {
    def override preVisitExprBlockExpression(blk : ExprBlock const?;
                                             expr : Expression const?) : void {
        statement = key(expr)
        step_at(expr, loop_bodies |> key_exists(key(blk)))
    }

    def override visitExprBlockExpression(blk : ExprBlock const?; expr : Expression const?) : void {
        return if (!empty(failed))
        call_free_live -= home_ends?[key(expr)] ?? 0
        if (locs |> key_exists(key(expr))) {
            release(take(expr))
        } elif (handled != key(expr)) {
            fail("statement {expr.__rtti}", expr.at)
        }
    }

    //! while a program compiles, a panic in a handler is recorded as an
    //! error of the program and the visit goes on: the node being visited
    //! when the count of errors grew is the one whose handler panicked
    def panicked() : bool {
        if (blamed == null && prog.program != null && length(prog.program.errors) != errors_seen) {
            blamed = entered
        }
        return blamed != null
    }

    //! the handler of `expr` is about to run: it makes its value in the
    //! register a consumer asked for, when one did
    def override visitExpression(expr : Expression const?) : void {
        prefer = Reg.none
        return if (empty(asked_in))
        prefer = asked_in?[key(expr)] ?? Reg.none
        asked_in |> erase(key(expr))
    }

    //! a value asked for in a register is made in the register of the
    //! operand it is built on - the value under a cast, the left side of
    //! an operator - so that operand is asked for there too
    def ask_below(expr : Expression const?) {
        let into = asked_in?[key(expr)] ?? Reg.none
        return if (into == Reg.none)
        var under : Expression const?
        if (expr is ExprCast) {
            under = (expr as ExprCast).subexpr
        } elif (expr is ExprOp2) {
            under = (expr as ExprOp2).left
        }
        if (under != null) {
            asked_in |> insert(key(under), into)
        }
    }

    def override preVisitExpression(expr : Expression const?) : void {
        panicked()
        entered = expr
        prefer = Reg.none
        if (!empty(asked_in)) {
            ask_below(expr)
        }
        if (!empty(read_before) && read_before |> key_exists(key(expr))) {
            let right = read_before?[key(expr)] ?? null
            read_before |> erase(key(expr))
            read_now(right, !writes_nothing(expr))
        }
    }

    //! the body of the function, or of the block literal, being compiled:
    //! the one block every return leaves
    def is_top(expr : ExprBlock const?) : bool =>
        this_block != 0ul ? key(expr) == this_block : key(expr) == top_block

    //! a finally section of a function's or a block literal's own body
    //! runs on every way out. Every return jumps to the epilogue label,
    //! so that label is bound here, ahead of the section; the result
    //! waits in a slot while the section runs, and the code that really
    //! leaves gets a label of its own
    def override preVisitExprBlockFinal(blk : ExprBlock const?) : void {
        return if (!empty(failed))
        if (!is_top(blk)) {
            //! the block ran to its end: that is way out 0
            let f = final_stack[length(final_stack) - 1]
            prog.a |> mov(dword_ptr(slot_mem(f.selector)), 0)
            prog.a |> bind(f.entry)
            return
        }
        prog.a |> bind(epilogue)
        let s = alloc_slot()
        if (result_in_rax()) {
            prog.a |> movd(Reg.xmm0, Reg.rax)
        }
        prog.a |> sse_store(Sse.movups, slot_mem(s), Reg.xmm0)
        finals |> insert(key(blk), s)
    }

    def override preVisitExprBlockFinalExpression(blk : ExprBlock const?;
                                                  expr : Expression const?) : void {
        statement = key(expr)
        step_at(expr, false)
    }

    def override visitExprBlockFinalExpression(blk : ExprBlock const?;
                                               expr : Expression const?) : void {
        visitExprBlockExpression(blk, expr)
    }

    def override visitExprBlockFinal(blk : ExprBlock const?) : void {
        return if (!empty(failed))
        if (!is_top(blk)) {
            after_final()
            return
        }
        let s = finals?[key(blk)] ?? -1
        prog.a |> sse(Sse.movups, Reg.xmm0, slot_mem(s))
        if (result_in_rax()) {
            prog.a |> movd(Reg.rax, Reg.xmm0)
        }
        slots[s] = false
        epilogue = new_label(prog.a)
    }

    //! a block with a finally section starts with its locals zeroed: the
    //! section runs on every way out, and reads as empty a local whose
    //! declaration that way out never reached a block a macro spliced
    //! into the code as it was written - `apply` does, once a field - is
    //! still marked as a block literal, with its arguments gone. It runs
    //! in place; a return in it leaves the block
    def is_spliced(blk : ExprBlock const?) : bool =>
        blk.blockFlags.isClosure && key(blk) != this_block && length(blk.arguments) == 0

    def override preVisitExprBlock(blk : ExprBlock const?) : void {
        open_scope()
        return if (!empty(failed))
        if (is_spliced(blk)) {
            spliced |> push(new_label(prog.a))
            spliced_finals |> push(length(final_stack))
        }
        if (length(blk.finalList) != 0) {
            if (blk.stackVarBottom > blk.stackVarTop) {
                zero_bytes(Loc(kind = LocKind.mem, mem = local_mem(blk.stackVarTop)),
                           int(blk.stackVarBottom - blk.stackVarTop))
            }
            if (!is_top(blk)) {
                final_stack |> push(
                                    FinalBlock(entry = new_label(prog.a), selector = alloc_slot(),
                                               loop_depth = length(loop_stack)))
            }
        }
        //! after its own finally section is open: a goto to a label of the
        //! block does not leave the block
        declare_labels(blk)
    }

    //! the code after an inner block's finally section: the block that
    //! ran to its end goes on; a return, a break and a continue go on to
    //! the next finally section around them, or to where they were going.
    //! A return leaves the loops between the two on its way, as it would
    //! have left them at once
    def after_final() {
        let f = final_stack[length(final_stack) - 1]
        final_stack |> pop()
        let selector = dword_ptr(slot_mem(f.selector))
        let outside = length(final_stack) - 1
        if (f.returns) {
            let other = new_label(prog.a)
            prog.a |> alu(Alu.cmp, selector, 1)
            prog.a |> jcc(Cond.ne, other)
            leave_loops(outside >= 0 ? final_stack[outside].loop_depth : 0, f.loop_depth)
            if (outside >= 0) {
                enter_final(outside, 1)
            } else {
                prog.a |> sse(Sse.movups, Reg.xmm0, result_parked)
                if (result_in_rax()) {
                    prog.a |> movd(Reg.rax, Reg.xmm0)
                }
                prog.a |> jmp(epilogue)
            }
            prog.a |> bind(other)
        }
        for (way in range(2, 4)) {
            continue if (way == 2 ? !f.breaks : !f.continues)
            let other = new_label(prog.a)
            prog.a |> alu(Alu.cmp, selector, way)
            prog.a |> jcc(Cond.ne, other)
            leave_round(way, outside, f.loop_depth - 1)
            prog.a |> bind(other)
        }
        for (i in range(MAX_GOTO_LABELS)) {
            continue if ((f.gotos & (1ul << uint64(i))) == 0ul)
            let other = new_label(prog.a)
            prog.a |> alu(Alu.cmp, selector, 4 + i)
            prog.a |> jcc(Cond.ne, other)
            goto_from(i, outside, f.loop_depth)
            prog.a |> bind(other)
        }
        slots[f.selector] = false
    }

    //! the rest of a goto to label `i`, the loops from `loop_depth` on
    //! already left: through the finally section `top` when the label
    //! is outside it too, else straight to the label
    def goto_from(i, top, loop_depth : int) {
        var scope = LabelScope()
        for (s in label_scopes) {
            if (i >= s.first && i < s.first + s.count) {
                scope = s
            }
        }
        if (top >= 0 && scope.final_depth <= top) {
            leave_loops(final_stack[top].loop_depth, loop_depth)
            enter_final(top, 4 + i)
        } else {
            leave_loops(scope.loop_depth, loop_depth)
            prog.a |> jmp(label_targets[i])
        }
    }

    //! the finally section of `final_stack[at]` runs, told how the code
    //! left it: 1 a return, 2 a break, 3 a continue, 4 + i a goto to
    //! label i
    def enter_final(at, way : int) {
        if (way >= 4) {
            final_stack[at].gotos |= 1ul << uint64(way - 4)
        } elif (way == 1) {
            final_stack[at].returns = true
        } elif (way == 2) {
            final_stack[at].breaks = true
        } else {
            final_stack[at].continues = true
        }
        prog.a |> mov(dword_ptr(slot_mem(final_stack[at].selector)), way)
        prog.a |> jmp(final_stack[at].entry)
    }

    //! leaves the loops `from` .. `to` of the open ones, innermost first:
    //! a dynamic array is unlocked, an iterator closed
    def leave_loops(from, to : int) {
        var any = false
        for (back in range(to - from)) {
            let loop = loop_of(loop_stack[to - 1 - back])
            for (i in range(loop.count)) {
                let src = loop_sources[loop.first + loop.count - 1 - i]
                continue if (src.unlock < 0 && src.kind != SourceKind.sequence)
                if (!any) {
                    spill_pool()
                    any = true
                }
                leave_source(src)
            }
        }
    }

    //! the last step of a return, its value already in xmm0, or in rax
    //! when the function's native entry hands it back there. With no
    //! inner finally section open it is a jump to the epilogue; else the
    //! value waits in the frame and the innermost section runs, told it
    //! is a return
    def leave_function() {
        if (empty(final_stack)) {
            last_leave = this_block == 0ul ? length(prog.a.code) : -1
            prog.a |> jmp(epilogue)
            return
        }
        if (result_parked.base == Reg.none) {
            result_parked = frame_bytes(16)
        }
        if (result_in_rax()) {
            prog.a |> movd(Reg.xmm0, Reg.rax)
        }
        prog.a |> sse_store(Sse.movups, result_parked, Reg.xmm0)
        enter_final(length(final_stack) - 1, 1)
    }

    //! a break or a continue to loop `index`: a jump to the loop's end or
    //! to its next round, through the finally section `top` when it
    //! belongs to a block between here and the loop
    def leave_round(way, top, index : int) {
        if (top >= 0 && final_stack[top].loop_depth > index) {
            enter_final(top, way)
        } else {
            let loop = loop_of(loop_stack[index])
            prog.a |> jmp(way == 2 ? loop.done : loop.next)
        }
    }

    //! the labels a block declares are known from its start: a goto ahead
    //! of a label jumps to it all the same
    def declare_labels(blk : ExprBlock const?) {
        var scope = LabelScope(body = key(blk), first = length(label_ids),
                               loop_depth = length(loop_stack), final_depth = length(final_stack))
        for (e in blk.list) {
            if (e is ExprLabel) {
                label_ids |> push((e as ExprLabel).labelName)
                label_targets |> push(new_label(prog.a))
                scope.count ++
            }
        }
        if (scope.count != 0) {
            label_scopes |> push(scope)
        }
    }

    //! a label is where the code is now
    def override preVisitExprLabel(expr : ExprLabel const?) : void {
        return if (!empty(failed))
        for (back in range(length(label_scopes))) {
            let scope = label_scopes[length(label_scopes) - 1 - back]
            for (i in range(scope.first, scope.first + scope.count)) {
                if (label_ids[i] == expr.labelName) {
                    align_target(prog.align)
                    prog.a |> bind(label_targets[i])
                    done(expr)
                    return
                }
            }
        }
        fail("label {expr.labelName} of no open block", expr.at)
    }

    //! `goto label N` jumps to the label of that number in the nearest
    //! block around that declares one; `goto expr` picks among every
    //! label in reach by the number it computes, and a number that names
    //! none raises the interpreter's panic. A jump out of loops leaves
    //! them as a break would
    def override visitExprGoto(expr : ExprGoto const?) : void {
        return if (!empty(failed))
        let computed = expr.subexpr != null
        if (computed) {
            let v = take(expr.subexpr)
            load(Reg.eax, v)
            release(v)
        }
        var seen : array<int>
        for (back in range(length(label_scopes))) {
            let scope = label_scopes[length(label_scopes) - 1 - back]
            let through = scope.final_depth != length(final_stack)
            if (through && computed) {
                fail("computed goto out of a block with a finally section", expr.at)
                return
            }
            for (i in range(scope.first, scope.first + scope.count)) {
                let id = label_ids[i]
                continue if (seen |> has_value(id) || (!computed && id != expr.labelName))
                seen |> push(id)
                let other = new_label(prog.a)
                if (computed) {
                    prog.a |> alu(Alu.cmp, Reg.eax, id)
                    prog.a |> jcc(Cond.ne, other)
                }
                if (through && i >= MAX_GOTO_LABELS) {
                    fail("goto out of a block with a finally section to one of more than " +
                         "{MAX_GOTO_LABELS} labels", expr.at)
                    return
                }
                goto_from(i, length(final_stack) - 1, length(loop_stack))
                prog.a |> bind(other)
                if (!computed) {
                    done(expr)
                    return
                }
            }
        }
        if (computed) {
            prog.a |> jmp(check("invalid label index", expr.at))
            done(expr)
        } else {
            fail("goto to label {expr.labelName} of no open block", expr.at)
        }
    }

    def override visitExprBlock(expr : ExprBlock const?) : void {
        close_scope()
        if (!empty(label_scopes) && label_scopes[length(label_scopes) - 1].body == key(expr)) {
            let scope = label_scopes[length(label_scopes) - 1]
            label_scopes |> pop()
            label_ids |> resize(scope.first)
            label_targets |> resize(scope.first)
        }
        if (is_spliced(expr) && !empty(spliced)) {
            prog.a |> bind(spliced[length(spliced) - 1])
            spliced |> pop()
            spliced_finals |> pop()
        } elif (expr.blockFlags.isClosure && key(expr) != this_block && empty(failed)) {
            fail("block literal the JIT did not open", expr.at)
        }
        done(expr)
    }

    //! `with` is its body: the fields the body names were resolved when
    //! the program was compiled, so the subject itself is never evaluated
    def override visitExprWith(expr : ExprWith const?) : void {
        if (expr._with != null && locs |> key_exists(key(expr._with))) {
            release(take_loc(expr._with))
        }
        done(expr)
    }

    def override visitExprConstInt(expr : ExprConstInt const?) : void {
        whole_constant(expr, int64(expr.value))
    }

    def override visitExprConstUInt(expr : ExprConstUInt const?) : void {
        whole_constant(expr, int64(expr.value))
    }

    def override visitExprConstInt64(expr : ExprConstInt64 const?) : void {
        whole_constant(expr, expr.value)
    }

    def override visitExprConstUInt64(expr : ExprConstUInt64 const?) : void {
        whole_constant(expr, int64(expr.value))
    }

    def override visitExprConstInt8(expr : ExprConstInt8 const?) : void {
        whole_constant(expr, int64(expr.value))
    }

    def override visitExprConstUInt8(expr : ExprConstUInt8 const?) : void {
        whole_constant(expr, int64(expr.value))
    }

    def override visitExprConstInt16(expr : ExprConstInt16 const?) : void {
        whole_constant(expr, int64(expr.value))
    }

    def override visitExprConstUInt16(expr : ExprConstUInt16 const?) : void {
        whole_constant(expr, int64(expr.value))
    }

    //! a constant narrower than 32 bits is kept the way such a value
    //! lives in a register: zero-extended
    def whole_constant(expr : Expression const?; value : int64) {
        let bits = scalar_bits(expr._type)
        let kept = (bits == 64 ? value
            : (bits == 32 ? int64(int(value)) : value & ((1l << int64(bits)) - 1l)))
        set_loc(expr, Loc(kind = LocKind.imm, imm = kept, bits = bits))
    }

    def override visitExprConstBitfield(expr : ExprConstBitfield const?) : void {
        whole_constant(expr, int64(expr.getValue))
    }

    def override visitExprConstEnumeration(expr : ExprConstEnumeration const?) : void {
        whole_constant(expr,
                       find_enum_value(unsafe(reinterpret<Enumeration?>(expr._type.enumType)),
                                       string(expr.value)))
    }

    def override visitExprConstBool(expr : ExprConstBool const?) : void {
        whole_constant(expr, expr.value ? 1l : 0l)
    }

    def override visitExprConstFloat(expr : ExprConstFloat const?) : void {
        let bits = unsafe(reinterpret<int>(expr.value))
        set_loc(expr, Loc(kind = LocKind.imm, imm = int64(bits), bits = 32, fp = true))
    }

    def override visitExprConstDouble(expr : ExprConstDouble const?) : void {
        set_loc(expr,
                Loc(kind = LocKind.imm, imm = unsafe(reinterpret<int64>(expr.value)), bits = 64,
                    fp = true))
    }

    def override visitExprConstFloat2(expr : ExprConstFloat2 const?) : void {
        wide_const(expr, expr.value.x, expr.value.y, 0., 0., 2)
    }

    //! a float3 or float4 constant is 16 bytes in the blob
    def wide_const(expr : Expression const?; x, y, z, w : float; lanes : int) {
        unsafe {
            wide_lanes(expr, reinterpret<uint>(x), reinterpret<uint>(y), reinterpret<uint>(z),
                       reinterpret<uint>(w), lanes)
        }
    }

    //! a vector constant of three or four lanes is 16 bytes in the blob;
    //! one of two lanes is a 64-bit value
    def wide_lanes(expr : Expression const?; x, y, z, w : uint; lanes : int) {
        if (lanes == 2) {
            set_loc(expr,
                    Loc(kind = LocKind.imm, imm = int64(uint64(x) | (uint64(y) << 32ul)), bits = 64,
                        fp = true, lanes = 2))
            return
        }
        set_loc(expr, blob(x, y, z, w, lanes))
    }

    //! a half float constant is its 16 bits
    def override visitExprConstFloat16(expr : ExprConstFloat16 const?) : void {
        set_loc(expr,
                Loc(kind = LocKind.imm, imm = int64(unsafe(reinterpret<uint16>(expr.value))),
                    bits = 16))
    }

    def override visitExprConstRange(expr : ExprConstRange const?) : void {
        wide_lanes(expr, uint(expr.value.x), uint(expr.value.y), 0u, 0u, 2)
    }

    def override visitExprConstURange(expr : ExprConstURange const?) : void {
        wide_lanes(expr, expr.value.x, expr.value.y, 0u, 0u, 2)
    }

    def override visitExprConstRange64(expr : ExprConstRange64 const?) : void {
        wide_quads(expr, uint64(expr.value.x), uint64(expr.value.y))
    }

    def override visitExprConstURange64(expr : ExprConstURange64 const?) : void {
        wide_quads(expr, expr.value.x, expr.value.y)
    }

    //! a constant of two 64-bit integers is four lanes in the blob, the
    //! low half of each first
    def wide_quads(expr : Expression const?; x, y : uint64) {
        wide_lanes(expr, uint(x & 0xfffffffful), uint(x >> 32ul), uint(y & 0xfffffffful),
                   uint(y >> 32ul), 4)
    }

    def override visitExprConstInt2(expr : ExprConstInt2 const?) : void {
        wide_lanes(expr, uint(expr.value.x), uint(expr.value.y), 0u, 0u, 2)
    }

    def override visitExprConstInt3(expr : ExprConstInt3 const?) : void {
        wide_lanes(expr, uint(expr.value.x), uint(expr.value.y), uint(expr.value.z), 0u, 3)
    }

    def override visitExprConstInt4(expr : ExprConstInt4 const?) : void {
        wide_lanes(expr, uint(expr.value.x), uint(expr.value.y), uint(expr.value.z),
                   uint(expr.value.w), 4)
    }

    def override visitExprConstUInt2(expr : ExprConstUInt2 const?) : void {
        wide_lanes(expr, expr.value.x, expr.value.y, 0u, 0u, 2)
    }

    def override visitExprConstUInt3(expr : ExprConstUInt3 const?) : void {
        wide_lanes(expr, expr.value.x, expr.value.y, expr.value.z, 0u, 3)
    }

    def override visitExprConstUInt4(expr : ExprConstUInt4 const?) : void {
        wide_lanes(expr, expr.value.x, expr.value.y, expr.value.z, expr.value.w, 4)
    }

    def override visitExprConstFloat3(expr : ExprConstFloat3 const?) : void {
        wide_const(expr, expr.value.x, expr.value.y, expr.value.z, 0., 3)
    }

    def override visitExprConstFloat4(expr : ExprConstFloat4 const?) : void {
        wide_const(expr, expr.value.x, expr.value.y, expr.value.z, expr.value.w, 4)
    }

    //! true when the lanes a swizzle picks follow one another
    def lanes_in_a_row(expr : ExprSwizzle const?) : bool {
        let first = int(expr.fields[0])
        for (i in range(length(expr.fields))) {
            return false if (int(expr.fields[i]) != first + i)
        }
        return true
    }

    //! lanes of a vector of small lanes: the ones that follow one another
    //! are the same memory read as fewer lanes, any other pick is copied
    //! lane by lane into a slot
    def small_swizzle(expr : ExprSwizzle const?) {
        let lane = lane_bytes(expr.value._type)
        let count = length(expr.fields)
        let first = int(expr.fields[0])
        let l = in_memory(take_ref(expr.value))
        if (lanes_in_a_row(expr)) {
            set_loc(expr, typed(shifted(l, lane * first), expr._type))
            return
        }
        let s = alloc_slot()
        let src = direct(l)
        for (i in range(count)) {
            var from = shifted(src, lane * int(expr.fields[i]))
            from.bits = 8 * lane
            from.fp = false
            from.lanes = 0
            load(Reg.eax, from)
            prog.a |> mov(shifted(slot_mem(s), lane * i), gp(8 * lane, 0))
        }
        release(l)
        set_loc(expr, typed(Loc(kind = LocKind.mem, mem = slot_mem(s), slot = s), expr._type))
    }

    //! one component of a vector: in memory it is the float at its
    //! offset, in a register it moves to lane 0
    def override visitExprSwizzle(expr : ExprSwizzle const?) : void {
        return if (!empty(failed))
        if (wide_small_lanes(expr.value._type)) {
            small_swizzle(expr)
            return
        }
        if (expr.value._type.isWideVectorType || expr._type.isWideVectorType) {
            wide_swizzle(expr)
            return
        }
        if (is_range64(expr.value._type)) {
            range64_swizzle(expr)
            return
        }
        if (is_small(expr.value._type) || is_small(expr._type)) {
            small_swizzle(expr)
            return
        }
        var l = take_ref(expr.value)
        if (l.kind == LocKind.imm) {
            l = in_memory(l)
        }
        let count = length(expr.fields)
        let ints = is_int_vector(expr.value._type)
        let first = int(expr.fields[0])
        let in_a_row = lanes_in_a_row(expr)
        var pick = 0
        for (i in range(4)) {
            pick |= int(expr.fields[min(i, count - 1)]) << (2 * i)
        }
        if (lanes_of(expr.value._type) == 0 || l.kind == LocKind.imm) {
            fail("swizzle of an unsupported shape", expr.at)
            return
        }
        if (is_place(l) && in_a_row) {
            //! lanes that follow one another in memory are the same memory read
            //! as fewer lanes
            l = shifted(l, 4 * first)
            l.bits = count == 1 ? 32 : scalar_bits(expr._type)
            l.lanes = count == 1 ? 0 : count
            l.fp = count > 1 || !ints
            set_loc(expr, l)
            return
        }
        if (l.kind == LocKind.ind) {
            l = valued(l)
        }
        let d = own_reg(l)
        if (pick != 0xe4) {
            prog.a |> shufps(d, d, pick)
        }
        if (count == 1 && ints) {
            let g = alloc(32, false)
            prog.a |> movd(g, d)
            release_reg(d)
            finish(expr, g, 32)
        } else {
            finish(expr, d, count == 1 ? 32 : scalar_bits(expr._type), count == 1 ? 0 : count)
        }
    }

    //! a variable is its memory: read when the consumer needs the value,
    //! written through by an assignment a variable is its memory: read
    //! when the consumer needs the value, written through by an
    //! assignment. A reference, and an argument of a type passed by
    //! pointer, hold the address instead an argument of a block around
    //! the one being compiled: every block keeps the address of its
    //! arguments in the function's frame while it runs, where a block
    //! inside it finds them
    def outer_argument(expr : ExprVar const?) {
        let around = block_vars?[intptr(expr.variable)] ?? 0ul
        if (!(block_args |> key_exists(around))) {
            fail("argument {expr.name} of a block the JIT did not compile", expr.at)
            return
        }
        let t = expr.variable._type
        let home = block_args?[around] ?? Mem()
        let at = 16 * slot_of(expr)
        if (t.flags.ref || t.isRefType) {
            let p = gp_or_fail("no register for the address of argument {expr.name}", expr.at)
            return if (p == Reg.none)
            prog.a |> mov(p, home)
            prog.a |> mov(p, mem(p, at))
            set_loc(expr, typed(Loc(kind = LocKind.ind, reg = p), t))
        } else {
            set_loc(expr,
                    Loc(kind = LocKind.ind, mem = home, offset = at,
                        bits = value_width(scalar_bits(t), lanes_of(t)), fp = is_fp(t),
                lanes = lanes_of(t)))
        }
    }

    //! the slot an argument is read from: its index, unless a wide vector
    //! ahead of it took more than one
    def slot_of(expr : ExprVar const?) : int {
        return expr.argumentIndex if (empty(arg_slots))
        return arg_slots?[intptr(expr.variable)] ?? expr.argumentIndex
    }

    def override visitExprVar(expr : ExprVar const?) : void {
        let t = expr.variable._type
        let bits = scalar_bits(t)
        var home = Mem()
        let passed = expr.varFlags.argument || expr.varFlags._block
        if (expr.varFlags._block && (block_vars?[intptr(expr.variable)] ?? 0ul) != this_block) {
            outer_argument(expr)
            return
        }
        if (expr.varFlags._block) {
            home = mem(BLOCK_ARGS, 16 * slot_of(expr))
        } elif (expr.varFlags.argument) {
            if (reg_homes |> key_exists(intptr(expr.variable))) {
                home_use(expr)
                return
            }
            if (native_args >= 0) {
                home = own_args
                home.disp += 16 * slot_of(expr)
            } else {
                home = mem(ARGS, 16 * slot_of(expr))
            }
        } elif (expr.varFlags.local) {
            if (reg_homes |> key_exists(intptr(expr.variable))) {
                home_use(expr)
                return
            }
            home = local_mem(expr.variable.stackTop)
        } else {
            global(expr)
            return
        }
        if (bits == 0 && !is_addressed(t)) {
            fail("variable {expr.name} of an unsupported type {describe(t)}", expr.at)
        } elif (expr.variable.flags.aliasCMRES) {
            if (!by_value) {
                fail("variable {expr.name} lives in a result this function does not return by " +
                    "value", expr.at)
            } else {
                set_loc(expr, typed(Loc(kind = LocKind.ind, mem = result_home), t))
            }
        } elif (holds_address(expr.variable, passed)) {
            set_loc(expr, typed(Loc(kind = LocKind.ind, mem = home), t))
        } elif (passed) {
            set_loc(expr,
                    Loc(kind = LocKind.mem, mem = home, bits = value_width(bits, lanes_of(t)),
                        fp = is_fp(t), lanes = lanes_of(t)))
        } else {
            set_loc(expr, typed(Loc(kind = LocKind.mem, mem = home), t))
        }
    }

    //! a global is behind the context's pointer to its block of globals,
    //! at the variable's offset
    def global(expr : ExprVar const?) {
        let t = expr.variable._type
        let k = intptr(expr.variable)
        var slot = prog.global_of?[k] ?? GlobalSlot()
        if (slot.offset < 0) {
            slot = prog.globals?[hash(get_mangled_name(expr.variable))] ?? GlobalSlot()
            prog.global_of |> insert(k, slot)
        }
        if (slot.offset < 0 || (scalar_bits(t) == 0 && !is_addressed(t))) {
            fail("global {expr.name} is unknown to the program or of an unsupported type", expr.at)
            return
        }
        let home = mem(CTX,
                       int(slot.is_shared ? CONTEXT_OFFSET_OF_SHARED : CONTEXT_OFFSET_OF_GLOBALS))
        set_loc(expr, typed(Loc(kind = LocKind.ind, mem = home, offset = slot.offset), t))
    }

    //! a string constant is its bytes in the blob; the empty string is
    //! the null pointer, as everywhere else
    def override visitExprConstString(expr : ExprConstString const?) : void {
        let size = length(expr.value)
        if (size == 0) {
            set_loc(expr, Loc(kind = LocKind.imm, bits = 64))
        } elif (length(string(expr.value)) == size) {
            set_loc(expr,
                    Loc(kind = LocKind.place, bits = 64,
                        then_id = text_of(*prog, string(expr.value)).id))
        } else {
            //! a zero byte inside the constant: the text ends there for whoever
            //! reads it as text, and the bytes after it are still the constant's
            var kept = TextBytes(target = late_label(*prog))
            kept.bytes |> reserve(size)
            peek(expr.value) $(text) {
                unsafe {
                    let p = reinterpret<uint8?>(text)
                    for (i in range(size)) {
                        kept.bytes |> push(p[i])
                    }
                }
            }
            set_loc(expr, Loc(kind = LocKind.place, bits = 64, then_id = kept.target.id))
            prog.text_bytes |> emplace(kept)
        }
    }

    //! `assert` and `verify`: a false condition leaves through a check
    //! that raises the message
    def override preVisitExprAssert(expr : ExprAssert const?) : void {
        return if (!empty(failed))
        var text = "assert failed"
        if (length(expr.arguments) > 1 && expr.arguments[1] is ExprConstString) {
            text = "assert failed: {(expr.arguments[1] as ExprConstString).value}"
        }
        let target = check(text, expr.at)
        asserts |> insert(key(expr), target)
        branch_conds |> insert(key(expr.arguments[0]), Targets(on_false = target))
    }

    def override visitExprAssert(expr : ExprAssert const?) : void {
        return if (!empty(failed))
        for (i in range(1, length(expr.arguments))) {
            release(take_ref(expr.arguments[i]))
        }
        branch(take(expr.arguments[0]), asserts?[key(expr)] ?? Label(), false)
        done(expr)
    }

    //! zeroes the memory of a place, whatever its type
    def override visitExprMemZero(expr : ExprMemZero const?) : void {
        return if (!empty(failed))
        let l = place_ref(expr.arguments[0], "memzero of an unsupported place", expr.at)
        return if (!is_place(l))
        zero_bytes(l, expr.arguments[0]._type.sizeOf)
        release(l)
        done(expr)
    }

    //! the hidden arguments of a builtin: the context register, and the
    //! address of the call's source place
    def override visitExprFakeContext(expr : ExprFakeContext const?) : void {
        set_loc(expr, Loc(kind = LocKind.reg, reg = CTX, bits = 64))
    }

    def override visitExprFakeLineInfo(expr : ExprFakeLineInfo const?) : void {
        locs |> insert(key(expr), Loc(kind = LocKind.place, bits = 64, then_id = stamped(expr).id))
    }

    //! `addr(x)`: the address of a place becomes a pointer value
    def override visitExprRef2Ptr(expr : ExprRef2Ptr const?) : void {
        return if (!empty(failed))
        let l = place_ref(expr.subexpr, "address of an unsupported place", expr.at)
        return if (!is_place(l))
        let d = alloc(64, false)
        address(d, l)
        release(l)
        finish(expr, d, 64)
    }

    //! `*p`: the place a pointer points at, compared with null first
    //! unless the function is [unsafe_deref]
    def override visitExprPtr2Ref(expr : ExprPtr2Ref const?) : void {
        return if (!empty(failed))
        if (expr.subexpr._type.baseType == Type.tDistinct) {
            //! `*` of a distinct value names the same value by its underlying
            //! type
            set_loc(expr, take_ref(expr.subexpr))
            return
        }
        behind_pointer(expr, expr.subexpr, 0, "dereference of a constant pointer")
    }

    //! the place `offset` bytes into what the pointer `ptr` points at, as
    //! the value of `expr`; the pointer is compared with null first
    //! unless the function is [unsafe_deref]
    def behind_pointer(expr, ptr : Expression const?; offset : int; why : string) {
        var p = take(ptr)
        if (p.kind == LocKind.place || p.kind == LocKind.imm) {
            //! a constant pointer - the bytes of a string, a fixed address -
            //! goes into a register and is a pointer like any other
            let r = pool_reg(64, false)
            if (r != Reg.none) {
                load(r, p)
                p = Loc(kind = LocKind.reg, reg = r, bits = 64)
            }
        }
        var l = typed(pointed_place(p), expr._type)
        if (l.kind == LocKind.none) {
            fail(why, expr.at)
            return
        }
        l.offset = offset
        null_check(p, expr.at)
        set_loc(expr, l)
    }

    //! what a static assert checks was checked when the program compiled
    def override visitExprStaticAssert(expr : ExprStaticAssert const?) : void {
        return if (!empty(failed))
        for (arg in expr.arguments) {
            release(take_ref(arg))
        }
        done(expr)
    }

    //! a type written where a value goes - `type<T>` handed to a generic
    //! - is never read: it stands as a zero, or as some address when its
    //! type lives in memory
    def override visitExprTypeDecl(expr : ExprTypeDecl const?) : void {
        let t = expr._type
        let bits = scalar_bits(t)
        if (bits == 0) {
            set_loc(expr, Loc(kind = LocKind.mem, mem = mem(Reg.rsp)))
        } else {
            set_loc(expr, typed(Loc(kind = LocKind.imm), t))
        }
    }

    //! `@@fn` is the address of the function's record in the context,
    //! which does not move
    def override visitExprAddr(expr : ExprAddr const?) : void {
        return if (!empty(failed))
        var target : uint64
        if (expr.func != null && prog.ctx != null) {
            let known = get_function_by_mangled_name_hash(
                                                          hash(
                                                               get_mangled_name(
                unsafe(reinterpret<Function?>(expr.func)))), *prog.ctx)
            target = intptr(unsafe(reinterpret<void?>(known)))
        }
        if (target == 0ul) {
            fail("address of a function the context does not have", expr.at)
        } else {
            set_loc(expr, Loc(kind = LocKind.imm, imm = int64(target), bits = 64))
        }
    }

    def override visitExprConstPtr(expr : ExprConstPtr const?) : void {
        set_loc(expr, Loc(kind = LocKind.imm, imm = int64(intptr(expr.value)), bits = 64))
    }

    //! a field of the struct a pointer points at: the value sits behind
    //! the pointer, which is in a register or still in its variable. A
    //! null pointer raises the interpreter's panic unless the function is
    //! [unsafe_deref] where the field `expr` names sits in its value: a
    //! struct's field by its declaration, a field of a type bound from
    //! C++ by what the binding says, a tuple's by its index; -1 when the
    //! JIT cannot tell
    def member_offset(expr : ExprField const?) : int {
        return expr.field.offset if (expr.field != null)
        var t = expr.value._type
        if (t.baseType == Type.tPointer && t.firstType != null) {
            t = t.firstType
        }
        return get_tuple_field_offset(unsafe(reinterpret<TypeDecl?>(t)), expr.fieldIndex) if (
            t.baseType == Type.tTuple && expr.fieldIndex >= 0)
        return get_variant_field_offset(unsafe(reinterpret<TypeDecl?>(t)), expr.fieldIndex) if (
            t.baseType == Type.tVariant && expr.fieldIndex >= 0)
        if (expr.annotation != null && expr.fieldIndex == -1) {
            let offset = get_handled_type_field_offset(
                unsafe(reinterpret<TypeAnnotation?>(expr.annotation)), string(expr.name))
            return offset == ~0u ? -1 : int(offset)
        }
        return -1
    }

    //! true when the value under `new` is built straight in the new
    //! memory: a literal, or any value the compiler hands that memory to
    def ascends_in_place(expr : ExprAscend const?) : bool =>
        (expr.subexpr is ExprMakeStruct || expr.subexpr is ExprMakeVariant
            || expr.subexpr is ExprMakeTuple || expr.ascendFlags.useStackRef)

    //! `new T(...)`: the value is allocated by the runtime, its address
    //! kept in a slot, and a literal or a call that follows builds it
    //! right there. Any other value is built in its own place and copied
    //! into the new memory, as the interpreter does
    def override preVisitExprAscend(expr : ExprAscend const?) : void {
        return if (!empty(failed))
        let t = expr.subexpr._type
        let literal = (expr.subexpr is ExprMakeStruct || expr.subexpr is ExprMakeVariant
            || expr.subexpr is ExprMakeTuple)
        let in_place = ascends_in_place(expr)
        if (!in_place && (t.isHandle || expr.ascendFlags.allocate_on_stack)) {
            fail("new of an unsupported shape", expr.at)
            return
        }
        let s = new_home(t, expr.ascendFlags.allocate_on_stack && !expr.ascendFlags.needTypeInfo,
                         expr.ascendFlags.needTypeInfo ? t : null, expr.at)
        return if (s < 0)
        if (t.isHandle) {
            constructed |> insert(key(expr.subexpr))
        }
        if (in_place && !literal && !t.isHandle) {
            //! the memory a call builds its result in starts zeroed, as the
            //! interpreter's starts
            zero_bytes(Loc(kind = LocKind.ind, mem = slot_mem(s)), t.sizeOf)
        }
        if (in_place) {
            making |> insert(key(expr.subexpr), Loc(kind = LocKind.ind, mem = slot_mem(s)))
        }
        making |> insert(key(expr), Loc(kind = LocKind.mem, mem = slot_mem(s), bits = 64, slot = s))
    }

    //! the memory of one new value of `t`: made by the type's own
    //! function for a bound type, else bytes of the frame `on_stack`,
    //! else from the heap, headed by what the runtime knows of
    //! `described`. The answer is the slot that holds its address, -1
    //! with the function failed
    def new_home(t : TypeDeclPtr; on_stack : bool; described : TypeDecl const?;
                 at : LineInfo) : int {
        return bound_new(t, at) if (t.isHandle)
        return in_frame(t.sizeOf) if (on_stack)
        let persistent = (t.baseType == Type.tStructure && t.structType != null
            && t.structType.flags.persistent)
        return allocated(t.sizeOf, described, persistent, at)
    }

    //! `size` bytes from the context's heap, or from the process's when
    //! `persistent`: the answer is the slot that holds their address.
    //! With `described`, the bytes are headed by 16 more that start with
    //! what the runtime knows of that type, as a lambda's capture is an
    //! object the compiler showed never leaves the function is bytes of
    //! the frame, the same ones each time round: the answer is the slot
    //! that holds their address
    def in_frame(size : int) : int {
        prog.a |> lea(Reg.rax, frame_bytes(size))
        return kept_address()
    }

    //! the address in rax, kept in a fresh slot: the answer is the slot
    def kept_address() : int {
        let s = alloc_slot()
        prog.a |> mov(slot_mem(s), Reg.rax)
        return s
    }

    //! the address of a new object, in rax, is not null
    def checked_new(at : LineInfo) {
        prog.a |> test(Reg.rax, Reg.rax)
        prog.a |> jcc(Cond.e, check("new returned null", at))
    }

    //! a new object of a type the runtime binds, made by the type's own
    //! function: the answer is the slot that holds its address, -1 with
    //! the function failed when the type has no such function
    def bound_new(t : TypeDeclPtr; at : LineInfo) : int {
        let target = get_jit_new(unsafe(reinterpret<TypeAnnotation?>(t.annotation)))
        if (target == null) {
            fail("new of {describe(t)}, a type with no function that makes one", at)
            return -1
        }
        spill_pool()
        arg_reg(0, CTX)
        call_runtime(target, "new of {describe(t)}")
        checked_new(at)
        return kept_address()
    }

    def allocated(size : int; described : TypeDecl const?; persistent : bool; at : LineInfo) : int {
        spill_pool()
        arg_int(0, size + (described != null ? 16 : 0))
        arg_reg(1, CTX)
        call_runtime(persistent ? get_jit_alloc_persistent() : get_jit_alloc_heap(),
                     persistent ? "jit_alloc_persistent" : "jit_alloc_heap")
        checked_new(at)
        if (described != null) {
            prog.a |> mov(Reg.rcx, int64(intptr(make_type_info_structure(*prog.ctx,
                unsafe(reinterpret<TypeDecl?>(described))))))
            prog.a |> mov(mem(Reg.rax), Reg.rcx)
            prog.a |> alu(Alu.add, Reg.rax, 16)
        }
        return kept_address()
    }

    //! `new T` is zeroed memory of a T; `new T(args)` runs T's
    //! constructor with that memory as the place its result is built in
    def override visitExprNew(expr : ExprNew const?) : void {
        return if (!empty(failed))
        let t = expr.typeexpr
        if (t.baseType == Type.tFixedArray) {
            new_array(expr, t)
            return
        }
        return if (!new_ready(expr, t))
        let s = new_object(expr, t)
        return if (s < 0)
        set_loc(expr, Loc(kind = LocKind.mem, mem = slot_mem(s), bits = 64, slot = s))
    }

    //! true when `new` can make objects of `t`, the arguments of a das
    //! constructor passed; false with the function failed
    def new_ready(expr : ExprNew const?; t : TypeDeclPtr) : bool {
        if (t.isHandle) {
            if (expr.initializer && (expr.func == null || !expr.func.flags.builtIn
                    || expr.func.flags.interopFn)) {
                fail("new of {describe(t)} with a constructor that is not a C function", expr.at)
                return false
            }
            return !expr.initializer || builtin_target(expr.func, expr.at)
        }
        let record = t.baseType == Type.tStructure && t.structType != null
        //! a tuple or a variant is zeroed memory, as a struct with no
        //! constructor is
        let plain = (t.baseType == Type.tTuple || t.baseType == Type.tVariant) && !expr.initializer
        if (t.isArray || (!record && !plain) || (expr.initializer && expr.func == null)) {
            fail("new of {describe(t)}", expr.at)
            return false
        }
        return pass_arguments(self, expr.arguments) >= 0
    }

    //! one new object of `t`, made and initialized: the answer is the
    //! slot that holds its address, -1 with the function failed
    def new_object(expr : ExprNew const?; t : TypeDeclPtr) : int {
        let s = new_home(t, expr.allocate_on_stack, null, expr.at)
        return -1 if (s < 0)
        let there = Loc(kind = LocKind.ind, mem = slot_mem(s))
        if (t.isHandle) {
            //! the type's constructor builds over the object its `new` made,
            //! as the interpreter's call does
            if (expr.initializer) {
                c_call_into(expr, expr.func, expr.arguments, there)
            }
        } elif (expr.initializer) {
            call_function(expr.func, there, expr, false)
        } else {
            zero_bytes(there, t.sizeOf)
        }
        return empty(failed) ? s : -1
    }

    //! `new <T[N]>` is N objects made one by one, as `new T` makes each,
    //! the constructor's arguments computed once; their addresses fill
    //! the fixed array that is the answer. `t` is walked down to the type
    //! under every dimension
    def new_array(expr : ExprNew const?; t : TypeDeclPtr) {
        if (t.baseType == Type.tFixedArray && t.firstType != null) {
            new_array(expr, t.firstType)
            return
        }
        if (expr.allocate_on_stack || (t.isHandle && expr.initializer)) {
            fail("new of {describe(expr.typeexpr)}", expr.at)
            return
        }
        return if (!new_ready(expr, t))
        let built = call_home(expr, expr.stackTop, false,
                              "new of {describe(expr.typeexpr)} with no place for its addresses")
        return if (!empty(failed))
        spill_pool()
        let cursor = alloc_slot()
        address(Reg.rax, built)
        prog.a |> mov(slot_mem(cursor), Reg.rax)
        let left = alloc_slot()
        prog.a |> mov(qword_ptr(slot_mem(left)), expr._type.countOf)
        let again = new_label(prog.a)
        prog.a |> bind(again)
        let s = new_object(expr, t)
        return if (s < 0)
        prog.a |> mov(Reg.rax, slot_mem(s))
        prog.a |> mov(Reg.rcx, slot_mem(cursor))
        prog.a |> mov(mem(Reg.rcx), Reg.rax)
        prog.a |> alu(Alu.add, qword_ptr(slot_mem(cursor)), 8)
        prog.a |> unary(Unary.dec, qword_ptr(slot_mem(left)))
        prog.a |> jcc(Cond.ne, again)
        set_loc(expr, built)
    }

    //! a tuple literal and a fixed array literal are built like a struct
    //! literal: zeroed memory, then each element stored where it belongs.
    //! An element that cannot be copied is moved
    def literal_home(expr : ExprMakeLocal const?; shaped : bool; what : string; size : int) : bool {
        if (!shaped || (expr.makeFlags.useCMRES && !(making |> key_exists(key(expr))))) {
            fail("{what} of an unsupported shape", expr.at)
            return false
        }
        return false if (!own_place(expr))
        if (!(constructed |> key_exists(key(expr)))) {
            zero_bytes(made(expr), size)
        }
        return true
    }

    def override preVisitExprMakeTuple(expr : ExprMakeTuple const?) : void {
        return if (!empty(failed))
        literal_home(expr, !expr.makeType.isHandle, "literal", expr._type.sizeOf)
    }

    def tuple_element(expr : ExprMakeTuple const?; index : int) : Loc =>
        shifted(made(expr),
                get_tuple_field_offset(unsafe(reinterpret<TypeDecl?>(expr._type)), index))

    def override preVisitExprMakeTupleIndex(expr : ExprMakeTuple const?; index : int;
                                            init : Expression const?; last : bool) : void {
        return if (!empty(failed))
        nested(init, tuple_element(expr, index))
    }

    def override visitExprMakeTupleIndex(expr : ExprMakeTuple const?; index : int;
                                         init : Expression const?; last : bool) : void {
        return if (!empty(failed))
        fill(tuple_element(expr, index), init, !init._type.canCopy)
    }

    def override visitExprMakeTuple(expr : ExprMakeTuple const?) : void {
        return if (!empty(failed))
        set_loc(expr, take_made(expr))
    }

    def override preVisitExprMakeArray(expr : ExprMakeArray const?) : void {
        return if (!empty(failed) || expr is ExprMakeTuple)
        if (expr.makeArrayOnHeap && expr._type.baseType == Type.tArray) {
            heap_array(expr)
        } elif (!expr._type.isArray) {
            fail("array literal of {describe(expr._type)}", expr.at)
        } else {
            literal_home(expr, true, "literal", expr._type.sizeOf)
        }
    }

    //! a literal of a dynamic array: its header, in the literal's own
    //! place, is zeroed and sized once by the runtime, and the elements
    //! are stored straight into the array's memory, whose address waits
    //! in a slot
    def heap_array(expr : ExprMakeArray const?) {
        if (!(making |> key_exists(key(expr)))) {
            making |> insert(key(expr),
                             Loc(kind = LocKind.mem,
                                 mem = local_mem(expr.stackTop + expr.extraOffset)))
        }
        let home = settled(made(expr))
        making |> insert(key(expr), home)
        zero_bytes(home, expr._type.sizeOf)
        spill_pool()
        address(ca(0), home)
        arg_int(1, length(expr.values))
        arg_int(2, expr.recordType.sizeOf)
        arg_reg(3, CTX)
        arg_label(4, place(expr.at))
        call_runtime(get_jit_array_resize(), "jit_array_resize")
        let s = alloc_slot()
        address(Reg.rax, home)
        prog.a |> mov(Reg.rax, mem(Reg.rax, ARRAY_DATA))
        prog.a |> mov(slot_mem(s), Reg.rax)
        heap_arrays |> insert(key(expr), s)
    }

    //! where element `index` of an array literal goes: in the literal's
    //! own memory, or in a dynamic array's
    def array_element(expr : ExprMakeArray const?; index : int) : Loc {
        if (heap_arrays |> key_exists(key(expr))) {
            return Loc(kind = LocKind.ind, mem = slot_mem(heap_arrays?[key(expr)] ?? 0),
                offset = index * expr.recordType.sizeOf)
        }
        return shifted(made(expr), index * expr._type.stride)
    }

    def override preVisitExprMakeArrayIndex(expr : ExprMakeArray const?; index : int;
                                            init : Expression const?; last : bool) : void {
        return if (!empty(failed) || expr is ExprMakeTuple)
        nested(init, array_element(expr, index))
    }

    def override visitExprMakeArrayIndex(expr : ExprMakeArray const?; index : int;
                                         init : Expression const?; last : bool) : void {
        return if (!empty(failed) || expr is ExprMakeTuple)
        fill(array_element(expr, index), init, !init._type.canCopy)
    }

    def override visitExprMakeArray(expr : ExprMakeArray const?) : void {
        return if (!empty(failed) || expr is ExprMakeTuple)
        if (heap_arrays |> key_exists(key(expr))) {
            slots[heap_arrays?[key(expr)] ?? 0] = false
            heap_arrays |> erase(key(expr))
        }
        set_loc(expr, take_made(expr))
    }

    //! `typeinfo rtti_typeinfo(T)` and `typeinfo rtti_classinfo(T)` are
    //! the address of what the runtime knows of T
    //! true where the interpreter builds a `typeinfo ast_typedecl`: in
    //! a macro context, and in a program that keeps its AST at run
    //! time. Anywhere else the function is the interpreter's, which
    //! reports it
    def keeps_ast() : bool {
        return true if (prog.program == null || is_compiling_macros())
        let policy = prog.program.policies.rtti
        return (prog.program._options |> find_arg("rtti")) ?as tBool ?? policy
    }

    def ast_constant(expr : Expression const?; data : array<uint8>#; is_type : uint) {
        var target : void?
        get_module("ast_core") |> for_each_function("ast_constant") $(fn) {
            target = get_builtin_function_address(fn)
        }
        var kept = TextBytes(target = late_label(*prog))
        kept.bytes := data
        spill_pool()
        arg_label(0, kept.target)
        prog.a |> mov(ca(1), uint64(long_length(data)))
        arg_int(2, int(is_type))
        arg_reg(3, CTX)
        arg_label(4, place(expr.at))
        call_runtime(target, "das_ast_constant")
        result(expr, Reg.rax, 64)
        prog.text_bytes |> emplace(kept)
    }

    def override visitExprQuote(expr : ExprQuote const?) : void {
        return if (!empty(failed))
        ast_constant_data(unsafe(reinterpret<Expression?>(expr.arguments[0]))) $(data) {
            if (empty(data)) {
                fail("quote( ) with a reader macro or an annotation", expr.at)
            } else {
                ast_constant(expr, data, 0u)
            }
        }
    }

    def override visitExprTypeInfo(expr : ExprTypeInfo const?) : void {
        return if (!empty(failed))
        if (expr.trait == "ast_typedecl" && expr.typeexpr != null) {
            if (!keeps_ast()) {
                fail("typeinfo ast_typedecl in a program without rtti", expr.at)
                return
            }
            ast_constant_data(unsafe(reinterpret<TypeDecl?>(expr.typeexpr))) $(data) {
                ast_constant(expr, data, 1u)
            }
            return
        }
        if ((expr.trait != "rtti_classinfo" && expr.trait != "rtti_typeinfo")
            || expr.typeexpr == null || prog.ctx == null) {
            fail("typeinfo {expr.trait}", expr.at)
            return
        }
        let known = intptr(
                           make_type_info_structure(*prog.ctx,
                                                    unsafe(reinterpret<TypeDecl?>(expr.typeexpr))))
        if (scalar_bits(expr._type) != 0) {
            set_loc(expr, Loc(kind = LocKind.imm, imm = int64(known), bits = 64))
            return
        }
        //! the description itself, not a pointer to it: a place at that
        //! address
        let p = gp_or_fail("no register for the address of a type's description", expr.at)
        return if (p == Reg.none)
        prog.a |> mov(p, known)
        set_loc(expr, Loc(kind = LocKind.ind, reg = p))
    }

    def override visitExprAscend(expr : ExprAscend const?) : void {
        return if (!empty(failed))
        let from = take_ref(expr.subexpr)
        let home = take_made(expr)
        if (!ascends_in_place(expr)) {
            copy_bytes(Loc(kind = LocKind.ind, mem = home.mem), from, expr.subexpr._type.sizeOf)
            release(from)
        }
        set_loc(expr, home)
    }

    //! a struct literal: its memory is zeroed, the struct's own
    //! initializer runs there when it has one, and each field is stored
    //! as its value is computed. The memory is the one its parent named,
    //! or the literal's own place in the frame
    def override preVisitExprMakeStruct(expr : ExprMakeStruct const?) : void {
        return if (!empty(failed))
        let t = expr.makeType
        return if (zero_value(expr))
        let unnamed = expr.makeFlags.useCMRES && !(making |> key_exists(key(expr)))
        //! a literal of no values is the zero of its type, whatever type
        //! lives in memory
        let zero = (length(expr.structs) == 0
            && (scalar_bits(t) == 0 || t.isArray || read_from_own_place(expr)))
        //! several values are the elements of a fixed array, one after
        //! another
        let several = (length(expr.structs) > 1 && t.baseType == Type.tStructure && !t.isArray
            && expr.constructor == null && expr._block == null)
        let shaped = (t.baseType == Type.tStructure || t.isHandle) && !t.isArray
        if (unnamed || (!zero && !several && (length(expr.structs) != 1 || !shaped))) {
            let why = (unnamed ? "built in a result nobody named" : (length(expr.structs) != 1
                ? "of {length(expr.structs)} values" : "of {describe(t)}"))
            fail("struct literal of an unsupported shape, {why}", expr.at)
            return
        }
        let size = several ? expr._type.sizeOf : t.sizeOf
        return if (!literal_home(expr, true, "struct literal", size))
        if (expr.constructor != null) {
            spill_pool()
            call_function(expr.constructor, made(expr), expr, false)
        }
    }

    def field_offset(expr : ExprMakeStruct const?; decl : MakeFieldDecl const?) : int {
        if (expr.makeType.isHandle) {
            let offset = get_handled_type_field_offset(
                unsafe(reinterpret<TypeAnnotation?>(expr.makeType.annotation)), string(decl.name))
            return offset == ~0u ? -1 : int(offset)
        }
        for (fld in expr.makeType.structType.fields) {
            return fld.offset if (fld.name == decl.name)
        }
        return -1
    }

    //! where a literal is built when no parent named its memory: its own
    //! place in the frame. A literal the compiler marked to be built
    //! through a reference has no place of its own - the node around it
    //! was to name one
    def own_place(expr : ExprMakeLocal const?) : bool {
        return true if (making |> key_exists(key(expr)))
        if (built_through_ref(expr)) {
            fail("literal built in memory its parent did not name", expr.at)
            return false
        }
        making |> insert(key(expr),
                         Loc(kind = LocKind.mem, mem = local_mem(expr.stackTop + expr.extraOffset)))
        return true
    }

    //! `a = literal` and `a = f()` build the value in `a` itself when the
    //! compiler left the right side without memory of its own: the left
    //! side is known by now, and the right side is told to build there
    def wants_left(left, right : Expression const?) : bool {
        return false if (scalar_bits(left._type) != 0 || making |> key_exists(key(right)))
        return (right as ExprMakeStruct).makeFlags.useStackRef if (right is ExprMakeStruct)
        return (right as ExprMakeVariant).makeFlags.useStackRef if (right is ExprMakeVariant)
        return (right as ExprMakeTuple).makeFlags.useStackRef if (right is ExprMakeTuple)
        return (right as ExprMakeArray).makeFlags.useStackRef if (right is ExprMakeArray)
        return (right as ExprCall).doesNotNeedSp if (right is ExprCall)
        return (right as ExprInvoke).doesNotNeedSp if (right is ExprInvoke)
        return false
    }

    //! a copy or a move evaluates its right side first, as the
    //! interpreter does, unless the right side is built in the left one.
    //! The right side of a copy is a value as of then: it is read before
    //! a left side that may write what it names, and before any left side
    //! when it is still only the processor's flags. The right side of a
    //! move is a place, emptied when the move happens, and stays one
    def right_first(left, right : Expression const?; reads : bool) : bool {
        return false if (!empty(failed) || wants_left(left, right))
        if (reads && !(left is ExprVar)) {
            read_before |> insert(key(left), right)
        }
        return true
    }

    def override isRightFirstExprCopy(expr : ExprCopy const?) : bool =>
        right_first(expr.left, expr.right, true)

    def override isRightFirstExprMove(expr : ExprMove const?) : bool =>
        right_first(expr.left, expr.right, false)

    def build_in_left(left, right : Expression const?) {
        return if (!empty(failed) || !wants_left(left, right))
        let home = settled(take_ref(left))
        set_loc(left, home)
        if (is_place(home)) {
            making |> insert(key(right), home)
        }
    }

    def override preVisitExprCopyRight(expr : ExprCopy const?; right : Expression const?) : void {
        build_in_left(expr.left, right)
    }

    def override preVisitExprMoveRight(expr : ExprMove const?; right : Expression const?) : void {
        build_in_left(expr.left, right)
    }

    //! a literal, or a call, that is told where to build a value that
    //! lives in memory
    def builds_in_place(e : Expression const?) : bool =>
        (e is ExprMakeStruct || e is ExprMakeVariant || e is ExprMakeTuple || e is ExprMakeArray
            || e is ExprCall || e is ExprInvoke)

    //! a field whose value is itself a literal or a call that returns by
    //! value is built in the field's memory
    def nested(value : Expression const?; home : Loc) {
        if (scalar_bits(value._type) == 0 && builds_in_place(value)) {
            making |> insert(key(value), home)
        }
    }

    //! puts the value of `value` at the place `home`: a scalar is stored,
    //! bytes in memory are copied unless the value was built there, and a
    //! moved value leaves its source zeroed
    def fill(home : Loc; value : Expression const?; moved : bool) {
        let bits = scalar_bits(value._type)
        if (bits != 0 && !moved) {
            let v = take(value)
            store(direct(home).mem, v, bits)
            release(v)
            return
        }
        let src = take_ref(value)
        if (bits != 0 && !is_place(src)) {
            //! a moved scalar that is only a value has no source to empty
            store(direct(home).mem, src, bits)
            release(src)
            return
        }
        if (!is_place(src)) {
            fail("a value of {describe(value._type)} with no place in memory", value.at)
        } else {
            place_copy(home, src, value._type, moved)
        }
        release(src)
    }

    def override preVisitExprMakeStructField(expr : ExprMakeStruct const?; index : int;
                                             decl : MakeFieldDecl const?; last : bool) : void {
        return if (!empty(failed))
        let offset = field_offset(expr, decl)
        if (offset >= 0) {
            nested(decl.value, shifted(made(expr), index * expr.makeType.stride + offset))
        }
    }

    def override visitExprMakeStructField(expr : ExprMakeStruct const?; index : int;
                                          decl : MakeFieldDecl const?; last : bool) : void {
        return if (!empty(failed))
        let offset = field_offset(expr, decl)
        if (offset < 0) {
            fail("field {decl.name} of a struct literal is not a field of its type", decl.at)
            return
        }
        fill(shifted(made(expr), index * expr.makeType.stride + offset), decl.value,
             decl.flags.moveSemantics)
    }

    //! a literal of no values of a type that is a value - a type the
    //! runtime binds by value, as the number or the vector it wraps - is
    //! that value's zero, in a register
    def zero_value(expr : ExprMakeStruct const?) : bool =>
        (length(expr.structs) == 0 && expr._block == null && scalar_bits(expr.makeType) != 0
            && !expr.makeType.isArray && !read_from_own_place(expr))

    //! a literal the compiler marked to be built through a reference
    def built_through_ref(expr : ExprMakeLocal const?) : bool =>
        expr.makeFlags.useStackRef || expr.makeFlags.useCMRES

    //! a literal read by reference from its own place in the frame
    def read_from_own_place(expr : ExprMakeLocal const?) : bool =>
        expr._type.flags.ref && !built_through_ref(expr)

    def override visitExprMakeStruct(expr : ExprMakeStruct const?) : void {
        return if (!empty(failed))
        if (zero_value(expr)) {
            let t = expr.makeType
            let d = alloc(scalar_bits(t), is_fp(t))
            if (is_fp(t)) {
                prog.a |> sse(Sse.xorps, d, d)
            } else {
                prog.a |> alu(Alu.xor, gp(32, index_of(d)), gp(32, index_of(d)))
            }
            finish(expr, d, scalar_bits(t), lanes_of(t))
            return
        }
        let home = take_made(expr)
        if (expr._block != null) {
            //! the literal's block finishes what the fields could not, a cloned
            //! field above all: it is invoked once, with the struct as its
            //! argument
            let b = take_ref(expr._block)
            address(Reg.rax, home)
            prog.a |> mov(out_arg(0), Reg.rax)
            max_args = max(max_args, 1)
            address(Reg.rax, b)
            release(b)
            spill_pool()
            arg_reg(0, Reg.rax)
            arg_out(1)
            arg_reg(2, CTX)
            call_runtime(get_jit_invoke_block(), "jit_invoke_block")
        }
        set_loc(expr, read_from_own_place(expr) ? typed(home, expr.makeType) : home)
    }

    //! a variant literal: its memory is zeroed, then the number of its
    //! case and the case's value are stored
    def override preVisitExprMakeVariant(expr : ExprMakeVariant const?) : void {
        return if (!empty(failed))
        let t = expr.makeType
        //! several values are the elements of a fixed array, one after
        //! another
        literal_home(expr, t.baseType == Type.tVariant && !t.isArray, "variant literal",
                     expr._type.sizeOf)
    }

    def override preVisitExprMakeVariantField(expr : ExprMakeVariant const?; index : int;
                                              decl : MakeFieldDecl const?; last : bool) : void {
        return if (!empty(failed))
        let which = find_argument_index(expr.makeType, string(decl.name))
        if (which < 0) {
            fail("{decl.name} is not a case of the variant", decl.at)
            return
        }
        let home = shifted(made(expr), index * expr.makeType.stride)
        var number = direct(home).mem
        number.bits = 32
        prog.a |> mov(number, which)
        if (decl.value != null) {
            nested(decl.value, shifted(home, get_variant_field_offset(expr.makeType, which)))
        }
    }

    def override visitExprMakeVariantField(expr : ExprMakeVariant const?; index : int;
                                           decl : MakeFieldDecl const?; last : bool) : void {
        return if (!empty(failed) || decl.value == null)
        let which = find_argument_index(expr.makeType, string(decl.name))
        let home = shifted(made(expr), index * expr.makeType.stride)
        fill(shifted(home, get_variant_field_offset(expr.makeType, which)), decl.value,
             decl.flags.moveSemantics)
    }

    def override visitExprMakeVariant(expr : ExprMakeVariant const?) : void {
        return if (!empty(failed))
        set_loc(expr, take_made(expr))
    }

    //! the number of the case of the variant `expr.value` compared with
    //! the case `expr.name`: the flags are left set, the result is the
    //! number of the case, or -1 with the function failed
    def variant_case(expr : ExprField const?; l : Loc) : int {
        let t = expr.value._type
        let which = (t.baseType == Type.tVariant
            && !t.isArray ? find_argument_index(t, string(expr.name)) : -1)
        if (which < 0 || !is_place(l)) {
            fail("case {expr.name} of an unsupported value", expr.at)
            return -1
        }
        var number = direct(l).mem
        number.bits = 32
        prog.a |> alu(Alu.cmp, number, which)
        return which
    }

    def override visitExprIsVariant(expr : ExprIsVariant const?) : void {
        return if (!empty(failed))
        let l = take_ref(expr.value)
        return if (variant_case(expr, l) < 0)
        release(l)
        flags_value(expr, Cond.e, false)
    }

    //! `v as case` is the variant's memory at the case's offset, after a
    //! check that the variant holds that case
    def override visitExprAsVariant(expr : ExprAsVariant const?) : void {
        return if (!empty(failed))
        let l = take_ref(expr.value)
        let which = variant_case(expr, l)
        return if (which < 0)
        prog.a |> jcc(Cond.ne, check("variant mismatch, expecting {expr.name}", expr.at))
        set_loc(expr,
                typed(shifted(l, get_variant_field_offset(expr.value._type, which)), expr._type))
    }

    //! a named bit of a bitfield: the value shifted down to that bit, and
    //! the bit kept
    def bit_of(expr : ExprField const?) {
        let l = take(expr.value)
        let r = gp(wide(l.bits), 0)
        load(r, l)
        release(l)
        if (expr.fieldIndex != 0) {
            prog.a |> shift(Shift.shr, r, expr.fieldIndex)
        }
        prog.a |> alu(Alu.and, Reg.eax, 1)
        finish(expr, Reg.eax, 8)
    }

    //! a field is its struct's memory at the field's offset
    def override visitExprField(expr : ExprField const?) : void {
        return if (!empty(failed))
        let t = expr.value._type
        if (expr.value is ExprTypeDecl) {
            //! the method a method call names: the call reads it from the object,
            //! not from here
            set_loc(expr, Loc(kind = LocKind.imm, bits = 64))
            return
        }
        let offset = member_offset(expr)
        if (t.baseType == Type.tPointer && offset >= 0) {
            behind_pointer(expr, expr.value, offset, "field {expr.name} of a constant pointer")
            return
        }
        if (t.isBitfield && !t.isArray) {
            bit_of(expr)
            return
        }
        let l = take_ref(expr.value)
        if (t.isArray || offset < 0 || !is_place(l)) {
            fail("field {expr.name} of an unsupported type", expr.at)
            return
        }
        set_loc(expr, typed(shifted(l, offset), expr._type))
    }

    //! an element of a fixed array: the array's address plus the index
    //! times the element size, in a register. The index is compared with
    //! the size as unsigned, which also catches a negative one. A dynamic
    //! array's size is in its header, and its data pointer replaces the
    //! header's address
    def override visitExprAt(expr : ExprAt const?) : void {
        return if (!empty(failed))
        let t = expr.subexpr._type
        let dynamic = t.baseType == Type.tArray
        if (t.baseType == Type.tPointer) {
            pointer_at(expr)
            return
        }
        if (t.baseType == Type.tTable) {
            table_place(expr, expr.subexpr, expr.index, t.secondType.sizeOf, TableCall.fetch)
            return
        }
        if (!t.isArray && t.isHandle) {
            handled_at(expr)
            return
        }
        if (is_small(t) || wide_small_lanes(t)) {
            let lane = lane_bytes(t)
            vector_at(expr, t.sizeOf / lane, lane)
            return
        }
        if (!t.isArray && (lanes_of(t) != 0 || t.isWideVectorType)) {
            vector_at(expr, t.isWideVectorType ? t.sizeOf / 4 : (is_range64(t) ? 2 : lanes_of(t)),
                      is_range64(t) ? 8 : 4)
            return
        }
        if (!t.isArray && !dynamic) {
            fail("index of {describe(t)}", expr.at)
            return
        }
        let index = take_operand(expr.index)
        let base = take_ref(expr.subexpr)
        let p = pool_reg(64, false)
        if (p == Reg.none || index.fp || index.bits < 32 || !is_place(base)) {
            fail("no register for the address of an element, or an index of an unsupported type",
                 expr.at)
            return
        }
        address(p, base)
        release(base)
        var res = typed(Loc(kind = LocKind.ind, reg = p), expr._type)
        if (index.kind == LocKind.imm && !dynamic) {
            if (index.imm < 0l || index.imm >= int64(array_count(t))) {
                fail("constant index out of range", expr.at)
            }
            res.offset = int(index.imm) * t.stride
        } elif (dynamic) {
            index_into(p, index, t.firstType.sizeOf, 0, expr.at)
        } else {
            index_into(p, index, t.stride, array_count(t), expr.at)
        }
        set_loc(expr, res)
    }

    //! an element of a type the runtime binds: the type's own function
    //! answers its address. The address is where the element is, read at
    //! once when the node says so; a type that indexes to a pointer hands
    //! the pointer back as the value
    def handled_at(expr : ExprAt const?) {
        let it = expr.index._type
        let kind = it.flags.ref || ((!it.isInteger || it.isBitfield) && it.baseType != Type.tFloat
                                    && it.baseType != Type.tString) ? -1 : int(it.baseType)
        var hook : void?
        if (kind >= 0) {
            hook = get_jit_at(unsafe(reinterpret<TypeAnnotation?>(expr.subexpr._type.annotation)),
                              kind)
        }
        if (hook == null) {
            fail("index of {describe(expr.subexpr._type)}", expr.at)
            return
        }
        var index = take(expr.index)
        let base = place_ref(expr.subexpr, "index of a value of {describe(expr.subexpr._type)} " +
            "with no place in memory", expr.at)
        return if (!is_place(base))
        index = parked(index)
        address(Reg.rax, base)
        release(base)
        var args <- [into_slot(Reg.rax, 64), index]
        var signs <- [0, scalar_bits(it) < 32 && is_signed(it) ? scalar_bits(it) : 0]
        var lent : array<int>
        c_context(args, signs, stamped(expr))
        return if (
                   !c_invoke(args, signs, lent, hook, "at of {describe(expr.subexpr._type)}",
                             expr.at))
        if (expr._type.flags.ref || expr.atFlags.r2v) {
            returned_place(expr)
        } else {
            result(expr, Reg.rax, 64)
        }
    }

    //! a lane of a vector by its index: four bytes a lane from where the
    //! vector is. A vector that is only a value goes to a slot first, and
    //! its lane is read at once
    def vector_at(expr : ExprAt const?; lanes : int; stride : int) {
        let index = take_operand(expr.index)
        var base = take_ref(expr.subexpr)
        //! a vector that waits in a slot is as much only a value as one in a
        //! register
        let value = !is_place(base) || base.slot >= 0
        base = in_memory(base)
        //! the lanes other reads left waiting in the pool go to slots when
        //! it is full
        let p = pool_reg(64, false)
        if (p == Reg.none || index.fp || index.bits < 32 || !is_place(base)) {
            fail("no register for the address of a lane, or an index of an unsupported type",
                 expr.at)
            return
        }
        address(p, base)
        if (!value) {
            release(base)
        }
        var res = Loc(kind = LocKind.ind, reg = p, bits = 8 * stride, fp = is_fp(expr._type))
        if (index.kind == LocKind.imm) {
            if (index.imm < 0l || index.imm >= int64(lanes)) {
                //! a constant past the last lane fails where the interpreter fails,
                //! when the index runs
                prog.a |> jmp(check("vector index out of range", expr.at))
            } else {
                res.offset = int(index.imm) * stride
            }
        } else {
            load(gp(index.bits, 0), index)
            release(index)
            prog.a |> alu(Alu.cmp, gp(index.bits, 0), lanes)
            prog.a |> jcc(Cond.ae, check("vector index out of range", expr.at))
            prog.a |> lea(p, mem(p, Reg.rax, stride))
        }
        if (!value) {
            set_loc(expr, res)
            return
        }
        let d = alloc(res.bits, res.fp)
        load(d, direct(res))
        release(res)
        release(base)
        finish(expr, d, res.bits)
    }

    //! an element behind a raw pointer: the pointer plus the index times
    //! the element size, with no bounds to check. A null pointer raises
    //! the interpreter's panic unless the function is [unsafe_deref]
    def pointer_at(expr : ExprAt const?) {
        let index = take_operand(expr.index)
        let base = take(expr.subexpr)
        let p = pool_reg(64, false)
        if (p == Reg.none || index.fp || index.bits < 32) {
            fail("no register for the address of an element, or an index of an unsupported type",
                 expr.at)
            return
        }
        load(p, base)
        release(base)
        null_check(Loc(kind = LocKind.reg, reg = p), expr.at)
        let size = expr.subexpr._type.firstType.sizeOf
        var res = typed(Loc(kind = LocKind.ind, reg = p), expr._type)
        if (index.kind == LocKind.imm) {
            res.offset = int(index.imm) * size
        } else {
            index_into(p, index, size, -1, expr.at)
        }
        set_loc(expr, res)
    }

    //! a value of a table, found or inserted by the runtime: it answers
    //! the slot, and the value sits in the table's data at that slot. A
    //! fetch is the place of the value; a find is its address, null when
    //! the table does not hold the key
    def table_place(expr, tab, index : Expression const?; size : int; what : TableCall) {
        let held = table_call(tab, index, size, what, expr.at)
        return if (held < 0)
        let p = table_value(held, size, what == TableCall.find)
        return if (p == Reg.none)
        set_loc(expr,
                what == TableCall.find ? Loc(kind = LocKind.reg, reg = p, bits = 64) : typed(
            Loc(kind = LocKind.ind, reg = p), expr._type))
    }

    //! one call of the runtime's table code for the table `tab` and the
    //! key `index`: it leaves in eax the slot of the key, -1 from a find
    //! that missed, or whether an erase found it. The answer is the frame
    //! slot holding the table's address, or -1 with the function failed.
    //! The key travels in rsi, so it is an integer, a pointer or a string
    def table_call(tab, index : Expression const?; size : int; what : TableCall;
                   site : LineInfo) : int {
        //! a find also takes a pointer to a table: a null pointer holds no
        //! key
        let through = (what == TableCall.find && tab._type.baseType == Type.tPointer
            && tab._type.firstType != null)
        let tt = through ? tab._type.firstType : tab._type
        let key_type = tt.baseType == Type.tTable ? int(
                                                        table_key_storage_base_type(
            unsafe(reinterpret<TypeDecl?>(tt.firstType)))) : 0
        let kt = index._type
        if (tt.baseType == Type.tTable && !isWideValue(kt)
            && (is_small(kt) || is_fp(kt) || scalar_bits(kt) < 32)) {
            return table_call_any(tab, index, through, key_type, size, what, site)
        }
        var k = Loc()
        if (isWideValue(index._type)) {
            //! a wide vector as a key is passed by its address
            let at = take_ref(index)
            address(Reg.rax, at)
            release(at)
            k = into_slot(Reg.rax, 64)
        } else {
            k = take(index)
        }
        let base = through ? take(tab) : take_ref(tab)
        if (tt.baseType != Type.tTable || is_small(index._type) || k.fp || k.bits < 32
            || (!through && !is_place(base))) {
            fail("table index of an unsupported type", site)
            return -1
        }
        k = parked(k)
        let held = alloc_slot()
        pointer_or_address(base, through)
        prog.a |> mov(slot_mem(held), Reg.rax)
        spill_pool()
        let after = new_label(prog.a)
        if (through) {
            miss_when_null(after)
        }
        arg_mem(0, slot_mem(held))
        load(c_reg(*prog, 1, k.bits), k)
        release(k)
        arg_int(2, size)
        arg_reg(3, CTX)
        if (what != TableCall.find) {
            arg_label(4, place(site))
        }
        call_runtime(table_function(what, key_type), "jit_table_{what}")
        prog.a |> bind(after)
        return held
    }

    //! a find through a null pointer to a table, the pointer in rax,
    //! misses with no call: the answer is slot -1
    def miss_when_null(after : Label) {
        let there = new_label(prog.a)
        prog.a |> test(Reg.rax, Reg.rax)
        prog.a |> jcc(Cond.ne, there)
        prog.a |> mov(Reg.eax, -1)
        prog.a |> jmp(after)
        prog.a |> bind(there)
    }

    //! the runtime's function that finds, fetches or erases a key of
    //! `key_type`
    def table_function(what : TableCall; key_type : int) : void? {
        return get_jit_table_find(key_type) if (what == TableCall.find)
        return (what == TableCall.fetch ? get_jit_table_at(key_type)
            : get_jit_table_erase(key_type))
    }

    //! the same call for a key that does not travel in an integer
    //! register - a float, a vector, a narrow integer: the arguments go
    //! where those of any C function go
    def table_call_any(tab, index : Expression const?; through : bool; key_type, size : int;
                       what : TableCall; site : LineInfo) : int {
        let base = through ? take(tab) : take_ref(tab)
        if (!through && !is_place(base)) {
            fail("table index of an unsupported type", site)
            return -1
        }
        let held = alloc_slot()
        pointer_or_address(base, through)
        prog.a |> mov(slot_mem(held), Reg.rax)
        var args : array<Loc>
        var signs, lent : array<int>
        args |> push(Loc(kind = LocKind.mem, mem = slot_mem(held), bits = 64))
        signs |> push(0)
        return -1 if (!c_operand(index, false, args, signs, lent))
        args |> push(Loc(kind = LocKind.imm, imm = int64(size), bits = 32))
        signs |> push(0)
        if (what == TableCall.find) {
            args |> push(Loc(kind = LocKind.reg, reg = CTX, bits = 64))
            signs |> push(0)
        } else {
            c_context(args, signs, place(site))
        }
        spill_pool()
        let after = new_label(prog.a)
        if (through) {
            prog.a |> mov(Reg.rax, slot_mem(held))
            miss_when_null(after)
        }
        return -1 if (!c_invoke(args, signs, lent, table_function(what, key_type),
                                "jit_table_{what}", site))
        prog.a |> bind(after)
        return held
    }

    //! the address of the value in the slot eax names, in a fresh
    //! register; with `or_null`, null for slot -1
    def table_value(held : int; size : int; or_null : bool) : Reg {
        let p = gp_or_fail("no register for the address of a table value", LineInfo())
        slots[held] = false
        return p if (p == Reg.none)
        let skip = new_label(prog.a)
        if (or_null) {
            prog.a |> mov(p, 0)
            prog.a |> alu(Alu.cmp, Reg.eax, -1)
            prog.a |> jcc(Cond.e, skip)
        }
        prog.a |> mov(p, slot_mem(held))
        prog.a |> mov(p, mem(p, ARRAY_DATA))
        prog.a |> movsxd(Reg.rax, Reg.eax)
        times(Reg.rax, size)
        prog.a |> alu(Alu.add, p, Reg.rax)
        prog.a |> bind(skip)
        return p
    }

    def override visitExprKeyExists(expr : ExprKeyExists const?) : void {
        return if (!empty(failed))
        let held = table_call(expr.arguments[0], expr.arguments[1],
                              expr.arguments[0]._type.secondType.sizeOf, TableCall.find, expr.at)
        return if (held < 0)
        slots[held] = false
        prog.a |> alu(Alu.cmp, Reg.eax, -1)
        flags_value(expr, Cond.ne, false)
    }

    //! a key goes into a set the way it goes into a table whose values
    //! take no room
    def override visitExprSetInsert(expr : ExprSetInsert const?) : void {
        return if (!empty(failed))
        let held = table_call(expr.arguments[0], expr.arguments[1], 0, TableCall.fetch, expr.at)
        return if (held < 0)
        slots[held] = false
        done(expr)
    }

    def override visitExprErase(expr : ExprErase const?) : void {
        return if (!empty(failed))
        let held = table_call(expr.arguments[0], expr.arguments[1],
                              expr.arguments[0]._type.secondType.sizeOf, TableCall.erase, expr.at)
        return if (held < 0)
        slots[held] = false
        prog.a |> movzx(Reg.eax, Reg.al)
        result(expr, Reg.eax, 8)
    }

    //! `tab?[key]` is the address of the key's value, or null when the
    //! table does not hold the key
    def override visitExprSafeAt(expr : ExprSafeAt const?) : void {
        return if (!empty(failed))
        let st = expr.subexpr._type
        let behind = (st.baseType == Type.tPointer && st.firstType != null
            && st.firstType.baseType == Type.tTable)
        if (st.baseType != Type.tTable && !behind) {
            safe_at(expr)
            return
        }
        table_place(expr, expr.subexpr, expr.index, (behind ? st.firstType : st).secondType.sizeOf,
                    TableCall.find)
    }

    //! `a?[i]` of an array, a fixed array or a vector, or of a pointer to
    //! one, is the address of the element, and null when the pointer is
    //! null or the index is out of range. Of a plain pointer it is the
    //! pointer moved by the index, with nothing but null to check
    def safe_at(expr : ExprSafeAt const?) {
        let through = expr.subexpr._type.baseType == Type.tPointer
        let t = through ? expr.subexpr._type.firstType : expr.subexpr._type
        let index = take(expr.index)
        if (t == null || t.baseType == Type.tTable || index.fp || index.bits < 32) {
            fail("?[] of {describe(expr.subexpr._type)}", expr.at)
            return
        }
        let base = through ? take(expr.subexpr) : take_ref(expr.subexpr)
        load(gp(index.bits, 1), index)
        release(index)
        pointer_or_address(base, through)
        let d = alloc_gp(64)
        let none = new_label(prog.a)
        let over = new_label(prog.a)
        if (through) {
            prog.a |> test(Reg.rax, Reg.rax)
            prog.a |> jcc(Cond.e, none)
        }
        var stride = t.sizeOf
        if (t.baseType == Type.tArray) {
            stride = t.firstType.sizeOf
            prog.a |> mov(Reg.edx, dword_ptr(mem(Reg.rax, ARRAY_SIZE)))
            prog.a |> alu(Alu.cmp, Reg.rcx, Reg.rdx)
            prog.a |> jcc(Cond.ae, none)
            prog.a |> mov(Reg.rax, mem(Reg.rax, ARRAY_DATA))
        } elif (t.isArray || lanes_of(t) != 0 || t.isWideVectorType) {
            stride = t.isArray ? t.stride : (is_range64(t) ? 8 : lane_bytes(t))
            prog.a |> alu(Alu.cmp, Reg.rcx, t.sizeOf / stride)
            prog.a |> jcc(Cond.ae, none)
        } elif (!through) {
            fail("?[] of {describe(expr.subexpr._type)}", expr.at)
            return
        } elif (index.bits == 32 && is_signed(expr.index._type)) {
            prog.a |> movsxd(Reg.rcx, Reg.ecx)
        }
        times(Reg.rcx, stride)
        prog.a |> lea(d, mem(Reg.rax, Reg.rcx, 1))
        prog.a |> jmp(over)
        prog.a |> bind(none)
        prog.a |> mov(d, 0)
        prog.a |> bind(over)
        set_loc(expr, Loc(kind = LocKind.reg, reg = d, bits = 64))
    }

    //! `find(tab, key)` is the address of the key's value, or null
    def override visitExprFind(expr : ExprFind const?) : void {
        return if (!empty(failed))
        table_place(expr, expr.arguments[0], expr.arguments[1],
                    expr.arguments[0]._type.secondType.sizeOf, TableCall.find)
    }

    //! `p?.field` is the address of the field behind a pointer that is
    //! not null, or the field's own value when the field is a pointer;
    //! null behind a null pointer
    def override visitExprSafeField(expr : ExprSafeField const?) : void {
        return if (!empty(failed))
        let offset = member_offset(unsafe(reinterpret<ExprField const?>(expr)))
        let p = take(expr.value)
        let d = alloc_gp(64)
        if (offset < 0 || d == Reg.none) {
            fail("?. of an unsupported field {expr.name}", expr.at)
            return
        }
        let skip = new_label(prog.a)
        load(d, p)
        release(p)
        prog.a |> test(d, d)
        prog.a |> jcc(Cond.e, skip)
        if (expr.skipQQ) {
            prog.a |> mov(d, mem(d, offset))
        } else {
            prog.a |> lea(d, mem(d, offset))
        }
        prog.a |> bind(skip)
        set_loc(expr, Loc(kind = LocKind.reg, reg = d, bits = 64))
    }

    //! `assume name = expression` only names the expression: there is
    //! nothing to run
    def override visitExprAssume(expr : ExprAssume const?) : void {
        done(expr)
    }

    //! `debug(value, "message")` prints the value through the runtime and
    //! is the value
    def override visitExprDebug(expr : ExprDebug const?) : void {
        return if (!empty(failed))
        let arg = expr.arguments[0]
        let t = arg._type
        var kept = Loc()
        if (is_small3(t) && !t.flags.ref) {
            fail("debug of {describe(t)}", expr.at)
            return
        }
        if (by_address(t)) {
            kept = settled(take_ref(arg))
            address(Reg.rax, kept)
            prog.a |> movd(Reg.xmm0, Reg.rax)
        } else {
            kept = take(arg)
            if (value_bits(t) == 0) {
                fail("debug of an unsupported type {describe(t)}", expr.at)
                return
            }
            kept = parked(kept)
            in_xmm(Reg.xmm0, kept, kept.fp)
        }
        var args : array<Loc>
        args |> reserve(5)
        var lent : array<int>
        args |> push(
                     parked(
                            lend(
                                 Loc(kind = LocKind.reg, reg = Reg.xmm0, bits = 128, fp = true,
                                     lanes = 4), lent)))
        args |> push(Loc(kind = LocKind.imm, imm = int64(intptr(make_type_info_structure(*prog.ctx,
            unsafe(reinterpret<TypeDecl?>(t))))), bits = 64))
        if (length(expr.arguments) > 1 && expr.arguments[1] is ExprConstString
            && !empty((expr.arguments[1] as ExprConstString).value)) {
            args |> push(Loc(kind = LocKind.place, bits = 64, then_id = text_of(*prog,
                string((expr.arguments[1] as ExprConstString).value)).id))
        } else {
            args |> push(Loc(kind = LocKind.imm, bits = 64))
        }
        for (i in range(1, length(expr.arguments))) {
            release(take_ref(expr.arguments[i]))
        }
        var signs <- [0, 0, 0]
        c_context(args, signs, stamped(expr))
        return if (!c_invoke(args, signs, lent, get_jit_debug(), "jit_debug", expr.at))
        set_loc(expr, kept)
    }

    //! `v ?as case` is the address of the case's value when the variant,
    //! or the variant a non-null pointer leads to, holds that case; else
    //! null
    def override visitExprSafeAsVariant(expr : ExprSafeAsVariant const?) : void {
        return if (!empty(failed))
        let through = expr.value._type.baseType == Type.tPointer
        let t = through ? expr.value._type.firstType : expr.value._type
        let which = (t != null
            && t.baseType == Type.tVariant ? find_argument_index(t, string(expr.name)) : -1)
        if (which < 0) {
            fail("?as {expr.name} of an unsupported value", expr.at)
            return
        }
        spill_pool()
        pointer_or_address(through ? take(expr.value) : take_ref(expr.value), through)
        let d = alloc_gp(64)
        let skip = new_label(prog.a)
        prog.a |> mov(d, 0)
        if (through) {
            prog.a |> test(Reg.rax, Reg.rax)
            prog.a |> jcc(Cond.e, skip)
        }
        prog.a |> alu(Alu.cmp, dword_ptr(mem(Reg.rax)), which)
        prog.a |> jcc(Cond.ne, skip)
        prog.a |> lea(d, mem(Reg.rax, get_variant_field_offset(t, which)))
        prog.a |> bind(skip)
        set_loc(expr, Loc(kind = LocKind.reg, reg = d, bits = 64))
    }

    //! a cast changes what the value is read as, not the value: a place
    //! keeps its address, a pointer its bits. A pointer cast to a type
    //! that lives in memory is the place the pointer leads to
    def override visitExprCast(expr : ExprCast const?) : void {
        return if (!empty(failed))
        let t = expr._type
        let bits = scalar_bits(t)
        if (bits == 0 && scalar_bits(expr.subexpr._type) == 64) {
            let l = pointed_place(take(expr.subexpr))
            if (l.kind == LocKind.none) {
                fail("cast of a constant to {describe(t)}", expr.at)
            } else {
                set_loc(expr, l)
            }
            return
        }
        if (is_small3(t) != is_small3(expr.subexpr._type)) {
            fail("cast between {describe(expr.subexpr._type)} and {describe(t)}", expr.at)
            return
        }
        if (bits != 0 && bits <= 64 && scalar_bits(expr.subexpr._type) == 0
            && is_addressed(expr.subexpr._type)) {
            //! the other way round: a value that lives in memory, read as a
            //! scalar, is its own address, or as many low bits of it as the
            //! scalar has
            let p = take_ref(expr.subexpr)
            address(Reg.rax, p)
            release(p)
            if (is_fp(t)) {
                let d = alloc(bits, true)
                prog.a |> movd(d, gp(bits, 0))
                finish(expr, d, bits)
            } else {
                if (bits < 32) {
                    prog.a |> alu(Alu.and, Reg.eax, (1 << bits) - 1)
                }
                result(expr, gp(wide(bits), 0), bits)
            }
            return
        }
        var l = take_ref(expr.subexpr)
        if (l.fp != is_fp(t) || bits != l.bits) {
            l = parked(l)
        }
        if (l.kind == LocKind.ind || l.kind == LocKind.mem || l.kind == LocKind.imm) {
            l.bits = l.kind == LocKind.mem && l.slot >= 0 ? value_width(bits, lanes_of(t)) : bits
            l.fp = is_fp(t)
            l.lanes = lanes_of(t)
        }
        set_loc(expr, l)
    }

    //! `p ?? d`: what a non-null pointer points at, else `d`, which is
    //! evaluated only then. When the result is itself a pointer, it is
    //! the pointer when not null
    def override preVisitExprNullCoalescing(expr : ExprNullCoalescing const?) : void {
        ifs |> insert(key(expr), IfLabels(otherwise = new_label(prog.a), done = new_label(prog.a)))
    }

    def override preVisitExprNullCoalescingDefault(expr : ExprNullCoalescing const?;
                                                   defval : Expression const?) : void {
        return if (!empty(failed))
        let t = expr._type
        let bits = scalar_bits(t)
        var labels = labels_of(expr)
        spill_pool()
        let p = take(expr.subexpr)
        load(Reg.rax, p)
        release(p)
        prog.a |> test(Reg.rax, Reg.rax)
        prog.a |> jcc(Cond.e, labels.otherwise)
        if (bits == 0 || t.flags.ref) {
            //! a value that lives in memory, or one that is assigned through:
            //! the answer is where it is, the pointer or the default's place
            labels.slot = alloc_slot()
            prog.a |> mov(slot_mem(labels.slot), Reg.rax)
            prog.a |> jmp(labels.done)
            prog.a |> bind(labels.otherwise)
            ifs |> insert(key(expr), labels)
            return
        }
        let d = alloc(bits, is_fp(t))
        if (expr.subexpr._type.baseType == Type.tPointer && t.baseType == Type.tPointer
            && !expr.subexpr._type.firstType.isPointer) {
            load(d, Loc(kind = LocKind.reg, reg = Reg.rax, bits = 64))
        } else {
            load(d, typed(Loc(kind = LocKind.mem, mem = mem(Reg.rax)), t))
        }
        labels.slot = hold_arm(d, value_width(wide(bits), lanes_of(t)))
        if (labels.slot < 0) {
            labels.reg = d
        }
        prog.a |> jmp(labels.done)
        prog.a |> bind(labels.otherwise)
        ifs |> insert(key(expr), labels)
    }

    def override visitExprNullCoalescing(expr : ExprNullCoalescing const?) : void {
        return if (!empty(failed))
        let bits = scalar_bits(expr._type)
        if (bits == 0 || expr._type.flags.ref) {
            let labels = labels_of(expr)
            arm_address(expr.defaultValue, labels.slot)
            prog.a |> bind(labels.done)
            let there = Loc(kind = LocKind.ind, mem = slot_mem(labels.slot), slot = labels.slot)
            set_loc(expr, bits == 0 ? there : typed(there, expr._type))
            return
        }
        merge(expr, expr.defaultValue)
    }

    //! an initializer that is built somewhere, a struct literal or a call
    //! that returns by value, is told to build in the variable itself
    def override preVisitExprLetVariableInit(blk : ExprLet const?; arg : Variable const?;
                                             expr : Expression const?) : void {
        return if (!empty(failed) || arg._type.flags.ref || !is_addressed(arg._type))
        if (builds_in_place(expr)) {
            if (arg.flags.aliasCMRES) {
                making |> insert(key(expr), Loc(kind = LocKind.ind, mem = result_home))
            } else {
                making |> insert(key(expr), Loc(kind = LocKind.mem, mem = local_mem(arg.stackTop)))
            }
        }
    }

    //! a local the compiler placed in the caller's result memory: it is
    //! zeroed there, or its initializer built there
    def result_local(arg : Variable const?) {
        let there = Loc(kind = LocKind.ind, mem = result_home)
        if (!by_value || this_block != 0ul) {
            fail("local {arg.name} lives in a result this function does not return by value",
                 arg.at)
        } elif (arg.init == null) {
            zero_bytes(there, arg._type.sizeOf)
        } else {
            let src = take_ref(arg.init)
            place_copy(there, src, arg._type, arg.flags.init_via_move && is_place(src))
            release(src)
        }
    }

    def override visitExprLetVariable(expr : ExprLet const?; arg : Variable const?;
                                      lastArg : bool) : void {
        return if (!empty(failed))
        let bits = scalar_bits(arg._type)
        let home = local_mem(arg.stackTop)
        let reg = give_home(arg)
        if (arg._type.flags.ref && !arg.flags.aliasCMRES) {
            if (arg.init == null) {
                fail("reference {arg.name} without an initializer", arg.at)
                return
            }
            let l = take_ref(arg.init)
            address(reg != Reg.none ? reg : Reg.rax, l)
            release(l)
            if (reg == Reg.none) {
                prog.a |> mov(home, Reg.rax)
            }
        } elif (reg != Reg.none) {
            if (arg.init != null) {
                let l = take_operand(arg.init)
                load(reg, unmoved(l))
                release(l)
            } elif (is_xmm(reg)) {
                prog.a |> sse(Sse.xorps, reg, reg)
            } else {
                let low = gp(32, index_of(reg))
                prog.a |> alu(Alu.xor, low, low)
            }
        } elif (arg.flags.aliasCMRES) {
            result_local(arg)
        } elif (bits == 0 && is_addressed(arg._type)) {
            let size = arg._type.sizeOf
            if (arg.init == null) {
                zero_bytes(Loc(kind = LocKind.mem, mem = home), size)
                return
            }
            let src = take_ref(arg.init)
            //! a block's record stays as it is: the node the runtime made for it
            //! points back at it
            place_copy(Loc(kind = LocKind.mem, mem = home), src, arg._type, arg.flags.init_via_move
                       && arg._type.baseType != Type.tBlock && is_place(src))
            release(src)
        } elif (bits == 0) {
            fail("local {arg.name} of an unsupported type {describe(arg._type)}", arg.at)
        } elif (arg.init != null && arg.flags.init_via_move) {
            //! `var a <- b` of a value that could have been copied still leaves
            //! `b` empty
            let src = take_ref(arg.init)
            if (is_place(src)) {
                place_copy(Loc(kind = LocKind.mem, mem = home), src, arg._type, true)
            } else {
                store(home, src, bits)
            }
            release(src)
        } elif (arg.init != null) {
            let l = take_operand(arg.init)
            store(home, unmoved(l), bits)
            release(l)
        } elif (bits > 64) {
            load(Reg.xmm0, Loc(kind = LocKind.imm, fp = true))
            put(home, Reg.xmm0, bits)
        } else {
            prog.a |> mov(sized(home, bits), 0)
        }
    }

    def override visitExprRef2Value(expr : ExprRef2Value const?) : void {
        return if (!empty(failed))
        set_loc(expr, take_loc(expr.subexpr))
    }

    def override visitExprLet(expr : ExprLet const?) : void {
        done(expr)
    }

    def override visitExprCopy(expr : ExprCopy const?) : void {
        return if (!empty(failed))
        if (scalar_bits(expr.left._type) == 0) {
            let src = take_ref(expr.right)
            let dst = take_ref(expr.left)
            if (!is_place(src) || !is_place(dst)) {
                fail("copy of {describe(expr.left._type)} with no place in memory", expr.at)
                return
            }
            place_copy(dst, src, expr.left._type, false)
            release(src)
            release(dst)
            done(expr)
            return
        }
        let r = take_operand(expr.right)
        let ref = take_ref(expr.left)
        if (ref.homed && scalar_bits(expr.right._type) != 0) {
            load(ref.reg, unmoved(r))
            release(r)
            done(expr)
            return
        }
        let l = direct(ref)
        if (l.kind != LocKind.mem || scalar_bits(expr.right._type) == 0) {
            fail("copy of an unsupported kind", expr.at)
            return
        }
        store(l.mem, unmoved(r), l.bits)
        release(r)
        release(l)
        done(expr)
    }

    def compare(expr : ExprOp2 const?; cond : Cond) {
        let r = take_operand(expr.right)
        let l = take_operand(expr.left)
        if (l.kind == LocKind.mem && r.kind == LocKind.imm && fits32(r.imm)) {
            prog.a |> alu(Alu.cmp, sized(l.mem, l.bits), int(r.imm))
        } elif (l.kind == LocKind.mem && r.kind == LocKind.reg) {
            prog.a |> alu(Alu.cmp, l.mem, gp(l.bits, index_of(unmoved(r).reg)))
        } else {
            let reg = read_reg(unmoved(l), 0)
            if (r.kind == LocKind.imm && r.imm == 0l) {
                prog.a |> test(reg, reg)
            } else {
                alu_loc(Alu.cmp, reg, r)
            }
        }
        release(l)
        release(r)
        flags_value(expr, cond, false)
    }

    //! the flags are the value when a branch consumes them; anywhere else
    //! they become 0 or 1 in a register
    def flags_value(expr : Expression const?; cond : Cond; unordered : bool) {
        if (branch_conds |> key_exists(key(expr))) {
            set_loc(expr, Loc(kind = LocKind.flags, cond = cond, bits = 8, unordered = unordered))
            return
        }
        if (!unordered) {
            prog.a |> setcc(cond, Reg.al)
        } elif (cond == Cond.e) {
            prog.a |> setcc(Cond.np, Reg.al)
            prog.a |> setcc(Cond.e, Reg.cl)
            prog.a |> alu(Alu.and, Reg.al, Reg.cl)
        } else {
            prog.a |> setcc(Cond.p, Reg.al)
            prog.a |> setcc(Cond.ne, Reg.cl)
            prog.a |> alu(Alu.or, Reg.al, Reg.cl)
        }
        let d = alloc(32, false)
        prog.a |> movzx(d, Reg.al)
        finish(expr, d, 8)
    }

    //! ucomiss leaves the flags of an unsigned comparison, with parity
    //! set when either operand is a NaN
    def fcompare(expr : ExprOp2 const?; row : Op2) {
        let r = take(expr.right)
        let l = take(expr.left)
        let first = read_reg(row.fswap ? r : l, 0)
        sse_loc(sized_sse(Sse.ucomiss, l.bits), first, row.fswap ? l : r)
        release(l)
        release(r)
        flags_value(expr, row.fcond, row.fcond == Cond.e || row.fcond == Cond.ne)
    }

    //! a vector and a float: the float spreads to every lane, then the
    //! packed row applies
    def vec_scalar(expr : ExprOp2 const?; row : Op2; scalar_left : bool) {
        let r = take(expr.right)
        let l = row.stores ? direct(take_ref(expr.left)) : take(expr.left)
        let op = packed(row.sse)
        if (row.stores && (scalar_left || (l.kind != LocKind.mem && !l.homed))) {
            fail("operator {expr.op} on an unsupported target", expr.at)
        } elif (row.stores) {
            spread(Reg.xmm1, r)
            load(Reg.xmm0, l)
            prog.a |> sse(op, Reg.xmm0, Reg.xmm1)
            store_back(l, Reg.xmm0)
            assigned(expr, r, l)
        } elif (scalar_left) {
            let d = own_reg(l)
            prog.a |> shufps(d, d, 0)
            vec_loc(op, d, r)
            release(r)
            finish(expr, d, 32 * r.lanes, r.lanes)
        } else {
            let d = own_reg(l)
            spread(Reg.xmm1, r)
            prog.a |> sse(op, d, Reg.xmm1)
            release(r)
            finish(expr, d, 32 * l.lanes, l.lanes)
        }
    }

    //! `+ - * / & | ^` of two numbers: the left one's register takes the
    //! answer
    def binary(expr : ExprOp2 const?; row : Op2; fp : bool) {
        //! the result is made in the register of the left side: the register
        //! the value is asked for in waits for that side
        let into = prefer
        prefer = Reg.none
        let r = take_operand(expr.right)
        prefer = into
        let l = take(expr.left)
        let d = own_reg(l)
        if (fp) {
            float_op(row.sse, d, r)
        } elif (row.what == Do2.multiply) {
            imul_loc(d, r)
        } else {
            alu_loc(row.alu, d, r)
        }
        release(r)
        finish(expr, d, l.bits, l.lanes)
    }

    //! the memory a compound assignment writes, or with `register_too`
    //! the register its variable lives in; the function fails when the
    //! target is neither
    def assign_target(expr : ExprOp2 const?; register_too : bool = false) : Loc {
        let l = direct(take_ref(expr.left))
        if (l.kind != LocKind.mem && !(register_too && l.homed)) {
            fail("operator {expr.op} on an unsupported target", expr.at)
        }
        return l
    }

    //! the end of a compound assignment: both sides are done with
    def assigned(expr : Expression const?; r, l : Loc) {
        release(r)
        release(l)
        done(expr)
    }

    def fassign(expr : ExprOp2 const?; op : Sse) {
        let r = take(expr.right)
        let l = assign_target(expr, true)
        return if (l.kind != LocKind.mem && !l.homed)
        load(Reg.xmm0, l)
        float_op(op, Reg.xmm0, r)
        store_back(l, Reg.xmm0)
        assigned(expr, r, l)
    }

    def assign(expr : ExprOp2 const?; op : Alu) {
        let r = take_operand(expr.right)
        let l = assign_target(expr, true)
        if (l.homed) {
            alu_loc(op, l.reg, r)
            assigned(expr, r, l)
            return
        }
        return if (l.kind != LocKind.mem)
        if (r.kind == LocKind.imm && fits32(r.imm)) {
            prog.a |> alu(op, sized(l.mem, l.bits), int(r.imm))
        } else {
            prog.a |> alu(op, l.mem, gp(l.bits, index_of(read_reg(r, 0))))
        }
        assigned(expr, r, l)
    }

    //! a shift or a rotate: the count is a constant, or it goes through
    //! cl
    def shift_op(expr : ExprOp2 const?; op : Shift) {
        let r = take(expr.right)
        let l = take(expr.left)
        shift_count(r)
        release(r)
        let d = own_reg(l)
        shift_by(op, d, r, l.bits)
        finish(expr, d, l.bits)
    }

    //! rax and rdx take the dividend `l` and give the quotient and the
    //! remainder of dividing by `r`; a zero divisor leaves through a
    //! check. The answer is the register the wanted half is in
    //! the remainder of the 32-bit whole number in eax by `by`, which is
    //! not zero, left in eax. It is computed as the interpreter computes
    //! it: the two as doubles, which hold them exactly, divided; the
    //! quotient cut to a whole number; then a - q * b. No pair of
    //! operands faults
    def remainder_by_doubles(by : Loc; is_signed_op : bool) {
        var b = by.reg
        if (by.kind != LocKind.reg || !is_signed_op) {
            b = Reg.ecx
            load(b, by)
        }
        prog.a |> sse(Sse.xorps, Reg.xmm0, Reg.xmm0)
        prog.a |> sse(Sse.xorps, Reg.xmm1, Reg.xmm1)
        if (is_signed_op) {
            prog.a |> sse(Sse.cvtsi2sd, Reg.xmm0, Reg.eax)
            prog.a |> sse(Sse.cvtsi2sd, Reg.xmm1, gp(32, index_of(b)))
        } else {
            //! an unsigned 32-bit number is a signed 64-bit one with a zero top
            //! half
            prog.a |> mov(Reg.eax, Reg.eax)
            prog.a |> sse(Sse.cvtsi2sd, Reg.xmm0, Reg.rax)
            prog.a |> sse(Sse.cvtsi2sd, Reg.xmm1, Reg.rcx)
        }
        prog.a |> sse(Sse.divsd, Reg.xmm0, Reg.xmm1)
        prog.a |> sse(Sse.cvttsd2si, Reg.rdx, Reg.xmm0)
        prog.a |> imul(Reg.edx, gp(32, index_of(b)))
        prog.a |> alu(Alu.sub, Reg.eax, Reg.edx)
    }

    def divide_in_scratch(l, r : Loc; is_signed_op : bool; rem : bool; at : LineInfo) : Reg {
        let bits = l.bits
        var by = r
        if (r.kind == LocKind.imm) {
            by = Loc(kind = LocKind.reg, reg = gp(bits, 1), bits = bits)
            load(by.reg, r)
        }
        load(gp(bits, 0), l)
        if (r.kind != LocKind.imm || r.imm == 0l) {
            if (by.kind == LocKind.reg) {
                prog.a |> test(by.reg, by.reg)
            } else {
                prog.a |> alu(Alu.cmp, sized(by.mem, bits), 0)
            }
            prog.a |> jcc(Cond.e,
                          check(rem ? "division by zero in modulo" : "division by zero", at))
        }
        if (rem && bits == 32 && r.kind != LocKind.imm) {
            remainder_by_doubles(by, is_signed_op)
            return Reg.eax
        }
        let after = new_label(prog.a)
        if (is_signed_op && (r.kind != LocKind.imm || r.imm == -1l)) {
            minus_one(by, r.kind != LocKind.imm, bits, rem, after, at)
        }
        var op = Unary.div
        if (!is_signed_op) {
            prog.a |> alu(Alu.xor, Reg.edx, Reg.edx)
        } elif (bits == 64) {
            prog.a |> cqo()
            op = Unary.idiv
        } else {
            prog.a |> cdq()
            op = Unary.idiv
        }
        if (by.kind == LocKind.reg) {
            prog.a |> unary(op, by.reg)
        } else {
            prog.a |> unary(op, sized(by.mem, bits))
        }
        prog.a |> bind(after)
        return gp(bits, rem ? 2 : 0)
    }

    //! a signed division by -1 is the one the processor faults on, for
    //! the smallest dividend. The interpreter gives the remainder of
    //! anything by -1 as 0, and raises a panic for the quotient of the
    //! smallest integer
    def minus_one(by : Loc; unknown : bool; bits : int; rem : bool; after : Label; at : LineInfo) {
        let plain = new_label(prog.a)
        if (unknown && by.kind == LocKind.reg) {
            prog.a |> alu(Alu.cmp, by.reg, -1)
            prog.a |> jcc(Cond.ne, plain)
        } elif (unknown) {
            prog.a |> alu(Alu.cmp, sized(by.mem, bits), -1)
            prog.a |> jcc(Cond.ne, plain)
        }
        if (rem) {
            prog.a |> alu(Alu.xor, Reg.edx, Reg.edx)
            prog.a |> jmp(after)
        } elif (bits == 64) {
            prog.a |> mov(Reg.rdx, 0x8000000000000000ul)
            prog.a |> alu(Alu.cmp, Reg.rax, Reg.rdx)
            prog.a |> jcc(Cond.e, check("division overflow", at))
        } else {
            prog.a |> alu(Alu.cmp, Reg.eax, INT_MIN)
            prog.a |> jcc(Cond.e, check("division overflow", at))
        }
        prog.a |> bind(plain)
    }

    def divide(expr : ExprOp2 const?; rem : bool) {
        let r = take(expr.right)
        let l = take(expr.left)
        let answer = divide_in_scratch(l, r, is_signed(expr.left._type), rem, expr.at)
        release(l)
        release(r)
        result(expr, answer, l.bits)
    }

    //! `*=`, `/=`, `%=` and the shift assignments of an integer: the
    //! variable is loaded, changed and stored back
    def assign_through(expr : ExprOp2 const?; row : Op2) {
        let r = take(expr.right)
        let l = assign_target(expr, true)
        if (l.homed) {
            if (row.what == Do2.assign_divide) {
                let half = divide_in_scratch(l, r, is_signed(expr.left._type), row.rem, expr.at)
                prog.a |> mov(l.reg, half)
            } elif (row.what == Do2.assign_shift) {
                shift_count(r)
                shift_by(is_signed(expr.left._type) ? row.sshift : row.shift, l.reg, r, l.bits)
            } else {
                imul_loc(l.reg, r)
            }
            assigned(expr, r, l)
            return
        }
        return if (l.kind != LocKind.mem)
        var answer = gp(l.bits, 0)
        if (row.what == Do2.assign_divide) {
            answer = divide_in_scratch(l, r, is_signed(expr.left._type), row.rem, expr.at)
        } elif (row.what == Do2.assign_shift) {
            shift_count(r)
            load(answer, l)
            shift_by(is_signed(expr.left._type) ? row.sshift : row.shift, answer, r, l.bits)
        } else {
            load(answer, l)
            imul_loc(answer, r)
        }
        prog.a |> mov(l.mem, answer)
        assigned(expr, r, l)
    }

    def logic_of(e : Expression const?) : Logic => logics?[key(e)] ?? Logic()

    //! `&&` and `||` tell each side where its outcomes go before either
    //! is visited
    def override preVisitExprOp2(expr : ExprOp2 const?) : void {
        return if (!empty(failed) || expr.left._type.baseType != Type.tBool)
        let row = OP2?[string(expr.op)] ?? Op2()
        return if (row.what != Do2.logic)
        spill_pool()
        var res = Logic(is_or = row.is_or, value = true,
                        targets = Targets(on_false = new_label(prog.a)))
        branch_conds |> get(key(expr)) $(t) {
            res.targets = t
            res.value = false
        }
        var right = res.targets
        if (res.is_or) {
            res.right = new_label(prog.a)
            res.made_true = !res.targets.has_true
            res.on_true = res.made_true ? new_label(prog.a) : res.targets.on_true
            right = Targets(on_false = res.targets.on_false, on_true = res.on_true, has_true = true)
            branch_conds |> insert(key(expr.left),
                                   Targets(on_false = res.right, on_true = res.on_true,
                                           has_true = true))
        } else {
            branch_conds |> insert(key(expr.left), Targets(on_false = res.targets.on_false))
        }
        branch_conds |> insert(key(expr.right), right)
        logics |> insert(key(expr), res)
    }

    //! true when evaluating `e` writes nothing: constants, variables, and
    //! fields, elements, lanes, casts and plain operators of those.
    //! Anything else - a call above all - may write a variable
    def writes_nothing(e : Expression const?) : bool {
        return true if (e is ExprVar || e is ExprConstInt || e is ExprConstFloat
                        || e is ExprConstUInt || e is ExprConstInt64 || e is ExprConstUInt64
            || e is ExprConstDouble || e is ExprConstBool || e is ExprConstString
            || e is ExprConstPtr || e is ExprConstEnumeration || e is ExprConstBitfield)
        return writes_nothing((e as ExprRef2Value).subexpr) if (e is ExprRef2Value)
        return writes_nothing((e as ExprField).value) if (e is ExprField)
        return writes_nothing((e as ExprSwizzle).value) if (e is ExprSwizzle)
        return writes_nothing((e as ExprCast).subexpr) if (e is ExprCast)
        if (e is ExprAt) {
            let at = e as ExprAt
            return (at.subexpr._type.baseType != Type.tTable && writes_nothing(at.subexpr)
                && writes_nothing(at.index))
        }
        if (e is ExprOp2) {
            let op = e as ExprOp2
            let row = OP2?[string(op.op)] ?? Op2()
            return (reads_operands(row)
                    || row.what == Do2.logic) && writes_nothing(op.left) && writes_nothing(op.right)
        }
        return false
    }

    //! an operator that only reads its operands and makes a new value of
    //! them
    def reads_operands(row : Op2) : bool =>
        (row.what == Do2.arith || row.what == Do2.compare || row.what == Do2.multiply
            || row.what == Do2.divide || row.what == Do2.shift)

    //! the left side of an operator is a value as of now: when the right
    //! side may write the variable the left side names, the left side is
    //! read before the right side runs, as the interpreter reads it
    def read_now(e : Expression const?; may_write : bool = true) {
        let l = peek(e)
        if (isWideValue(e._type)) {
            //! a wide vector read from a place is that place until it is used: it
            //! is copied aside now
            if (may_write && is_place(l)) {
                let v = take_ref(e)
                let aside = Loc(kind = LocKind.mem, mem = frame_bytes(e._type.sizeOf))
                copy_bytes(aside, v, e._type.sizeOf)
                release(v)
                set_loc(e, aside)
            }
            return
        }
        let waits = (l.kind == LocKind.ind || (l.kind == LocKind.mem && l.slot < 0)
            || (l.homed && !l.stores))
        return if (l.bits == 0 || !(l.kind == LocKind.flags || (may_write && waits)))
        let v = take(e)
        finish(e, own_reg(v), v.bits, v.lanes)
    }

    //! `a &&= b` evaluates `b` only when `a` is true, and `a ||= b` only
    //! when it is false: the right side is jumped over otherwise, and `a`
    //! stays what it was
    def assign_logic_left(expr : ExprOp2 const?; row : Op2) {
        let home = settled(
                           place_ref(expr.left, "operator {expr.op} on an unsupported target",
                                     expr.at))
        return if (!is_place(home))
        var labels = IfLabels(otherwise = new_label(prog.a), done = new_label(prog.a))
        spill_pool()
        prog.a |> alu(Alu.cmp, byte_ptr(direct(home).mem), 0)
        prog.a |> jcc(row.is_or ? Cond.ne : Cond.e, labels.done)
        set_loc(expr.left, home)
        ifs |> insert(key(expr), labels)
    }

    def assign_logic(expr : ExprOp2 const?) {
        let r = take(expr.right)
        let home = direct(take_ref(expr.left))
        store(home.mem, r, 8)
        release(r)
        release(home)
        prog.a |> bind(labels_of(expr).done)
        done(expr)
    }

    def override preVisitExprOp2Right(expr : ExprOp2 const?; right : Expression const?) : void {
        return if (!empty(failed))
        if (!(logics |> key_exists(key(expr)))) {
            let row = OP2?[string(expr.op)] ?? Op2()
            if (row.what == Do2.assign_logic && (expr.func == null || expr.func.flags.builtIn)) {
                assign_logic_left(expr, row)
                return
            }
            if ((reads_operands(row) || isWideValue(expr.left._type)) && !writes_nothing(right)) {
                read_now(expr.left)
            }
            return
        }
        let res = logic_of(expr)
        if (res.is_or) {
            branch(take(expr.left), res.on_true, true)
            prog.a |> bind(res.right)
        } else {
            branch(take(expr.left), res.targets.on_false, false)
        }
    }

    //! the answer of `&&` or `||` is its right side: every other outcome
    //! has already left
    def logic(expr : ExprOp2 const?) {
        let res = logic_of(expr)
        var r = take(expr.right)
        if (res.made_true) {
            r.then_id = res.on_true.id
        }
        if (!res.value) {
            set_loc(expr, r)
            return
        }
        let d = alloc(8, false)
        let over = new_label(prog.a)
        branch(r, res.targets.on_false, false)
        prog.a |> mov(d, 1)
        prog.a |> jmp(over)
        prog.a |> bind(res.targets.on_false)
        prog.a |> mov(d, 0)
        prog.a |> bind(over)
        finish(expr, d, 8)
    }

    def override visitExprOp2(expr : ExprOp2 const?) : void {
        return if (!empty(failed))
        let bits = scalar_bits(expr.left._type)
        let row = OP2?[string(expr.op)] ?? Op2()
        let lanes = lanes_of(expr.left._type)
        let other = lanes_of(expr.right._type)
        if (expr.func != null && !expr.func.flags.builtIn) {
            user_operator(expr, expr.func, array<Expression const?>(expr.left, expr.right),
                          expr.stackTop)
        } elif (is_small(expr.left._type) || is_small(expr.right._type)) {
            half_op2(expr, row)
        } elif (wide_small_lanes(expr.left._type) || wide_small_lanes(expr.right._type)) {
            operator_call(expr, expr.func, array<Expression const?>(expr.left, expr.right))
        } elif (expr.left._type.isWideVectorType || expr.right._type.isWideVectorType) {
            wide_op2(expr, row)
        } elif (is_range64(expr.left._type) || is_range64(expr.right._type)) {
            range64_op2(expr, row)
        } elif (is_int_vector(expr.left._type) || is_int_vector(expr.right._type)) {
            ivec_op2(expr, row)
        } elif ((lanes != 0 && expr.right._type.baseType == Type.tFloat)
                || (other != 0 && expr.left._type.baseType == Type.tFloat)) {
            if (row.sse == Sse.movss || row.what == Do2.compare) {
                fail("operator {expr.op} on a vector and a float", expr.at)
            } else {
                vec_scalar(expr, row, lanes == 0)
            }
        } elif (bits == 0
                || (scalar_bits(expr.right._type) != bits && row.what != Do2.shift
                    && row.what != Do2.assign_shift) || scalar_bits(expr.right._type) == 0) {
            operator_call(expr, expr.func, array<Expression const?>(expr.left, expr.right))
        } elif (expr.left._type.baseType == Type.tString
                || expr.right._type.baseType == Type.tString) {
            string_op2(expr, row)
        } elif (row.what == Do2.assign_logic) {
            assign_logic(expr)
        } elif (bits == 8 && row.what != Do2.compare && row.what != Do2.logic
                && !is_bool_op(string(expr.op)) && value_base(expr.left._type) == Type.tBool) {
            fail("operator {expr.op} on bool", expr.at)
        } elif (lanes != 0 && lanes == other && is_fp(expr.left._type) && row.what == Do2.compare
                && (row.cond == Cond.e || row.cond == Cond.ne)) {
            lanes_equal(expr, row.cond, lanes, false)
        } elif (lanes_of(expr.left._type) != lanes_of(expr.right._type)
                || (lanes_of(expr.left._type) != 0 && row.what == Do2.compare)) {
            fail("operator {expr.op} on unsupported vector types", expr.at)
        } elif (is_fp(expr.left._type)) {
            float_op2(expr, row)
        } else {
            integer_op2(expr, row)
        }
    }

    //! the operators on two bools that are not a comparison: both sides
    //! are evaluated, as the interpreter does
    def is_bool_op(op : string) : bool => op == "^^=" || op == "^^"

    //! two vectors are equal when every lane is; a NaN lane of floats is
    //! equal to nothing
    def lanes_equal(expr : ExprOp2 const?; cond : Cond; lanes : int; ints : bool) {
        let r = take(expr.right)
        let l = take(expr.left)
        let d = own_reg(l)
        if (ints) {
            prog.a |> sse(Sse.pcmpeqd, d, read_reg(r, 1))
        } else {
            prog.a |> cmpps(d, read_reg(r, 1), 0)
        }
        release(r)
        every_lane(expr, d, lanes, cond)
    }

    //! the answer of a lane by lane comparison left in `d`: true when
    //! every one of the `lanes` lanes is set
    def every_lane(expr : Expression const?; d : Reg; lanes : int; cond : Cond) {
        let all_set = (1 << lanes) - 1
        prog.a |> sse(Sse.movmskps, Reg.eax, d)
        release_reg(d)
        prog.a |> alu(Alu.and, Reg.eax, all_set)
        prog.a |> alu(Alu.cmp, Reg.eax, all_set)
        flags_value(expr, cond, false)
    }

    //! the packed instruction of an operator on integer lanes; movss for
    //! one that has none
    def ivec_row(row : Op2; signed : bool) : Sse {
        if (row.what == Do2.arith || row.what == Do2.assign) {
            return row.alu == Alu.add ? Sse.paddd : (
                                                     row.alu == Alu.sub ? Sse.psubd : (
                row.alu == Alu.and ? Sse.pand : (row.alu == Alu.or ? Sse.por : Sse.pxor)))
        }
        if ((row.what == Do2.shift || row.what == Do2.assign_shift)
            && (row.shift == Shift.shl || row.shift == Shift.shr)) {
            return row.shift == Shift.shl ? Sse.pslld : (signed ? Sse.psrad : Sse.psrld)
        }
        return Sse.pcmpeqd if (row.what == Do2.compare
                               && (row.cond == Cond.e || row.cond == Cond.ne))
        return Sse.movss
    }

    //! an operator on vectors of integers: lane by lane, an integer on
    //! either side spread to every lane. The lanes shift by one count;
    //! two vectors are equal when every lane is
    //! `v << c` and `v >> c` with a count for every lane: each lane is
    //! shifted on its own by its count masked to 31, as the runtime's
    //! function does and as a shift by cl masks it - a logical shift
    //! left, and to the right an arithmetic or a logical one by the
    //! lanes' sign. The vector is copied to a slot of its own and
    //! shifted there a lane at a time
    def shift_lanes(expr : ExprOp2 const?; row : Op2; t : TypeDeclPtr) {
        let counts = in_memory(take_ref(expr.right))
        let l = take(expr.left)
        load(Reg.xmm0, l)
        release(l)
        let s = alloc_slot()
        let at = slot_mem(s)
        prog.a |> sse_store(Sse.movups, at, Reg.xmm0)
        let from = direct(counts)
        let op = expr.op == "<<" ? Shift.shl : (signed_lanes(t) ? Shift.sar : Shift.shr)
        for (i in range(lanes_of(t))) {
            prog.a |> mov(Reg.eax, dword_ptr(shifted(at, 4 * i)))
            prog.a |> mov(Reg.ecx, dword_ptr(shifted(from.mem, 4 * i)))
            prog.a |> shift(op, Reg.eax, Reg.cl)
            prog.a |> mov(dword_ptr(shifted(at, 4 * i)), Reg.eax)
        }
        release(counts)
        let d = alloc(32, true)
        prog.a |> sse(Sse.movups, d, at)
        slots[s] = false
        finish(expr, d, scalar_bits(t), lanes_of(t))
    }

    def ivec_op2(expr : ExprOp2 const?; row : Op2) {
        let t = is_int_vector(expr.left._type) ? expr.left._type : expr.right._type
        let shifting = row.what == Do2.shift || row.what == Do2.assign_shift
        let storing = (row.what == Do2.assign || row.what == Do2.assign_multiply
            || row.what == Do2.assign_shift)
        let multiplying = row.what == Do2.multiply || row.what == Do2.assign_multiply
        let op = ivec_row(row, signed_lanes(t))
        if (row.what == Do2.divide || row.what == Do2.assign_divide) {
            ivec_divide(expr, row, t)
            return
        }
        if (op == Sse.movss && !multiplying) {
            fail("operator {expr.op} on a vector of integers", expr.at)
            return
        }
        if (shifting && lanes_of(expr.right._type) != 0 && is_int_vector(expr.left._type)
                && !storing && (expr.op == "<<" || expr.op == ">>")) {
            shift_lanes(expr, row, t)
            return
        }
        if (shifting && (lanes_of(expr.right._type) != 0 || !is_int_vector(expr.left._type))) {
            fail("operator {expr.op} of these vectors", expr.at)
            return
        }
        let r = take(expr.right)
        var home = Loc()
        var d = Reg.xmm0
        if (storing) {
            home = assign_target(expr, true)
            return if (home.kind != LocKind.mem && !home.homed)
            load(Reg.xmm0, home)
        } else {
            let l = take(expr.left)
            if (l.lanes != 0) {
                d = own_reg(l)
            } else {
                d = alloc(32, true)
                spread(d, l)
                release(l)
            }
        }
        if (shifting && r.kind == LocKind.imm) {
            prog.a |> pshift(op, d, int(r.imm) & 31)
        } elif (shifting) {
            //! the count is taken modulo 32, as a scalar shift takes it; the
            //! instruction itself would clear every lane for a count past 31
            load_integer(r, false)
            prog.a |> alu(Alu.and, Reg.eax, 31)
            prog.a |> movd(Reg.xmm1, Reg.eax)
            prog.a |> sse(op, d, Reg.xmm1)
        } else {
            var other = Reg.xmm1
            if (r.lanes != 0) {
                other = read_reg(r, 1)
            } else {
                spread(Reg.xmm1, r)
            }
            if (multiplying) {
                prog.a |> pmulld(d, other)
            } else {
                prog.a |> sse(op, d, other)
            }
        }
        release(r)
        let lanes = lanes_of(t)
        if (row.what == Do2.compare) {
            every_lane(expr, d, lanes, row.cond)
        } elif (storing) {
            store_back(home, Reg.xmm0)
            release(home)
            done(expr)
        } else {
            finish(expr, d, scalar_bits(t), lanes)
        }
    }

    //! two ranges of 64-bit ends are equal when their 16 bytes are; any
    //! other operator on one is a function of the runtime
    def range64_op2(expr : ExprOp2 const?; row : Op2) {
        if (row.what != Do2.compare || (row.cond != Cond.e && row.cond != Cond.ne)
            || !is_range64(expr.left._type) || !is_range64(expr.right._type)) {
            operator_call(expr, expr.func, array<Expression const?>(expr.left, expr.right))
            return
        }
        lanes_equal(expr, row.cond, 4, true)
    }

    //! an end of a range of 64-bit ends, or its ends picked again: in
    //! memory an end is the integer at its offset; a value has its two
    //! halves reordered in its register
    def range64_swizzle(expr : ExprSwizzle const?) {
        var l = take_ref(expr.value)
        let count = length(expr.fields)
        let first = int(expr.fields[0])
        let second = int(expr.fields[count - 1])
        if (count == 1 && is_place(l)) {
            l = shifted(l, 8 * first)
            l.bits = 64
            l.lanes = 0
            l.fp = false
            set_loc(expr, l)
            return
        }
        if (l.kind == LocKind.ind) {
            l = valued(l)
        }
        let d = own_reg(l)
        let pick = ((2 * first) | ((2 * first + 1) << 2) | ((2 * second) << 4)
            | ((2 * second + 1) << 6))
        if (pick != 0xe4) {
            prog.a |> pshufd(d, d, pick)
        }
        if (count == 1) {
            let g = alloc(64, false)
            prog.a |> movd(g, d)
            release_reg(d)
            finish(expr, g, 64)
        } else {
            finish(expr, d, 128, 4)
        }
    }

    //! an operator with a wide vector on a side. Two wide vectors of one
    //! type add, subtract, multiply, divide and compare for equality lane
    //! by lane right here; every other operator is a function of the
    //! runtime
    def wide_op2(expr : ExprOp2 const?; row : Op2) {
        let t = expr.left._type
        let alike = (isWideValue(t) && isWideValue(expr.right._type)
            && t.baseType == expr.right._type.baseType)
        let equality = row.what == Do2.compare && (row.cond == Cond.e || row.cond == Cond.ne)
        let plain = (row.what == Do2.arith && (row.alu == Alu.add || row.alu == Alu.sub)
            && expr.op != "^^") || row.what == Do2.multiply || (row.what == Do2.divide && !row.rem)
        if (!alike || !(equality || plain)) {
            operator_call(expr, expr.func, array<Expression const?>(expr.left, expr.right))
            return
        }
        let r = take_ref(expr.right)
        let l = take_ref(expr.left)
        if (!is_place(l) || !is_place(r)) {
            fail("operator {expr.op} on a wide vector with no place in memory", expr.at)
        } elif (equality) {
            wide_equal(expr, row, t, l, r)
        } else {
            wide_binary(expr, row, t, l, r)
        }
    }

    //! two wide vectors are equal when every lane is: 16 bytes of each at
    //! a time, the answers of the lanes gathered in edx
    def wide_equal(expr : ExprOp2 const?; row : Op2; t : TypeDeclPtr; l, r : Loc) {
        var ops <- [Lanes(l = l, placed = true), Lanes(l = r, placed = true)]
        let lanes = gp(32, index_of(ADDR))
        prog.a |> mov(Reg.edx, 15)
        lane_chunks(ops, Loc(), t.sizeOf / 16, expr.at) $(o, k) {
            read_lanes(o[0], k, Reg.xmm0)
            read_lanes(o[1], k, Reg.xmm1)
            if (wide_floats(t)) {
                prog.a |> cmpps(Reg.xmm0, Reg.xmm1, 0)
            } else {
                prog.a |> sse(Sse.pcmpeqd, Reg.xmm0, Reg.xmm1)
            }
            prog.a |> sse(Sse.movmskps, lanes, Reg.xmm0)
            prog.a |> alu(Alu.and, Reg.edx, lanes)
            return Reg.xmm0
        }
        release(l)
        release(r)
        prog.a |> alu(Alu.cmp, Reg.edx, 15)
        flags_value(expr, row.cond, false)
    }

    //! `+ - * /` of two wide vectors, into the memory the result is
    //! written to. Floats and the first three of integers go 16 bytes at
    //! a time; integers divide a lane at a time, in the result, after the
    //! left side was copied there
    def wide_binary(expr : ExprOp2 const?; row : Op2; t : TypeDeclPtr; l, r : Loc) {
        let floats = wide_floats(t)
        if (row.what != Do2.divide || floats) {
            var ops <- [Lanes(l = l, placed = true), Lanes(l = r, placed = true)]
            lanes_over(expr, ops, Reg.none, 0u) $(o, k, _t) {
                read_lanes(o[0], k, Reg.xmm0)
                read_lanes(o[1], k, Reg.xmm1)
                if (floats) {
                    prog.a |> sse(packed(row.sse), Reg.xmm0, Reg.xmm1)
                } elif (row.what == Do2.multiply) {
                    prog.a |> pmulld(Reg.xmm0, Reg.xmm1)
                } else {
                    prog.a |> sse(row.alu == Alu.add ? Sse.paddd : Sse.psubd, Reg.xmm0, Reg.xmm1)
                }
                return Reg.xmm0
            }
            return
        }
        let home = wide_home(expr)
        copy_bytes(home, l, t.sizeOf)
        address(Reg.rcx, home)
        address(ADDR, r)
        divide_lanes(mem(Reg.rcx), mem(ADDR), t.sizeOf / 4, wide_signed(t), false, expr.at)
        release(l)
        release(r)
        set_loc(expr, home)
    }

    //! a wide vector with the sign of every lane changed
    def wide_negate(expr : ExprOp1 const?) {
        let t = expr.subexpr._type
        let l = place_ref(expr.subexpr,
                          "operator {expr.op} on a wide vector with no place in memory", expr.at)
        return if (!is_place(l))
        let floats = wide_floats(t)
        var ops <- [Lanes(l = l, placed = true)]
        lanes_over(expr, ops, Reg.xmm1, floats ? uint(INT_MIN) : 0u) $(o, k, _t) {
            if (floats) {
                read_lanes(o[0], k, Reg.xmm0)
                prog.a |> sse(Sse.xorps, Reg.xmm0, Reg.xmm1)
            } else {
                read_lanes(o[0], k, Reg.xmm1)
                prog.a |> sse(Sse.pxor, Reg.xmm0, Reg.xmm0)
                prog.a |> sse(Sse.psubd, Reg.xmm0, Reg.xmm1)
            }
            return Reg.xmm0
        }
    }

    //! lanes picked out of a vector when either side of the pick is wide.
    //! Lanes that follow one another in a vector that has a place are
    //! that place, read as fewer lanes; any other pick is gathered a lane
    //! at a time, into a register for four lanes or fewer and into memory
    //! for a wide result
    def wide_swizzle(expr : ExprSwizzle const?) {
        var src = parked(take_ref(expr.value))
        if (!is_place(src)) {
            fail("swizzle of an unsupported shape", expr.at)
            return
        }
        let count = length(expr.fields)
        let first = int(expr.fields[0])
        let in_a_row = lanes_in_a_row(expr)
        let ints = !wide_floats(expr.value._type) && !is_fp(expr.value._type)
        let small = !expr._type.isWideVectorType
        if (in_a_row && src.slot < 0) {
            src = shifted(src, 4 * first)
            src.bits = small ? (count == 1 ? 32 : scalar_bits(expr._type)) : 0
            src.lanes = small && count > 1 ? count : 0
            src.fp = small && (count > 1 || !ints)
            set_loc(expr, src)
            return
        }
        var home = Loc()
        var gathered = -1
        if (small) {
            gathered = alloc_slot()
            home = Loc(kind = LocKind.mem, mem = slot_mem(gathered))
        } else {
            home = wide_home(expr)
        }
        address(Reg.rcx, src)
        address(Reg.rdx, home)
        for (i in range(count)) {
            prog.a |> mov(Reg.eax, dword_ptr(mem(Reg.rcx, 4 * int(expr.fields[i]))))
            prog.a |> mov(dword_ptr(mem(Reg.rdx, 4 * i)), Reg.eax)
        }
        release(src)
        if (!small) {
            set_loc(expr, home)
        } elif (count == 1 && ints) {
            let g = alloc(32, false)
            prog.a |> mov(g, dword_ptr(slot_mem(gathered)))
            slots[gathered] = false
            finish(expr, g, 32)
        } else {
            let d = alloc(32, true)
            prog.a |> sse(Sse.movups, d, slot_mem(gathered))
            slots[gathered] = false
            finish(expr, d, count == 1 ? 32 : scalar_bits(expr._type), count == 1 ? 0 : count)
        }
    }

    //! a half float or a vector of small lanes as the 16 bytes a function
    //! of the runtime takes: its bytes at the bottom of a vector
    //! register, kept in a slot
    def small_vector(v : Loc) : Loc {
        return v if (v.fp && v.lanes != 0 && v.kind != LocKind.ind)
        let m = direct(v)
        in_xmm(Reg.xmm0, m, m.fp && m.lanes != 0)
        release(v)
        return into_slot(Reg.xmm0, 128, 4)
    }

    //! an operand of a half float operator as the 16 bytes the runtime
    //! takes
    def half_operand(e : Expression const?) : Loc =>
        is_small3(e._type) ? small3_vector(take_ref(e), e._type.sizeOf) : small_vector(take(e))

    //! a plain x86-64 has no instruction for half floats, so their
    //! arithmetic is the interpreter's own, one call of the runtime an
    //! operator: each lane is widened to a float, computed and rounded
    //! back. The answer comes back in xmm0
    def half_call(expr : Expression const?; a, b : Loc; op : int; lanes : int) {
        var args : array<Loc>
        var lent : array<int>
        args |> reserve(5)
        args |> push(parked(lend(a, lent)))
        args |> push(parked(lend(b, lent)))
        args |> push(Loc(kind = LocKind.imm, imm = int64(op), bits = 32))
        args |> push(Loc(kind = LocKind.imm, imm = int64(lanes), bits = 32))
        args |> push(Loc(kind = LocKind.reg, reg = CTX, bits = 64))
        c_invoke(args, array<int>(0, 0, 0, 0, 0), lent, get_jit_half_op(), "jit_half_op", expr.at)
    }

    //! which of the runtime's half float operators an operator of the
    //! language is, -1 for one that is a function with an address:
    //! equality above all, and everything on a vector of small integers
    def half_operator(row : Op2; left, right : int) : int {
        let same = left == right
        let scaled = left > 1 && right == 1
        if ((row.what == Do2.arith || row.what == Do2.assign) && same
            && (row.alu == Alu.add || row.alu == Alu.sub)) {
            return row.alu == Alu.add ? 0 : 1
        }
        if (row.what == Do2.multiply || row.what == Do2.assign_multiply) {
            return same ? 2 : (scaled ? 5 : (left == 1 && row.what == Do2.multiply ? 7 : -1))
        }
        if (row.what == Do2.divide || row.what == Do2.assign_divide) {
            return 4 if (row.rem && same)
            return -1 if (row.rem)
            return same ? 3 : (scaled ? 6 : (left == 1 && row.what == Do2.divide ? 8 : -1))
        }
        if (row.what == Do2.compare && same) {
            return 11 if (row.cond == Cond.l)
            return 12 if (row.cond == Cond.le)
            return 13 if (row.cond == Cond.g)
            return 14 if (row.cond == Cond.ge)
        }
        return -1
    }

    //! an operator with a half float or a vector of small lanes on a side
    def half_op2(expr : ExprOp2 const?; row : Op2) {
        let ll = half_lanes(expr.left._type)
        let rl = half_lanes(expr.right._type)
        let op = (ll != 0 && rl != 0 && expr.op != "^^"
            && expr.op != "^^=" ? half_operator(row, ll, rl) : -1)
        if (op < 0) {
            operator_call(expr, expr.func, array<Expression const?>(expr.left, expr.right))
            return
        }
        let storing = (row.what == Do2.assign || row.what == Do2.assign_multiply
            || row.what == Do2.assign_divide)
        let b = half_operand(expr.right)
        if (!storing) {
            let a = half_operand(expr.left)
            half_call(expr, a, b, op, max(ll, rl))
            return if (!empty(failed))
            if (row.what == Do2.compare) {
                prog.a |> movd(Reg.eax, Reg.xmm0)
                prog.a |> alu(Alu.and, Reg.eax, 1)
                result(expr, Reg.eax, 8)
            } else {
                returned(expr, false)
            }
            return
        }
        let home = settled(
                           place_ref(expr.left, "operator {expr.op} on an unsupported target",
                                     expr.at))
        return if (!is_place(home))
        var now = home
        now.slot = -1
        let three = is_small3(expr.left._type)
        let a = three ? small3_vector(now, expr.left._type.sizeOf) : small_vector(now)
        half_call(expr, a, b, op, max(ll, rl))
        return if (!empty(failed))
        if (three) {
            let back = into_slot(Reg.xmm0, 128, 4)
            copy_bytes(home, back, expr.left._type.sizeOf)
            release(back)
            release(home)
            done(expr)
            return
        }
        let m = direct(home)
        if (m.bits == 128) {
            put(m.mem, Reg.xmm0, 128)
        } else {
            prog.a |> movd(m.bits == 64 ? Reg.rax : Reg.eax, Reg.xmm0)
            prog.a |> mov(sized(m.mem, m.bits), gp(m.bits, 0))
        }
        release(home)
        done(expr)
    }

    //! `float(h)` and `float16(f)`: the runtime's own conversion, one
    //! call
    def half_conversion(expr : ExprCall const?) : bool {
        return false if (length(expr.arguments) != 1)
        let from = value_base(expr.arguments[0]._type)
        let to = value_base(expr._type)
        let widen = from == Type.tFloat16 && to == Type.tFloat
        return false if (!widen && !(from == Type.tFloat && to == Type.tFloat16))
        let v = parked(take(expr.arguments[0]))
        spill_pool()
        load(widen ? c_reg(*prog, 0, 32) : Reg.xmm0, v)
        release(v)
        if (widen) {
            call_runtime(get_jit_half_to_float(), "jit_half_to_float")
            result(expr, Reg.xmm0, 32)
        } else {
            call_runtime(get_jit_float_to_half(), "jit_float_to_half")
            prog.a |> movzx(Reg.eax, Reg.ax)
            result(expr, Reg.eax, 16)
        }
        return true
    }

    //! an operator the program itself defines is a das function: its
    //! operands are the arguments of a call
    def user_operator(expr : Expression const?; func : Function const?;
                      operands : array<Expression const?>; stack_top : uint) {
        call_with(self, expr, func, operands, stack_top, false, "")
    }

    //! an argument of a call made at a native entry stays where its
    //! expression left it until the call's registers are filled. False
    //! for one of a type that cannot be passed
    def stage(arg : Expression const?; index : int) : bool {
        let t = arg._type
        if (by_address(t)) {
            staged |> push(Staged(l = take_ref(arg), by_address = true))
            return true
        }
        if (value_bits(t) == 0) {
            fail("argument {index} has an unsupported type {describe(t)}", arg.at)
            return false
        }
        staged |> push(Staged(l = take_loc(arg)))
        return true
    }

    //! the general registers `l` is read through, a bit each
    def regs_under(l : Loc) : int {
        var res = 0
        if (l.reg != Reg.none && !is_xmm(l.reg)) {
            res |= 1 << index_of(l.reg)
        }
        if (l.kind == LocKind.mem || (l.kind == LocKind.ind && l.reg == Reg.none)) {
            res |= l.mem.base != Reg.none ? 1 << index_of(l.mem.base) : 0
            res |= l.mem.index != Reg.none ? 1 << index_of(l.mem.index) : 0
        }
        return res
    }

    //! the value `s` names, or its address, into the 64-bit general
    //! register `d`; it touches no other register but xmm0. A value of 32
    //! bits or fewer leaves the top half of `d` zero
    def into_register(d : Reg; s : Staged) {
        let l = s.l
        if (s.by_address) {
            address(d, l)
            return
        }
        let r = gp(l.bits > 32 ? 64 : 32, index_of(d))
        if (l.kind == LocKind.ind) {
            var from = l.reg
            if (from == Reg.none) {
                prog.a |> mov(d, l.mem)
                from = d
            }
            load_gp(r, Loc(kind = LocKind.mem, mem = mem(from, l.offset), bits = l.bits))
        } elif (l.fp && l.kind == LocKind.place) {
            load(Reg.xmm0, l)
            prog.a |> movd(r, Reg.xmm0)
        } elif (l.kind == LocKind.reg && !is_xmm(l.reg)) {
            let width = bits_of(l.reg) == 64 ? 64 : 32
            if (index_of(l.reg) != index_of(d) || width == 32) {
                prog.a |> mov(gp(width, index_of(d)), gp(width, index_of(l.reg)))
            }
        } else {
            load_gp(r, l)
        }
    }

    //! fills the registers of a native call of `func`: the address
    //! `built` of a result made in memory, and the staged arguments, each
    //! register once nothing still to be moved is read through it; one of
    //! a ring goes through the outgoing argument array
    def fill_registers(func : Function const?; built : Loc) {
        moves |> clear()
        if (built.kind != LocKind.none) {
            moves |> push(Staged(l = built, by_address = true, dest = native_result()))
        } elif (built_by_address(func)) {
            moves |> push(Staged(l = Loc(kind = LocKind.imm, bits = 32), dest = native_result()))
        }
        for (s, i in staged, count()) {
            moves |> push(Staged(l = s.l, by_address = s.by_address,
                                 dest = native_place(func, i)))
        }
        var dests <- [for (m in moves); index_of(m.dest)]
        var reads <- [for (m in moves); regs_under(m.l)]
        in_order(dests, reads, $(i : int) {
            into_register(moves[i].dest, moves[i])
        }, $(i : int) : int {
            into_register(Reg.rax, moves[i])
            prog.a |> mov(out_arg(i), Reg.rax)
            max_args = max(max_args, i + 1)
            moves[i].l = Loc(kind = LocKind.mem, mem = out_arg(i), bits = 64)
            moves[i].by_address = false
            return 0
        })
    }

    //! the call of the das function `func`, its arguments passed - in the
    //! outgoing argument array, or with `in_registers` staged for the
    //! registers of its native entry: a result that lives in memory is
    //! built where `call_home` says
    def das_call(expr : Expression const?; func : Function const?; stack_top : uint; no_sp : bool;
                 why : string; in_registers : bool = false) {
        spill_pool()
        var built = Loc()
        if (isWideValue(expr._type)) {
            built = wide_home(expr)
        } elif (func.flags.copyOnReturn || func.flags.moveOnReturn) {
            built = call_home(expr, stack_top, no_sp, why)
            return if (built.kind == LocKind.none)
        }
        let in_rax = call_function(func, built, expr, true, in_registers)
        if (in_registers) {
            for (s in staged) {
                release(s.l)
            }
            staged |> clear()
        }
        if (built.kind != LocKind.none) {
            set_loc(expr, built)
        } else {
            returned(expr, !in_rax, in_rax)
        }
    }

    //! where a call's result that lives in memory is built: the memory
    //! its consumer named, else the call's own place in the frame; with
    //! neither, none and the function failed with `why`
    def call_home(expr : Expression const?; stack_top : uint; no_sp : bool; why : string) : Loc {
        var built = take_made(expr)
        if (built.kind == LocKind.none && !no_sp) {
            built = Loc(kind = LocKind.mem, mem = local_mem(stack_top))
        }
        if (built.kind == LocKind.none) {
            fail(why, expr.at)
        }
        return built
    }

    //! an operator that is a function of the runtime: its operands are
    //! the arguments, the address of a wide result goes ahead of them,
    //! and the context and the place of the call follow them when the
    //! function takes those
    def operator_call(expr : Expression const?; func : Function const?;
                      operands : array<Expression const?>) {
        var target : void?
        if (func != null && func.flags.builtIn && !func.flags.interopFn) {
            target = get_builtin_function_address(unsafe(reinterpret<Function?>(func)))
        }
        if (target == null) {
            fail("operator on {describe(operands[0]._type)} that is not a function of the runtime",
                 expr.at)
            return
        }
        var args : array<Loc>
        var signs, lent : array<int>
        args |> reserve(length(operands) + 3)
        signs |> reserve(length(operands) + 3)
        var built = Loc()
        let t = expr._type
        if (!t.isVoid && !t.flags.ref && scalar_bits(t) == 0 && !is_small3(t)) {
            if (!is_addressed(t)) {
                fail("operator with a result of an unsupported type {describe(t)}", expr.at)
                return
            }
            built = wide_home(expr)
            address(Reg.rax, built)
            args |> push(into_slot(Reg.rax, 64))
            signs |> push(0)
        }
        for (arg in operands) {
            return if (!c_operand(arg, false, args, signs, lent))
        }
        if (func.moreFlags.jitContextAndLineInfo) {
            c_context(args, signs, stamped(expr))
        }
        //! an operator has only its operands in the code: the context and the
        //! place of the call that its function declares after them are added
        //! here
        for (i in range(length(operands), length(func.arguments))) {
            let kind = func.arguments[i]._type.baseType
            if (kind == Type.fakeContext) {
                args |> push(Loc(kind = LocKind.reg, reg = CTX, bits = 64))
            } elif (kind == Type.fakeLineInfo) {
                args |> push(Loc(kind = LocKind.place, bits = 64, then_id = stamped(expr).id))
            } else {
                fail("operator whose function takes more than its operands", expr.at)
                return
            }
            signs |> push(0)
        }
        return if (!c_invoke(args, signs, lent, target, string(func.name), expr.at))
        if (built.kind != LocKind.none) {
            set_loc(expr, built)
        } else {
            returned(expr, false)
        }
    }

    //! one side of an operator in `x`: a vector as it is, and with
    //! `scalar_spread` an integer in every lane
    def lanes_in(x : Reg; l : Loc; scalar_spread : bool) {
        if (l.lanes != 0 || !scalar_spread) {
            load(x, l)
        } else {
            spread(x, l)
        }
    }

    //! `lanes` integers at `what` are each divided by the one beside it
    //! at `by`, and the quotient or the remainder is left in its place.
    //! Every lane is checked before any is divided, as the interpreter
    //! checks them: a zero divisor first, then the smallest integer
    //! divided by -1. The remainder of anything by -1 is 0. Neither
    //! address is in rax or rdx, which the division itself takes
    def divide_lanes(what, by : Mem; lanes : int; signed, rem : bool; at : LineInfo) {
        for (i in range(lanes)) {
            prog.a |> alu(Alu.cmp, dword_ptr(mem(by.base, by.disp + 4 * i)), 0)
            prog.a |> jcc(Cond.e, check("division by zero", at))
        }
        if (signed && !rem) {
            for (i in range(lanes)) {
                let fine = new_label(prog.a)
                prog.a |> alu(Alu.cmp, dword_ptr(mem(what.base, what.disp + 4 * i)), INT_MIN)
                prog.a |> jcc(Cond.ne, fine)
                prog.a |> alu(Alu.cmp, dword_ptr(mem(by.base, by.disp + 4 * i)), -1)
                prog.a |> jcc(Cond.e, check("division overflow", at))
                prog.a |> bind(fine)
            }
        }
        for (i in range(lanes)) {
            let divisor = dword_ptr(mem(by.base, by.disp + 4 * i))
            let lane = dword_ptr(mem(what.base, what.disp + 4 * i))
            let after = new_label(prog.a)
            prog.a |> mov(Reg.eax, lane)
            if (signed && rem) {
                let plain = new_label(prog.a)
                prog.a |> alu(Alu.cmp, divisor, -1)
                prog.a |> jcc(Cond.ne, plain)
                prog.a |> alu(Alu.xor, Reg.edx, Reg.edx)
                prog.a |> jmp(after)
                prog.a |> bind(plain)
            }
            if (signed) {
                prog.a |> cdq()
                prog.a |> unary(Unary.idiv, divisor)
            } else {
                prog.a |> alu(Alu.xor, Reg.edx, Reg.edx)
                prog.a |> unary(Unary.div, divisor)
            }
            prog.a |> bind(after)
            prog.a |> mov(lane, rem ? Reg.edx : Reg.eax)
        }
    }

    //! the processor divides one integer at a time, so the two vectors go
    //! to memory and each lane is divided there
    def ivec_divide(expr : ExprOp2 const?; row : Op2; t : TypeDeclPtr) {
        let lanes = lanes_of(t)
        let signed = signed_lanes(t)
        divide_in_slots(expr, row, scalar_bits(t), lanes) $(what, by) {
            divide_lanes(what, by, lanes, signed, row.rem, expr.at)
        }
    }

    //! the two sides of a division the processor does not do in registers
    //! go to slots, an integer spread to every lane of a vector, and
    //! `core` divides the one at `what` by the one at `by` in place. The
    //! answer, of `bits` and `lanes`, is the value of `expr`, or is
    //! stored back by an assignment
    def divide_in_slots(expr : ExprOp2 const?; row : Op2; bits, lanes : int;
                        core : block<(what : Mem; by : Mem) : void>) {
        let width = lanes != 0 ? 128 : bits
        let r = take(expr.right)
        lanes_in(Reg.xmm1, r, lanes != 0)
        release(r)
        let by = alloc_slot()
        put(slot_mem(by), Reg.xmm1, width)
        var home = Loc()
        if (row.what == Do2.assign_divide) {
            home = assign_target(expr, true)
            return if (home.kind != LocKind.mem && !home.homed)
            load(Reg.xmm0, home)
        } else {
            let l = take(expr.left)
            lanes_in(Reg.xmm0, l, lanes != 0)
            release(l)
        }
        let what = alloc_slot()
        put(slot_mem(what), Reg.xmm0, width)
        invoke(core, slot_mem(what), slot_mem(by))
        slots[by] = false
        slots[what] = false
        let answer = Loc(kind = LocKind.mem, mem = slot_mem(what), bits = width, fp = true)
        if (home.kind == LocKind.mem || home.homed) {
            load(Reg.xmm0, answer)
            store_back(home, Reg.xmm0)
            release(home)
            done(expr)
        } else {
            let d = alloc(width, true)
            load(d, answer)
            finish(expr, d, bits, lanes)
        }
    }

    //! strings compare by their text and join into a new string, both in
    //! the runtime; a null string is the empty one. `a += b` joins and
    //! stores the new string back
    def string_op2(expr : ExprOp2 const?; row : Op2) {
        if (row.what != Do2.compare
            && !(row.alu == Alu.add && (row.what == Do2.arith || row.what == Do2.assign))) {
            fail("operator {expr.op} on strings", expr.at)
            return
        }
        var right = take(expr.right)
        var home = Loc()
        var left = Loc()
        if (row.what == Do2.assign) {
            home = take_ref(expr.left)
            home = settled(home)
            load(Reg.rax, direct(home))
            left = into_slot(Reg.rax, 64)
        } else {
            left = take(expr.left)
        }
        var args <- [parked(left), parked(right)]
        if (row.what != Do2.compare) {
            args |> push(Loc(kind = LocKind.reg, reg = CTX, bits = 64))
            args |> push(Loc(kind = LocKind.place, bits = 64, then_id = stamped(expr).id))
        }
        spill_pool()
        for (l, i in args, count()) {
            load(ca(i), l)
            release(l)
        }
        if (row.what == Do2.compare) {
            call_runtime(get_jit_str_cmp(), "jit_str_cmp")
            prog.a |> test(Reg.eax, Reg.eax)
            flags_value(expr, row.cond, false)
            return
        }
        call_runtime(get_jit_str_cat(), "jit_str_cat")
        if (row.what == Do2.assign) {
            prog.a |> mov(direct(home).mem, Reg.rax)
            release(home)
            done(expr)
        } else {
            let d = alloc(64, false)
            prog.a |> mov(d, Reg.rax)
            finish(expr, d, 64)
        }
    }

    def float_op2(expr : ExprOp2 const?; row : Op2) {
        if (row.what == Do2.compare) {
            fcompare(expr, row)
        } elif (row.sse == Sse.movss && row.rem && lanes_of(expr.left._type) == 0) {
            fremainder(expr, row)
        } elif (row.sse == Sse.movss) {
            fail("operator {expr.op} on a float", expr.at)
        } elif (row.stores) {
            fassign(expr, row.sse)
        } else {
            binary(expr, row, true)
        }
    }

    //! `a % b` of floats and of doubles is C's fmod: the remainder with
    //! the sign of `a`, exact. The old floating point stack computes it,
    //! a part at a time until its C2 flag clears; both sides go there
    //! through memory
    def fremainder(expr : ExprOp2 const?; row : Op2) {
        let bits = scalar_bits(expr.right._type)
        divide_in_slots(expr, row, bits, 0) $(what, by) {
            let again = new_label(prog.a)
            prog.a |> fld(sized(by, bits))
            prog.a |> fld(sized(what, bits))
            prog.a |> bind(again)
            prog.a |> fprem()
            prog.a |> fnstsw_ax()
            prog.a |> test(Reg.eax, 1024)
            prog.a |> jcc(Cond.ne, again)
            prog.a |> fstp_st1()
            prog.a |> fstp(sized(what, bits))
        }
    }

    def integer_op2(expr : ExprOp2 const?; row : Op2) {
        if (row.what == Do2.arith || row.what == Do2.multiply) {
            binary(expr, row, false)
        } elif (row.what == Do2.assign) {
            assign(expr, row.alu)
        } elif (row.what == Do2.compare) {
            compare(expr, is_signed(expr.left._type) ? row.cond : row.ucond)
        } elif (row.what == Do2.divide) {
            divide(expr, row.rem)
        } elif (row.what == Do2.logic) {
            logic(expr)
        } elif (row.what == Do2.shift) {
            shift_op(expr, is_signed(expr.left._type) ? row.sshift : row.shift)
        } elif (row.what == Do2.assign_multiply || row.what == Do2.assign_divide
                || row.what == Do2.assign_shift) {
            assign_through(expr, row)
        } else {
            fail("operator {expr.op}", expr.at)
        }
    }

    //! `++` and `--`: as a statement only the memory changes; the prefix
    //! form's value is the variable itself
    def step(expr : ExprOp1 const?; row : Op1) {
        let ref = take_ref(expr.subexpr)
        if (ref.homed) {
            if (statement == key(expr)) {
                prog.a |> alu(row.alu, ref.reg, 1)
                done(expr)
                return
            }
            let d = alloc(ref.bits, false)
            if (!row.post) {
                prog.a |> alu(row.alu, ref.reg, 1)
            }
            prog.a |> mov(gp(ref.bits, index_of(d)), ref.reg)
            if (row.post) {
                prog.a |> alu(row.alu, ref.reg, 1)
            }
            finish(expr, d, ref.bits)
            return
        }
        let l = direct(ref)
        if (l.kind != LocKind.mem) {
            fail("operator {expr.op} on an unsupported target", expr.at)
        } elif (statement == key(expr)) {
            prog.a |> alu(row.alu, sized(l.mem, l.bits), 1)
            release(l)
            done(expr)
        } elif (row.post || ref.kind == LocKind.ind) {
            let d = alloc(l.bits, false)
            if (!row.post) {
                prog.a |> alu(row.alu, sized(l.mem, l.bits), 1)
            }
            load(d, l)
            if (row.post) {
                prog.a |> alu(row.alu, sized(l.mem, l.bits), 1)
            }
            release(l)
            finish(expr, d, l.bits)
        } else {
            prog.a |> alu(row.alu, sized(l.mem, l.bits), 1)
            set_loc(expr, l)
        }
    }

    //! flips the sign bit through a general register, which keeps the
    //! sign of a zero right
    def fnegate(expr : ExprOp1 const?; bits : int) {
        let l = take(expr.subexpr)
        let d = alloc(bits, true)
        let pattern = gp(bits, 0)
        load_gp(pattern, l)
        if (bits == 64) {
            prog.a |> mov(Reg.rcx, 0x8000000000000000ul)
            prog.a |> alu(Alu.xor, pattern, Reg.rcx)
        } else {
            prog.a |> alu(Alu.xor, pattern, int(0x80000000u))
        }
        prog.a |> movd(d, pattern)
        release(l)
        finish(expr, d, bits)
    }

    //! a vector of floats changes sign by flipping the sign bit of every
    //! lane; a vector of integers is taken from zero, or has every bit
    //! flipped by `~`
    def vnegate(expr : ExprOp1 const?; floats : bool) {
        let l = take(expr.subexpr)
        let d = own_reg(l)
        if (floats) {
            spread(Reg.xmm1, every(uint(INT_MIN)))
            prog.a |> sse(Sse.xorps, d, Reg.xmm1)
        } elif (expr.op == "~") {
            invert(d, Reg.xmm1)
        } else {
            prog.a |> sse(Sse.pxor, Reg.xmm1, Reg.xmm1)
            prog.a |> sse(Sse.psubd, Reg.xmm1, d)
            prog.a |> sse(Sse.movaps, d, Reg.xmm1)
        }
        finish(expr, d, l.bits, l.lanes)
    }

    //! `++` and `--` of a float or a double: one is added or taken in
    //! memory. The value of the prefix form is the new number, of the
    //! postfix form the old one
    def fstep(expr : ExprOp1 const?; row : Op1) {
        let ref = take_ref(expr.subexpr)
        let l = ref.homed ? ref : direct(ref)
        if (l.kind != LocKind.mem && !l.homed) {
            fail("operator {expr.op} on an unsupported target", expr.at)
            return
        }
        let one = l.bits == 64 ? double_bits_to_int64(1.0lf) : int64(float_bits_to_int(1.0))
        let op = sized_sse(row.alu == Alu.add ? Sse.addss : Sse.subss, l.bits)
        load(Reg.xmm0, l)
        load(Reg.xmm1, Loc(kind = LocKind.imm, imm = one, bits = l.bits, fp = true))
        var d = Reg.none
        if (statement != key(expr)) {
            d = alloc(l.bits, true)
        }
        if (d != Reg.none && row.post) {
            prog.a |> sse(Sse.movaps, d, Reg.xmm0)
        }
        prog.a |> sse(op, Reg.xmm0, Reg.xmm1)
        store_back(l, Reg.xmm0)
        release(l)
        if (d == Reg.none) {
            done(expr)
            return
        }
        if (!row.post) {
            prog.a |> sse(Sse.movaps, d, Reg.xmm0)
        }
        finish(expr, d, l.bits)
    }

    def override visitExprOp1(expr : ExprOp1 const?) : void {
        return if (!empty(failed))
        let bits = scalar_bits(expr.subexpr._type)
        let row = OP1?[string(expr.op)] ?? Op1()
        if (expr.func != null && !expr.func.flags.builtIn) {
            user_operator(expr, expr.func, array<Expression const?>(expr.subexpr), expr.stackTop)
        } elif (row.what == Do1.negate && half_lanes(expr.subexpr._type) != 0) {
            let v = half_operand(expr.subexpr)
            half_call(expr, v, v, 9, half_lanes(expr.subexpr._type))
            returned(expr, false)
        } elif (is_small(expr.subexpr._type) || is_range64(expr.subexpr._type)
                || wide_small_lanes(expr.subexpr._type)) {
            operator_call(expr, expr.func, array<Expression const?>(expr.subexpr))
        } elif (expr.subexpr._type.isWideVectorType) {
            if (row.what == Do1.negate && isWideValue(expr.subexpr._type)) {
                wide_negate(expr)
            } else {
                operator_call(expr, expr.func, array<Expression const?>(expr.subexpr))
            }
        } elif (bits == 0 || (bits == 8) != (row.what == Do1.invert)) {
            operator_call(expr, expr.func, array<Expression const?>(expr.subexpr))
        } elif (is_fp(expr.subexpr._type)) {
            if (row.what == Do1.negate && lanes_of(expr.subexpr._type) == 0) {
                fnegate(expr, bits)
            } elif (row.what == Do1.negate) {
                vnegate(expr, true)
            } elif (row.what == Do1.step && lanes_of(expr.subexpr._type) == 0) {
                fstep(expr, row)
            } else {
                fail("operator {expr.op} on a float", expr.at)
            }
        } elif (is_int_vector(expr.subexpr._type)) {
            if (row.what == Do1.negate || row.what == Do1.complement) {
                vnegate(expr, false)
            } else {
                fail("operator {expr.op} on a vector of integers", expr.at)
            }
        } elif (row.what == Do1.step) {
            step(expr, row)
        } elif (row.what == Do1.negate || row.what == Do1.complement) {
            let d = own_reg(take(expr.subexpr))
            prog.a |> unary(row.what == Do1.negate ? Unary.neg : Unary.not, d)
            finish(expr, d, bits)
        } elif (row.what == Do1.invert) {
            let d = own_reg(take(expr.subexpr))
            prog.a |> alu(Alu.xor, d, 1)
            finish(expr, d, bits)
        } else {
            fail("operator {expr.op}", expr.at)
        }
    }

    def labels_of(e : Expression const?) : IfLabels => ifs?[key(e)] ?? IfLabels()

    //! consumes the condition `c` and jumps to `target` when it is `when`
    def branch(c : Loc; target : Label; when : bool) {
        if (c.kind == LocKind.flags) {
            let cond = unsafe(reinterpret<Cond>(when ? int(c.cond) : int(c.cond) ^ 1))
            if (!c.unordered) {
                prog.a |> jcc(cond, target)
            } elif (cond == Cond.e) {
                let over = new_label(prog.a)
                prog.a |> jcc(Cond.p, over)
                prog.a |> jcc(Cond.e, target)
                prog.a |> bind(over)
            } else {
                prog.a |> jcc(Cond.p, target)
                prog.a |> jcc(Cond.ne, target)
            }
        } elif (c.kind == LocKind.mem) {
            prog.a |> alu(Alu.cmp, byte_ptr(c.mem), 0)
            prog.a |> jcc(when ? Cond.ne : Cond.e, target)
            release(c)
        } else {
            let r = read_reg(c, 0)
            prog.a |> test(r, r)
            prog.a |> jcc(when ? Cond.ne : Cond.e, target)
            release(c)
        }
        if (c.then_id >= 0) {
            prog.a |> bind(Label(id = c.then_id))
        }
    }

    def override preVisitExprIfThenElse(expr : ExprIfThenElse const?) : void {
        step_at(expr.cond, false)
        let labels = IfLabels(otherwise = new_label(prog.a), done = new_label(prog.a))
        branch_conds |> insert(key(expr.cond), Targets(on_false = labels.otherwise))
        ifs |> insert(key(expr), labels)
    }

    def override preVisitExprIfThenElseIfBlock(expr : ExprIfThenElse const?;
                                               ifBlock : Expression const?) : void {
        return if (!empty(failed))
        branch(take(expr.cond), labels_of(expr).otherwise, false)
        step_at(ifBlock, false)
    }

    def override preVisitExprIfThenElseElseBlock(expr : ExprIfThenElse const?;
                                                 elseBlock : Expression const?) : void {
        return if (!empty(failed))
        var labels = labels_of(expr)
        prog.a |> jmp(labels.done)
        prog.a |> bind(labels.otherwise)
        labels.has_else = true
        ifs |> insert(key(expr), labels)
    }

    def override visitExprIfThenElse(expr : ExprIfThenElse const?) : void {
        return if (!empty(failed))
        let labels = labels_of(expr)
        if (!labels.has_else) {
            prog.a |> bind(labels.otherwise)
        }
        prog.a |> bind(labels.done)
        done(expr)
    }

    //! true for a `?:` between two whole-number constants: neither arm
    //! runs any code, so the answer is picked with no jump
    def picks_constant(expr : ExprOp3 const?) : bool {
        let t = expr._type
        let b = t.baseType
        return (scalar_bits(t) != 0 && !is_fp(t) && !t.flags.ref && b != Type.tString
            && b != Type.tPointer && expr.left.__rtti |> starts_with("ExprConst")
            && expr.right.__rtti |> starts_with("ExprConst"))
    }

    def override preVisitExprOp3(expr : ExprOp3 const?) : void {
        return if (picks_constant(expr))
        let labels = IfLabels(otherwise = new_label(prog.a), done = new_label(prog.a))
        let leaves = returned_forks |> key_exists(key(expr))
        if (leaves) {
            //! an arm that is a `?:` itself returns from its own arms
            returned_fork_arm(expr.left)
            returned_fork_arm(expr.right)
        }
        if (leaves && reads_plainly(expr.left)) {
            //! a true condition leaves for the code that returns the first arm,
            //! from wherever inside the condition it turns true
            let stub = new_label(prog.a)
            fork_stubs |> insert(key(expr), stub)
            branch_conds |> insert(key(expr.subexpr),
                                   Targets(on_false = labels.otherwise, on_true = stub,
                has_true = true))
        } else {
            branch_conds |> insert(key(expr.subexpr), Targets(on_false = labels.otherwise))
        }
        ifs |> insert(key(expr), labels)
    }

    def returned_fork_arm(arm : Expression const?) {
        if (arm is ExprOp3 && !picks_constant(arm as ExprOp3)) {
            returned_forks |> insert(key(arm))
        }
    }

    //! the value of one arm of a returned `?:` goes to the caller, unless
    //! the arm is a returned `?:` that did so itself
    def return_arm(arm : Expression const?) {
        return if (returned_forks |> key_exists(key(arm)))
        let value = take(arm)
        result_from(value)
        release(value)
        leave_function()
    }

    //! a fork inside an expression: only one arm runs, so no value may
    //! sit in a register across it
    def override preVisitExprOp3Left(expr : ExprOp3 const?; left : Expression const?) : void {
        return if (!empty(failed) || picks_constant(expr))
        spill_pool()
        if (fork_stubs |> key_exists(key(expr))) {
            //! the first arm is a plain value that compiles to no code here
            branch(take(expr.subexpr), fork_stubs?[key(expr)] ?? Label(), true)
            return
        }
        branch(take(expr.subexpr), labels_of(expr).otherwise, false)
    }

    def override preVisitExprOp3Right(expr : ExprOp3 const?; right : Expression const?) : void {
        return if (!empty(failed) || picks_constant(expr))
        var labels = labels_of(expr)
        if (returned_forks |> key_exists(key(expr))) {
            if (fork_stubs |> key_exists(key(expr))) {
                let plain = take_operand(expr.left)
                return_stubs |> push(ReturnStub(target = fork_stubs?[key(expr)] ?? Label(),
                                                value = plain))
                prog.forked_returns ++
                release(plain)
            } else {
                return_arm(expr.left)
            }
            prog.a |> bind(labels.otherwise)
            return
        }
        if (scalar_bits(expr._type) == 0 || expr._type.flags.ref) {
            //! a value that lives in memory, or a reference: the answer is the
            //! address of whichever arm ran, kept in a slot
            labels.slot = arm_address(expr.left, -1)
            prog.a |> jmp(labels.done)
            prog.a |> bind(labels.otherwise)
            ifs |> insert(key(expr), labels)
            return
        }
        let d = own_reg(take(expr.left))
        let t = expr._type
        labels.slot = hold_arm(d, value_width(wide(scalar_bits(t)), lanes_of(t)))
        if (labels.slot < 0) {
            labels.reg = d
        }
        prog.a |> jmp(labels.done)
        prog.a |> bind(labels.otherwise)
        ifs |> insert(key(expr), labels)
    }

    def override visitExprOp3(expr : ExprOp3 const?) : void {
        return if (!empty(failed))
        if (picks_constant(expr)) {
            //! the condition is 0 or 1 in a register: the second constant is
            //! the answer, and the first replaces it when the condition holds
            let second = take(expr.right)
            let first = take(expr.left)
            let c = take(expr.subexpr)
            let width = wide(scalar_bits(expr._type))
            let d = alloc(width, false)
            let held = read_reg(c, 1)
            load(gp(width, index_of(d)), second)
            load(gp(width, 0), first)
            prog.a |> test(held, held)
            prog.a |> cmov(Cond.ne, gp(width, index_of(d)), gp(width, 0))
            release(c)
            finish(expr, d, scalar_bits(expr._type))
            return
        }
        if (returned_forks |> key_exists(key(expr))) {
            return_arm(expr.right)
            return
        }
        if (scalar_bits(expr._type) == 0 || expr._type.flags.ref) {
            let labels = labels_of(expr)
            let t = expr._type
            arm_address(expr.right, labels.slot)
            prog.a |> bind(labels.done)
            set_loc(expr,
                    typed(Loc(kind = LocKind.ind, mem = slot_mem(labels.slot), slot = labels.slot),
                          t))
            return
        }
        merge(expr, expr.right)
    }

    //! the address of the in-memory value of one arm of a fork, into the
    //! slot `into`, or a fresh one for -1
    def arm_address(arm : Expression const?; into : int) : int {
        let l = place_ref(arm, "a value of {describe(arm._type)} with no place in memory", arm.at)
        return max(into, 0) if (!is_place(l))
        address(Reg.rax, l)
        release(l)
        let s = into >= 0 ? into : alloc_slot()
        prog.a |> mov(slot_mem(s), Reg.rax)
        return s
    }

    //! the end of a fork inside an expression: the value of its second
    //! arm joins the first arm's, in the register or the slot the first
    //! arm left its value in
    def merge(expr, second : Expression const?) {
        let labels = labels_of(expr)
        let r = unmoved(take(second))
        if (labels.slot >= 0) {
            put(slot_mem(labels.slot), read_reg(r, 0), value_width(wide(r.bits), r.lanes))
            set_loc(expr,
                    Loc(kind = LocKind.mem, mem = slot_mem(labels.slot),
                        bits = value_width(r.bits, r.lanes), fp = r.fp, lanes = r.lanes,
                slot = labels.slot))
        } else {
            load(labels.reg, r)
            set_loc(expr,
                    Loc(kind = LocKind.reg, reg = labels.reg, bits = r.bits, fp = r.fp,
                        lanes = r.lanes))
        }
        release(r)
        prog.a |> bind(labels.done)
    }

    def override preVisitExprForSource(expr : ExprFor const?; source : Expression const?;
                                       last : bool) : void {
        loop_bodies |> insert(key(expr.body), true)
        //! any other call is a range value
        if (range_ends_direct(source)) {
            range_calls |> insert(key(source))
        }
    }

    //! a `for` runs its sources side by side and ends with the shortest.
    //! Each source keeps its counter in its loop variable's memory and
    //! its limit, evaluated once, in a slot; the test sits at the bottom
    //! of the loop
    def override visitExprForSource(expr : ExprFor const?; source : Expression const?;
                                    last : bool) : void {
        return if (!empty(failed))
        if (!(loops |> key_exists(key(expr)))) {
            loops |> insert(key(expr),
                            Loop(top = new_label(prog.a), test = new_label(prog.a),
                                 next = new_label(prog.a),
                done = new_label(prog.a), first = length(loop_sources)))
        }
        var loop = loop_of(key(expr))
        let variable = expr.iteratorVariables[loop.count]
        if (source._type.isArray || source._type.baseType == Type.tArray) {
            array_source(expr, source, variable)
        } elif (source._type.baseType == Type.tIterator || source._type.baseType == Type.tString
                || iterable_handle(source._type)) {
            stepped_source(expr, source, variable)
            loop.ordered = true
        } else {
            range_source(expr, source, variable)
        }
        return if (!empty(failed))
        loop.count ++
        loops |> insert(key(expr), loop)
        if (last) {
            //! a loop variable gets its first value only now: evaluating a later
            //! source may have used the variable's memory for something of its
            //! own
            let first = loop_sources[loop.first]
            loop.counts_down = (COUNT_DOWN_LOOPS && loop.count == 1 && !loop.ordered
                && first.only_counts && first.reg != Reg.none)
            loops |> insert(key(expr), loop)
            if (loop.counts_down) {
                rounds_left(first, loop.done)
                release(first.start)
            }
            for (i in range(loop.count)) {
                let src = loop_sources[loop.first + i]
                continue if (src.start.kind == LocKind.none || loop.counts_down)
                if (src.reg != Reg.none) {
                    load(src.reg, src.start)
                } else {
                    store(src.counter, src.start, src.bits)
                }
                release(src.start)
            }
            if (loop.ordered) {
                spill_pool()
                enter_sources(loop)
            } elif (!loop.counts_down) {
                prog.a |> jmp(loop.test)
            }
            align_target(loop_align(expr.annotations))
            prog.a |> bind(loop.top)
            loop_stack |> push(key(expr))
        }
    }

    //! true for a type the runtime binds that hands out a function to
    //! iterate it
    def iterable_handle(t : TypeDeclPtr) : bool =>
        (t.isHandle && !t.isArray
            && get_jit_each(unsafe(reinterpret<TypeAnnotation?>(t.annotation))) != null)

    //! a loop over a type the runtime binds: the type's own function
    //! makes an iterator of the value, in bytes of the frame, and the
    //! loop goes on as over any iterator. Its address is left in rax
    def handled_iterator(source : Expression const?; at : Label) {
        let home = place_ref(source,
                             "for over a value of {describe(source._type)} with no place in memory",
            source.at)
        return if (!is_place(home))
        let iterated = frame_bytes(16)
        address(Reg.rax, home)
        release(home)
        let held = into_slot(Reg.rax, 64)
        spill_pool()
        arg_lea(0, iterated)
        arg_mem(1, held.mem)
        arg_reg(2, CTX)
        arg_label(3, at)
        release(held)
        call_runtime(get_jit_each(unsafe(reinterpret<TypeAnnotation?>(source._type.annotation))),
                     "each of {describe(source._type)}")
        prog.a |> lea(Reg.rax, iterated)
    }

    //! an iterator or a string as a source: its address, or the address
    //! of its first character, waits in a slot until every source of the
    //! loop is known
    def stepped_source(expr : ExprFor const?; source : Expression const?;
                       variable : Variable const?) {
        var src = LoopSource(counter = local_mem(variable.stackTop), held = alloc_slot(),
                             at = place(expr.at))
        if (source._type.baseType == Type.tString) {
            src.kind = SourceKind.text
            let s = take(source)
            load(Reg.rax, s)
            release(s)
        } elif (source._type.isHandle) {
            src.kind = SourceKind.sequence
            handled_iterator(source, src.at)
            return if (!empty(failed))
        } else {
            src.kind = SourceKind.sequence
            let home = place_ref(source, "for over an iterator with no place in memory", expr.at)
            return if (!is_place(home))
            address(Reg.rax, home)
            release(home)
        }
        prog.a |> mov(slot_mem(src.held), Reg.rax)
        loop_sources |> push(src)
    }

    //! the runtime's first, next or close of the iterator a source holds;
    //! first and next leave their answer in eax
    def sequence_call(src : LoopSource; target : void?; name : string; closing : bool) {
        arg_mem(0, slot_mem(src.held))
        arg_lea(1, src.counter)
        arg_reg(2, CTX)
        if (!closing) {
            arg_label(3, src.at)
        }
        call_runtime(target, name)
        if (!closing) {
            prog.a |> movzx(Reg.eax, Reg.al)
            prog.a |> test(Reg.eax, Reg.eax)
        }
    }

    //! the current character of a string source into its loop variable; a
    //! zero ends the loop
    def next_character(src : LoopSource; done : Label) {
        prog.a |> movzx(Reg.ecx, byte_ptr(mem(Reg.rax)))
        prog.a |> test(Reg.ecx, Reg.ecx)
        prog.a |> jcc(Cond.e, done)
        prog.a |> mov(dword_ptr(src.counter), Reg.ecx)
    }

    //! every source of an ordered loop is entered, in order. An iterator
    //! is opened even when a source ahead of it had nothing to give, as
    //! the interpreter opens it: the loop closes every iterator on the
    //! way out, and closing one that was never opened unlocks what it
    //! never locked
    def enter_sources(loop : Loop) {
        var froms : array<int>
        var targets : array<Label>
        for (i in range(loop.count)) {
            var later = false
            for (j in range(i + 1, loop.count)) {
                later ||= loop_sources[loop.first + j].kind == SourceKind.sequence
            }
            var target = loop.done
            if (later) {
                target = new_label(prog.a)
                froms |> push(i + 1)
                targets |> push(target)
            }
            enter_source(loop_sources[loop.first + i], target)
        }
        return if (empty(froms))
        let over = new_label(prog.a)
        prog.a |> jmp(over)
        for (from, target in froms, targets) {
            prog.a |> bind(target)
            for (j in range(from, loop.count)) {
                let src = loop_sources[loop.first + j]
                continue if (src.kind != SourceKind.sequence)
                let skip = new_label(prog.a)
                prog.a |> mov(Reg.rax, slot_mem(src.held))
                prog.a |> alu(Alu.cmp, qword_ptr(mem(Reg.rax)), 0)
                prog.a |> jcc(Cond.e, skip)
                sequence_call(src, get_jit_iterator_first(), "jit_iterator_first", false)
                prog.a |> bind(skip)
            }
            prog.a |> jmp(loop.done)
        }
        prog.a |> bind(over)
    }

    //! what a source does before the first round of an ordered loop: a
    //! counter is tested, an iterator that is not null is opened, a
    //! string that is not null gives its first character
    def enter_source(src : LoopSource; done : Label) {
        if (src.kind == SourceKind.counter) {
            prog.a |> jcc(counter_test(src), done)
        } elif (src.kind == SourceKind.sequence) {
            prog.a |> mov(Reg.rax, slot_mem(src.held))
            prog.a |> alu(Alu.cmp, qword_ptr(mem(Reg.rax)), 0)
            prog.a |> jcc(Cond.e, done)
            sequence_call(src, get_jit_iterator_first(), "jit_iterator_first", false)
            prog.a |> jcc(Cond.e, done)
        } else {
            prog.a |> mov(Reg.rax, slot_mem(src.held))
            prog.a |> test(Reg.rax, Reg.rax)
            prog.a |> jcc(Cond.e, done)
            next_character(src, done)
        }
    }

    //! what a source does between two rounds of an ordered loop
    def step_source(src : LoopSource; done : Label) {
        if (src.kind == SourceKind.counter) {
            counter_step(src)
            prog.a |> jcc(counter_test(src), done)
        } elif (src.kind == SourceKind.sequence) {
            sequence_call(src, get_jit_iterator_next(), "jit_iterator_next", false)
            prog.a |> jcc(Cond.e, done)
        } else {
            prog.a |> mov(Reg.rax, slot_mem(src.held))
            prog.a |> alu(Alu.add, Reg.rax, 1)
            prog.a |> mov(slot_mem(src.held), Reg.rax)
            next_character(src, done)
        }
    }

    //! a `range` source counts in its loop variable from the range's
    //! start up to its end
    def range_source(expr : ExprFor const?; source : Expression const?;
                     variable : Variable const?) {
        let kind = source._type.baseType
        let bits = kind == Type.tRange64 || kind == Type.tURange64 ? 64 : 32
        var from = Loc(kind = LocKind.imm, bits = bits)
        var limit = Loc(kind = LocKind.imm, bits = bits)
        if (source is ExprConstRange) {
            let r = (source as ExprConstRange).value
            from.imm = int64(r.x)
            limit.imm = int64(r.y)
        } elif (source is ExprConstURange) {
            let r = (source as ExprConstURange).value
            from.imm = int64(int(r.x))
            limit.imm = int64(int(r.y))
        } elif (source is ExprConstRange64) {
            let r = (source as ExprConstRange64).value
            from.imm = r.x
            limit.imm = r.y
        } elif (source is ExprConstURange64) {
            let r = (source as ExprConstURange64).value
            from.imm = int64(r.x)
            limit.imm = int64(r.y)
        } elif (range_calls |> key_exists(key(source))) {
            let c = source as ExprCall
            if (length(c.arguments) == 2) {
                from = take(c.arguments[0])
                limit = take(c.arguments[1])
            } else {
                limit = take(c.arguments[0])
            }
        } else {
            //! a range that is a value: its two ends are read once, before the
            //! loop
            let v = take(source)
            if (v.bits == 0) {
                fail("for over {describe(source._type)}", expr.at)
                return
            }
            let s = alloc_slot()
            load(Reg.xmm0, v)
            release(v)
            prog.a |> sse_store(Sse.movups, slot_mem(s), Reg.xmm0)
            from = Loc(kind = LocKind.mem, mem = slot_mem(s), bits = bits)
            limit = Loc(kind = LocKind.mem, mem = shifted(slot_mem(s), bits / 8), bits = bits,
                        slot = s)
        }
        var src = LoopSource(counter = local_mem(variable.stackTop), bits = bits,
                             is_unsigned = kind == Type.tURange || kind == Type.tURange64)
        src.start = held_aside(from, bits)
        src.limit = held_aside(limit, bits)
        let home = reg_homes?[intptr(variable)] ?? Home()
        src.reg = give_home(variable)
        src.call_free = home.call_free
        src.only_counts = home.only_counts
        loop_sources |> push(src)
    }

    //! a fixed or a dynamic array as a source: the loop variable is a
    //! reference, so its memory holds the address of the current element,
    //! which steps by the element size until it reaches the end. A
    //! dynamic array is locked for the length of the loop, as the
    //! interpreter locks it, and its data and size are read once
    def array_source(expr : ExprFor const?; source : Expression const?;
                     variable : Variable const?) {
        let t = source._type
        let base = take_ref(source)
        if (!variable._type.flags.ref || !is_place(base)) {
            fail("for over {describe(t)}", expr.at)
            return
        }
        var src = LoopSource(counter = local_mem(variable.stackTop), bits = 64, is_unsigned = true)
        let home = reg_homes?[intptr(variable)] ?? Home()
        src.reg = give_home(variable)
        src.call_free = home.call_free
        address(Reg.rax, base)
        release(base)
        let first = alloc_slot()
        src.start = Loc(kind = LocKind.mem, mem = slot_mem(first), bits = 64, slot = first)
        if (t.isArray) {
            src.step = t.stride
            prog.a |> mov(slot_mem(first), Reg.rax)
            prog.a |> alu(Alu.add, Reg.rax, t.sizeOf)
        } else {
            src.step = t.firstType.sizeOf
            src.unlock = alloc_slot()
            src.unlock_failed = check("", expr.at, 2)
            prog.a |> mov(slot_mem(src.unlock), Reg.rax)
            array_lock(src.unlock, false, check("", expr.at, 1))
            prog.a |> mov(Reg.rax, slot_mem(src.unlock))
            prog.a |> mov(Reg.rcx, mem(Reg.rax, ARRAY_DATA))
            prog.a |> mov(slot_mem(first), Reg.rcx)
            prog.a |> mov(Reg.rax, mem(Reg.rax, ARRAY_SIZE))
            times(Reg.rax, src.step)
            prog.a |> alu(Alu.add, Reg.rax, Reg.rcx)
        }
        let s = alloc_slot()
        prog.a |> mov(slot_mem(s), Reg.rax)
        src.limit = Loc(kind = LocKind.mem, mem = slot_mem(s), bits = 64, slot = s)
        loop_sources |> push(src)
    }

    //! what a source owes on the way out of its loop: a dynamic array is
    //! unlocked, an iterator closed
    def leave_source(src : LoopSource) {
        if (src.unlock >= 0) {
            array_lock(src.unlock, true, src.unlock_failed)
        }
        if (src.kind == SourceKind.sequence) {
            sequence_call(src, get_jit_iterator_close(), "jit_iterator_close", true)
        }
    }

    def loop_of(k : uint64) : Loop => loops?[k] ?? Loop()

    //! the bottom of a `for`: every counter steps, and the loop goes
    //! round while every source has an element left
    def override visitExprFor(expr : ExprFor const?) : void {
        return if (!empty(failed))
        let loop = loop_of(key(expr))
        prog.a |> bind(loop.next)
        if (loop.counts_down) {
            prog.a |> unary(Unary.dec, gp(64, index_of(loop_sources[loop.first].reg)))
            prog.a |> jcc(Cond.ne, loop.top)
            prog.a |> bind(loop.test)
        } elif (loop.ordered) {
            spill_pool()
            for (i in range(loop.count)) {
                step_source(loop_sources[loop.first + i], loop.done)
            }
            prog.a |> jmp(loop.top)
        } else {
            for (i in range(loop.count)) {
                counter_step(loop_sources[loop.first + i])
            }
            prog.a |> bind(loop.test)
            for (i in range(loop.count)) {
                let src = loop_sources[loop.first + i]
                let ended = counter_test(src)
                if (i + 1 == loop.count) {
                    prog.a |> jcc(src.is_unsigned ? Cond.b : Cond.l, loop.top)
                } else {
                    prog.a |> jcc(ended, loop.done)
                }
            }
        }
        prog.a |> bind(loop.done)
        for (i in range(loop.count)) {
            let src = loop_sources[loop.first + loop.count - 1 - i]
            //! the loop variable is gone: a call from here on is no call the
            //! plan missed
            call_free_live -= src.call_free ? 1 : 0
            release(src.limit)
            leave_source(src)
            if (src.unlock >= 0) {
                slots[src.unlock] = false
            }
            if (src.held >= 0) {
                slots[src.held] = false
            }
        }
        loop_sources |> resize(loop.first)
        loop_stack |> pop()
        done(expr)
    }

    def override preVisitExprWhile(expr : ExprWhile const?) : void {
        let loop = Loop(top = new_label(prog.a), test = new_label(prog.a), next = new_label(prog.a),
                        done = new_label(prog.a))
        align_target(loop_align(expr.annotations))
        prog.a |> bind(loop.next)
        branch_conds |> insert(key(expr.cond), Targets(on_false = loop.done))
        loops |> insert(key(expr), loop)
        loop_stack |> push(key(expr))
        loop_bodies |> insert(key(expr.body), true)
    }

    def override preVisitExprWhileBody(expr : ExprWhile const?; right : Expression const?) : void {
        return if (!empty(failed))
        branch(take(expr.cond), loop_of(key(expr)).done, false)
    }

    def override visitExprWhile(expr : ExprWhile const?) : void {
        return if (!empty(failed))
        let loop = loop_of(key(expr))
        prog.a |> jmp(loop.next)
        prog.a |> bind(loop.done)
        loop_stack |> pop()
        done(expr)
    }

    def override visitExprBreak(expr : ExprBreak const?) : void {
        return if (!empty(failed))
        leave_loop(2, expr.at)
        done(expr)
    }

    def override visitExprContinue(expr : ExprContinue const?) : void {
        return if (!empty(failed))
        leave_loop(3, expr.at)
        done(expr)
    }

    //! a return from inside loops over dynamic arrays unlocks each of
    //! them on the way out. The unlock is a call, so a result waiting in
    //! a register moves to a slot first
    def unlock_loops(var result : Loc&) {
        var locked : array<LoopSource>
        //! the loops around an open inner finally section are left after that
        //! section ran
        let inside = empty(final_stack) ? 0 : final_stack[length(final_stack) - 1].loop_depth
        for (at in range(inside, length(loop_stack))) {
            let loop = loop_of(loop_stack[at])
            for (i in range(loop.count)) {
                let src = loop_sources[loop.first + i]
                if (src.unlock >= 0 || src.kind == SourceKind.sequence) {
                    locked |> push(src)
                }
            }
        }
        return if (empty(locked))
        result = parked(result)
        spill_pool()
        for (i in range(length(locked))) {
            leave_source(locked[length(locked) - 1 - i])
        }
    }

    //! true for a value that compiles to no code where it is read: a
    //! constant, or a local variable or a parameter of the function
    def reads_plainly(e : Expression const?) : bool {
        let t = e._type
        return false if (scalar_bits(t) == 0 || t.flags.ref || t.baseType == Type.tString)
        return true if (e.__rtti |> starts_with("ExprConst"))
        return false if (!(e is ExprVar))
        let v = e as ExprVar
        return (v.varFlags.local || v.varFlags.argument) && !v.varFlags._block
    }

    //! true for `return c ? x : y` out of the function's own body with
    //! nothing to undo on the way out: each arm returns its own value,
    //! and a plain x is returned by code of its own after the function,
    //! so the branch on c is the one jump that return takes. A finally
    //! section, the function's own included, is something to undo
    def returns_fork(expr : ExprReturn const?) : bool {
        return false if (!(expr.subexpr is ExprOp3) || this_block != 0ul || by_value
                         || !empty(spliced) || !empty(final_stack) || !empty(loop_stack)
                         || top_final || expr.returnFlags.returnReference)
        let fork = expr.subexpr as ExprOp3
        let t = fork._type
        return scalar_bits(t) != 0 && !t.flags.ref && !is_small3(t) && !picks_constant(fork)
    }

    //! a result returned by value is built at the address the caller
    //! passed. A literal or a call the compiler marked for it was told
    //! that address before it ran; anything else is copied there now, and
    //! a moved source is left zeroed
    def override preVisitExprReturn(expr : ExprReturn const?) : void {
        return if (!empty(failed) || expr.subexpr == null)
        if (returns_fork(expr)) {
            returned_forks |> insert(key(expr.subexpr))
        }
        let in_block = (this_block != 0ul
            && !(arms |> key_exists(this_block) && expr.returnFunc != null))
        return if (in_block ? block_result < 0 : !by_value)
        if (expr.returnFlags.returnCallCMRES || expr.returnFlags.returnCMRES
            || expr.returnFlags.takeOverRightStack || isWideValue(expr.subexpr._type)) {
            making |> insert(key(expr.subexpr),
                             Loc(kind = LocKind.ind,
                                 mem = in_block ? slot_mem(block_result) : result_home))
        }
    }

    //! a result that lives in memory goes to `home`, the address the
    //! caller passed. That address is also what the function or the block
    //! returns: an interpreted caller reads the result from it
    def return_in_memory(expr : ExprReturn const?; home : Loc; whence : string) {
        var src = place_ref(expr.subexpr, "return of an unsupported value of " +
            "{describe(expr.subexpr._type)}{whence}", expr.at)
        return if (!is_place(src))
        place_copy(home, src, expr.subexpr._type, expr.returnFlags.moveSemantics)
        release(src)
        unlock_loops(src)
        prog.a |> mov(Reg.rax, home.mem)
        prog.a |> movd(Reg.xmm0, Reg.rax)
        leave_function()
        done(expr)
    }

    //! `a <- b`: the value moves, and its source is left zeroed
    def override visitExprMove(expr : ExprMove const?) : void {
        return if (!empty(failed))
        let bits = scalar_bits(expr.left._type)
        let src = take_ref(expr.right)
        let dst = take_ref(expr.left)
        if (dst.homed && is_place(src)) {
            let from = direct(src)
            load(dst.reg, from)
            if (bits > 64) {
                zero_bytes(from, expr.left._type.sizeOf)
            } else {
                prog.a |> mov(sized(from.mem, bits), 0)
            }
        } elif (dst.homed) {
            load(dst.reg, src)
        } elif (!is_place(dst)) {
            fail("move to an unsupported place", expr.at)
        } elif ((bits == 0 || bits > 64) && is_place(src)) {
            //! bytes in memory, a vector of three or four lanes too, move, and
            //! the place they left is zeroed
            place_copy(dst, src, expr.left._type, expr.left._type.baseType != Type.tBlock)
        } elif (bits == 0) {
            fail("move of an unsupported value", expr.at)
        } elif (is_place(src)) {
            let from = direct(src)
            load_gp(gp(wide(bits), 0), from)
            prog.a |> mov(sized(from.mem, bits), 0)
            prog.a |> mov(direct(dst).mem, gp(bits, 0))
        } else {
            store(direct(dst).mem, src, bits)
        }
        release(src)
        release(dst)
        done(expr)
    }

    //! a return in a block a macro spliced in leaves that block, with
    //! nothing to hand back
    def return_from_spliced(expr : ExprReturn const?) {
        if (expr.subexpr != null
            || spliced_finals[length(spliced_finals) - 1] != length(final_stack)) {
            fail("return of a value, or through a finally section, in a block a macro spliced in",
                 expr.at)
            return
        }
        prog.a |> jmp(spliced[length(spliced) - 1])
        done(expr)
    }
    //! a value returned out of a place, `return <- x` above all: it is
    //! read now, and a moved one leaves its place empty
    def read_out_of_place(expr : ExprReturn const?) : Loc {
        var l = Loc()
        let t = expr.subexpr._type
        let from = take_ref(expr.subexpr)
        if (is_place(from)) {
            let m = direct(from)
            let r = is_fp(t) ? Reg.xmm0 : gp(wide(scalar_bits(t)), 0)
            load(r, m)
            l = into_slot(r, scalar_bits(t), lanes_of(t))
            if (expr.returnFlags.moveSemantics) {
                zero_bytes(from, t.sizeOf)
            }
            release(from)
        } else {
            l = from
        }
        return l
    }

    def override visitExprReturn(expr : ExprReturn const?) : void {
        return if (!empty(failed))
        if (!empty(spliced)) {
            return_from_spliced(expr)
            return
        }
        //! a return of the function from an arm of a try: the arm asks for
        //! it and ends, the value kept where the code after the try finds it
        let from_arm = arms |> key_exists(this_block)
        let exit = arm_exits?[this_block] ?? ArmExit()
        if (from_arm && (expr.returnFunc == null || exit.flag.base == Reg.none)) {
            fail("return from inside try or recover", expr.at)
            return
        }
        if (from_arm) {
            prog.a |> mov(sized(exit.flag, 32), 1)
        }
        if (expr.subexpr != null && this_block != 0ul && block_result >= 0) {
            return_in_memory(expr, Loc(kind = LocKind.ind, mem = slot_mem(block_result)),
                             " from a block")
            return
        }
        var l = Loc()
        if (expr.subexpr != null && by_value && (this_block == 0ul || from_arm)) {
            return_in_memory(expr, Loc(kind = LocKind.ind, mem = result_home), "")
            return
        }
        if (expr.subexpr != null && returned_forks |> key_exists(key(expr.subexpr))) {
            //! each arm of the `?:` put its value where the caller reads it,
            //! and left
            done(expr)
            return
        }
        if (expr.subexpr != null && expr.returnFlags.returnReference) {
            //! a reference is returned as the address of what it names
            let named = place_ref(expr.subexpr,
                                  "return of a reference to a value with no place in memory",
                expr.at)
            return if (!is_place(named))
            let p = alloc(64, false)
            address(p, named)
            release(named)
            l = Loc(kind = LocKind.reg, reg = p, bits = 64)
        } elif (expr.subexpr != null && is_small3(expr.subexpr._type)) {
            let from = take_ref(expr.subexpr)
            var kept = from
            kept.slot = -1
            l = small3_vector(kept, expr.subexpr._type.sizeOf)
            if (expr.returnFlags.moveSemantics) {
                zero_bytes(from, expr.subexpr._type.sizeOf)
            }
            release(from)
        } elif (expr.subexpr != null && expr.subexpr._type.flags.ref
                && scalar_bits(expr.subexpr._type) != 0) {
            l = read_out_of_place(expr)
        } elif (expr.subexpr != null) {
            l = take(expr.subexpr)
            if (value_bits(expr.subexpr._type) == 0) {
                fail("return of an unsupported type {describe(expr.subexpr._type)}", expr.at)
                return
            }
        }
        unlock_loops(l)
        if (expr.subexpr != null) {
            result_from(l)
            release(l)
            if (from_arm) {
                prog.a |> sse_store(Sse.movups, exit.value, Reg.xmm0)
            }
        }
        leave_function()
        done(expr)
    }

    //! a call whose fresh string dies in the call that consumes it is
    //! wrapped by the compiler in `_temp_string_buffered`. Storing 1 into
    //! the context's flag right before the wrapped call lets the callee
    //! write into the context's buffer instead of the string heap; the
    //! two-byte store also marks the buffer free
    def override preVisitExprCall(expr : ExprCall const?) : void {
        return if (expr.func == null)
        if (!expr.func.flags.builtIn) {
            //! each argument of a call made at a native entry is asked for in
            //! the register that entry takes it in, when that is a pool
            //! register: a value made there needs no move
            return if (native_arguments(*prog, expr.func) < 0)
            for (arg, index in expr.arguments, count()) {
                let into = native_place(expr.func, index)
                if (into != Reg.none && POOL |> has_value(index_of(into))) {
                    asked_in |> insert(key(arg), into)
                }
            }
            return
        }
        let keep_busy = expr.func.name == "_temp_string_buffered_keep"
        if (keep_busy || expr.func.name == "_temp_string_buffered") {
            temp_sites |> insert(key(expr.arguments[0]), keep_busy)
        }
    }

    //! a builtin with a C address, called the System V way: floats in
    //! xmm0 and up, the rest in the six integer registers, the result in
    //! rax or xmm0. An argument in a register moves to a slot first,
    //! because loading the argument registers overwrites the pool
    def c_call(expr : ExprCall const?) {
        if (expr.func.flags.interopFn) {
            interop_call(expr)
            return
        }
        return if (!builtin_target(expr.func, expr.at))
        let built = c_built(expr)
        return if (!empty(failed))
        c_call_into(expr, expr.func, expr.arguments, built)
    }

    //! true when the builtin `func` has a C address or is a late extern;
    //! false with the function failed
    def builtin_target(func : Function const?; at : LineInfo) : bool {
        let target = get_builtin_function_address(unsafe(reinterpret<Function?>(func)))
        return true if (target != null || is_dasbind_extern(func))
        fail("call of builtin {func.name}", at)
        return false
    }

    //! the call of the builtin `func` with `arguments`, its result built
    //! at `built` when that names a place, else returned for `expr`
    def c_call_into(expr : Expression const?; func : Function const?;
                    arguments : dasvector`ptr`Expression const; built : Loc) {
        let target = get_builtin_function_address(unsafe(reinterpret<Function?>(func)))
        let late = target == null
        var args : array<Loc>
        var signs, lent : array<int>
        if (built.kind != LocKind.none) {
            let s = alloc_slot()
            address(Reg.rax, built)
            prog.a |> mov(slot_mem(s), Reg.rax)
            args |> push(Loc(kind = LocKind.mem, mem = slot_mem(s), bits = 64, slot = s))
            signs |> push(0)
        }
        var position = 0
        for (arg in arguments) {
            let any = (position < length(func.arguments)
                && func.arguments[position]._type.baseType == Type.anyArgument)
            position ++
            return if (!c_operand(arg, any, args, signs, lent))
        }
        if (func.moreFlags.jitContextAndLineInfo) {
            c_context(args, signs, stamped(expr))
        }
        arm_temp_string(expr)
        return if (!c_invoke(args, signs, lent, target, string(func.name), expr.at,
                             late ? func : null))
        if (built.kind == LocKind.none) {
            returned(expr, false)
            return
        }
        set_loc(expr, built)
    }

    //! the context and the place of the call, after the arguments of a
    //! builtin that takes them
    def c_context(var args : array<Loc>; var signs : array<int>; at : Label) {
        args |> push(Loc(kind = LocKind.reg, reg = CTX, bits = 64))
        args |> push(Loc(kind = LocKind.place, bits = 64, then_id = at.id))
        signs |> push(0)
        signs |> push(0)
    }

    //! the call of the C function `target`, its arguments loaded where
    //! the host's convention wants them; the copies lent to it are given
    //! back first. False when the arguments could not be loaded. A
    //! `late` extern is called through its slot instead of `target`
    def c_invoke(args : array<Loc>; signs, lent : array<int>; target : void?; name : string;
                 at : LineInfo; late : Function const? = null) : bool {
        spill_pool()
        let slot = late != null ? resolve_late(late, at) : -1
        return false if (!c_arguments(args, signs, name, at))
        for (s in lent) {
            slots[s] = false
        }
        if (slot < 0) {
            call_runtime(target, name)
            return true
        }
        about_to_call(name)
        load_slot(Reg.rax, slot)
        prog.a |> call(Reg.rax)
        return true
    }

    //! the slot of the late extern `func`, filled ahead of its call: the
    //! call that finds it empty has the runtime look the function up,
    //! loading its library, and panic at `at` when it is not there. Every
    //! argument is in memory by now, so the lookup call clobbers none
    def resolve_late(func : Function const?; at : LineInfo) : int {
        let slot = extern_slot(*prog, func)
        let resolved = new_label(prog.a)
        load_slot(Reg.rax, slot)
        prog.a |> test(Reg.rax, Reg.rax)
        prog.a |> jcc(Cond.ne, resolved)
        arg_label(0, text_of(*prog, get_mangled_name(unsafe(reinterpret<Function?>(func)))))
        let d = arg_target(1)
        prog.a |> lea(d, prog.slot_block)
        prog.a |> mov(d, mem(d))
        prog.a |> lea(d, mem(d, 8 * slot))
        arg_settle(1)
        arg_reg(2, CTX)
        arg_label(3, place(at))
        call_runtime(get_jit_bind_late_extern(), "jit_bind_late_extern")
        prog.a |> bind(resolved)
        return slot
    }

    //! the address the slot `slot` of the late externs holds
    def load_slot(r : Reg; slot : int) {
        prog.a |> lea(r, prog.slot_block)
        prog.a |> mov(r, mem(r))
        prog.a |> mov(r, mem(r, 8 * slot))
    }

    //! Windows passes a vector by the address of a copy the caller keeps:
    //! the copy is made, noted in `lent` to be given back after the call,
    //! and its address is the argument. Any other argument is as it was
    def lend(l : Loc; var lent : array<int>) : Loc {
        return l if (!prog.win64 || !l.fp || l.lanes == 0)
        load(Reg.xmm0, l)
        release(l)
        let copy = alloc_slot()
        prog.a |> sse_store(Sse.movups, slot_mem(copy), Reg.xmm0)
        prog.a |> lea(Reg.rax, slot_mem(copy))
        lent |> push(copy)
        return into_slot(Reg.rax, 64)
    }

    //! one argument of a C call onto `args`, and how many low bits of it
    //! to sign-extend onto `signs`; false with the function failed. With
    //! `sixteen` the function takes anything
    def c_operand(arg : Expression const?; sixteen : bool; var args : array<Loc>; var signs,
                  lent : array<int>) : bool {
        let addressed = by_address(arg._type)
        signs |> push(!addressed && scalar_bits(arg._type) < 32
                      && is_signed(arg._type) ? scalar_bits(arg._type) : 0)
        let l = c_argument(arg, addressed, sixteen)
        return false if (!empty(failed))
        args |> push(parked(lend(l, lent)))
        return true
    }

    //! one argument of a C function: a value as it is, a value in memory
    //! as its address. For a function that takes anything, with
    //! `sixteen`, either is the 16 bytes the interpreter would hand it
    def c_argument(arg : Expression const?; addressed, sixteen : bool) : Loc {
        return small3_vector(take_ref(arg), arg._type.sizeOf) if (is_small3(arg._type)
                                                                  && !arg._type.flags.ref)
        var l = Loc()
        if (addressed) {
            let p = take_ref(arg)
            address(Reg.rax, p)
            release(p)
            return into_slot(Reg.rax, 64) if (!sixteen)
            l = Loc(kind = LocKind.reg, reg = Reg.rax, bits = 64)
        } else {
            l = take(arg)
            if (value_bits(arg._type) == 0
                && (sixteen || (!(arg is ExprFakeContext) && !(arg is ExprFakeLineInfo)))) {
                fail("argument of a builtin has an unsupported type {describe(arg._type)}", arg.at)
                return l
            }
        }
        if (sixteen) {
            in_xmm(Reg.xmm0, l, l.fp)
            release(l)
            return into_slot(Reg.xmm0, 128, 4)
        }
        return small_vector(l) if (is_small(arg._type) && !l.fp)
        return l if (!arg._type.isString)
        //! an empty das string is a null pointer; a C function is handed an
        //! empty C string instead, as the interpreter hands it
        let nothing = Loc(kind = LocKind.place, bits = 64, then_id = text_of(*prog, "").id)
        return nothing if (l.kind == LocKind.imm)
        load(Reg.rax, l)
        release(l)
        load(Reg.rcx, nothing)
        prog.a |> test(Reg.rax, Reg.rax)
        prog.a |> cmov(Cond.e, Reg.rax, Reg.rcx)
        return into_slot(Reg.rax, 64)
    }

    //! where a C function's result goes when it is not a scalar: memory
    //! the call names. The runtime wraps every such builtin so that the
    //! address of the result is passed ahead of the arguments, whatever
    //! its size
    def c_built(expr : ExprCall const?) : Loc {
        let t = expr._type
        return Loc() if (t.isVoid || t.flags.ref || scalar_bits(t) != 0 || is_small3(t))
        return wide_home(expr) if (isWideValue(t))
        if (!is_addressed(t)) {
            //! a value this JIT has no form for - the vectors of small lanes, a
            //! half float - comes back from the runtime's function in a register,
            //! not through an address: such a call is not compiled
            fail("result of builtin {expr.name} has an unsupported type {describe(t)}", expr.at)
            return Loc()
        }
        return call_home(expr, expr.stackTop, expr.doesNotNeedSp,
                         "result of builtin {expr.name} has an unsupported type")
    }

    //! loads the arguments of a C call where the host's convention wants
    //! them. System V counts the integer and the float arguments apart,
    //! six and eight of them in registers; Windows gives each argument,
    //! whatever it is, the register or the stack place of its position,
    //! four in registers. The arguments on the stack go first: they pass
    //! through rax and xmm0, which a register argument may be
    def c_arguments(args : array<Loc>; signs : array<int>; name : string; site : LineInfo) : bool {
        var homes : array<int>
        homes |> reserve(length(args))
        var ints = 0
        var floats = 0
        var stacked = 0
        for (l in args) {
            let position = prog.win64 ? ints + floats : (l.fp ? floats : ints)
            let in_register = (l.fp ? position < (prog.win64 ? 4 : 8)
                : c_reg(*prog, position) != Reg.none)
            if (in_register || prog.win64) {
                homes |> push(in_register ? position : -1 - position)
            } else {
                //! System V lays the arguments past the registers on the stack in
                //! their order, floats and integers alike
                homes |> push(-1 - (length(SYSV_ARGS) + stacked))
                stacked ++
            }
            if (l.fp) {
                floats ++
            } else {
                ints ++
            }
        }
        var on_stack = 0
        for (l, sign, at in args, signs, homes) {
            continue if (at >= 0)
            let position = -1 - at
            on_stack = max(on_stack, position + 1)
            if (l.fp) {
                load(Reg.xmm0, l)
                prog.a |> sse_store(sized_sse(Sse.movss, l.bits), c_stack(*prog, position),
                                    Reg.xmm0)
            } else {
                load_integer(l, sign != 0)
                prog.a |> mov(c_stack(*prog, position), Reg.rax)
            }
        }
        c_registers(args, signs, homes)
        if (prog.win64 && on_stack > length(WIN64_ARGS) + WIN64_STACK_ARGS) {
            fail("builtin {name} takes more arguments than the frame keeps room for", site)
            return false
        }
        if (!prog.win64) {
            max_args = max(max_args, (on_stack - length(SYSV_ARGS) + 1) / 2)
        }
        return true
    }

    //! the arguments a C function takes in registers, each in the
    //! register `homes` names. Floats first: loading a float constant
    //! goes through a general register, which may be an argument's
    def c_registers(args : array<Loc>; signs, homes : array<int>) {
        for (l, at in args, homes) {
            if (at >= 0 && l.fp) {
                load(xmm(at), l)
            }
        }
        for (l, sign, at in args, signs, homes) {
            if (at >= 0 && !l.fp) {
                let r = c_reg(*prog, at, wide(l.bits))
                load(r, l)
                if (sign != 0) {
                    prog.a |> movsx(gp(32, index_of(r)), gp(sign, index_of(r)))
                }
            }
            release(l)
        }
    }

    //! the result a function left in rax or xmm0 becomes the value of the
    //! call: a C function's integer is in rax, a das function's or a
    //! block's, `in_xmm`, is in xmm0. C leaves the bits above a result
    //! narrower than 32 bits undefined, so they are cleared here
    def returned(expr : Expression const?; in_xmm : bool; native : bool = false) {
        let bits = value_bits(expr._type)
        if (is_small3(expr._type) && !expr._type.flags.ref) {
            small3_place(expr)
        } elif (expr._type.flags.ref) {
            if (in_xmm) {
                prog.a |> movd(Reg.rax, Reg.xmm0)
            }
            returned_place(expr)
        } elif (bits != 0 && is_fp(expr._type)) {
            result(expr, Reg.xmm0, bits, lanes_of(expr._type))
        } elif (bits != 0 && in_xmm) {
            let d = alloc(bits, false)
            prog.a |> movd(d, Reg.xmm0)
            if (bits < 32) {
                prog.a |> movzx(d, gp(bits, index_of(d)))
            }
            finish(expr, d, bits)
        } elif (bits != 0) {
            if (is_small(expr._type) && !native) {
                //! it came back in the vector register: its bytes are taken from the
                //! bottom
                prog.a |> movd(bits == 64 ? Reg.rax : Reg.eax, Reg.xmm0)
            }
            if (bits < 32) {
                prog.a |> movzx(Reg.eax, gp(bits, 0))
            }
            result(expr, gp(wide(bits), 0), bits)
        } elif (expr._type.isVoid) {
            done(expr)
        } else {
            let what = (in_xmm ? "result of an unsupported type"
                : "result of a builtin has an unsupported type")
            fail("{what} {describe(expr._type)}", expr.at)
        }
    }

    //! a table in the blob of what the runtime knows of the type of each
    //! of `values`, in their order
    def type_table(values : dasvector`ptr`Expression) : Label {
        let types = late_label(*prog)
        prog.tables |> push(
                            PointerTable(target = types, first = length(prog.pointers),
                                         count = length(values)))
        for (value in values) {
            prog.pointers |> push(intptr(make_type_info_structure(*prog.ctx,
                unsafe(reinterpret<TypeDecl?>(value._type)))))
        }
        return types
    }

    //! tells the callee of a `_temp_string_buffered` site that its string
    //! may go to the context's buffer
    def arm_temp_string(expr : Expression const?) {
        if (temp_sites |> key_exists(key(expr))) {
            let wanted = mem(CTX, int(CONTEXT_OFFSET_OF_TEMP_STRING_WANTED))
            prog.a |> mov(sized(wanted, (temp_sites?[key(expr)] ?? false) ? 8 : 16), 1)
        }
    }

    //! a builtin bound the interpreter's way: it takes the context, the
    //! node of its call and the arguments 16 bytes each, and reads the
    //! type of every argument from the node. The node is built in the
    //! frame by the runtime before the call and torn down after it; each
    //! call site has its own, since a builtin that runs a block can come
    //! back into this function while its node is in use
    def interop_call(expr : ExprCall const?) {
        let target = get_builtin_function_address(unsafe(reinterpret<Function?>(expr.func)))
        if (target == null) {
            fail("call of builtin {expr.name}", expr.at)
            return
        }
        let index = pass_arguments(self, expr.arguments, 0, true)
        return if (index < 0)
        spill_pool()
        let node = frame_bytes(int(SIZE_OF_SIMNODE_INTEROP))
        let types = type_table(expr.arguments)
        arg_lea(0, node)
        arg_int(1, index)
        arg_label(2, types)
        call_runtime(get_jit_simnode_interop(), "jit_simnode_interop")
        arm_temp_string(expr)
        arg_reg(0, CTX)
        arg_lea(1, node)
        arg_out(2)
        call_runtime(target, string(expr.name))
        let kept = frame_bytes(16)
        if (!expr._type.isVoid) {
            prog.a |> sse_store(Sse.movups, kept, Reg.xmm0)
        }
        arg_lea(0, node)
        call_runtime(get_jit_free_simnode_interop(), "jit_free_simnode_interop")
        if (!expr._type.isVoid) {
            prog.a |> sse(Sse.movups, Reg.xmm0, kept)
        }
        returned(expr, true)
    }

    //! a string builder: every element is passed like an argument of a
    //! das call, with a table of what the runtime knows of each element's
    //! type, and the runtime prints them into one string
    def override visitExprStringBuilder(expr : ExprStringBuilder const?) : void {
        return if (!empty(failed))
        let index = pass_arguments(self, expr.elements, 0, true)
        return if (index < 0)
        spill_pool()
        let types = type_table(expr.elements)
        arg_reg(0, CTX)
        arg_int(1, index)
        arg_label(2, types)
        arg_label(3, place(expr.at))
        arg_out(4)
        let temp = expr.stringBuilderFlags.isTempString
        call_runtime(temp ? get_jit_string_builder_temp() : get_jit_string_builder(),
                     temp ? "jit_string_builder_temp" : "jit_string_builder")
        let d = alloc(64, false)
        prog.a |> mov(d, Reg.rax)
        finish(expr, d, 64)
    }

    //! stores one argument of a das call where the callee reads it, 16
    //! bytes each from rsp: a value as it is, a reference or a value that
    //! lives only in memory as its address one argument of a das call
    //! into its slot of the outgoing array; the answer is how many slots
    //! it took, 0 when it could not be passed. A wide vector by value is
    //! copied across its two or four slots - except where the consumer
    //! takes a value of any type in one slot, which holds the vector's
    //! address
    def pass_argument(arg : Expression const?; index : int; one_slot : bool = false) : int {
        let at = out_arg(index)
        if (is_small3(arg._type) && !arg._type.flags.ref) {
            //! three small lanes are a value in their slot: its bytes at the
            //! bottom, the rest zero
            let p = take_ref(arg)
            prog.a |> sse(Sse.xorps, Reg.xmm0, Reg.xmm0)
            prog.a |> sse_store(Sse.movups, at, Reg.xmm0)
            copy_bytes(Loc(kind = LocKind.mem, mem = at), p, arg._type.sizeOf)
            release(p)
            return 1
        }
        if (isWideValue(arg._type) && !one_slot) {
            let p = take_ref(arg)
            copy_bytes(Loc(kind = LocKind.mem, mem = at), p, arg._type.sizeOf)
            release(p)
            max_args = max(max_args, index + arg._type.argumentSlots)
            return arg._type.argumentSlots
        }
        if (by_address(arg._type)) {
            let p = take_ref(arg)
            address(Reg.rax, p)
            release(p)
            prog.a |> mov(at, Reg.rax)
            return 1
        }
        let l = take(arg)
        if (value_bits(arg._type) == 0) {
            fail("argument {index} has an unsupported type {describe(arg._type)}", arg.at)
            return 0
        }
        if (l.fp) {
            store(at, l, value_width(l.bits, l.lanes))
        } elif (l.kind == LocKind.imm && fits32(l.imm)) {
            prog.a |> mov(sized(at, wide(l.bits)), int(l.imm))
        } else {
            prog.a |> mov(at, read_reg(l, 0))
        }
        release(l)
        return 1
    }

    //! a result that is a reference is the address in rax: the value of
    //! the call sits behind it
    def returned_place(expr : Expression const?) {
        let p = gp_or_fail("no register for the address {expr.__rtti} returned", expr.at)
        return if (p == Reg.none)
        prog.a |> mov(p, Reg.rax)
        let t = expr._type
        set_loc(expr, typed(Loc(kind = LocKind.ind, reg = p), t))
    }

    //! a block literal: its body compiles right here as a function of its
    //! own, jumped over, and the runtime builds the block around the
    //! address of that code. The body reaches the locals and the
    //! arguments of the function that made the block through the two
    //! words kept after the block
    def override preVisitExprMakeBlock(expr : ExprMakeBlock const?) : void {
        return if (!empty(failed))
        let body = expr._block as ExprBlock
        var info = BlockInfo(body = new_label(prog.a), over = new_label(prog.a),
                             home = frame_bytes(JITBLOCK_BYTES + 16), args_home = frame_bytes(16),
            data_id = body.annotationDataSid, made = expr)
        block_args |> insert(key(body), info.args_home)
        for (arg in body.arguments) {
            block_vars |> insert(intptr(arg), key(body))
        }
        lay_arguments(arg_slots, body.arguments)
        prog.a |> jmp(info.over)
        prog.a |> bind(info.body)
        enter_block(key(body))
        open_block()
        let rt = body.returnType
        if (rt != null && !rt.isVoid && !rt.flags.ref && scalar_bits(rt) == 0 && is_addressed(rt)
            && !is_small3(rt)) {
            //! a result that lives in memory - a wide vector, a struct - is
            //! written where the caller said
            block_result = alloc_slot()
            prog.a |> mov(slot_mem(block_result), ca(2))
        }
        info.before = alloc_slot()
        prog.a |> mov(Reg.rax, info.args_home)
        prog.a |> mov(slot_mem(info.before), Reg.rax)
        prog.a |> mov(info.args_home, BLOCK_ARGS)
        blocks |> insert(key(expr), info)
    }

    def override visitExprMakeBlock(expr : ExprMakeBlock const?) : void {
        return if (!empty(failed))
        let info = blocks?[key(expr)] ?? BlockInfo()
        close_block(info.args_home, info.before)
        leave_block()
        made_block(info, expr.at)
        set_loc(expr, Loc(kind = LocKind.mem, mem = info.home))
    }

    //! the code after a block body: the runtime builds the block in the
    //! frame around the body's address, and the two words after it take
    //! the frame and the arguments of the function that made it
    def made_block(info : BlockInfo; at : LineInfo) {
        var words = info.home
        words.disp += JITBLOCK_BYTES
        var arguments = info.home
        arguments.disp += BLOCK_FUNCTION_ARGUMENTS
        prog.a |> bind(info.over)
        spill_pool()
        max_args = max(max_args, 1)
        var data = -1
        if (info.data_id != 0ul) {
            //! the data a block annotation left is found in the context by its
            //! name, each time the block is made
            prog.a |> mov(ca(0), info.data_id)
            arg_reg(1, CTX)
            call_runtime(get_jit_ad_by_sid(), "jit_ad_by_sid")
            data = alloc_slot()
            prog.a |> mov(slot_mem(data), Reg.rax)
        }
        arg_lea(0, info.home)
        var block_info : void?
        if (prog.debug_frames && info.made != null) {
            //! under the debugger the block's arguments are where the
            //! interpreter keeps them, and its frame says what it holds
            arg_int(1, int((info.made._block as ExprBlock).stackTop))
            block_info = jit_block_debug_info(intptr(prog.ctx), prog.program, info.made, compiling)
        } else {
            arg_zero(1)
        }
        if (data >= 0) {
            arg_mem(2, slot_mem(data))
            slots[data] = false
        } else {
            arg_zero(2)
        }
        arg_label(3, info.body)
        arg_zero(4)
        if (block_info != null) {
            prog.a |> mov(Reg.rax, intptr(block_info))
            arg_reg(5, Reg.rax)
        } else {
            arg_zero(5)
        }
        arg_label(6, place(at))
        arg_reg(7, CTX)
        call_runtime(get_jit_make_block(), "jit_make_block")
        prog.a |> lea(Reg.rax, words)
        prog.a |> mov(mem(Reg.rax), Reg.rbp)
        if (native_args >= 0) {
            prog.a |> lea(Reg.rcx, own_args)
            prog.a |> mov(mem(Reg.rax, 8), Reg.rcx)
        } else {
            prog.a |> mov(mem(Reg.rax, 8), ARGS)
        }
        prog.a |> mov(arguments, Reg.rax)
    }

    //! one arm of a try starts: its statements compile as the body of a
    //! block with no arguments
    def open_arm(arm : Expression const?) {
        let info = BlockInfo(body = new_label(prog.a), over = new_label(prog.a),
                             home = frame_bytes(JITBLOCK_BYTES + 16))
        arms |> insert(key(arm), info)
        prog.a |> jmp(info.over)
        prog.a |> bind(info.body)
        enter_block(key(arm))
        open_block()
    }

    //! `try` and `recover`: the runtime runs the first arm and, when a
    //! panic leaves it, the second. It takes both as blocks, so each arm
    //! compiles as a block body. A return cannot leave the function from
    //! in there
    def override preVisitExprTryCatch(expr : ExprTryCatch const?) : void {
        return if (!empty(failed))
        let exits = scan_try_exits(unsafe(reinterpret<ExprTryCatch?>(expr)))
        if (any_exit(exits)) {
            //! a try inside an arm hands its return on through that arm: the
            //! value waits in one place for both
            let around = arm_exits?[this_block] ?? ArmExit()
            let passed_on = around.value.base != Reg.none
            let exit = ArmExit(flag = frame_bytes(16),
                               value = passed_on ? around.value : frame_bytes(16),
                has_return = exits.hasReturn, has_break = exits.hasBreak,
                has_continue = exits.hasContinue)
            prog.a |> mov(sized(exit.flag, 32), 0)
            arm_exits |> insert(key(expr.try_block), exit)
            arm_exits |> insert(key(expr.catch_block), exit)
        }
        open_arm(expr.try_block)
    }

    //! a `break` or a `continue`, `way` 2 or 3: out of the loop around
    //! it, or out of the arm of a try whose loop is outside the arm
    def leave_loop(way : int; at : LineInfo) {
        if (!empty(loop_stack)) {
            leave_round(way, length(final_stack) - 1, length(loop_stack) - 1)
        } elif (arm_exits |> key_exists(this_block)) {
            prog.a |> mov(sized((arm_exits?[this_block] ?? ArmExit()).flag, 32), way)
            leave_function()
        } else {
            fail(way == 2 ? "break outside of a loop" : "continue outside of a loop", at)
        }
    }

    //! the code after a try whose arms can leave it: the exit an arm
    //! asked for is taken here
    def leave_arms(expr : ExprTryCatch const?) {
        let exit = arm_exits?[key(expr.try_block)] ?? ArmExit()
        arm_exits |> erase(key(expr.try_block))
        arm_exits |> erase(key(expr.catch_block))
        return if (exit.flag.base == Reg.none)
        let none = new_label(prog.a)
        prog.a |> mov(Reg.eax, sized(exit.flag, 32))
        prog.a |> test(Reg.eax, Reg.eax)
        prog.a |> jcc(Cond.e, none)
        for (way in 2..4) {
            continue if (way == 2 ? !exit.has_break : !exit.has_continue)
            let next = new_label(prog.a)
            prog.a |> alu(Alu.cmp, Reg.eax, way)
            prog.a |> jcc(Cond.ne, next)
            leave_loop(way, expr.at)
            prog.a |> bind(next)
        }
        if (exit.has_return) {
            var nothing = Loc()
            unlock_loops(nothing)
            if (arm_exits |> key_exists(this_block)) {
                prog.a |> mov(sized((arm_exits?[this_block] ?? ArmExit()).flag, 32), 1)
            } elif (by_value) {
                prog.a |> mov(Reg.rax, result_home)
                prog.a |> movd(Reg.xmm0, Reg.rax)
            } else {
                prog.a |> sse(Sse.movups, Reg.xmm0, exit.value)
                if (result_in_rax()) {
                    prog.a |> mov(Reg.rax, exit.value)
                }
            }
            leave_function()
        }
        prog.a |> bind(none)
    }

    def override preVisitExprTryCatchCatch(expr : ExprTryCatch const?;
                                           that : Expression const?) : void {
        return if (!empty(failed))
        close_block(Mem(), -1)
        leave_block()
        made_block(arms?[key(expr.try_block)] ?? BlockInfo(), expr.at)
        open_arm(expr.catch_block)
        if (arm_exits |> key_exists(key(expr.catch_block))) {
            //! a panic can leave the first arm after it asked for an exit
            let exit = arm_exits?[key(expr.catch_block)] ?? ArmExit()
            prog.a |> mov(sized(exit.flag, 32), 0)
        }
    }

    def override visitExprTryCatch(expr : ExprTryCatch const?) : void {
        return if (!empty(failed))
        close_block(Mem(), -1)
        leave_block()
        let first = arms?[key(expr.try_block)] ?? BlockInfo()
        let second = arms?[key(expr.catch_block)] ?? BlockInfo()
        made_block(second, expr.at)
        arms |> erase(key(expr.try_block))
        arms |> erase(key(expr.catch_block))
        arg_lea(0, first.home)
        arg_lea(1, second.home)
        arg_label(2, place(expr.at))
        arg_reg(3, CTX)
        call_runtime(get_jit_try_recover(), "jit_try_recover")
        leave_arms(expr)
        done(expr)
    }

    //! `invoke` of a block: the arguments go where a das call puts them,
    //! and the runtime runs the block `invoke` of a block, a function or
    //! a lambda goes through the runtime. A lambda is the address of what
    //! it captured, which starts with the function to run, and is that
    //! function's own first argument. A result built in memory is built
    //! at the address passed along, as for a call
    def override visitExprInvoke(expr : ExprInvoke const?) : void {
        return if (!empty(failed))
        let kind = expr.arguments[0]._type.baseType
        if (kind != Type.tBlock && kind != Type.tFunction && kind != Type.tLambda) {
            fail("invoke of {describe(expr.arguments[0]._type)}", expr.at)
            return
        }
        return if (pass_arguments(self, expr.arguments, kind == Type.tLambda ? 0 : 1) < 0)
        var built = Loc()
        let wide = isWideValue(expr._type)
        if (wide) {
            built = wide_home(expr)
        } elif (!expr._type.isVoid && !expr._type.flags.ref && scalar_bits(expr._type) == 0
                && !is_small3(expr._type)) {
            built = call_home(expr, expr.stackTop, expr.doesNotNeedSp,
                              "the result of an invoke has no place to be built in")
            return if (built.kind == LocKind.none)
        }
        invoke_target(expr, kind)
        let over = new_label(prog.a)
        let of_block = kind == Type.tBlock
        if (!of_block && !wide && !prog.debug_frames) {
            call_native_code(built, over)
        }
        let has_home = built.kind != LocKind.none
        arg_reg(0, Reg.rax)
        //! under the debugger a block's invoke always names where a result
        //! goes, none when it has none
        interpreter_call_tail(has_home || (of_block && prog.debug_frames), built, expr)
        let entry = runtime_call_entry(of_block, wide, has_home, prog.debug_frames)
        call_runtime(entry.address, entry.name)
        prog.a |> bind(over)
        if (has_home) {
            set_loc(expr, built)
        } else {
            returned(expr, true)
        }
    }

    //! the function whose record is in rax is called at its native code
    //! when it has some, and the code goes on at `over`; one that has
    //! none falls through with rax as it was. The arguments are in the
    //! outgoing array, and `built` is where a result made in memory goes.
    //! As in the interpreter, the cap on nested calls counts the calls of
    //! a function by its name, and this one is not counted
    def call_native_code(built : Loc; over : Label) {
        let none = new_label(prog.a)
        prog.a |> mov(ADDR, mem(Reg.rax, int(SIMFUNCTION_OFFSET_OF_JIT_FUNCTION)))
        prog.a |> test(ADDR, ADDR)
        prog.a |> jcc(Cond.e, none)
        arg_reg(0, CTX)
        arg_out(1)
        if (built.kind != LocKind.none) {
            address(ca(2), built)
        } else {
            arg_zero(2)
        }
        about_to_call("a function by its address")
        prog.a |> call(ADDR)
        prog.a |> mov(sized(mem(CTX, int(CONTEXT_OFFSET_OF_STOP_FLAGS)), 32), 0)
        prog.a |> jmp(over)
        prog.a |> bind(none)
    }

    //! what an invoke runs, into rax: the address of a block, or the
    //! function record of a function or of a lambda, each checked for
    //! null with the interpreter's own words. A method call names the
    //! method as a field of the class's type: the function is read from
    //! that field of the object, the first argument
    def invoke_target(expr : ExprInvoke const?; kind : Type) {
        if (expr.isInvokeMethod && kind == Type.tFunction && expr.arguments[0] is ExprField
            && length(expr.arguments) > 1) {
            let offset = member_offset(expr.arguments[0] as ExprField)
            release(take_ref(expr.arguments[0]))
            spill_pool()
            if (offset < 0) {
                fail("call of a method the JIT cannot find in its class", expr.at)
                return
            }
            prog.a |> mov(Reg.rax, out_arg(0))
            prog.a |> mov(Reg.rax, mem(Reg.rax, offset))
            prog.a |> test(Reg.rax, Reg.rax)
            prog.a |> jcc(Cond.e, check("invoke null function", expr.at))
        } elif (kind == Type.tBlock) {
            let b = take_ref(expr.arguments[0])
            address(Reg.rax, b)
            release(b)
            spill_pool()
        } elif (kind == Type.tFunction) {
            let f = take(expr.arguments[0])
            load(Reg.rax, f)
            release(f)
            spill_pool()
            prog.a |> test(Reg.rax, Reg.rax)
            prog.a |> jcc(Cond.e, check("invoke null function", expr.at))
        } else {
            spill_pool()
            prog.a |> mov(Reg.rax, out_arg(0))
            prog.a |> test(Reg.rax, Reg.rax)
            prog.a |> jcc(Cond.e, check("invoke null lambda", expr.at))
            prog.a |> mov(Reg.rax, mem(Reg.rax))
            prog.a |> test(Reg.rax, Reg.rax)
            prog.a |> jcc(Cond.e, check("invoke null labmda function", expr.at))
        }
    }

    //! a place whose address sits in a pool register keeps that address
    //! in a slot instead, across calls
    def settled(home : Loc) : Loc {
        return home if (home.kind != LocKind.ind || home.reg == Reg.none)
        let s = alloc_slot()
        prog.a |> mov(slot_mem(s), home.reg)
        release(home)
        return Loc(kind = LocKind.ind, mem = slot_mem(s), offset = home.offset, bits = home.bits,
                   slot = s)
    }

    //! a clone of a type the runtime binds is the type's own function
    //! over the two places
    def override visitExprClone(expr : ExprClone const?) : void {
        return if (!empty(failed))
        let t = expr.left._type
        var bound : void?
        if (t.isHandle && !t.isArray) {
            bound = get_jit_clone(unsafe(reinterpret<TypeAnnotation?>(t.annotation)))
        }
        var src = take_ref(expr.right)
        var dst = take_ref(expr.left)
        if (bound == null || !is_place(src) || !is_place(dst)) {
            fail("clone of {describe(t)}", expr.at)
            return
        }
        src = settled(src)
        dst = settled(dst)
        spill_pool()
        address(Reg.rax, dst)
        address(ADDR, src)
        arg_reg(0, Reg.rax)
        arg_reg(1, ADDR)
        call_runtime(bound, "clone of {describe(t)}")
        release(src)
        release(dst)
        done(expr)
    }

    //! `delete` of a lambda runs the finalizer kept second in what it
    //! captured, which frees the capture; of a pointer to a struct, a
    //! tuple or a variant it returns the memory to the heap. Either way
    //! the variable is left null, and deleting null does nothing
    def override visitExprDelete(expr : ExprDelete const?) : void {
        return if (!empty(failed))
        let t = expr.subexpr._type
        var home = take_ref(expr.subexpr)
        let pointee = t.baseType == Type.tPointer ? t.firstType : null
        let is_struct = (pointee != null && pointee.baseType == Type.tStructure
            && pointee.structType != null)
        let is_plain = pointee != null && (pointee.baseType == Type.tTuple
                                           || pointee.baseType == Type.tVariant)
        let is_class = is_struct && pointee.structType.flags.isClass
        //! a pointer to a type the runtime binds is deleted by the type's own
        //! function, a smart pointer too
        var bound : void?
        if (pointee != null && pointee.isHandle && !pointee.isArray) {
            bound = get_jit_delete(unsafe(reinterpret<TypeAnnotation?>(pointee.annotation)))
        }
        if (t.isArray || !is_place(home)
            || (t.baseType != Type.tLambda && !is_struct && !is_plain && bound == null)
            || (is_class && expr.sizeexpr == null)) {
            fail("delete of {describe(t)}", expr.at)
            return
        }
        home = settled(home)
        var size = Loc()
        if (is_class) {
            //! an object's size is what its own class says, which the compiler
            //! asks the object
            size = parked(take(expr.sizeexpr))
        }
        spill_pool()
        let skip = new_label(prog.a)
        prog.a |> mov(Reg.rax, qword_ptr(direct(home).mem))
        prog.a |> test(Reg.rax, Reg.rax)
        prog.a |> jcc(Cond.e, skip)
        if (t.baseType == Type.tLambda) {
            prog.a |> mov(ca(0), mem(Reg.rax, 8))
            prog.a |> test(ca(0), ca(0))
            prog.a |> jcc(Cond.e, check("lambda finalizer is a null function", expr.at))
            prog.a |> mov(out_arg(0), Reg.rax)
            max_args = max(max_args, 1)
            arg_out(1)
            arg_reg(2, CTX)
            call_runtime(get_jit_call_or_fastcall(), "jit_call_or_fastcall")
        } elif (bound != null || (is_struct && pointee.structType.flags.persistent)) {
            arg_reg(0, Reg.rax)
            arg_reg(1, CTX)
            call_runtime(bound != null ? bound : get_jit_free_persistent(),
                         bound != null ? "delete of {describe(pointee)}" : "jit_free_persistent")
        } else {
            let header = is_struct && pointee.structType.flags.isLambda ? 16 : 0
            prog.a |> lea(ca(0), mem(Reg.rax, -header))
            if (is_class) {
                load(c_reg(*prog, 1, 32), size)
            } else {
                arg_int(1, pointee.sizeOf + header)
            }
            arg_reg(2, CTX)
            call_runtime(get_jit_free_heap(), "jit_free_heap")
        }
        prog.a |> mov(qword_ptr(direct(home).mem), 0)
        prog.a |> bind(skip)
        release(size)
        release(home)
        done(expr)
    }

    //! under the debugger a das call goes the interpreter's way: the
    //! callee's own node runs it in a frame on the context stack, whose
    //! prologue names the place of the call
    def debug_call(func : Function const?; built : Loc; site : Expression const?) {
        interpreter_call_tail(built_by_address(func), built, site)
        prog.a |> call(debug_thunk_of(*prog, intptr(func)))
    }

    //! the arguments of a call the interpreter runs, after the target:
    //! the outgoing argument array, the address of the result when the
    //! entry takes one, the context and, under the debugger, the place
    //! of the call
    def interpreter_call_tail(takes_result : bool; built : Loc; site : Expression const?) {
        arg_out(1)
        if (takes_result) {
            if (built.kind != LocKind.none) {
                address(ca(2), built)
            } else {
                arg_zero(2)
            }
        }
        arg_reg(takes_result ? 3 : 2, CTX)
        if (prog.debug_frames) {
            arg_label(takes_result ? 4 : 3, stamped(site))
        }
    }

    //! the call of the das function `func`, its arguments already in the
    //! outgoing argument array, or with `in_registers` staged. A function
    //! with a native entry is called there, each argument of the array
    //! loaded into its register at the width it was stored at; any other
    //! at the interpreter's entry: the context, the array, and the
    //! address a by-value result is built at. True when the result came
    //! back in rax
    def call_function(func : Function const?; built : Loc; site : Expression const?;
                      counted : bool = true; in_registers : bool = false) : bool {
        let at = site.at
        about_to_call("{func.name}")
        //! the interpreter counts how deep calls nest, apart for functions
        //! with a frame and without, and raises a panic past the program's
        //! cap; a native call counts the same way, so the cap means one thing
        let cap = func.flags.fastCall ? prog.fast_cap : prog.framed_cap
        let depth = sized(mem(CTX, int(func.flags.fastCall ? CONTEXT_OFFSET_OF_FAST_CALL_DEPTH
            : CONTEXT_OFFSET_OF_FRAMED_CALL_DEPTH)), 32)
        let counting = counted && cap != 0u
        if (counting) {
            let kind = func.flags.fastCall ? "fast" : "framed"
            let name = get_mangled_name(unsafe(reinterpret<Function?>(func)))
            prog.a |> unary(Unary.inc, depth)
            prog.a |> alu(Alu.cmp, depth, int(cap))
            prog.a |> jcc(Cond.a, check("stack overflow, max_{kind}_call_depth {int(cap)} " +
                "exceeded while calling {name}", at))
        }
        if (!(prog.called |> key_exists(intptr(func)))) {
            let mnh = hash(get_mangled_name(unsafe(reinterpret<Function?>(func))))
            prog.called |> insert(intptr(func),
                                  Callee(name = clone_string(string(func.name)), mnh = mnh,
                by_value = func.flags.copyOnReturn || func.flags.moveOnReturn,
                wide = isWideValue(func.result), native_args = native_arguments(*prog, func),
                in_rax = native_in_rax(func.result)))
        }
        if (prog.debug_frames) {
            debug_call(func, built, site)
            if (counting) {
                prog.a |> unary(Unary.dec, depth)
            }
            return false
        }
        let native_count = native_arguments(*prog, func)
        let result_in = native_count >= 0 ? native_result() : ca(2)
        if (in_registers) {
            fill_registers(func, built)
            prog.a |> call(native_of(*prog, intptr(func)))
            if (counting) {
                prog.a |> unary(Unary.dec, depth)
            }
            return native_in_rax(func.result)
        }
        if (built.kind != LocKind.none) {
            address(result_in, built)
        } elif (native_count < 0 || built_by_address(func)) {
            let low = gp(32, index_of(result_in))
            prog.a |> alu(Alu.xor, low, low)
        }
        if (native_count >= 0) {
            for (arg, i in func.arguments, count()) {
                let bits = native_width(arg._type)
                prog.a |> mov(gp(bits, index_of(native_place(func, i))),
                              sized(out_arg(i), bits))
            }
            prog.a |> call(native_of(*prog, intptr(func)))
        } else {
            arg_reg(0, CTX)
            arg_out(1)
            prog.a |> call(entry_of(*prog, intptr(func)))
        }
        if (counting) {
            prog.a |> unary(Unary.dec, depth)
        }
        return native_count >= 0 && native_in_rax(func.result)
    }

    def override visitExprCall(expr : ExprCall const?) : void {
        return if (!empty(failed) || range_calls |> key_exists(key(expr)))
        if (expr.func == null) {
            fail("call of an unresolved {expr.name}", expr.at)
            return
        }
        if (expr.func.flags.builtIn) {
            if (!half_conversion(expr) && !jit_intrinsic(self, expr)) {
                c_call(expr)
            }
            return
        }
        call_with(self, expr, expr.func, expr.arguments, expr.stackTop, expr.doesNotNeedSp,
                  "the result of {expr.name} has no place to be built in")
    }
}

//! the call of the das function `func` with the arguments `args`. One
//! with a native entry gets them in its registers, straight from
//! where each was computed; any other in the outgoing argument array
def private call_with(var f : JitVisitor; expr : Expression const?; func : Function const?; args;
                      stack_top : uint; no_sp : bool; why : string) {
    if (native_arguments(*f.prog, func) < 0) {
        return if (pass_arguments(f, args) < 0)
        f->das_call(expr, func, stack_top, no_sp, why)
        return
    }
    f.staged |> clear()
    for (arg, index in args, count()) {
        return if (!f->stage(arg, index))
    }
    f->das_call(expr, func, stack_top, no_sp, why, true)
}

//! every argument from position `first` on, passed as a das call
//! takes it; the answer is how many slots they took, -1 when one
//! could not be passed
def private pass_arguments(var f : JitVisitor; args; first : int = 0;
                           one_slot : bool = false) : int {
    var index = 0
    for (arg, position in args, count()) {
        continue if (position < first)
        let used = f->pass_argument(arg, index, one_slot)
        return -1 if (used == 0)
        index += used
    }
    f.max_args = max(f.max_args, index)
    return index
}

//! tells the program where the globals of `ctx` are; a function that
//! reads or writes a global needs it before it compiles
def jit_globals(var prog : JitProgram; var ctx : Context) {
    prog.ctx = unsafe(addr(ctx))
    for (i in range(get_total_variables(ctx))) {
        let slot = GlobalSlot(offset = int(get_global_variable_offset(unsafe(addr(ctx)), i)),
                              is_shared = get_global_variable_shared(unsafe(addr(ctx)), i) != 0)
        prog.globals |> insert(get_global_variable_mnh(unsafe(addr(ctx)), i), slot)
    }
}

//! drops every key of `tab` whose label is `first` or later: a label
//! of a function that did not compile
def private forget_labels(var tab : table<auto(K); Label>; first : int) {
    var gone <- [for (k, l in keys(tab), values(tab)); k; where l.id >= first]
    for (k in gone) {
        tab |> erase(k)
    }
}

//! compiles `fun` into the program's blob; the answer is why it could
//! not, empty when it did. The function's entry label is bound only
//! after it compiled: binding patches every earlier call to it, which
//! a rollback could not undo. A function that could not compile, or
//! on which the emitter itself panicked, leaves nothing behind: its
//! bytes go, and so does every label it made or jumped to, so a
//! caller reaches it through the interpreter instead
def jit_function(var prog : JitProgram; var fun : Function?) : string {
    let why = jit_attempt(prog, fun, true)
    return why if (!(why |> starts_with(CALL_NOT_PLANNED)))
    to_log(LOG_DEBUG, "jit_x64: {fun.name} is planned again: {why}
")
    prog.replanned ++
    return jit_attempt(prog, fun, false)
}

//! the entry the interpreter calls for a function with a native
//! entry, laid right after it: it takes the context, the argument
//! array and the address of a result built in memory, keeps the
//! caller's CTX and loads the context there, moves each parameter
//! from the array to the register the native entry wants it in, and
//! calls it
def private lay_wrapper(var prog : JitProgram; fun : Function?) {
    prog |> note(MapKind.wrapper, "{fun.name}")
    let below = prog.win64 ? WIN64_SHADOW : 0
    let room = below + (prog.stack_size != 0u ? 16 : 0)
    var inscope keep <- host_kept(prog)
    open_small_frame(prog, room, keep)
    prog.a |> mov(CTX, c_reg(prog, 0))
    let floor = mem(CTX, int(CONTEXT_OFFSET_OF_JIT_STACK_FLOOR))
    if (prog.stack_size != 0u) {
        //! the first entry from C++ says where the stack ends for the native
        //! code under it; an entry further in leaves that alone. Either puts
        //! back what it found
        let set = new_label(prog.a)
        prog.a |> mov(Reg.rax, floor)
        prog.a |> mov(mem(Reg.rsp, below), Reg.rax)
        prog.a |> test(Reg.rax, Reg.rax)
        prog.a |> jcc(Cond.ne, set)
        prog.a |> lea(Reg.rax, mem(Reg.rsp, -int(prog.stack_size)))
        prog.a |> mov(floor, Reg.rax)
        prog.a |> bind(set)
    }
    prog.a |> mov(ADDR, c_reg(prog, 1))
    if (built_by_address(fun)) {
        prog.a |> mov(native_result(), c_reg(prog, 2))
    }
    for (arg, i in fun.arguments, count()) {
        let bits = native_width(arg._type)
        let to = gp(bits, index_of(native_place(fun, i)))
        prog.a |> mov(to, sized(mem(ADDR, 16 * i), bits))
    }
    prog.a |> call(native_of(prog, intptr(fun)))
    if (prog.stack_size != 0u) {
        prog.a |> mov(ADDR, mem(Reg.rsp, below))
        prog.a |> mov(floor, ADDR)
    }
    if (native_in_rax(fun.result)) {
        //! the interpreter reads the result from xmm0
        prog.a |> movd(Reg.xmm0, Reg.rax)
    }
    close_small_frame(prog, room, keep)
}

//! the code a call of a function that did not compile lands on: it
//! hands the call to the interpreter. `native` for a call made at the
//! function's native entry, whose parameters go from their registers
//! to an argument array on the stack first
def private lay_thunk(var prog : JitProgram; callee : Callee; target : void?; kind : ThunkKind) {
    let native = kind == ThunkKind.native
    prog |> note(MapKind.thunk, callee.name)
    let with_result = callee.wide || callee.by_value
    let base = (out_base(prog) + 15) & ~15
    let room = base + 16 * max(callee.native_args, 0) + 8
    var inscope none : array<Reg>
    if (native) {
        open_small_frame(prog, room, none)
        for (i in range(callee.native_args)) {
            prog.a |> mov(mem(Reg.rsp, base + 16 * i), native_place(with_result, i))
        }
        if (with_result) {
            prog.a |> mov(c_reg(prog, 2), native_result())
        }
        prog.a |> lea(c_reg(prog, 1), mem(Reg.rsp, base))
    }
    let record = prog |> runtime(target, "the interpreter's {callee.name}")
    if (kind != ThunkKind.debug) {
        //! a debug call came with the context where the entry takes it
        prog.a |> mov(c_reg(prog, with_result ? 3 : 2), native ? CTX : c_reg(prog, 0))
    }
    prog.a |> mov(c_reg(prog, 0), record)
    let entry = runtime_call_entry(false, callee.wide, callee.by_value, kind == ThunkKind.debug)
    prog.a |> mov(Reg.rax, prog |> runtime(entry.address, entry.name))
    if (!native) {
        prog.a |> jmp(Reg.rax)
        return
    }
    prog.a |> call(Reg.rax)
    if (callee.in_rax) {
        prog.a |> movd(Reg.rax, Reg.xmm0)
    }
    close_small_frame(prog, room, none)
}

//! the code a call lands on that hands it to the interpreter: one at
//! the function's interpreter entry, one at its native entry, or one
//! that under the debugger takes the place of the call too
enum private ThunkKind {
    entry
    native
    debug
}

//! the runtime entry the interpreter's way of a call goes through:
//! the invoke of a block, or the call of a function whose result is
//! wide, built in memory, or neither; `at` for the one that takes the
//! place of the call too
struct private RuntimeEntry {
    address : void?
    name : string
}

def private runtime_call_entry(of_block, wide, built, at : bool) : RuntimeEntry {
    if (of_block) {
        return rt(get_jit_invoke_block_at(), "jit_invoke_block_at") if (at)
        return (built ? rt(get_jit_invoke_block_with_cmres(), "jit_invoke_block_with_cmres")
            : rt(get_jit_invoke_block(), "jit_invoke_block"))
    }
    if (wide) {
        return (at ? rt(get_jit_call_wide_at(), "jit_call_wide_at")
            : rt(get_jit_call_wide(), "jit_call_wide"))
    }
    if (built) {
        return (at ? rt(get_jit_call_with_cmres_at(), "jit_call_with_cmres_at")
            : rt(get_jit_call_with_cmres(), "jit_call_with_cmres"))
    }
    return (at ? rt(get_jit_call_or_fastcall_at(), "jit_call_or_fastcall_at")
        : rt(get_jit_call_or_fastcall(), "jit_call_or_fastcall"))
}

def private rt(address : void?; name : string) : RuntimeEntry =>
    RuntimeEntry(address = address, name = name)

//! the thunks to lay: by each, its label, the function it calls and
//! its kind
struct private PendingThunks {
    labels : array<Label>
    callees : array<Callee>
    kinds : array<ThunkKind>
}

//! the thunk of `callee` in `labels`, when its label was asked for
//! and nothing compiled bound it
def private pending_thunk(prog : JitProgram; labels : table<uint64; Label>; k : uint64;
                          callee : Callee; kind : ThunkKind; var pending : PendingThunks) {
    labels |> get(k) $(l) {
        if (!is_bound(prog.a, l)) {
            pending.labels |> push(l)
            pending.callees |> push(callee)
            pending.kinds |> push(kind)
        }
    }
}

//! the step routine: the place of the statement in rax, the context
//! in CTX. It changes no register; while nobody steps it is one test
//! of the context's flag. Past the test it keeps every register a C
//! call may change, then has the runtime take the step
def private lay_step(var prog : JitProgram) {
    let flag = sized(mem(CTX, int(CONTEXT_OFFSET_OF_SINGLE_STEP_MODE)), 8)
    let slow = new_label(prog.a)
    let slow_force = new_label(prog.a)
    prog |> note(MapKind.thunk, "step")
    prog.a |> bind(prog.step_force_entry)
    prog.a |> alu(Alu.cmp, flag, 0)
    prog.a |> jcc(Cond.ne, slow_force)
    prog.a |> ret()
    prog.a |> bind(prog.step_entry)
    prog.a |> alu(Alu.cmp, flag, 0)
    prog.a |> jcc(Cond.ne, slow)
    prog.a |> ret()
    let keeps := STEP_KEEPS
    for (force in [false, true]) {
        prog.a |> bind(force ? slow_force : slow)
        open_small_frame(prog, STEP_ROOM, keeps)
        for (x in range(16)) {
            prog.a |> sse_store(Sse.movups, mem(Reg.rsp, 32 + 16 * x), xmm(x))
        }
        prog.a |> mov(c_reg(prog, 1), Reg.rax)
        prog.a |> mov(c_reg(prog, 0), CTX)
        prog.a |> mov(gp(32, index_of(c_reg(prog, 2))), force ? 1 : 0)
        prog.a |> mov(Reg.rax, prog |> runtime(get_jit_single_step(), "jit_single_step"))
        prog.a |> call(Reg.rax)
        for (x in range(16)) {
            prog.a |> sse(Sse.movups, xmm(x), mem(Reg.rsp, 32 + 16 * x))
        }
        close_small_frame(prog, STEP_ROOM, keeps)
    }
}

//! the registers a C call may change, which the step routine keeps:
//! nine pushes over the return address leave the stack on 16 bytes
let private STEP_KEEPS = [Reg.rax, Reg.rcx, Reg.rdx, Reg.rsi, Reg.rdi, Reg.r8, Reg.r9, Reg.r10,
                         Reg.r11]
//! the room under them: the callee's 32 bytes of shadow space and the
//! sixteen xmm registers
let private STEP_ROOM = 32 + 16 * 16

//! how much of everything a function adds to there is in the program
struct private BlobMark {
    code : int
    bound : int
    wide : int
    text_bytes : int
    map : int
    tables : int
    pointers : int
    frames : int
    ranges : int
}

def private mark_of(prog : JitProgram) : BlobMark =>
    BlobMark(code = length(prog.a.code), bound = prog.a.bound_last, wide = length(prog.wide),
             text_bytes = length(prog.text_bytes), map = length(prog.map),
             tables = length(prog.tables), pointers = length(prog.pointers),
             frames = length(prog.unwind_frames), ranges = length(prog.unwind_ranges))

//! takes back everything laid down since `mark`, and every label made
//! since there were `labels` of them
def private roll_back(var prog : JitProgram; mark : BlobMark; labels : int) {
    prog.a.code |> resize(mark.code)
    prog.a.bound_last = mark.bound
    for (id in range(labels, length(prog.a.labels))) {
        prog.late |> erase(id)
    }
    prog.a |> restore_labels()
    prog.wide |> resize(mark.wide)
    prog.text_bytes |> resize(mark.text_bytes)
    prog.map |> resize(mark.map)
    prog.tables |> resize(mark.tables)
    prog.pointers |> resize(mark.pointers)
    prog.unwind_frames |> resize(mark.frames)
    prog.unwind_ranges |> resize(mark.ranges)
    forget_labels(prog.entries, labels)
    forget_labels(prog.natives, labels)
    forget_labels(prog.texts, labels)
    if (prog.slot_block.id >= labels) {
        prog.slot_block = Label()
    }
    forget_labels(prog.debug_thunks, labels)
    if (prog.step_entry.id >= labels) {
        prog.step_entry = Label()
        prog.step_force_entry = Label()
    }
}

//! one go at compiling `fun`; with `call_free` a variable that has no
//! call in its scope may live in a pool register
def private jit_attempt(var prog : JitProgram; var fun : Function?; call_free : bool) : string {
    let mark = mark_of(prog)
    prog.a |> align(prog.function_align, false)
    let code_size = length(prog.a.code)
    let labels = length(prog.a.labels)
    prog.a |> note_labels()
    var vis = new JitVisitor(prog = unsafe(addr(prog)))
    var panicked = false
    try {
        let planning = ref_time_ticks()
        if (!prog.debug_frames) {
            plan_homes(fun, vis.reg_homes, vis.kept_bodies, vis.pool_bodies, vis.home_ends,
                       call_free, native_arguments(fun) >= 0, XMM_HOMES, prog.win64)
        }
        prog.plan_usec += get_time_usec(planning)
        vis->open(fun)
        make_const_visitor(*vis) $(adapter) {
            visit(fun, adapter)
        }
        if (empty(vis.failed)) {
            vis->close()
        }
    } recover {
        panicked = true
    }
    var failed = clone_string(vis.failed)
    if (empty(failed) && (panicked || vis->panicked())) {
        let node = panicked ? vis.entered : vis.blamed
        failed = "the emitter panicked"
        if (node != null) {
            let place = "{node.at.fileInfo.name}:{int(node.at.line)}:{int(node.at.column)}"
            failed = "{failed} in {node.__rtti} at {place}"
        }
        if (prog.program != null && length(prog.program.errors) != 0) {
            let last = length(prog.program.errors) - 1
            failed = "{failed}: {prog.program.errors[last].what} {prog.program.errors[last].extra}"
        }
    }
    if (empty(failed)) {
        for (id in range(labels, length(prog.a.labels))) {
            if (prog.a.labels[id] < -1 && !(prog.late |> key_exists(id))) {
                failed = "internal error: a label is jumped to and never bound"
            }
        }
    }
    let is_native = vis.native_args >= 0
    unsafe {
        delete vis
    }
    if (empty(failed) && is_native) {
        let wrapper = length(prog.a.code)
        lay_wrapper(prog, fun)
        prog.a |> bind_to(native_of(prog, intptr(fun)), code_size)
        prog.a |> bind_to(entry_of(prog, intptr(fun)), wrapper)
        prog.compiled |> push(fun)
    } elif (empty(failed)) {
        prog.a |> bind_to(entry_of(prog, intptr(fun)), code_size)
        prog.compiled |> push(fun)
    } else {
        roll_back(prog, mark, labels)
    }
    return failed
}

//! under Windows, lays down what the system walks the code's frames
//! by: a record a stretch of code, then the table of the stretches.
//! The answer is where the table is and how many records it has
def private lay_unwind(var prog : JitProgram) : tuple<at : int; records : int> {
    var table_at = 0
    var records = 0
    if (prog.win64) {
        prog |> note(MapKind.wide, "unwind")
        while ((length(prog.a.code) & 3) != 0) {
            prog.a |> db(0u)
        }
        var infos : array<int>
        infos |> reserve(length(prog.unwind_ranges))
        for (r in prog.unwind_ranges) {
            infos |> push(length(prog.a.code))
            if (r.end > r.begin) {
                var inscope info <- unwind_info(prog.unwind_frames[r.frame], r.entry)
                for (b in info) {
                    prog.a |> db(uint(b))
                }
            }
        }
        table_at = length(prog.a.code)
        for (r, info in prog.unwind_ranges, infos) {
            if (r.end > r.begin) {
                prog.a |> dd(uint(r.begin))
                prog.a |> dd(uint(r.end))
                prog.a |> dd(uint(info))
                records ++
            }
        }
    }
    return (at = table_at, records = records)
}

//! makes the blob executable and points every compiled function of
//! `ctx` at its code. A called function that the program's string
//! constants, each ended with a zero byte: the plain ones once each,
//! then those with a zero byte inside them. Each starts on an 8-byte
//! boundary: the runtime's hash reads a string two bytes at a time
def private lay_texts(var prog : JitProgram) {
    for (text, l in keys(prog.texts), values(prog.texts)) {
        prog.a |> align(8, false)
        prog |> note(MapKind.text, escape(slice(text, 0, min(length(text), 48))))
        prog.a |> bind(l)
        for (ch in text) {
            prog.a |> db(uint(ch))
        }
        prog.a |> db(0u)
    }
    prog.texts |> clear()
    for (kept in prog.text_bytes) {
        prog.a |> align(8, false)
        prog |> note(MapKind.text, "bytes")
        prog.a |> bind(kept.target)
        for (b in kept.bytes) {
            prog.a |> db(uint(b))
        }
        prog.a |> db(0u)
    }
    prog.text_bytes |> clear()
}

//! the writable block of the late externs' slots; its address is a
//! table of one the code reads. The block is zeroed: each slot stays
//! null until its extern's first call. The native code owns it and
//! frees it on release
def private slot_block_table(var prog : JitProgram) : tuple<slots : void?; size : int> {
    return (slots = null, size = 0) if (prog.slot_block.id < 0)
    let size = 8 * length(prog.extern_slots)
    let slots = alloc_jit_code(uint64(size))
    if (slots == null) {
        panic("jit_x64: no memory for the slots of the late externs")
    }
    prog.tables |> push(PointerTable(target = prog.slot_block, first = length(prog.pointers),
                                     count = 1))
    prog.pointers |> push(intptr(slots))
    return (slots = slots, size = size)
}

//! did not compile gets a few bytes at its label that hand the call
//! to the interpreter
def jit_install(var prog : JitProgram; var ctx : Context) : NativeCode {
    return NativeCode() if (empty(prog.compiled))
    var pending : PendingThunks
    for (k, callee in keys(prog.called), values(prog.called)) {
        pending_thunk(prog, prog.entries, k, callee, ThunkKind.entry, pending)
        pending_thunk(prog, prog.natives, k, callee, ThunkKind.native, pending)
        pending_thunk(prog, prog.debug_thunks, k, callee, ThunkKind.debug, pending)
    }
    for (l, callee, kind in pending.labels, pending.callees, pending.kinds) {
        let target = get_function_by_mangled_name_hash(callee.mnh, ctx)
        prog.a |> bind(l)
        lay_thunk(prog, callee, unsafe(reinterpret<void?>(target)), kind)
    }
    if (prog.step_entry.id >= 0) {
        lay_step(prog)
    }
    for (c in prog.wide) {
        prog |> note(MapKind.wide, "")
        prog.a |> bind(c.target)
        for (lane in c.lanes) {
            prog.a |> dd(lane)
        }
    }
    prog.wide |> clear()
    let slot_block = slot_block_table(prog)
    for (t in prog.tables) {
        prog.a |> align(8, false)
        prog |> note(MapKind.wide, "")
        prog.a |> bind(t.target)
        for (i in range(t.count)) {
            prog.a |> dq(prog.pointers[t.first + i])
        }
    }
    prog.tables |> clear()
    prog.pointers |> clear()
    lay_texts(prog)
    let frames = lay_unwind(prog)
    var code = make_native(prog.a)
    code.data = slot_block.slots
    code.data_size = slot_block.size
    if (frames.records != 0 && !add_unwind(code, frames.at, frames.records)) {
        panic("jit_x64: Windows did not take the table of the code's frames")
    }
    for (fun in prog.compiled) {
        let at = label_offset(prog.a, entry_of(prog, intptr(fun)))
        let entry = unsafe(reinterpret<void?>(intptr(code.code) + uint64(at)))
        let simfun = get_function_by_mangled_name_hash(hash(get_mangled_name(fun)), ctx)
        unsafe(instrument_jit(entry, simfun, fun.at, ctx))
        if (prog.debug_frames) {
            //! a call from C++ goes through the function's node, which pushes
            //! the frame the code keeps its locals in
            unsafe(drop_jit_fastpath(simfun))
        }
    }
    return code
}

//! the map of an installed program whose `dump` was on while it
//! compiled
def jit_map(prog : JitProgram; code : NativeCode; source : string) : JitMap {
    var map = JitMap(base = intptr(code.code), size = length(prog.a.code), source = source)
    map.rows := prog.map
    map.externs := prog.externs
    size_rows(map)
    return <- map
}
