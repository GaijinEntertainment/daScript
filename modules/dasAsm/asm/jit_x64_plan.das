options gen2
options indenting = 4

module jit_x64_plan shared public

require asm/asm_x64
require asm/jit_x64_frame
require asm/jit_x64_intrin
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
    depth : int
    last_at : int = -1
    last_calls : int
    last_statement : uint64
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
        return if (range_sources |> key_exists(intptr(expr)))
        if (expr.func == null || !expr.func.flags.builtIn || !is_jit_intrinsic(expr.func)) {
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

    //! an operator the program defines is a call, and so is a builtin one
    //! on strings
    def operator_calls(func : Function const?; operand : Expression const?) {
        if ((func != null && !func.flags.builtIn) || operand._type.baseType == Type.tString) {
            calls ++
        }
    }

    def override visitExprOp1(expr : ExprOp1 const?) : void {
        operator_calls(expr.func, expr.subexpr)
    }

    def override visitExprOp2(expr : ExprOp2 const?) : void {
        operator_calls(expr.func, expr.left)
    }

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
        return if (empty(marks) || !wants_home(arg))
        clock ++
        slot_of |> insert(intptr(arg), length(candidates))
        touched |> push(length(candidates))
        candidates |> push(Candidate(variable = intptr(arg),
                                     body = empty(bodies) ? 0ul : bodies[length(bodies) - 1],
                                     from = clock, weight = use_weight(),
                                     bits = home_bits(arg, false), depth = length(marks),
                                     fp = !arg._type.flags.ref && lives_in_xmm(arg._type)))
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
            continue if (!wants_home(arg, true))
            slot_of |> insert(intptr(arg), length(candidates))
            candidates |> push(Candidate(variable = intptr(arg), bits = home_bits(arg, true),
                                         depth = 1,
                                         fp = !holds_address(arg, true) && lives_in_xmm(arg._type)))
        }
    }

    def override visitExprVar(expr : ExprVar const?) : void {
        return if (!(expr.varFlags.local || expr.varFlags.argument) || empty(candidates))
        let at = slot_of?[intptr(expr.variable)] ?? -1
        if (at >= 0) {
            candidates[at].weight += use_weight()
            candidates[at].reads ++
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
        let mark = for_marks[length(for_marks) - 1]
        for_marks |> pop()
        clock ++
        close_from(mark, true)
    }

    def override preVisitExprWhile(expr : ExprWhile const?) : void {
        depth ++
    }

    def override visitExprWhile(expr : ExprWhile const?) : void {
        depth --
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
            homes |> insert(c.variable, Home(reg = xmm(15 - k), body = c.body, call_free = true))
            pool_bodies[c.body] |= xmm_home_bit(15 - k)
            if (c.last_statement != 0ul) {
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
            homes |> insert(c.variable,
                            Home(reg = gp(c.bits, HOMES[got]), body = c.body,
                                 call_free = got >= KEPT_HOMES,
                                 only_counts = c.counts && c.reads == 0))
            if (got < KEPT_HOMES) {
                kept_bodies[c.body] |= 1 << HOMES[got]
            } else {
                pool_bodies[c.body] |= 1 << got
                if (c.last_statement != 0ul) {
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
//! registers and are planned with its variables
def plan_homes(fun : Function?; var homes : table<uint64; Home>;
               var kept_bodies : table<uint64; int>;
               var pool_bodies : table<uint64; int>; var home_ends : table<uint64; int>;
               call_free, native : bool; xmm_count : int; xmm_own_body_only : bool) {
    var planner = new JitPlanner(native = native, own_body_only = xmm_own_body_only)
    if (native) {
        planner->parameters(fun)
    }
    make_const_visitor(*planner) $(adapter) {
        visit(fun, adapter)
    }
    planner->give(homes, kept_bodies, pool_bodies, home_ends, call_free, xmm_count)
    unsafe {
        delete planner
    }
}
