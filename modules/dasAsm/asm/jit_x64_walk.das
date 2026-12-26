options gen2
options indenting = 4
options stack = 65536

module jit_x64_walk shared private !inscope

//! A file with `options _optimize_loops = true` gets the innermost
//! `for` loops of its functions rewritten when dasAsm compiles it:
//! memory reached at an index linear in the loop variable is reached
//! through a pointer that moves by the same step each pass.

require daslib/ast
require daslib/ast_boost
require daslib/rtti
require math
require strings

let private ASM_JIT_DRIVER = "just_in_time_x64_asm"

//! `times * factors`, and times the pass number when `has_pass`
struct private Term {
    times : int64
    has_pass : bool
    factors : array<ExprVar const?>
}

//! a sum of terms; not `ok` when the expression is no such sum
struct private Linear {
    ok : bool
    terms : array<Term>
}

//! memory at `base` plus `index` elements of `size` bytes
struct private Address {
    base : ExprVar const?
    index : Linear
    size : int
}

//! the pointer that walks for a group of accesses, which differ
//! from `origin` by a constant number of elements
struct private Walker {
    origin : Address
    variable : VariablePtr
}

//! bounds the work on a product of sums
let private MAX_TERMS = 16
let private MAX_FACTORS = 8
//! in elements of up to 2 KB: more bytes fit no 32-bit displacement
let private MAX_OFFSET_ELEMENTS = 1l << 20l

def private power_of(e : ExprVar const?; t : Term) : int {
    var power = 0
    for (f in t.factors) {
        power += f.variable == e.variable ? 1 : 0
    }
    return power
}

def private same_factors(a, b : Term) : bool {
    return false if (a.has_pass != b.has_pass || length(a.factors) != length(b.factors))
    for (f in a.factors) {
        return false if (power_of(f, a) != power_of(f, b))
    }
    return true
}

def private add_term(var sum : Linear; term : Term) {
    let same = find_index_if(sum.terms) $(t) => same_factors(t, term)
    if (same >= 0) {
        sum.terms[same].times += term.times
        if (sum.terms[same].times == 0l) {
            sum.terms |> erase(same)
        }
        return
    }
    return if (term.times == 0l)
    if (length(sum.terms) == MAX_TERMS) {
        sum.ok = false
        return
    }
    sum.terms |> push_clone(term)
}

def private linear_const(value : int64) : Linear {
    var res = Linear(ok = true)
    add_term(res, Term(times = value))
    return <- res
}

def private linear_sum(a, b : Linear; scale : int64) : Linear {
    return <- Linear() if (!a.ok || !b.ok)
    var res := a
    for (t in b.terms) {
        var term := t
        term.times *= scale
        add_term(res, term)
    }
    return <- res
}

def private linear_product(a, b : Linear) : Linear {
    return <- Linear() if (!a.ok || !b.ok)
    var res = Linear(ok = true)
    for (x in a.terms) {
        for (y in b.terms) {
            return <- Linear() if ((x.has_pass && y.has_pass)
                                   || length(x.factors) + length(y.factors) > MAX_FACTORS)
            var term := x
            term.times *= y.times
            term.has_pass ||= y.has_pass
            term.factors |> push_from(y.factors)
            add_term(res, term)
        }
    }
    return <- res
}

def private clone_read(e : ExprVar const?) : ExpressionPtr =>
    clone_expression(unsafe(reinterpret<Expression?>(e)))

def private constant_of(sum : Linear) : int64 {
    for (t in sum.terms) {
        return t.times if (!t.has_pass && empty(t.factors))
    }
    return 0l
}

def private growth_per_pass(sum : Linear) : Linear {
    var res = Linear(ok = true)
    for (t in sum.terms) {
        continue if (!t.has_pass)
        var term := t
        term.has_pass = false
        res.terms |> push_clone(term)
    }
    return <- res
}

def private fixed_part(sum : Linear) : Linear {
    var res = Linear(ok = true)
    for (t in sum.terms) {
        continue if (t.has_pass)
        res.terms |> push_clone(t)
    }
    return <- res
}

def private is_int64(t : TypeDecl const?) : bool => t.baseType == Type.tInt64 && !t.isArray

def private is_index_type(t : TypeDecl const?) : bool =>
    t != null && !t.isArray && (t.baseType == Type.tInt || t.baseType == Type.tInt64)

def private is_builtin_call(c : ExprCall const?; name : string; args : int) : bool {
    return (c.func != null && c.func.flags.builtIn && c.func.name == name
            && length(c.arguments) == args)
}

def private make_const(at : LineInfo; value : auto) : ExpressionPtr {
    var res = convert_to_expression(value, at)
    res._type = new TypeDecl(baseType = (typeinfo ast_typedecl(value)).baseType, at = at)
    return res
}

def private is_short_circuit(e : ExprOp2 const?) : bool =>
    e.op == "&&" || e.op == "||" || e.op == "&&=" || e.op == "||="

//! what one innermost loop holds
class private LoopScan : AstVisitor {
    loop : ExprFor?
    unsafe_deref : bool
    ok : bool = true
    declared : table<uint64; bool>
    //! the `let`s nothing can change later in the pass, as declared
    lets : array<Variable const?>
    held_sums : table<uint64; Linear>
    held_addresses : table<uint64; Address>
    touched : table<uint64; bool>
    accesses : array<Expression?>
    condition_depth : int
    conditional_accesses : array<Expression?>

    def override canVisitMakeBlockBody(expr : ExprMakeBlock?) : bool => false
    def override canVisitQuoteSubexpression(expr : ExprQuote?) : bool => false

    def override preVisitExprContinue(expr : ExprContinue?) : void {
        ok = false
    }

    def override preVisitExprLabel(expr : ExprLabel?) : void {
        ok = false
    }

    def override preVisitExprGoto(expr : ExprGoto?) : void {
        ok = false
    }

    def override preVisitExprTryCatch(expr : ExprTryCatch?) : void {
        ok = false
    }

    def override preVisitExprLetVariable(expr : ExprLet?; arg : VariablePtr;
                                         lastArg : bool) : void {
        declared |> insert(intptr(arg), true)
        if (arg.init != null && arg._type.flags.constant && !arg._type.flags.ref
            && !arg.flags.init_via_move) {
            lets |> push(arg)
        }
    }

    def override preVisitExprVar(expr : ExprVar?) : void {
        if (!expr.varFlags.r2v) {
            touched |> insert(intptr(expr.variable), true)
        }
    }

    def override preVisitExprAt(var expr : ExprAt?) : void {
        let t = expr.subexpr._type
        if (unsafe_deref && t.baseType == Type.tPointer && !t.flags.smartPtr) {
            add_access(expr)
        }
    }

    def override preVisitExprCall(var expr : ExprCall?) : void {
        if (is_builtin_call(expr, "i_das_ptr_add", 3)) {
            add_access(expr)
        }
    }

    def add_access(var expr : Expression?) {
        if (condition_depth == 0) {
            accesses |> push(expr)
        } else {
            conditional_accesses |> push(expr)
        }
    }

    def override preVisitExprIfThenElseIfBlock(expr : ExprIfThenElse?;
                                               ifBlock : ExpressionPtr) : void {
        condition_depth ++
    }

    def override visitExprIfThenElse(var expr : ExprIfThenElse?) : ExpressionPtr {
        condition_depth --
        return expr
    }

    def override preVisitExprOp3Left(expr : ExprOp3?; left : ExpressionPtr) : void {
        condition_depth ++
    }

    def override visitExprOp3(var expr : ExprOp3?) : ExpressionPtr {
        condition_depth --
        return expr
    }

    def override preVisitExprNullCoalescingDefault(expr : ExprNullCoalescing?;
                                                   defval : ExpressionPtr) : void {
        condition_depth ++
    }

    def override visitExprNullCoalescing(var expr : ExprNullCoalescing?) : ExpressionPtr {
        condition_depth --
        return expr
    }

    def override preVisitExprOp2Right(expr : ExprOp2?; right : ExpressionPtr) : void {
        condition_depth += is_short_circuit(expr) ? 1 : 0
    }

    def override visitExprOp2(var expr : ExprOp2?) : ExpressionPtr {
        condition_depth -= is_short_circuit(expr) ? 1 : 0
        return expr
    }

    //! works out each `let` once, after the ones it reads
    def hold_lets() {
        for (v in lets) {
            if (is_index_type(v._type)) {
                held_sums |> emplace(intptr(v), linear(v.init))
            } elif (v._type.baseType == Type.tPointer && v._type.firstType != null) {
                held_addresses |> emplace(intptr(v), address(v.init, v._type.firstType.sizeOf))
            }
        }
    }

    //! true when the loop leaves the value of `v` alone
    def stays(e : ExprVar const?) : bool {
        let v = e.variable
        return false if (v == null || v._type.flags.ref || e.varFlags._block)
        return true if (v._type.flags.constant)
        return ((e.varFlags.local || e.varFlags.argument) && !v.access_flags.access_addr
                && !key_exists(touched, intptr(v)))
    }

    //! the value of a variable of the loop: where its range starts, plus
    //! the number of the pass
    def counter(at : int) : Linear {
        let source = loop.sources[at]
        var from = Linear()
        if (source is ExprConstRange) {
            from <- linear_const(int64((source as ExprConstRange).value.x))
        } elif (source is ExprConstRange64) {
            from <- linear_const((source as ExprConstRange64).value.x)
        } elif (source is ExprCall) {
            let c = source as ExprCall
            if (is_builtin_call(c, "range", 1) || is_builtin_call(c, "range64", 1)) {
                if (!c.arguments[0]._type.isRange) {
                    from <- linear_const(0l)
                }
            } elif (is_builtin_call(c, "range", 2) || is_builtin_call(c, "range64", 2)) {
                from <- linear(c.arguments[0])
            }
        }
        if (from.ok) {
            add_term(from, Term(times = 1l, has_pass = true))
        }
        return <- from
    }

    def linear_variable(e : ExprVar const?) : Linear {
        let at = get_for_source_index(loop, e.variable)
        return <- counter(at) if (at >= 0)
        var res = Linear()
        if (key_exists(declared, intptr(e.variable))) {
            held_sums |> get(intptr(e.variable)) $(held) {
                res := held
            }
            return <- res
        }
        return <- res if (!stays(e))
        res.ok = true
        var term = Term(times = 1l)
        term.factors |> push(e)
        res.terms |> emplace(term)
        return <- res
    }

    def linear(e : Expression const?) : Linear {
        return <- Linear() if (!is_index_type(e._type))
        if (e is ExprConstInt64) {
            return <- linear_const((e as ExprConstInt64).value)
        } elif (e is ExprConstInt) {
            return <- linear_const(int64((e as ExprConstInt).value))
        } elif (e is ExprRef2Value) {
            return <- linear((e as ExprRef2Value).subexpr)
        } elif (e is ExprVar) {
            return <- linear_variable(e as ExprVar)
        } elif (e is ExprOp2) {
            let op = e as ExprOp2
            if (op.op == "+" || op.op == "-") {
                return <- linear_sum(linear(op.left), linear(op.right), op.op == "+" ? 1l : -1l)
            } elif (op.op == "*") {
                return <- linear_product(linear(op.left), linear(op.right))
            }
        } elif (e is ExprCall) {
            let c = e as ExprCall
            if (is_builtin_call(c, "int64", 1)) {
                return <- linear(c.arguments[0])
            }
        }
        return <- Linear()
    }

    //! where the pointer `e` points: a base the loop leaves alone and a
    //! number of elements of `size` bytes
    def address(e : Expression const?; size : int) : Address {
        if (e is ExprRef2Value) {
            return <- address((e as ExprRef2Value).subexpr, size)
        } elif (e is ExprVar) {
            let v = e as ExprVar
            if (key_exists(declared, intptr(v.variable))) {
                var res = Address()
                held_addresses |> get(intptr(v.variable)) $(held) {
                    if (held.size == size) {
                        res := held
                    }
                }
                return <- res
            }
            return <- Address() if (!stays(v))
            return <- Address(base = v, index <- Linear(ok = true), size = size)
        } elif (e is ExprCall) {
            let c = e as ExprCall
            let sub = is_builtin_call(c, "i_das_ptr_sub", 3)
            if ((sub || is_builtin_call(c, "i_das_ptr_add", 3)) && c.arguments[2] is ExprConstInt
                && (c.arguments[2] as ExprConstInt).value == size) {
                var res <- address(c.arguments[0], size)
                res.index <- linear_sum(res.index, linear(c.arguments[1]), sub ? -1l : 1l)
                return <- res
            }
        }
        return <- Address()
    }

    //! the address `node` reaches, not `ok` when no walker can follow
    //! it
    def reached(node : Expression const?) : Address {
        var res : Address
        if (node is ExprAt) {
            let at = node as ExprAt
            res <- address(at.subexpr, at.subexpr._type.firstType.sizeOf)
            res.index <- linear_sum(res.index, linear(at.index), 1l)
        } else {
            let stride = (node as ExprCall).arguments[2]
            if (stride is ExprConstInt) {
                res <- address(node, (stride as ExprConstInt).value)
            }
        }
        if (res.index.ok) {
            let moves <- growth_per_pass(res.index)
            res.index.ok = !empty(moves.terms)
        }
        return <- res
    }
}

//! puts the walkers in place of the pointer sums they follow
class private CallSwap : AstVisitor {
    swaps : table<uint64; ExpressionPtr>
    def override visitExprCall(var expr : ExprCall?) : ExpressionPtr {
        var res : ExpressionPtr = expr
        swaps |> get(intptr(expr)) $(var e) {
            res = e
        }
        return res
    }
}

class private SubtreeNodes : AstVisitor {
    inside : table<uint64; bool>
    def override preVisitExpression(expr : ExpressionPtr) : void {
        inside |> insert(intptr(expr), true)
    }
}

class private WalkLoops : AstVisitor {
    builtin : Module?
    holds_loop : array<bool>
    innermost : table<uint64; bool>
    unsafe_deref : bool
    next_walker : int
    changed : bool

    def override canVisitFunction(fun : Function?) : bool {
        return false if (fun.body == null || fun.moreFlags.isTemplate
                         || fun.moreFlags.requestNoJit)
        unsafe_deref = fun.flags.unsafeDeref
        next_walker = 0
        holds_loop |> clear()
        innermost |> clear()
        return true
    }

    def override canVisitMakeBlockBody(expr : ExprMakeBlock?) : bool => true
    def override canVisitQuoteSubexpression(expr : ExprQuote?) : bool => false

    def enter_loop() {
        for (l in holds_loop) {
            l = true
        }
        holds_loop |> push(false)
    }

    def override preVisitExprLetVariable(expr : ExprLet?; arg : VariablePtr;
                                         lastArg : bool) : void {
        if (starts_with(string(arg.name), "`walk`")) {
            next_walker ++
        }
    }

    def override preVisitExprFor(expr : ExprFor?) : void {
        enter_loop()
    }

    def override visitExprFor(var expr : ExprFor?) : ExpressionPtr {
        if (!back(holds_loop)) {
            innermost |> insert(intptr(expr), true)
        }
        holds_loop |> pop()
        return expr
    }

    def override preVisitExprWhile(expr : ExprWhile?) : void {
        enter_loop()
    }

    def override visitExprWhile(var expr : ExprWhile?) : ExpressionPtr {
        holds_loop |> pop()
        return expr
    }

    def override visitExprBlock(var blk : ExprBlock?) : ExpressionPtr {
        var at = 0
        while (at < length(blk.list)) {
            let e = blk.list[at]
            if (e is ExprFor && key_exists(innermost, intptr(e))) {
                var before : array<ExpressionPtr>
                walk(unsafe(reinterpret<ExprFor?>(e)), before)
                for (b in before) {
                    blk.list |> emplace(b, at)
                    at ++
                }
            }
            at ++
        }
        return blk
    }

    //! the overload whose second argument, or the only one, is of
    //! `arg_type`
    def builtin_overload(name : string; arity : int; arg_type : Type) : Function? {
        let deciding = min(arity, 2) - 1
        var res : Function?
        builtin |> for_each_function(name) $(fn) {
            if (res == null && length(fn.arguments) >= arity) {
                let t = fn.arguments[deciding]._type
                if (t.baseType == arg_type && !t.isArray) {
                    res = fn
                }
            }
        }
        return res
    }

    def make_call(at : LineInfo; name : string; arg_type : Type; var args : array<ExpressionPtr>;
                  result : TypeDeclPtr) : ExpressionPtr {
        var res = new ExprCall(at = at, name := name, _type = clone_type(result),
                               func = builtin_overload(name, length(args), arg_type))
        for (a in args) {
            res.arguments |> emplace_new(a)
        }
        res.genFlags.alwaysSafe = true
        return res
    }

    def make_op(at : LineInfo; op : string; var left, right : ExpressionPtr) : ExpressionPtr {
        return new ExprOp2(at = at, op := op, name := op, left = left, right = right,
                           func = builtin_overload(op, 2, Type.tInt64),
                           _type = new TypeDecl(baseType = Type.tInt64, at = at))
    }

    def read_variable(at : LineInfo; var v : VariablePtr; by_value : bool) : ExpressionPtr {
        var res = new ExprVar(at = at, name := v.name, variable = v, _type = clone_type(v._type))
        res.varFlags.local = true
        res.varFlags.r2v = by_value
        res._type.flags.ref = !by_value
        return res
    }

    //! an int64 of the value of `sum`, which has no pass in it
    def make_value(at : LineInfo; sum : Linear) : ExpressionPtr {
        var res : ExpressionPtr
        for (t in sum.terms) {
            var term : ExpressionPtr
            for (f in t.factors) {
                var value = clone_read(f)
                if (!is_int64(f._type)) {
                    var args <- [value]
                    value = make_call(at, "int64", Type.tInt, args,
                                      new TypeDecl(baseType = Type.tInt64, at = at))
                }
                term = term == null ? value : make_op(at, "*", term, value)
            }
            if (term == null || t.times != 1l) {
                var by = make_const(at, t.times)
                term = term == null ? by : make_op(at, "*", term, by)
            }
            res = res == null ? term : make_op(at, "+", res, term)
        }
        return res
    }

    def make_let(at : LineInfo; name : string; t : TypeDeclPtr; var init : ExpressionPtr;
                 var before : array<ExpressionPtr>) : VariablePtr {
        var held = clone_type(t)
        held.flags.ref = false
        held.flags.constant = false
        var res = new ExprLet(at = at, atInit = at)
        res.genFlags.alwaysSafe = true
        res.variables |> emplace_new() <| new Variable(at = at, name := name, _type = held,
            init = init, flags = VariableFlags.generated)
        before |> push(res)
        return res.variables[0]
    }

    //! the pointer `from` moved by `by` elements
    def make_sum(at : LineInfo; var from, by : ExpressionPtr; size : int) : ExpressionPtr {
        var args <- [from, by, make_const(at, size)]
        var t = clone_type(from._type)
        t.flags.ref = false
        return make_call(at, "i_das_ptr_add", Type.tInt64, args, t)
    }

    //! the statement that moves `w` one pass on. A step that is no
    //! constant is computed once, in bytes, in front of the loop
    def make_step(at : LineInfo; var w : Walker;
                  var before : array<ExpressionPtr>) : ExpressionPtr {
        let moves <- growth_per_pass(w.origin.index)
        let bytes <- linear_sum(Linear(ok = true), moves, int64(w.origin.size))
        var step = make_value(at, bytes)
        if (!(step is ExprConstInt64)) {
            let int64_type = new TypeDecl(baseType = Type.tInt64, at = at)
            var held = make_let(at, "{w.variable.name}`step", int64_type, step, before)
            step = read_variable(at, held, true)
        }
        var args <- [read_variable(at, w.variable, false), step, make_const(at, 1)]
        return make_call(at, "i_das_ptr_set_add", Type.tInt64, args,
                         new TypeDecl(baseType = Type.tVoid, at = at))
    }

    def find_walker(walkers : array<Walker>; a : Address) : int {
        for (w, at in walkers, count()) {
            continue if (w.origin.base.variable != a.base.variable || w.origin.size != a.size)
            let apart <- linear_sum(a.index, w.origin.index, -1l)
            continue if (!apart.ok)
            if (empty(apart.terms)
                || (length(apart.terms) == 1 && !apart.terms[0].has_pass
                    && empty(apart.terms[0].factors)
                    && abs(apart.terms[0].times) < MAX_OFFSET_ELEMENTS)) return at
        }
        return -1
    }

    def walk(var loop : ExprFor?; var before : array<ExpressionPtr>) {
        var body = loop.body as ExprBlock
        return if (!empty(body.finalList))
        var scan = new LoopScan(loop = loop, unsafe_deref = unsafe_deref)
        make_visitor(*scan) $(adapter) {
            visit(loop, adapter)
        }
        if (scan.ok && !empty(scan.accesses)) {
            scan->hold_lets()
            follow(*scan, body, before)
        }
        unsafe {
            delete scan
        }
    }

    def follow(var scan : LoopScan; var body : ExprBlock?; var before : array<ExpressionPtr>) {
        var walkers : array<Walker>
        var swap = new CallSwap()
        var rewritten = new SubtreeNodes()
        let unconditional = length(scan.accesses)
        scan.accesses |> push_from(scan.conditional_accesses)
        for (node, index in scan.accesses, count()) {
            continue if (key_exists(rewritten.inside, intptr(node)))
            var a <- scan->reached(node)
            continue if (!a.index.ok)
            var at = find_walker(walkers, a)
            continue if (at < 0 && index >= unconditional)
            make_visitor(*rewritten) $(adapter) {
                visit(node, adapter)
            }
            if (at < 0) {
                at = length(walkers)
                var w = Walker(origin := a)
                let first <- fixed_part(a.index)
                var start = clone_read(a.base)
                if (!empty(first.terms)) {
                    start = make_sum(node.at, start, make_value(node.at, first), a.size)
                }
                w.variable = make_let(node.at, "`walk`{next_walker}", a.base._type, start, before)
                next_walker ++
                walkers |> emplace(w)
            }
            let off = constant_of(a.index) - constant_of(walkers[at].origin.index)
            var by = make_const(node.at, off)
            var p = read_variable(node.at, walkers[at].variable, true)
            if (node is ExprAt) {
                var e = unsafe(reinterpret<ExprAt?>(node))
                e.subexpr = p
                e.index = by
            } else {
                swap.swaps |> insert(intptr(node), off == 0l ? p : make_sum(node.at, p, by, a.size))
            }
        }
        if (!empty(swap.swaps)) {
            make_visitor(*swap) $(adapter) {
                visit(body, adapter)
            }
        }
        for (w in walkers) {
            body.list |> emplace_new(make_step(w.variable.at, w, before))
        }
        changed ||= !empty(walkers)
        unsafe {
            delete swap
            delete rewritten
        }
    }
}

[optimization_macro(name = "walk_loops"), arch(at = "../ARCHITECTURE.md#loop-walk")]
class private WalkLoopsMacro : AstPassMacro {
    def override apply(prog : ProgramPtr; mod : Module?) : bool {
        let asked = (prog._options |> find_arg("_optimize_loops")) ?as tBool ?? false
        return false if (!asked || get_jit_driver(prog) != ASM_JIT_DRIVER)
        var v = new WalkLoops()
        v.builtin = find_module(prog, "$")
        make_visitor(*v) $(adapter) {
            visit_module(prog, adapter, mod)
        }
        let changed = v.changed
        unsafe {
            delete v
        }
        return changed
    }
}
