options gen2
options indenting = 4
options strict_smart_pointers = true
options _comment_hygiene = true
options stack = 1_048_576

module flatten shared private

//! Function flattening macro (cond-only).
//!
//! ``[flatten]`` on a function generates a semantically equivalent flattened
//! twin ``<name>_flat`` in which every user call is inlined away and all
//! control flow is lowered to predicated ``cond ? a : b`` selects (early
//! ``return`` becomes a runtime "live mask"). The output contains no user
//! calls and no branches — the form a branchless GPU-shader backend requires.
//!
//! The original function is left intact. ``apply`` declares the twin early so
//! its symbol exists for inference and callers; ``patch`` transforms the
//! twin's body across compiler re-infer passes.

require daslib/ast
require daslib/ast_boost
require daslib/templates_boost
require daslib/macro_boost
require daslib/rtti
require strings
require daslib/flatten_opt
require daslib/try_exits

// Phase token carried as the "phase" argument of the [flatten] annotation on
// the ORIGINAL function (which we own and may mutate in place). Cycle 1 lowers
// the twin and parks it at PHASE_LOWERED (then re-infers so call.func resolves);
// cycle 2 runs the post-infer select fold and parks at PHASE_FOLDED (re-infers
// again if it changed anything); the final cycle runs the shape scan and parks at
// PHASE_DONE so the entry never re-transforms.
let private PHASE_LOWERED = 1
let private PHASE_FOLDED = 2
let private PHASE_OPTIMIZED = 3
let private PHASE_FUSED = 4
let private PHASE_DONE = 999

let private FLATTEN_BARRIERS : table<string> <- {
    "tex2d", "noise"
}

let private STD_WHITELIST : table<string> <- {
    "min", "max", "abs", "clamp", "saturate", "sign", "floor", "ceil", "round", "trunc", "frac",
    "sqrt", "rsqrt", "pow", "exp", "exp2", "log", "log2",
    "sin", "cos", "tan", "asin", "acos", "atan", "atan2", "sincos",
    "radians", "degrees",
    "dot", "cross", "length", "normalize", "distance", "reflect", "refract",
    "hmin", "hmax", "hadd",
    "lerp", "mix", "step", "smooth_step", "rcp", "mad",
    "float", "float2", "float3", "float4", "int", "int2", "int3", "int4",
    "uint", "uint2", "uint3", "uint4"
}

let private ASSIGN_BASE : table<string; string> <- {
    "+=" => "+", "-=" => "-", "*=" => "*", "/=" => "/", "%=" => "%",
    "&=" => "&", "|=" => "|", "^=" => "^", "<<=" => "<<", ">>=" => ">>"
}

def private twin_name(func : FunctionPtr) : string => "{func.name}_flat"

def private set_flatten_phase(var args : AnnotationArgumentList; ph : int) {
    for (a in args) {
        if (a.name == "phase") {
            a.iValue = ph
            return
        }
    }
    args |> add_annotation_argument("phase", ph)
}

//! Default cap on the product of nested constant-loop iteration counts a twin may unroll
//! to — unrolling multiplies across nesting, so an unbounded deep nest blows the heap.
//! `[flatten(max_unroll=N)]` overrides per-function.
let public FLATTEN_MAX_UNROLL = 4096

struct private LoopMask {
    breakMaskName : string
    continueMaskName : string
}

class private FlatCtx {
    counter   : int
    liveName  : string
    retName   : string
    hasRet    : bool
    liveMayBeFalse : bool
    worklist  : array<string>
    takenNames : table<string>
    qualified : table<Variable?; string>
    loopMasks : array<LoopMask>
    whitelist : table<string>
    inlineListed : bool
    unrollFactor : int
    maxUnroll : int
    ok        : bool
    err      : string
}

def private fresh(var ctx : FlatCtx?; pfx : string) : string {
    let n = "{pfx}_{ctx.counter}"
    ctx.counter ++
    return n
}

def private contains(a : array<string>; s : string) : bool {
    for (x in a) {
        if (x == s) return true
    }
    return false
}

def private p_and(a, b : ExpressionPtr) : ExpressionPtr {
    if (a == null && b == null) return null
    if (a == null) return clone_expression(b)
    if (b == null) return clone_expression(a)
    return qmacro($e(a) && $e(b))
}

def private live_pred(ctx : FlatCtx?; structPred : ExpressionPtr; exclude : string = "") : ExpressionPtr {
    var acc : ExpressionPtr = null
    if (ctx.liveName != exclude) {
        acc = qmacro($i(ctx.liveName))
    }
    for (lm in ctx.loopMasks) {
        if (lm.breakMaskName != "" && lm.breakMaskName != exclude) {
            acc = acc == null ? qmacro($i(lm.breakMaskName)) : qmacro($e(acc) && $i(lm.breakMaskName))
        }
        if (lm.continueMaskName != "" && lm.continueMaskName != exclude) {
            acc = acc == null ? qmacro($i(lm.continueMaskName)) : qmacro($e(acc) && $i(lm.continueMaskName))
        }
    }
    if (structPred != null) {
        acc = acc == null ? clone_expression(structPred) : qmacro($e(acc) && $e(structPred))
    }
    return acc
}

def private may_be_skipped(ctx : FlatCtx?; structPred : ExpressionPtr) : bool {
    if (structPred != null || ctx.liveMayBeFalse) return true
    for (mask in ctx.loopMasks) {
        if (mask.breakMaskName != "" || mask.continueMaskName != "") return true
    }
    return false
}

def private emit_narrow(var out : array<ExpressionPtr>; name : string; term : ExpressionPtr) {
    if (term == null) {
        out |> push <| qmacro_expr(${ $i(name) = false; })
    } else {
        out |> push <| qmacro_expr(${ $i(name) = $i(name) && !($e(term)); })
    }
}

def private program_callee(e : ExpressionPtr) : Function? {
    var callee = (e is ExprCall ? (e as ExprCall).func
        : e is ExprOp1 ? (e as ExprOp1).func
        : e is ExprOp2 ? (e as ExprOp2).func : null)
    return callee == null || callee.flags.builtIn || callee.body == null ? null : callee
}

def private inlined_callee(ctx : FlatCtx?; e : ExpressionPtr) : Function? {
    var callee = program_callee(e)
    if (callee == null) return null
    if (ctx.inlineListed) return callee
    return key_exists(ctx.whitelist, simple_name(string(callee.name))) ? null : callee
}

def private as_user_call(e : ExpressionPtr) : ExprCall? {
    var callee = program_callee(e)
    var copy = clone_expression(e)
    if (copy is ExprCall) return copy as ExprCall
    var call = new ExprCall(at = e.at, name := callee.name, func = callee)
    if (copy is ExprOp1) {
        call.arguments |> push((copy as ExprOp1).subexpr)
    } else {
        call.arguments |> push((copy as ExprOp2).left)
        call.arguments |> push((copy as ExprOp2).right)
    }
    return call
}

def private bound_index(var ctx : FlatCtx?; index, fallback, structPred : ExpressionPtr;
                        var out : array<ExpressionPtr>) : ExpressionPtr {
    let indexN = fresh(ctx, "__flat_index")
    let pred = fallback == null ? null : live_pred(ctx, structPred)
    // a skipped access still needs a valid element: any one will do
    let value = pred == null ? index : qmacro($e(pred) ? $e(index) : $e(fallback))
    out |> push <| qmacro_expr(${ let $i(indexN) = $e(value); })
    return qmacro($i(indexN))
}

def private bind_indices(var ctx : FlatCtx?; var place : ExpressionPtr; structPred : ExpressionPtr;
                         var out : array<ExpressionPtr>) {
    var owner = place_owner(place)
    if (owner != null) {
        bind_indices(ctx, owner, structPred, out)
    }
    if (place is ExprAt) {
        var at = place as ExprAt
        let index = lift_expr(ctx, at.index, structPred, out)
        let keepsIndex = is_all_const(at.index) && !is_constant_out_of_bounds(at)
        let fallback = keepsIndex ? null : zero_const_of(at.index._type, at.at)
        at.index = bound_index(ctx, index, fallback, structPred, out)
    }
}

def private refuse_store(var ctx : FlatCtx?; callee : Function const?; ai : int) {
    ctx.ok = false
    ctx.err = ("flatten: '{callee.name}' writes through by-reference argument " +
        "'{callee.arguments[ai].name}'; the flattened twin cannot make that write - " +
        "use a value-returning form")
}

class private PointerFinder : AstVisitor {
    found : string
    def override preVisitExpression(e : ExpressionPtr) : void {
        if (found == "" && e._type != null && e._type.isPointer) {
            found = "{describe(e)}"
        }
    }
}

def private refuse_pointers(var ctx : FlatCtx?; fn : Function const?) : bool {
    var finder = new PointerFinder()
    make_visitor(*finder) $(adapter) {
        visit(fn.body, adapter)
    }
    let found = finder.found
    unsafe {
        delete finder
    }
    return false if (found == "")
    ctx.ok = false
    ctx.err = ("flatten: '{fn.name}' uses the pointer '{found}'; flatten takes " +
        "shader-like code, which has no pointers - pass the value or a reference")
    return true
}

def private hold_operand(var ctx : FlatCtx?; name : string; value, structPred : ExpressionPtr;
                         var out : array<ExpressionPtr>) {
    if (value is ExprVar) {
        out |> push <| qmacro_expr(${ let $i(name) = $e(value); })
        return
    }
    // the original does not compute a skipped value, which may panic
    let pred = live_pred(ctx, structPred)
    let zero = zero_const_of(value._type, value.at)
    if (zero != null) {
        out |> push <| qmacro_expr(${ let $i(name) = $e(pred) ? $e(value) : $e(zero); })
        return
    }
    var valueType = clone_type(value._type)
    valueType.flags.constant = false
    valueType.flags.ref = false
    out |> push <| qmacro_expr(${ var $i(name) : $t(valueType); })
    out |> push <| qmacro_expr(${ $i(name) = $e(pred) ? $e(value) : $i(name); })
}

def private guard_panicking(var ctx : FlatCtx?; var value : ExpressionPtr;
                            structPred : ExpressionPtr;
                            var out : array<ExpressionPtr>) : ExpressionPtr {
    if (!may_be_skipped(ctx, structPred) || !may_panic(value)) return value
    let pred = live_pred(ctx, structPred)
    if (expr_bt(value) == Type.tBool) return p_and(pred, value)
    let heldN = fresh(ctx, "__flat_held")
    hold_operand(ctx, heldN, value, structPred, out)
    return qmacro($i(heldN))
}

def private refuse_effect(var ctx : FlatCtx?; writer : string) {
    //! An expression of a flattened function is pure.
    if (!ctx.ok) return
    ctx.ok = false
    ctx.err = ("flatten: {writer} where a value is computed; an expression of a " +
        "[flatten] function is pure - make the write a statement of its own")
}

def private adds_a_key(at : ExprAt?) : bool =>
    at.subexpr._type != null && at.subexpr._type.isGoodTableType

def private table_element(var place : ExpressionPtr) : ExpressionPtr {
    if (place == null) return null
    if (place is ExprAt && adds_a_key(place as ExprAt)) return place
    return table_element(place_owner(place))
}

def private is_global_ref(expr : ExprVar?) : bool {
    let flags = expr.varFlags
    return expr.variable != null && !flags.local && !flags.argument && !flags._block
}

class private NameFinder : AstVisitor {
    locals : table<string>
    globals : table<Variable?>
    spelledWithModule : table<Variable?>
    functions : array<Function?>
    def override preVisitExprLet(expr : ExprLet?) : void {
        for (local in expr.variables) {
            locals |> insert("{local.name}")
        }
    }
    def override preVisitExprVar(expr : ExprVar?) : void {
        if (!is_global_ref(expr)) return
        globals |> insert(expr.variable)
        if (expr.name != expr.variable.name) {
            spelledWithModule |> insert(expr.variable)
        }
    }
    def override preVisitExpression(expr : ExpressionPtr) : void {
        var callee = program_callee(expr)
        if (callee != null && find_index(functions, callee) < 0) {
            functions |> push(callee)
        }
    }
}

def private find_names(var ctx : FlatCtx?; var func : FunctionPtr) {
    //! Fill `qualified`, the spelling of each global that shares its
    //! name with a local or is spelled with its module somewhere, and
    //! `takenNames`, the names a local cannot take in the whole twin.
    var finder = new NameFinder()
    for (arg in func.arguments) {
        finder.locals |> insert("{arg.name}")
        ctx.takenNames |> insert("{arg.name}")
    }
    finder.functions |> push(func)
    make_visitor(*finder) $(adapter) {
        var next = 0
        while (next < length(finder.functions)) {
            visit(finder.functions[next].body, adapter)
            next ++
        }
    }
    var mustQualify := finder.locals
    for (global in keys(finder.spelledWithModule)) {
        mustQualify |> insert("{global.name}")
    }
    for (global in keys(finder.globals)) {
        let name = "{global.name}"
        if (mustQualify |> key_exists(name)) {
            let owner = global._module
            let spelled = owner == compiling_module() ? "__" : "{owner.name}"
            ctx.qualified |> insert(global, "{spelled}::{name}")
        } else {
            ctx.takenNames |> insert(name)
        }
    }
    unsafe {
        delete finder
    }
}

def private qualify_globals(ctx : FlatCtx?; var body : ExpressionPtr) {
    var refs <- find_var_refs(body)
    for (varRef in refs) {
        continue if (!is_global_ref(varRef))
        ctx.qualified |> get(varRef.variable) $(spelled) {
            varRef.name := spelled
        }
    }
}

def private inline_call(var ctx : FlatCtx?; call : ExprCall?; structPred : ExpressionPtr; var out : array<ExpressionPtr>) : ExpressionPtr {
    let callee = call.func
    let mangledName = get_mangled_name(callee)
    if (ctx.worklist |> contains(mangledName)) {
        ctx.ok = false
        ctx.err = "flatten: recursion through '{callee.name}' cannot be flattened"
        return qmacro(0)
    }
    if (refuse_pointers(ctx, callee)) return qmacro(0)
    let liveN = fresh(ctx, "__flat_live")
    let isVoidCallee = callee.result.isVoid
    var subst : Template
    for (p, ai in callee.arguments, count()) {
        if ((p._type.flags.ref || p._type.isRefType) && store_base(call.arguments[ai]) != null) {
            var place = clone_expression(call.arguments[ai])
            let keyed = table_element(place)
            if (keyed != null) {
                refuse_effect(ctx, "'{describe(keyed)}', passed to '{callee.name}', may add a key")
            }
            bind_indices(ctx, place, structPred, out)
            subst |> replaceVariable(string(p.name), place)
            continue
        }
        if (writes_through_argument(callee, ai) && call.arguments[ai]._type.flags.ref) {
            refuse_store(ctx, callee, ai)
            return qmacro(0)
        }
        let argN = fresh(ctx, "__flat_arg")
        var lifted = lift_expr(ctx, call.arguments[ai], structPred, out)
        var held = guard_panicking(ctx, lifted, structPred, out)
        out |> push <| qmacro_expr(${ var $i(argN) = $e(held); })
        var value = qmacro($i(argN))
        value._type = clone_type(call.arguments[ai]._type)
        subst |> replaceVariable(string(p.name)) <| value
    }
    var seenLocals : array<string>
    let calleeLocals <- collect_let_names(callee.body)
    for (ln in calleeLocals) {
        if (!(seenLocals |> contains(ln))) {
            seenLocals |> push(ln)
            subst |> renameVariable(ln, fresh(ctx, "__flat_loc"))
        }
    }
    let seed = live_pred(ctx, structPred)
    out |> push <| qmacro_expr(${ var $i(liveN) = $e(seed); })
    var retN = ""
    if (!isVoidCallee) {
        retN = fresh(ctx, "__flat_ret")
        var crt = clone_type(callee.result)
        crt.flags.constant = false
        out |> push <| qmacro_expr(${ var $i(retN) : $t(crt); })
    }
    let savedLive = ctx.liveName
    let savedRet = ctx.retName
    let savedHas = ctx.hasRet
    let savedLiveMayBeFalse = ctx.liveMayBeFalse
    let skipped = may_be_skipped(ctx, structPred)
    var savedLoops <- ctx.loopMasks
    ctx.liveName = liveN
    ctx.retName = retN
    ctx.hasRet = !isVoidCallee
    ctx.liveMayBeFalse = skipped
    ctx.worklist |> push(mangledName)
    var cbody = clone_expression(callee.body)
    qualify_globals(ctx, cbody)
    subst |> apply_template(call.at, cbody, false)
    lower_list(ctx, cbody as ExprBlock, null, out)
    ctx.worklist |> pop()
    ctx.liveName = savedLive
    ctx.retName = savedRet
    ctx.hasRet = savedHas
    ctx.liveMayBeFalse = savedLiveMayBeFalse
    ctx.loopMasks <- savedLoops
    if (isVoidCallee) return null
    return qmacro($i(retN))
}

def private resizable_holder(var place : ExpressionPtr) : ExpressionPtr {
    if (place == null) return null
    var holder = place_owner(place)
    if (place is ExprAt && holder._type != null &&
            (holder._type.isGoodArrayType || holder._type.isGoodTableType)) {
        return holder
    }
    return resizable_holder(holder)
}

def private store_place(var ctx : FlatCtx?; target, structPred : ExpressionPtr;
                        var out : array<ExpressionPtr>) : ExpressionPtr {
    var place = clone_expression(target)
    if (store_base(target) == null) {
        refuse_statement(ctx, ("a store into '{describe(target)}', " +
            "which is not a part of a variable,"))
    }
    if (!ctx.ok || !may_panic(target)) return place
    let holder = resizable_holder(place)
    if (holder != null && may_be_skipped(ctx, structPred)) {
        ctx.ok = false
        ctx.err = ("flatten: a store into '{describe(holder)}', an array<T> or a table, " +
            "cannot be skipped in the flattened twin - use a fixed array")
    }
    bind_indices(ctx, place, structPred, out)
    return place
}

def private written_outside(steps : array<ExpressionPtr>) : string {
    //! A variable `steps` write and do not declare, "" when none.
    var stores = new MutCollect()
    var locals = new LetNameScan()
    make_visitor(*stores) $(adapter) {
        for (step in steps) {
            visit(step, adapter)
        }
    }
    make_visitor(*locals) $(adapter) {
        for (step in steps) {
            visit(step, adapter)
        }
    }
    let own <- {for (name in locals.names); name}
    var outside = ""
    for (name in keys(stores.names)) {
        if (!key_exists(own, name)) {
            outside = name
            break
        }
    }
    unsafe {
        delete stores
        delete locals
    }
    return outside
}

def private inline_value(var ctx : FlatCtx?; call : ExprCall?; structPred : ExpressionPtr;
                         var out : array<ExpressionPtr>) : ExpressionPtr {
    var steps : array<ExpressionPtr>
    var value = inline_call(ctx, call, structPred, steps)
    let outside = ctx.ok ? written_outside(steps) : ""
    if (outside != "") {
        let target = outside |> starts_with("__flat_") ? "a local of its caller" : "'{outside}'"
        refuse_effect(ctx, "'{call.func.name}' writes {target}")
    }
    out |> push_from(steps)
    return value
}

def private lift_operands(var ctx : FlatCtx?; operands : array<ExpressionPtr>;
                          structPred : ExpressionPtr;
                          var out : array<ExpressionPtr>) : array<ExpressionPtr> =>
    [for (operand in operands); lift_expr(ctx, operand, structPred, out)]

def private lift_expr(var ctx : FlatCtx?; e : ExpressionPtr; structPred : ExpressionPtr; var out : array<ExpressionPtr>) : ExpressionPtr {   // nolint:STYLE037,STYLE038 - exact-type `is` ladder, one arm per expression kind
    if (e == null) return null
    if (inlined_callee(ctx, e) != null) {
        return inline_value(ctx, as_user_call(e), structPred, out)
    }
    if (e is ExprCall) {
        let c = e as ExprCall
        let bname = string(c.name)
        if (key_exists(ctx.whitelist, simple_name(bname))) {
            for (ai in range(length(c.arguments))) {
                if (writes_through_argument(c.func, ai)) {
                    refuse_store(ctx, c.func, ai)
                    return clone_expression(e)
                }
            }
            var n = clone_expression(e)
            var o = n as ExprCall
            var values <- lift_operands(ctx, [for (a in o.arguments); a], structPred, out)
            for (ai in range(length(values))) {
                o.arguments[ai] = values[ai]
            }
            return n
        }
        if (is_all_const(e) && eval_to_const_supported(e._type)) {
            var n = clone_expression(e)
            var o = n as ExprCall
            var values <- lift_operands(ctx, [for (a in o.arguments); a], structPred, out)
            for (ai in range(length(values))) {
                o.arguments[ai] = values[ai]
            }
            return n
        }
        ctx.ok = false
        ctx.err = "flatten: builtin '{bname}' is not on the whitelist (not GPU-expressible / may have side effects)"
        return clone_expression(e)
    }
    if (e is ExprOp2) {
        var n = clone_expression(e)
        var o = n as ExprOp2
        let oe = e as ExprOp2
        if (oe.op == "&&" || oe.op == "||") {
            o.left = lift_expr(ctx, oe.left, structPred, out)
            let leftN = fresh(ctx, "__flat_c")
            var guard = oe.op == "&&" ? qmacro($i(leftN)) : qmacro(!$i(leftN))
            var steps : array<ExpressionPtr>
            o.right = lift_expr(ctx, oe.right, p_and(structPred, guard), steps)
            if (!empty(steps)) {
                let ran = p_and(live_pred(ctx, structPred), o.left)
                out |> push <| qmacro_expr(${ let $i(leftN) = $e(ran); })
                out |> push_from(steps)
                o.left = qmacro($i(leftN))
            }
            return n
        }
        o.left = lift_expr(ctx, oe.left, structPred, out)
        o.right = lift_expr(ctx, oe.right, structPred, out)
        return n
    }
    if (e is ExprOp1) {
        var n = clone_expression(e)
        var o = n as ExprOp1
        let oe = e as ExprOp1
        if (is_step_op(oe.op)) {
            refuse_effect(ctx, "'{describe(e)}' writes")
        }
        o.subexpr = lift_expr(ctx, oe.subexpr, structPred, out)
        return n
    }
    if (e is ExprOp3) {
        var n = clone_expression(e)
        var o = n as ExprOp3
        let oe = e as ExprOp3
        o.subexpr = lift_expr(ctx, oe.subexpr, structPred, out)
        let condN = fresh(ctx, "__flat_c")
        var steps : array<ExpressionPtr>
        o.left = lift_expr(ctx, oe.left, p_and(structPred, qmacro($i(condN))), steps)
        o.right = lift_expr(ctx, oe.right, p_and(structPred, qmacro(!$i(condN))), steps)
        if (!empty(steps)) {
            let ran = p_and(live_pred(ctx, structPred), o.subexpr)
            out |> push <| qmacro_expr(${ let $i(condN) = $e(ran); })
            out |> push_from(steps)
            o.subexpr = qmacro($i(condN))
        }
        return n
    }
    if (e is ExprField) {
        var n = clone_expression(e)
        var o = n as ExprField
        o.value = lift_expr(ctx, (e as ExprField).value, structPred, out)
        return n
    }
    if (e is ExprSwizzle) {
        var n = clone_expression(e)
        var o = n as ExprSwizzle
        o.value = lift_expr(ctx, (e as ExprSwizzle).value, structPred, out)
        return n
    }
    if (e is ExprCast) {
        var n = clone_expression(e)
        var o = n as ExprCast
        o.subexpr = lift_expr(ctx, (e as ExprCast).subexpr, structPred, out)
        return n
    }
    if (e is ExprAt) {
        var n = clone_expression(e)
        var o = n as ExprAt
        let oe = e as ExprAt
        if (adds_a_key(oe)) {
            refuse_effect(ctx, "'{describe(e)}' may add a key")
        }
        o.subexpr = lift_expr(ctx, oe.subexpr, structPred, out)
        o.index = lift_expr(ctx, oe.index, structPred, out)
        if (may_be_skipped(ctx, structPred) && is_constant_out_of_bounds(oe)) {
            let fallback = zero_const_of(oe.index._type, oe.at)
            o.index = bound_index(ctx, o.index, fallback, structPred, out)
        }
        return n
    }
    if (e is ExprMakeStruct) {
        var n = clone_expression(e)
        var o = n as ExprMakeStruct
        for (si in range(length(o.structs))) {
            for (fld in *(o.structs[si])) {
                fld.value = lift_expr(ctx, fld.value, structPred, out)
            }
        }
        return n
    }
    if (e is ExprMakeTuple) {
        var n = clone_expression(e)
        var o = n as ExprMakeTuple
        var values <- lift_operands(ctx, [for (v in o.values); v], structPred, out)
        for (vi in range(length(o.values))) {
            o.values[vi] = values[vi]
        }
        return n
    }
    if (e is ExprMakeArray) {
        var n = clone_expression(e)
        var o = n as ExprMakeArray
        var values <- lift_operands(ctx, [for (v in o.values); v], structPred, out)
        for (vi in range(length(o.values))) {
            o.values[vi] = values[vi]
        }
        o.constValues = false
        return n
    }
    if (e is ExprRef2Value) {
        var n = clone_expression(e)
        var o = n as ExprRef2Value
        o.subexpr = lift_expr(ctx, (e as ExprRef2Value).subexpr, structPred, out)
        return n
    }
    if (e is ExprInvoke) {
        refuse_statement(ctx, "invoke")
    }
    return clone_expression(e)
}

def private lower_value(var ctx : FlatCtx?; e : ExpressionPtr; structPred : ExpressionPtr; var out : array<ExpressionPtr>) : ExpressionPtr =>
    lift_expr(ctx, e, structPred, out)

def private refuse_statement(var ctx : FlatCtx?; kind : string) {
    if (!ctx.ok) return
    ctx.ok = false
    ctx.err = "flatten: {kind} cannot be flattened"
}

class private SafeMarker : AstVisitor {
    def override preVisitExpression(var e : ExpressionPtr) : void {
        e.genFlags.alwaysSafe = true
    }
}

def private marked_safe(body : ExpressionPtr) : ExpressionPtr {
    var copy = clone_expression(body)
    var marker = new SafeMarker()
    make_visitor(*marker) $(adapter) {
        visit(copy, adapter)
    }
    unsafe {
        delete marker
    }
    return copy
}

def private lower_expression_statement(var ctx : FlatCtx?; stmt : ExpressionPtr;
                                       structPred : ExpressionPtr;
                                       var out : array<ExpressionPtr>) {
    if (stmt is ExprAssume || stmt is ExprStaticAssert) return
    if (stmt is ExprTryCatch) {
        refuse_statement(ctx, "try / recover")
    } elif (stmt is ExprGoto || stmt is ExprLabel) {
        refuse_statement(ctx, "goto")
    } elif (stmt is ExprInvoke) {
        refuse_statement(ctx, "invoke")
    } elif (stmt is ExprAssert) {
        // the twin has no check; what a verify computes is still pure
        let check = stmt as ExprAssert
        if (check.isVerify && has_sideeffects(check.arguments[0])) {
            lower_value(ctx, check.arguments[0], structPred, out)
        }
    } elif (stmt is ExprCall || (stmt._type != null && !stmt._type.isVoid)) {
        let unread = lower_value(ctx, stmt, structPred, out)
        if (ctx.ok && unread._type != null && unread._type.isVoid) {
            refuse_statement(ctx, "'{describe(unread)}', a whitelisted call that returns nothing,")
        }
    } else {
        refuse_statement(ctx, "the statement '{describe(stmt)}'")
    }
}

def private is_local_reference(stmt : ExpressionPtr) : bool {
    if (!(stmt is ExprLet)) return false
    let locals = stmt as ExprLet
    return length(locals.variables) == 1 && locals.variables[0]._type.flags.ref
}

def private referred_place(var ctx : FlatCtx?; stmt, structPred : ExpressionPtr;
                           var out : array<ExpressionPtr>) : ExpressionPtr {
    let local = (stmt as ExprLet).variables[0]
    var place = clone_expression(local.init)
    if (store_base(place) == null) {
        refuse_statement(ctx, "'{local.name}', a reference to something other than a variable,")
    }
    let keyed = table_element(place)
    if (keyed != null) {
        refuse_effect(ctx, "'{local.name}', a reference to '{describe(keyed)}', may add a key")
    }
    if (ctx.ok && may_panic(place)) {
        bind_indices(ctx, place, structPred, out)
    }
    return place
}

def private free_name(var ctx : FlatCtx?; wanted : string) : string {
    var name = wanted
    while (ctx.takenNames |> key_exists(name)) {
        name = fresh(ctx, "{wanted}_")
    }
    return name
}

def private with_unique_locals(var ctx : FlatCtx?; blk : ExprBlock?) : ExprBlock const? {
    var renames : Template
    var anyTaken = false
    for (statement in blk.list) {
        continue if (!(statement is ExprLet))
        for (local in (statement as ExprLet).variables) {
            let name = "{local.name}"
            let own = free_name(ctx, name)
            ctx.takenNames |> insert(own)
            if (own != name) {
                renames |> renameVariable(name, own)
                anyTaken = true
            }
        }
    }
    return blk if (!anyTaken)
    var copy = clone_expression(blk)
    return apply_template(renames, blk.at, copy, false) as ExprBlock
}

def private lower_list(var ctx : FlatCtx?; blk : ExprBlock?; structPred : ExpressionPtr; var out : array<ExpressionPtr>) {
    if (!empty(blk.finalList)) {
        refuse_statement(ctx, "a finally section")
        return
    }
    var places : table<string; ExpressionPtr>
    for (s in with_unique_locals(ctx, blk).list) {
        let statement = empty(places) ? s : subst_consts(clone_expression(s), places)
        if (is_local_reference(statement)) {
            let name = "{(statement as ExprLet).variables[0].name}"
            places |> insert(name, referred_place(ctx, statement, structPred, out))
        } else {
            lower_stmt(ctx, statement, structPred, out)
        }
    }
}

def private lower_branch(var ctx : FlatCtx?; br : ExpressionPtr; structPred : ExpressionPtr; var out : array<ExpressionPtr>) {
    if (br is ExprBlock) {
        lower_list(ctx, br as ExprBlock, structPred, out)
    } else {
        lower_stmt(ctx, br, structPred, out)
    }
}

def private lower_loop_exit(var ctx : FlatCtx?; structPred : ExpressionPtr; var out : array<ExpressionPtr>; isBreak : bool) {
    if (empty(ctx.loopMasks)) {
        ctx.ok = false
        ctx.err = "flatten: internal error - {isBreak ? "break" : "continue"} outside a flattened loop"
        return
    }
    let lm = ctx.loopMasks[length(ctx.loopMasks) - 1]
    let nm = isBreak ? lm.breakMaskName : lm.continueMaskName
    if (nm == "") {
        ctx.ok = false
        ctx.err = "flatten: internal error - {isBreak ? "break" : "continue"} mask was not allocated"
        return
    }
    emit_narrow(out, nm, live_pred(ctx, structPred, nm))
}

def private typed_one(at : LineInfo; bt : Type) : ExpressionPtr {
    if (bt == Type.tInt) return new ExprConstInt(at = at, value = 1)
    if (bt == Type.tUInt) return new ExprConstUInt(at = at, value = 1u)
    if (bt == Type.tInt64) return new ExprConstInt64(at = at, value = 1l)
    if (bt == Type.tUInt64) return new ExprConstUInt64(at = at, value = 1ul)
    if (bt == Type.tFloat) return new ExprConstFloat(at = at, value = 1.0)
    if (bt == Type.tDouble) return new ExprConstDouble(at = at, value = 1.0lf)
    return null
}

def private lower_copy(var ctx : FlatCtx?; cp : ExprCopy?; structPred : ExpressionPtr;
                       var out : array<ExpressionPtr>) {
    let source = lower_value(ctx, cp.right, structPred, out)
    let place = store_place(ctx, cp.left, structPred, out)
    let pred = live_pred(ctx, structPred)
    out |> push <| qmacro_expr(${ $e(place) = $e(pred) ? $e(source) : $e(place); })
}

def private lower_update(var ctx : FlatCtx?; target : ExpressionPtr; op : string;
                         operand, structPred : ExpressionPtr; var out : array<ExpressionPtr>) {
    let place = store_place(ctx, target, structPred, out)
    var rhs = lower_value(ctx, operand, structPred, out)
    let pred = live_pred(ctx, structPred)
    var updated = new ExprOp2(at = target.at, op := op, left = clone_expression(place),
        right = rhs)
    out |> push <| qmacro_expr(${ $e(place) = $e(pred) ? $e(updated) : $e(place); })
}

def private lower_stmt(var ctx : FlatCtx?; stmt : ExpressionPtr; structPred : ExpressionPtr; var out : array<ExpressionPtr>) {   // nolint:STYLE037 - exact-type `is` ladder, one arm per statement kind
    if (stmt is ExprReturn) {
        let r = stmt as ExprReturn
        if (ctx.hasRet && r.subexpr != null) {
            let valExpr = lower_value(ctx, r.subexpr, structPred, out)
            let pred = live_pred(ctx, structPred)
            out |> push <| qmacro_expr(${ $i(ctx.retName) = $e(pred) ? $e(valExpr) : $i(ctx.retName); })
        }
        emit_narrow(out, ctx.liveName, live_pred(ctx, structPred, ctx.liveName))
        ctx.liveMayBeFalse = true
    } elif (stmt is ExprIfThenElse) {
        let ite = stmt as ExprIfThenElse
        let cN = fresh(ctx, "__flat_c")
        var lifted = lower_value(ctx, ite.cond, structPred, out)
        let cond = guard_panicking(ctx, lifted, structPred, out)
        out |> push <| qmacro_expr(${ let $i(cN) = $e(cond); })
        lower_branch(ctx, ite.if_true, p_and(structPred, qmacro($i(cN))), out)
        if (ite.if_false != null) {
            lower_branch(ctx, ite.if_false, p_and(structPred, qmacro(!$i(cN))), out)
        }
    } elif (stmt is ExprCopy) {
        lower_copy(ctx, stmt as ExprCopy, structPred, out)
    } elif (stmt is ExprLet) {
        var letClone = clone_expression(stmt)
        var lc = letClone as ExprLet
        for (v in lc.variables) {
            if (v.init != null) {
                var value = lower_value(ctx, v.init, structPred, out)
                v.init = guard_panicking(ctx, value, structPred, out)
            } else {
                v.init = zero_const_of(v._type, v.at)
            }
        }
        out |> push <| letClone
    } elif (stmt is ExprFor) {
        lower_for(ctx, stmt as ExprFor, structPred, out)
    } elif (stmt is ExprWhile) {
        ctx.ok = false
        ctx.err = "flatten: while loops are not supported; use a fixed range(N) or array-literal for loop"
    } elif (stmt is ExprBreak) {
        lower_loop_exit(ctx, structPred, out, true)
    } elif (stmt is ExprContinue) {
        lower_loop_exit(ctx, structPred, out, false)
    } elif (stmt is ExprMove || stmt is ExprClone) {
        ctx.ok = false
        ctx.err = "flatten: move (<-) / clone (:=) cannot be predicated; only copyable-value assignment is supported"
    } elif (inlined_callee(ctx, stmt) != null) {
        inline_call(ctx, as_user_call(stmt), structPred, out)
    } elif (program_callee(stmt) != null) {
        lower_expression_statement(ctx, stmt, structPred, out)
    } elif (stmt is ExprOp2 && key_exists(ASSIGN_BASE, "{(stmt as ExprOp2).op}")) {
        let o = stmt as ExprOp2
        let bop = ASSIGN_BASE?["{o.op}"] ?? ""
        lower_update(ctx, o.left, bop, o.right, structPred, out)
    } elif (stmt is ExprOp1 && ("{(stmt as ExprOp1).op}" == "++" || "{(stmt as ExprOp1).op}" == "--")) {
        let o = stmt as ExprOp1
        var one = typed_one(o.at, expr_bt(o.subexpr))
        if (one == null) {
            ctx.ok = false
            ctx.err = "flatten: {o.op} on {describe(o.subexpr._type)} cannot be predicated"
            return
        }
        let bop = "{o.op}" == "++" ? "+" : "-"
        lower_update(ctx, o.subexpr, bop, one, structPred, out)
    } elif (stmt is ExprBlock) {
        lower_list(ctx, stmt as ExprBlock, structPred, out)
    } elif (stmt is ExprWith) {
        lower_branch(ctx, (stmt as ExprWith).body, structPred, out)
    } elif (stmt is ExprUnsafe) {
        lower_branch(ctx, marked_safe((stmt as ExprUnsafe).body), structPred, out)
    } else {
        lower_expression_statement(ctx, stmt, structPred, out)
    }
}

class private LetNameScan : AstVisitor {
    names : array<string>
    def override preVisitExprLet(expr : ExprLet?) : void {
        for (v in expr.variables) {
            names |> push("{v.name}")   // nolint:PERF006,LINT019 -- macro-time, count is the (small) local set; PERF006 fires only in downstream compiles
        }
    }
}

def private collect_let_names(body : ExpressionPtr) : array<string> {
    var v = new LetNameScan()
    make_visitor(*v) $(adapter) {
        visit(body, adapter)
    }
    var result <- v.names
    unsafe {
        delete v
    }
    return <- result
}

def private for_source_substs(var ctx : FlatCtx?; src : Expression?; at : LineInfo) : array<ExpressionPtr> {
    var substs : array<ExpressionPtr>
    if (src is ExprConstRange) {
        for (i in (src as ExprConstRange).value) {
            var e : ExpressionPtr = new ExprConstInt(at = at, value = i, isConstLiteral = true,
                _type = new TypeDecl(baseType = Type.tInt))
            substs |> push(e)   // nolint:PERF006 -- macro-time, count is the (small) unroll bound
        }
    } elif (src is ExprConstURange) {
        for (i in (src as ExprConstURange).value) {
            var e : ExpressionPtr = new ExprConstUInt(at = at, value = i, isConstLiteral = true,
                _type = new TypeDecl(baseType = Type.tUInt))
            substs |> push(e)   // nolint:PERF006 -- macro-time, count is the (small) unroll bound
        }
    } else {
        var mk : ExprMakeArray? = null
        if (src is ExprMakeArray) {
            mk = src as ExprMakeArray
        } elif (src is ExprCall && !empty((src as ExprCall).arguments) &&
                (src as ExprCall).arguments[0] is ExprMakeArray) {
            mk = (src as ExprCall).arguments[0] as ExprMakeArray
        }
        if (mk == null) {
            ctx.ok = false
            ctx.err = "flatten: for loop source must be a constant range(N)/urange(N) or an array literal"
            return <- substs
        }
        substs <- [for (v in mk.values); clone_expression(v)]
    }
    return <- substs
}

def private reads_a_global(var element : ExpressionPtr) : bool {
    for (varRef in find_var_refs(element)) {
        return true if (is_global_ref(varRef))
    }
    return false
}

def private hold_changing_elements(var ctx : FlatCtx?; var elements : array<ExpressionPtr>;
                                   written : table<string>; structPred : ExpressionPtr;
                                   var out : array<ExpressionPtr>) {
    //! An array literal is built once, before the first iteration: an
    //! element that reads what the loop may write is held in a local.
    for (element in elements) {
        continue if (!reads_mutable(element, written) && !reads_a_global(element))
        let heldN = fresh(ctx, "__flat_elem")
        var lifted = lift_expr(ctx, element, structPred, out)
        var held = guard_panicking(ctx, lifted, structPred, out)
        out |> push <| qmacro_expr(${ let $i(heldN) = $e(held); })
        var read = qmacro($i(heldN))
        read._type = clone_type(element._type)
        element = read
    }
}

def private refuse_writing_elements(var ctx : FlatCtx?; elements : array<ExpressionPtr>;
                                    structPred : ExpressionPtr) {
    //! An element that no copy of the loop reads is still a value.
    var unread : array<ExpressionPtr>
    for (element in elements) {
        lift_expr(ctx, clone_expression(element), structPred, unread)
    }
}

def private lower_for(var ctx : FlatCtx?; efor : ExprFor?; structPred : ExpressionPtr; var out : array<ExpressionPtr>) {
    let nIter = length(efor.iterators)
    if (nIter == 0 || length(efor.sources) != nIter) {
        ctx.ok = false
        ctx.err = "flatten: a for loop needs one source per iterator"
        return
    }
    var perSource : array<array<ExpressionPtr>>
    perSource |> reserve(nIter)
    var count = -1
    let written <- collect_mutable(efor.body as ExprBlock)
    for (si in range(nIter)) {
        var s <- for_source_substs(ctx, efor.sources[si], efor.at)
        if (!ctx.ok) {
            return
        }
        refuse_writing_elements(ctx, s, structPred)
        hold_changing_elements(ctx, s, written, structPred, out)
        if (count >= 0 && length(s) != count) {
            ctx.ok = false
            ctx.err = "flatten: parallel for sources must all have the same length ({count} vs {length(s)})"
            return
        }
        count = length(s)
        perSource |> emplace(s)
    }
    let projected = int64(ctx.unrollFactor) * int64(count)
    if (projected > int64(ctx.maxUnroll)) {
        ctx.ok = false
        ctx.err = "flatten: loop unrolling exceeds max_unroll={ctx.maxUnroll} (would expand to {projected} iterations); reduce the range/nesting or raise [flatten(max_unroll=N)]"
        return
    }
    let savedFactor = ctx.unrollFactor
    ctx.unrollFactor = int(projected)
    let localNames <- collect_let_names(efor.body)
    let exits = scan_exits(efor.body)
    let hasBreak = exits.hasBreak
    let hasContinue = exits.hasContinue
    var pushed = false
    if (hasBreak || hasContinue) {
        var loopName = ""
        if (hasBreak) {
            loopName = fresh(ctx, "__flat_loop")
            out |> push <| qmacro_expr(${ var $i(loopName) = true; })
        }
        ctx.loopMasks |> push(LoopMask(breakMaskName = loopName, continueMaskName = ""))
        pushed = true
    }
    for (k in range(count)) {
        if (pushed && hasContinue) {
            let iterName = fresh(ctx, "__flat_iter")
            out |> push <| qmacro_expr(${ var $i(iterName) = true; })
            ctx.loopMasks[length(ctx.loopMasks) - 1].continueMaskName = iterName
        }
        var iblk = clone_expression(efor.body)
        var rules : Template
        for (vi in range(nIter)) {
            let van = "{efor.iterators[vi]}"
            remove_deref(van, iblk)
            rules |> replaceVariable(van) <| perSource[vi][k]
        }
        for (ln in localNames) {
            rules |> renameVariable(ln, free_name(ctx, "{ln}_{k}"))
        }
        apply_template(rules, efor.at, iblk, false)
        lower_branch(ctx, iblk, structPred, out)
        if (!ctx.ok) {
            if (pushed) {
                ctx.loopMasks |> pop()
            }
            ctx.unrollFactor = savedFactor
            return
        }
    }
    if (pushed) {
        ctx.loopMasks |> pop()
    }
    ctx.unrollFactor = savedFactor
}

[macro_function]
def public flatten_function(var func : FunctionPtr; whitelist : table<string>;
                            maxUnroll : int = FLATTEN_MAX_UNROLL;
                            inlineListed : bool = false) : FlatCtx? {
    //! Flatten `func` in place to branchless, call-free form, left
    //! uninferred. Calls in `whitelist` stay; with `inlineListed` only
    //! those with no body. Returns FlatCtx (`.ok`/`.err`).
    var ctx = new FlatCtx(counter = 0, liveName = "__flat_live", retName = "__flat_ret",
        hasRet = !func.result.isVoid, unrollFactor = 1, maxUnroll = maxUnroll,
        inlineListed = inlineListed, ok = true)
    ctx.whitelist := whitelist
    if (!(func.body is ExprBlock) || refuse_pointers(ctx, func)) return ctx
    find_names(ctx, func)
    let bodyBlk = func.body as ExprBlock
    ast_gc_collect_scope(func) {
        qualify_globals(ctx, func.body)
        var out : array<ExpressionPtr>
        out |> push <| qmacro_expr(${ var $i(ctx.liveName) = true; })
        if (ctx.hasRet) {
            var rt = clone_type(func.result)
            rt.flags.constant = false
            rt.flags.safeWhenUninitialized = true
            out |> push <| qmacro_expr(${ var $i(ctx.retName) : $t(rt); })
        }
        lower_list(ctx, bodyBlk, null, out)
        if (ctx.hasRet) {
            out |> push <| qmacro_expr(${ return $i(ctx.retName); })
        }
        if (ctx.ok) {
            dse_pass(out)
            copy_prop_pass(out)
            mask_const_prop_pass(out)
            dse_pass(out)
            ssa_rename_pass(out)
        }
        var newBody = new ExprBlock(at = func.body.at)
        for (s in out) {
            newBody.list |> emplace(s)
        }
        func.body = newBody
    }
    return ctx
}

[macro_function]
def public flatten_no_fast_math : bool {
    //! True when the COMPILING module sets `options _flatten_no_fast_math = true` — the user
    //! opt-out of flatten's value-changing rewrites; bit-exact passes ignore it. COMPILE-TIME ONLY
    //! (panics outside a compile): patch code reads it once, runtime tools pass their flag explicitly.
    return compiling_program()._options |> find_arg("_flatten_no_fast_math") ?as tBool ?? false
}

[macro_function]
def public flatten_expand_lerp : bool {
    //! True when the COMPILING module sets `options _flatten_expand_lerp = true` — opt-in lerp
    //! disassembly for backends WITHOUT a native lerp instruction (a native-lerp ISA only loses
    //! nodes to it). COMPILE-TIME ONLY: patch code reads it once, runtime tools pass their flag.
    return compiling_program()._options |> find_arg("_flatten_expand_lerp") ?as tBool ?? false
}

[macro_function]
def public flatten_hadd_pack_pairs : bool {
    //! True when the COMPILING module sets `options _flatten_hadd_pack_pairs = true` — pack width-2 horizontal sums (`a + b`) into `hadd2` too. The default packs width >=3 only: a width-2 pack is +1 node on a node-graph backend (a `combine2` with no offsetting add saved), but a win in cycles on a SIMD CPU backend. COMPILE-TIME ONLY: patch code reads it once, runtime tools pass their flag.
    return compiling_program()._options |> find_arg("_flatten_hadd_pack_pairs") ?as tBool ?? false
}

[macro_function]
def public flatten_fold(var func : FunctionPtr; no_fast_math : bool = false; expand_lerp : bool = false) : bool {
    //! Post-infer fold pass (delegates to `fold_body`): collapse `const ? a : b`, fold identities,
    //! drop pure self-assigns. Run AFTER re-inference; returns true if anything changed. Compile-time
    //! callers pass `flatten_no_fast_math()` / `flatten_expand_lerp()` to honor the module options.
    return fold_body(func, no_fast_math, expand_lerp)
}

[macro_function]
def public flatten_log_cse : bool {
    //! True when the COMPILING module sets `options _flatten_log_cse = true` — dump each twin's
    //! final CSE value-number cache (pure-subtree tally + const-minus shapes) after the optimize
    //! fixpoint. COMPILE-TIME ONLY: patch code reads it once, runtime tools pass their flag.
    return compiling_program()._options |> find_arg("_flatten_log_cse") ?as tBool ?? false
}

[macro_function]
def public flatten_optimize(var func : FunctionPtr; barriers : table<string>; no_fast_math : bool = false; log_cse : bool = false) : bool {
    //! Post-fold optimize pass (delegates to `flatten_preshade_cse`): hoist uniform subtrees to
    //! per-draw `_preshader_` lets + regroup const-minus sums toward live `C - x` twins + CSE-dedup
    //! + rcp-rewrite uniform divisions. After the `flatten_fold` fixpoint; `barriers` = sampler names.
    return flatten_preshade_cse(func, barriers, no_fast_math, log_cse)
}

[macro_function]
def public flatten_pack(var func : FunctionPtr; no_fast_math : bool = false) : bool {
    //! Scalar-packing map-reduce re-roll (delegates to `pack_map_reduce`): recognize an unrolled
    //! min/max reduction's N isomorphic scalar lanes and pack them into width-W vector ops + one
    //! horizontal reduce. Run PRE-fold (before `flatten_fold`); re-infer after. no_fast_math skips it.
    return pack_map_reduce(func, no_fast_math)
}

[macro_function]
def public flatten_fuse(var func : FunctionPtr; no_fast_math : bool = false; hadd_min_width : int = 3) : bool {
    //! PHASE_FUSED finishing pass (delegates to `fuse_body`): collapse same-vector lane sums into `dot(v, mask)`, independent scalar sums into `hadd` (groups of width [hadd_min_width..4]), re-pack ctor lane patterns, `a*b ± c` into mad, and the expanded lerp shape back into lerp.
    //! A round opens with `preshade_after_fuse` over call-free
    //! subtrees, and returns true when that hoists.
    let call_free <- { BARRIER_EVERY_CALL }
    return true if (preshade_after_fuse(func, call_free, no_fast_math))
    return fuse_body(func, no_fast_math, hadd_min_width)
}

[macro_function]
def public flatten_fuse(var func : FunctionPtr; barriers : table<string>; no_fast_math : bool;
                        hadd_min_width : int) : bool {
    //! `flatten_fuse` for a caller that holds the barrier set it gave
    //! `flatten_optimize`: the opening preshader round then takes
    //! every uniform subtree, calls included.
    return true if (preshade_after_fuse(func, barriers, no_fast_math))
    return fuse_body(func, no_fast_math, hadd_min_width)
}

def public flatten_opt_residuals(var func : FunctionPtr; no_fast_math : bool = false;
                                 hadd_min_width : int = 3) : array<string> {
    //! Completeness oracle for the optimize pass (delegates to `opt_residuals`): empty ⇒ the twin has no un-extracted uniform subtree, no un-CSE'd repeat, no un-rcp'd uniform division, no un-packed ctor lane pattern, no un-fused lane sum, no regroup-to-share miss.
    //! `hadd_min_width` MUST be the floor the `flatten_fuse` run used (`flatten_hadd_pack_pairs() ? 2 : 3`) — a floor-3 oracle over a floor-2 pass calls a unit with surviving width-2 misses complete.
    var res : array<string>
    ast_gc_guard() {
        res <- opt_residuals( // nolint:PERF030 - empty; guard fills once
            func, FLATTEN_BARRIERS, no_fast_math, hadd_min_width)
    }
    return <- res
}

class private FlatVerify : AstVisitor {
    sawBranch   : bool
    sawCall     : bool
    callName    : string
    def override preVisitExprIfThenElse(expr : ExprIfThenElse?) : void {
        sawBranch = true
    }
    def override preVisitExpression(e : ExpressionPtr) : void {
        let callee = program_callee(e)
        if (callee != null) {
            sawCall = true
            callName = "{callee.name}"
        }
    }
}

def private verify_flat(var twin : FunctionPtr) : string {
    var v = new FlatVerify()
    make_visitor(*v) $(adapter) {
        visit(twin.body, adapter)
    }
    var msg = ""
    if (v.sawBranch) {
        msg = "flatten: internal error - a branch (if/else) survived lowering in '{twin.name}'"
    } elif (v.sawCall) {
        msg = "flatten: internal error - user call '{v.callName}' survived lowering in '{twin.name}'"
    }
    unsafe {
        delete v
    }
    return msg
}

class private FoldResidualVisitor : AstVisitor {
    found : array<string>
    noFastMath : bool
    def override preVisitExprCall(expr : ExprCall?) : void {
        if (expr.func != null && expr.func.flags.builtIn && is_all_const(expr) && eval_to_const_supported(expr._type)) {
            found |> push("an unfolded all-const call '{expr.name}'")
        }
    }
    def override preVisitExprOp3(expr : ExprOp3?) : void {
        if (expr.subexpr is ExprConstBool) {
            found |> push("an unfolded const-condition select")
        }
    }
    def override preVisitExprOp2(var expr : ExprOp2?) : void {
        if (is_unfolded_identity_op2(expr)) {
            found |> push("an unfolded algebraic identity ('{expr.op}')")
        } elif (is_all_const(expr) && eval_to_const_supported(expr._type)) {
            found |> push("an unfolded all-const arithmetic ('{expr.op}')")
        } elif (has_scattered_consts(expr, noFastMath)) {
            found |> push("a scattered const chain ('{expr.op}') reassoc should gather")
        } elif (!noFastMath && is_unrcp_const_div(expr)) {
            found |> push("an un-rewritten const division ('x / C' should be 'x * (1/C)')")
        } elif (is_uncollapsed_splat_op2(expr)) {
            found |> push("an uncollapsed splat operand ('v {expr.op} floatN(s)' should use the scalar)")
        } elif (is_unkilled_ctor_zero_lane(expr, noFastMath)) {
            found |> push("an un-killed ctor lane under a zero const lane")
        }
    }
    def override preVisitExprOp1(expr : ExprOp1?) : void {
        if (expr.op == "!" && expr.subexpr is ExprConstBool) {
            found |> push("an unfolded constant '!'")
        } elif (expr.op == "!" && can_negate_bool(expr.subexpr, noFastMath)) {
            found |> push("an unfolded boolean inversion ('!' over a comparison / '!' / && / ||)")
        }
    }
    def override preVisitExprSwizzle(var expr : ExprSwizzle?) : void {
        if (is_unfolded_swizzle_lanes(expr)) {
            found |> push("an un-folded swizzle over decomposable lanes ('ctor(...).mask' should re-pack)")
        }
    }
}

def public flatten_fold_residuals(var func : FunctionPtr; no_fast_math : bool = false) : array<string> {
    //! Collect the const-foldable residuals left in `func`'s (post-flatten) body — empty means the
    //! fold is complete; reuses the exact predicates the macro's own fold uses (test/fuzzer facing).
    //! Pass `no_fast_math = true` for a unit compiled under `options _flatten_no_fast_math`.
    var res : array<string>
    if (func == null || func.body == null) {
        return <- res
    }
    ast_gc_guard() {
        var v = new FoldResidualVisitor()
        v.noFastMath = no_fast_math
        make_visitor(*v) $(adapter) {
            visit(func.body, adapter)
        }
        res <- v.found // nolint:PERF030 - empty local filled once by this guard
        unsafe {
            delete v
        }
        if (func.body is ExprBlock) {
            if (has_fusable_select_chain(func.body as ExprBlock)) {
                res |> push("an un-fused same-condition select chain (N selects should be 1)")
            }
            let constant = unpropagated_constant(func.body as ExprBlock)
            if (constant != "") {
                res |> push("a read of the local '{constant}', which only ever holds a literal")
            }
        }
    }
    return <- res
}

[function_macro(name="flatten")]
class FlattenAnnotation : AstFunctionAnnotation {
    //! ``[flatten]`` entry point.
    def override apply(var func : FunctionPtr; var group : ModuleGroup;
                       args : AnnotationArgumentList; var errors : das_string) : bool {
        let tn = twin_name(func)
        if (find_unique_function(compiling_module(), tn, true) == null) {
            var fn = clone_function(func)
            fn.name := tn
            fn.flags |= FunctionFlags.generated | FunctionFlags.exports
            while (fn.annotations |> length != 0) {
                fn.annotations |> erase(0)
            }
            compiling_module() |> add_function(fn)
        }
        return true
    }
    def override patch(var func : FunctionPtr; var group : ModuleGroup;
                       var args : AnnotationArgumentList; progArgs : AnnotationArgumentList; var errors : das_string;
                       var astChanged : bool&) : bool {
        if (is_in_lint_check()) return true
        let ph = args |> find_arg("phase") ?as tInt ?? -1
        if (ph == PHASE_DONE) return true
        var twin = find_unique_function(compiling_module(), twin_name(func), true)
        if (twin == null) {
            errors := "flatten: twin {twin_name(func)} was not declared"
            return false
        }
        if (ph != PHASE_LOWERED && ph != PHASE_FOLDED && ph != PHASE_OPTIMIZED && ph != PHASE_FUSED) {
            let maxUnroll = args |> find_arg("max_unroll") ?as tInt ?? FLATTEN_MAX_UNROLL
            let ctx = flatten_function(twin, STD_WHITELIST, maxUnroll, true)
            if (!ctx.ok) {
                errors := ctx.err
                return false
            }
            set_flatten_phase(args, PHASE_LOWERED)
            astChanged = true
            return true
        }
        if (ph == PHASE_LOWERED || ph == PHASE_FOLDED) {
            let folded = flatten_fold(twin, flatten_no_fast_math(), flatten_expand_lerp())
            set_flatten_phase(args, PHASE_FOLDED)
            if (folded) {
                astChanged = true
                return true
            }
            set_flatten_phase(args, PHASE_OPTIMIZED)
            if (flatten_optimize(twin, FLATTEN_BARRIERS, flatten_no_fast_math(), flatten_log_cse())) {
                astChanged = true
                return true
            }
        }
        let phNow = args |> find_arg("phase") ?as tInt ?? -1
        if (phNow == PHASE_OPTIMIZED || phNow == PHASE_FUSED) {
            set_flatten_phase(args, PHASE_FUSED)
            let width = flatten_hadd_pack_pairs() ? 2 : 3
            if (flatten_fuse(twin, FLATTEN_BARRIERS, flatten_no_fast_math(), width)) {
                astChanged = true
                return true
            }
        }
        let problem = verify_flat(twin)
        if (problem != "") {
            errors := problem
            return false
        }
        set_flatten_phase(args, PHASE_DONE)
        return true
    }
}
