options gen2
options indenting = 4

module jit_x64_plan shared public

require asm/asm_x64
require asm/jit_x64_frame
require asm/jit_x64_intrin
require asm/jit_x64_intrin_mem
require daslib/ast_boost
require daslib/cmp
require daslib/rtti
require math

//! a local variable that can live in a register: the body it belongs
//! to, the stretch of the walk its scope covers, and how much it is
//! used
struct private Candidate {
    variable : uint64
    body : uint64
    from : int
    upto : int = -1
    weight : int64
    bits : int
    //! a finally section reads it, perhaps before it is initialized: it
    //! stays in memory, which the block zeroed
    barred : bool
    //! how many calls the walk had met when the variable was initialized,
    //! and whether it met none from there to the end of the scope
    calls_at : int
    call_free : bool
    //! the variable of a `for` over a range, and how often the body
    //! reads it: one never read only counts the rounds
    counts : bool
    reads : int
    //! how deep the block that declares it is, and where the last
    //! statement of that block to use it ended: the walk's clock, its
    //! count of calls, and the statement
    fp : bool   //! its register is an xmm one
    wide : bool //! a wide vector of 32 bytes: its register is a ymm one
    loops : int //! how many loops were open where it is declared
    //! its latest read: the node, how many calls and loops the walk had
    //! met and opened by then, and how many reads the walk's clock has
    //! seen at its present tick
    read_node : uint64
    read_calls : int
    read_loops : int
    read_tick : int = -1
    tick_reads : int
    //! how many calls the walk had met once a call took that read as an
    //! argument with no call between the two, -1 when none did or the
    //! variable was used since
    taken_after : int = -1
    //! that call is the one call in its scope, and its last use: the
    //! register is the variable's up to there
    ends_in_call : bool
    depth : int
    last_at : int = -1
    last_calls : int
    last_statement : uint64
}

//! walks a function that has wide candidates and finds the ones a
//! register cannot take. A register takes a use that reads the
//! variable's value or writes it whole; a lane, the variable's
//! address or a reference to it keeps the variable in memory. The
//! compiler marks every wide variable that is written as
//! address-taken, so that mark says nothing here
class private WideUses : AstConstVisitor {
    wide : table<uint64>        //! the wide candidates, by variable
    whole : table<uint64>       //! the uses a register takes, by node
    kept : table<uint64>        //! the variables with a use it does not take

    def override preVisitExprRef2Value(expr : ExprRef2Value const?) : void {
        whole |> insert(intptr(expr.subexpr))
    }

    def override preVisitExprCopy(expr : ExprCopy const?) : void {
        whole |> insert(intptr(expr.left))
        whole |> insert(intptr(expr.right))
    }

    def override preVisitExprReturn(expr : ExprReturn const?) : void {
        if (expr.subexpr != null && !expr.returnFlags.returnReference) {
            whole |> insert(intptr(expr.subexpr))
        }
    }

    def override preVisitExprLetVariable(expr : ExprLet const?; arg : Variable const?;
                                         lastArg : bool) : void {
        if (arg.init != null && !arg._type.flags.ref) {
            whole |> insert(intptr(arg.init))
        }
    }

    //! a wide vector read as another wide type of its size is read whole
    def override preVisitExprCast(expr : ExprCast const?) : void {
        let from = expr.subexpr
        let t = expr._type
        if (t.isWideVectorType && !t.isArray && t.sizeOf == 32 && from is ExprVar
                && !(from as ExprVar).varFlags.write) {
            whole |> insert(intptr(from))
        }
    }

    //! an argument a function takes by value is read whole
    def override preVisitExprCall(expr : ExprCall const?) : void {
        return if (expr.func == null)
        for (arg, par in expr.arguments, expr.func.arguments) {
            if (!par._type.flags.ref) {
                whole |> insert(intptr(arg))
            }
        }
    }

    //! an operator that assigns to a wide variable works the whole of it
    //! where it is when its lanes have the instructions: the operators
    //! `lanes_op2` lowers with both sides of one type, or a count or a
    //! float on the right
    def override preVisitExprOp2(expr : ExprOp2 const?) : void {
        let lt = expr.left._type
        return if (!lt.isWideVectorType || lt.isArray
                   || (expr.func != null && !expr.func.flags.builtIn))
        let op = string(expr.op)
        let k = lane_kind(lt)
        let same = lt.baseType == expr.right._type.baseType && !expr.right._type.isArray
        let bitwise = op == "&=" || op == "|=" || op == "^="
        let rb = expr.right._type.baseType
        let count = rb == Type.tInt || rb == Type.tUInt
        let scale = rb == (k.fp ? Type.tFloat : (k.signed ? Type.tInt : Type.tUInt))
        if (k.half) {
            return
        } elif (same && (op == "+=" || op == "-=" || op == "*=" || (op == "/=" && k.fp)
                || (bitwise && !k.fp))) {
            whole |> insert(intptr(expr.left))
        } elif (k.bytes == 4 && scale && (op == "*=" || (op == "/=" && k.fp))) {
            whole |> insert(intptr(expr.left))
        } elif (!k.fp && count && (op == "<<=" || op == ">>=")) {
            whole |> insert(intptr(expr.left))
        }
    }

    def override visitExprVar(expr : ExprVar const?) : void {
        if (wide |> key_exists(intptr(expr.variable)) && !(whole |> key_exists(intptr(expr)))) {
            kept |> insert(intptr(expr.variable))
        }
    }
}

//! walks a function before it is emitted and counts what the emitter
//! then relies on: each candidate's uses, heavier the deeper the loop
//! they sit in, and the scope each lives for
class private JitPlanner : AstConstVisitor {
    candidates : array<Candidate>
    slot_of : table<uint64; int>    //! by variable, its place in `candidates`
    marks : array<int>      //! by open block, how many candidates there were when it opened
    in_final : int          //! how many finally sections are open
    //! the blocks that compile as a body of their own - a block literal,
    //! an arm of a try - and the ones open now, innermost last
    roots : table<uint64>
    bodies : array<uint64>
    depth : int     //! how many loops are open
    clock : int     //! counts declarations and block ends, in walk order
    //! counts the nodes the emitter lowers to a call. A node it lowers
    //! to one and this walk does not count costs a second plan of the
    //! function, never a wrong one
    calls : int
    range_sources : table<uint64>   //! the range calls a loop takes its ends from directly
    native : bool   //! the function has a native entry: its own body may use rbx
    own_body_only : bool    //! only the function's own body has xmm registers for variables
    for_marks : array<int>  //! by open `for`, how many candidates there were when it opened
    //! the candidates the statement being walked uses, each perhaps more
    //! than once
    touched : array<int>
    wide_ops : bool     //! some operator or call takes or makes a wide vector
    //! what the code is built for: it says which wide variable may live
    //! in a ymm register, and which builtin compiles in place
    features : CpuFeatures
    fuses : bool
    vecmath_fma : bool
    wide_candidates : int   //! how many candidates are wide
    tail_calls : table<uint64>  //! the calls a return hands straight back
    //! by open loop, whether it runs over an iterator, which the runtime
    //! closes on any way out of the loop but its end
    over_iterator : array<bool>
    taken : array<int>      //! the candidates the call being walked takes the last read of

    def use_weight() : int64 => 1l << (3l * int64(min(depth, 8)))

    def override preVisitExprMakeBlock(expr : ExprMakeBlock const?) : void {
        roots |> insert(intptr(expr._block))
        calls ++
    }

    def override preVisitExprTryCatch(expr : ExprTryCatch const?) : void {
        roots |> insert(intptr(expr.try_block))
        roots |> insert(intptr(expr.catch_block))
        calls ++
    }

    //! a builtin with a handler compiles in place, and so does the range
    //! call a loop takes its ends from; every other call is one
    def override visitExprCall(expr : ExprCall const?) : void {
        wide_ops ||= expr._type.isWideVectorType
        for (arg in expr.arguments) {
            wide_ops ||= arg._type.isWideVectorType
        }
        return if (range_sources |> key_exists(intptr(expr)))
        let lowered = (expr.func != null && (expr.func.flags.builtIn || is_isa_verb(expr.func))
            && is_jit_intrinsic(expr.func, features, fuses, vecmath_fma))
        wide_ops ||= lowered && is_ymm_verb(expr.func, features)
        return if (lowered && !copies_unknown_size(expr))
        let das_call = expr.func != null && !expr.func.flags.builtIn
        //! nothing of the function runs after a call a return hands back
        return if (das_call && tail_calls |> key_exists(intptr(expr)))
        if (das_call && !empty(candidates) && takes_native_entry(expr.func)) {
            takes_last_reads(expr)
        }
        calls ++
        for (at in taken) {
            candidates[at].taken_after = calls
        }
        taken |> clear()
    }

    //! the whole number a constant node holds, -1 for any other node
    def constant_size(e : Expression const?) : int64 {
        return int64((e as ExprConstInt).value) if (e is ExprConstInt)
        return int64((e as ExprConstUInt).value) if (e is ExprConstUInt)
        return (e as ExprConstInt64).value if (e is ExprConstInt64)
        return int64((e as ExprConstUInt64).value) if (e is ExprConstUInt64)
        return -1l
    }

    //! true for a `memcpy`, a `memmove` or a `memset8` the emitter leaves
    //! to the runtime, a call: one whose size is not a constant, or is
    //! past what it copies in place
    def copies_unknown_size(expr : ExprCall const?) : bool {
        return false if (!expr.func.flags.builtIn || length(expr.arguments) != 3)
        let name = string(expr.func.name)
        return false if (name != "memcpy" && name != "memmove" && name != "memset8")
        return !copies_in_place(name, constant_size(expr.arguments[2]))
    }

    //! a literal of a dynamic array is sized by the runtime
    def override visitExprMakeArray(expr : ExprMakeArray const?) : void {
        if (expr.makeArrayOnHeap && expr._type.baseType == Type.tArray) {
            calls ++
        }
    }

    def override visitExprBreak(expr : ExprBreak const?) : void {
        if (!empty(over_iterator) && over_iterator[length(over_iterator) - 1]) {
            calls ++
        }
    }

    //! notes in `taken` each candidate whose latest read is an argument
    //! this call takes by value, with nothing that could read it again
    //! before the call is made: no call since the read, no other read at
    //! this tick of the clock, which an operand still waiting could be,
    //! and no loop open since its declaration, which would bring the
    //! read round again
    def takes_last_reads(expr : ExprCall const?) {
        for (arg, par in expr.arguments, expr.func.arguments) {
            continue if (par._type.flags.ref)
            let named = named_variable(arg)
            continue if (named == null)
            let at = slot_of?[intptr(named.variable)] ?? -1
            continue if (at < 0)
            let c = candidates[at]
            if (c.read_node == intptr(named) && c.read_calls == calls && c.tick_reads == 1
                    && c.read_loops == c.loops) {
                taken |> push(at)
            }
        }
    }

    def override preVisitExprReturn(expr : ExprReturn const?) : void {
        if (expr.subexpr != null) {
            note_tail_calls(expr.subexpr, tail_calls)
        }
    }

    //! a return from inside a loop over an iterator closes it on the way
    //! out, after its value is made
    def override visitExprReturn(expr : ExprReturn const?) : void {
        if (over_iterator |> has_value(true)) {
            calls ++
        }
    }

    def override visitExprInvoke(expr : ExprInvoke const?) : void {
        calls ++
    }

    def override visitExprNew(expr : ExprNew const?) : void {
        calls ++
    }

    def override visitExprMakeStruct(expr : ExprMakeStruct const?) : void {
        if (expr.constructor != null) {
            calls ++
        }
    }

    def override visitExprDelete(expr : ExprDelete const?) : void {
        calls ++
    }

    def override visitExprAscend(expr : ExprAscend const?) : void {
        calls ++
    }

    def override visitExprClone(expr : ExprClone const?) : void {
        calls ++
    }

    def override visitExprStringBuilder(expr : ExprStringBuilder const?) : void {
        calls ++
    }

    def override visitExprDebug(expr : ExprDebug const?) : void {
        calls ++
    }

    def override visitExprAssert(expr : ExprAssert const?) : void {
        calls ++
    }

    def override visitExprErase(expr : ExprErase const?) : void {
        calls ++
    }

    def override visitExprSetInsert(expr : ExprSetInsert const?) : void {
        calls ++
    }

    def override visitExprFind(expr : ExprFind const?) : void {
        calls ++
    }

    def override visitExprKeyExists(expr : ExprKeyExists const?) : void {
        calls ++
    }

    //! an operator the program defines is a call, and so is a builtin
    //! one on strings or on a handled type, and one on half floats
    //! that code built for `features` leaves to the runtime: every
    //! one without F16C, the remainder with it
    def operator_calls(func : Function const?; a, b : Expression const?; op : das_string) {
        let halves = half_lanes(a._type) != 0
        if (is_called_operator(func, a, b) || a._type.baseType == Type.tString
                || (halves && (!features.f16c || op == "%" || op == "%="))) {
            calls ++
        }
    }

    def override visitExprOp1(expr : ExprOp1 const?) : void {
        wide_ops ||= expr.subexpr._type.isWideVectorType
        operator_calls(expr.func, expr.subexpr, expr.subexpr, expr.op)
    }

    def override visitExprOp2(expr : ExprOp2 const?) : void {
        wide_ops ||= expr.left._type.isWideVectorType || expr.right._type.isWideVectorType
        operator_calls(expr.func, expr.left, expr.right, expr.op)
    }

    //! true for a wide variable that can live in a ymm register, as far
    //! as the variable itself says: `WideUses` looks at its uses
    def wide_wants_home(arg : Variable const?) : bool =>
        rides(features, arg._type) && !arg.flags.aliasCMRES && !arg.flags.init_via_move

    def override visitExprAt(expr : ExprAt const?) : void {
        if (expr.subexpr._type.baseType == Type.tTable) {
            calls ++
        }
    }

    def override visitExprSafeAt(expr : ExprSafeAt const?) : void {
        calls ++
    }

    def override preVisitExprForSource(expr : ExprFor const?; source : Expression const?;
                                       last : bool) : void {
        if (!is_range(source._type) && !source._type.isArray
            && source._type.baseType != Type.tArray) {
            //! an iterator is stepped by the runtime; a dynamic array is locked
            //! in place
            calls ++
            over_iterator[length(over_iterator) - 1] = true
        } elif (range_ends_direct(source)) {
            range_sources |> insert(intptr(source))
        }
    }

    def override preVisitExprBlock(blk : ExprBlock const?) : void {
        marks |> push(length(candidates))
        if (roots |> key_exists(intptr(blk))) {
            bodies |> push(intptr(blk))
        }
    }

    //! a statement of a block ends: a candidate that block declares and
    //! the statement used is needed up to here at least. One declared
    //! further out waits for the statement of its own block to end
    def override visitExprBlockExpression(blk : ExprBlock const?; expr : Expression const?) : void {
        clock ++
        let level = length(marks)
        var kept = 0
        for (at in touched) {
            if (candidates[at].depth == level) {
                candidates[at].last_at = clock
                candidates[at].last_calls = calls
                candidates[at].last_statement = intptr(expr)
            } elif (candidates[at].depth < level) {
                touched[kept++] = at
            }
        }
        touched |> resize(kept)
    }

    //! the scope of every candidate from `first` on that is still open
    //! ends: at the last statement that used it, or with `whole` at the
    //! end of the block, which is now
    def close_from(first : int; whole : bool) {
        for (i in range(first, length(candidates))) {
            var c & = unsafe(candidates[i])
            continue if (c.upto >= 0)
            if (whole || c.last_at < 0) {
                c.upto = clock
                c.call_free = calls == c.calls_at
                c.last_statement = 0ul
            } else {
                c.upto = c.last_at
                c.call_free = c.last_calls == c.calls_at
                //! one call in the scope, which took the variable's last read
                c.ends_in_call = (!c.call_free && c.taken_after == c.last_calls
                    && c.taken_after == c.calls_at + 1)
                c.call_free ||= c.ends_in_call
            }
        }
    }

    //! a block ends, and with it the scope of what it declares. A goto
    //! reaches only a label of a block around it, so a variable can be
    //! read again after its last statement only in a block that has a
    //! label of its own: there it is kept to the end of the block
    def override visitExprBlock(blk : ExprBlock const?) : void {
        let mark = marks[length(marks) - 1]
        marks |> pop()
        clock ++
        var has_label = false
        for (e in blk.list) {
            has_label ||= e is ExprLabel
        }
        //! the parameters live as long as the function's own block
        close_from(empty(marks) ? 0 : mark, has_label)
        if (!empty(bodies) && bodies[length(bodies) - 1] == intptr(blk)) {
            bodies |> pop()
        }
    }

    def override preVisitExprBlockFinal(blk : ExprBlock const?) : void {
        in_final ++
    }

    def override visitExprBlockFinal(blk : ExprBlock const?) : void {
        in_final --
    }

    def override preVisitExprLetVariable(expr : ExprLet const?; arg : Variable const?;
                                         lastArg : bool) : void {
        let wide = wide_wants_home(arg)
        wide_ops ||= arg._type.isWideVectorType
        return if (empty(marks) || !(wide || wants_home(arg)))
        wide_candidates += wide ? 1 : 0
        clock ++
        slot_of |> insert(intptr(arg), length(candidates))
        touched |> push(length(candidates))
        candidates |> push(Candidate(variable = intptr(arg),
                                     body = empty(bodies) ? 0ul : bodies[length(bodies) - 1],
                                     from = clock, weight = use_weight(),
                                     bits = wide ? 256 : home_bits(arg, false),
                                     depth = length(marks), wide = wide, loops = depth,
                                     fp = wide || (!arg._type.flags.ref
                                                   && lives_in_xmm(arg._type))))
    }

    //! the calls of a variable's own initializer come before it is live
    def override visitExprLetVariable(expr : ExprLet const?; arg : Variable const?;
                                      lastArg : bool) : void {
        let at = slot_of?[intptr(arg)] ?? -1
        if (at >= 0) {
            candidates[at].calls_at = calls
        }
    }

    //! a parameter that arrives in a register is a candidate for the
    //! whole function. It is not weighed for being declared: only its
    //! uses count
    def parameters(fun : Function?) {
        for (arg in fun.arguments) {
            let wide = wide_wants_home(arg)
            wide_ops ||= arg._type.isWideVectorType
            continue if (is_unread(fun, arg) || !(wide || wants_home(arg, true)))
            wide_candidates += wide ? 1 : 0
            slot_of |> insert(intptr(arg), length(candidates))
            candidates |> push(Candidate(variable = intptr(arg),
                                         bits = wide ? 256 : home_bits(arg, true), depth = 1,
                                         wide = wide,
                                         fp = wide || (!holds_address(arg, true)
                                                       && lives_in_xmm(arg._type))))
        }
    }

    def override visitExprVar(expr : ExprVar const?) : void {
        return if (!(expr.varFlags.local || expr.varFlags.argument) || empty(candidates))
        let at = slot_of?[intptr(expr.variable)] ?? -1
        if (at >= 0) {
            var c & = unsafe(candidates[at])
            c.weight += use_weight()
            c.reads ++
            if (c.read_tick != clock) {
                c.read_tick = clock
                c.tick_reads = 0
            }
            c.tick_reads ++
            c.read_node = intptr(expr)
            c.read_calls = calls
            c.read_loops = depth
            c.taken_after = -1
            //! a block body and an arm of a try reach a variable of the code
            //! around them through the frame
            let here = empty(bodies) ? 0ul : bodies[length(bodies) - 1]
            candidates[at].barred ||= in_final != 0 || candidates[at].body != here
            touched |> push(at)
        }
    }

    def override preVisitExprFor(expr : ExprFor const?) : void {
        depth ++
        for_marks |> push(length(candidates))
        over_iterator |> push(false)
    }

    //! the variable of a range source, and the address of the current
    //! element that the variable of an array source holds, is a candidate
    //! from the loop's start to its end. Each round steps it and tests
    //! it, which weighs as two uses at the loop's depth
    def override preVisitExprForVariable(expr : ExprFor const?; svar : Variable const?;
                                         last : bool) : void {
        var source = -1
        for (i in range(length(expr.iteratorVariables))) {
            if (intptr(expr.iteratorVariables[i]) == intptr(svar)) {
                source = i
            }
        }
        return if (source < 0 || source >= length(expr.sources) || !wants_home(svar))
        let over = expr.sources[source]._type
        let counts = is_range(over)
        let steps = (over.isArray || over.baseType == Type.tArray) && svar._type.flags.ref
        return if (counts ? svar._type.flags.ref : !steps)
        clock ++
        slot_of |> insert(intptr(svar), length(candidates))
        candidates |> push(Candidate(variable = intptr(svar),
                                     body = empty(bodies) ? 0ul : bodies[length(bodies) - 1],
                                     from = clock, weight = 2l * use_weight(),
                                     bits = home_bits(svar, false), calls_at = calls,
                                     counts = counts))
    }

    def override visitExprFor(expr : ExprFor const?) : void {
        depth --
        over_iterator |> pop()
        let mark = for_marks[length(for_marks) - 1]
        for_marks |> pop()
        clock ++
        close_from(mark, true)
    }

    def override preVisitExprWhile(expr : ExprWhile const?) : void {
        depth ++
        over_iterator |> push(false)
    }

    def override visitExprWhile(expr : ExprWhile const?) : void {
        depth --
        over_iterator |> pop()
    }

    //! a wide candidate with a use a register does not take lives in
    //! memory: a second walk of the function, made only when it has such
    //! candidates, finds them
    def keep_wide_in_memory(fun : Function?) {
        var uses = new WideUses()
        for (c in candidates) {
            if (c.wide) {
                uses.wide |> insert(c.variable)
            }
        }
        make_const_visitor(*uses) $(adapter) {
            visit(fun, adapter)
        }
        for (c in candidates) {
            c.barred ||= c.wide && uses.kept |> key_exists(c.variable)
        }
        unsafe {
            delete uses
        }
    }

    //! true when no candidate of `c`'s body that was given the register
    //! at `h` of HOMES holds it anywhere in `c`'s scope
    def is_free(c : Candidate; h : int; given, regs : array<int>) : bool {
        for (g, r in given, regs) {
            let o = candidates[g]
            if (r == h && o.body == c.body && o.from < c.upto && c.from < o.upto) return false
        }
        return true
    }

    //! candidate `i`, a float or a vector with no call in its scope,
    //! takes the first free xmm register from xmm15 down. They are
    //! numbered from 100 in `regs`, apart from the general ones
    def give_xmm(i : int; var given, regs : array<int>; var homes : table<uint64; Home>;
                 var pool_bodies, home_ends : table<uint64; int>; xmm_count : int) {
        let c = candidates[i]
        return if (own_body_only && c.body != 0ul)
        for (k in range(xmm_count)) {
            continue if (!is_free(c, 100 + k, given, regs))
            given |> push(i)
            regs |> push(100 + k)
            homes |> insert(c.variable,
                            Home(reg = c.wide ? ymm(15 - k) : xmm(15 - k), body = c.body,
                                 call_free = true, ends_at = c.ends_in_call ? c.read_node : 0ul))
            pool_bodies[c.body] |= xmm_home_bit(15 - k)
            if (c.last_statement != 0ul && !c.ends_in_call) {
                home_ends[c.last_statement] ++
            }
            return
        }
    }

    //! the heaviest candidate first, each takes a register no candidate
    //! of its body holds anywhere in its scope: with `call_free` a pool
    //! register when no call sits in that scope, else one every callee
    //! keeps, which a block body has from the second on
    def give(var homes : table<uint64; Home>; var kept_bodies : table<uint64; int>;
             var pool_bodies : table<uint64; int>; var home_ends : table<uint64; int>;
             call_free : bool; xmm_count : int) {
        return if (empty(candidates))
        var order <- [for (i in range(length(candidates))); i]
        if (length(order) > 1) {
            sort(order) <| cmp_by(-candidates[_].weight, _)
        }
        var given, regs : array<int>
        for (i in order) {
            let c = candidates[i]
            continue if (c.barred)
            var got = -1
            if (c.fp) {
                if (call_free && c.call_free) {
                    give_xmm(i, given, regs, homes, pool_bodies, home_ends, xmm_count)
                }
                continue
            }
            if (call_free && c.call_free) {
                for (h in range(KEPT_HOMES, length(HOMES))) {
                    if (is_free(c, h, given, regs)) {
                        got = h
                        break
                    }
                }
            }
            if (got < 0) {
                for (h in range(KEPT_HOMES)) {
                    let reg = HOMES[h]
                    //! a register no heavier variable of the body lives in costs the
                    //! body a save and a restore: one use does not pay for them
                    let saved_already = ((kept_bodies?[c.body] ?? 0) & (1 << reg)) != 0
                    continue if ((reg != 15 && c.body != 0ul) || (reg == 3 && !native)
                                 || (c.weight < 2l && !saved_already))
                    if (is_free(c, h, given, regs)) {
                        got = h
                        break
                    }
                }
            }
            continue if (got < 0)
            given |> push(i)
            regs |> push(got)
            let ends = got >= KEPT_HOMES && c.ends_in_call
            homes |> insert(c.variable,
                            Home(reg = gp(c.bits, HOMES[got]), body = c.body,
                                 call_free = got >= KEPT_HOMES,
                                 only_counts = c.counts && c.reads == 0,
                                 ends_at = ends ? c.read_node : 0ul))
            if (got < KEPT_HOMES) {
                kept_bodies[c.body] |= 1 << HOMES[got]
            } else {
                pool_bodies[c.body] |= 1 << got
                if (c.last_statement != 0ul && !ends) {
                    home_ends[c.last_statement] ++
                }
            }
        }
    }
}

//! plans `fun`: `homes` gets the register of each local variable that
//! lives in one, `kept_bodies` the registers a call leaves alone that
//! each body's variables live in and `pool_bodies` the pool registers
//! each body gives up, the function's own body as 0, `home_ends` by
//! statement how many variables in pool registers are needed no
//! longer once it ends. Without `call_free` no variable takes a pool
//! register; with `native` the function's parameters arrive in
//! registers and are planned with its variables; `features` are what
//! the code is built for and `fuses` is `function_fuses` of it. True
//! when the function works on wide vectors
def plan_homes(fun : Function?; var homes : table<uint64; Home>;
               var kept_bodies : table<uint64; int>;
               var pool_bodies : table<uint64; int>; var home_ends : table<uint64; int>;
               call_free, native : bool; xmm_count : int; xmm_own_body_only : bool;
               features : CpuFeatures; fuses, vecmath_fma : bool) : bool {
    var planner = new JitPlanner(native = native, own_body_only = xmm_own_body_only,
                                 features = features, fuses = fuses,
                                 vecmath_fma = vecmath_fma)
    if (native) {
        planner->parameters(fun)
    }
    make_const_visitor(*planner) $(adapter) {
        visit(fun, adapter)
    }
    if (planner.wide_candidates != 0) {
        planner->keep_wide_in_memory(fun)
    }
    planner->give(homes, kept_bodies, pool_bodies, home_ends, call_free, xmm_count)
    let wide_ops = planner.wide_ops
    unsafe {
        delete planner
    }
    return wide_ops
}
