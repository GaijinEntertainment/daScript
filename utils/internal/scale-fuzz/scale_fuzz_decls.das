options gen2
options indenting = 4

module scale_fuzz_decls private

require daslib/ast
require daslib/ast_boost
require daslib/templates_boost
require strings
require daslib/strings_boost

class private UncopyableFinder : AstVisitor {
    returns : bool
    found : bool
    def override preVisitExprLabel(expr : ExprLabel?) : void {
        found = true
    }
    def override preVisitExprGoto(expr : ExprGoto?) : void {
        found = true
    }
    def override preVisitExprReturn(expr : ExprReturn?) : void {
        found ||= returns
    }
    def override preVisitExprDelete(expr : ExprDelete?) : void {
        found = true
    }
}

def public has_uncopyable(var stmt : ExpressionPtr; returns : bool) : bool {
    var finder = new UncopyableFinder(returns = returns)
    make_visitor(*finder) $(adapter) {
        stmt = visit(stmt, adapter)
    }
    let found = finder.found
    unsafe {
        delete finder
    }
    return found
}

def public user_shaped(func : FunctionPtr) : bool =>
    plain_annotations(func) && (!func.flags.generated || func.flags._lambda)

def public plain_annotations(func : FunctionPtr) : bool {
    for (ann in func.annotations) {
        let name = string(ann.annotation.name)
        return false if (name != "export" && name != "test" && name != "unused_argument")
    }
    return true
}

def private copyable_function(func : FunctionPtr) : bool {
    return (func.body != null && !func.flags.builtIn && !func.flags.generated
        && func.fromGeneric == null && !func.flags.isClassMethod
        && !func.flags.init && !func.flags.shutdown
        && !func.flags._lambda && !func.flags._generator && plain_annotations(func)
        && !is_copy(string(func.name)))
}

def public copy_functions(var mod : Module?; copies : int) : int {
    var originals : array<FunctionPtr>
    for_each_function(mod, "") $(var func) {
        originals |> push(func) if (copyable_function(func))
    }
    var added = 0
    for (func in originals) {
        for (k in range(copies)) {
            var copy <- clone_function(func)
            copy.name := "{func.name}_scale{k + 1}"
            copy.not_inferred()
            added += mod |> add_function(copy) ? 1 : 0
        }
    }
    return added
}

def private copyable_structure(st : StructurePtr; parents : table<Structure?>) : bool =>
    (!st.flags.isClass && !st.flags.generated && !st.flags.isTemplate && st.parent == null
        && empty(st.annotations) && !key_exists(parents, st) && !is_copy(string(st.name)))

def private plain_structures(var mod : Module?) : array<StructurePtr> {
    var all : array<StructurePtr>
    var inscope parents : table<Structure?>
    for_each_structure(mod) $(var st) {
        all |> push(st)
        parents |> insert(st.parent) if (st.parent != null)
    }
    return <- [for (st in all); st; where copyable_structure(st, parents)]
}

def public is_copy(name : string) : bool => find(name, "_scale") >= 0

def public copy_structures(var mod : Module?; copies : int) : int {
    var originals <- plain_structures(mod)
    var added = 0
    for (st in originals) {
        for (k in range(copies)) {
            var copy <- clone_structure(st)
            copy.name := "{st.name}_scale{k + 1}"
            added += mod |> add_structure(copy) ? 1 : 0
        }
    }
    return added
}

def public copy_fields(var mod : Module?; copies : int) : int {
    var targets <- plain_structures(mod)
    var added = 0
    for (st in targets) {
        let count = length(st.fields)
        for (fi in range(count)) {
            continue if (length(st.fields[fi].annotation) > 0)
            for (k in range(copies)) {
                let name = "{st.fields[fi].name}_scale{k + 1}"
                let src = st.fields[fi].init
                var init : Expression? = src != null ? clone_expression(src) : null
                st |> add_structure_field(name, clone_type(st.fields[fi]._type), init)
                st.fields[length(st.fields) - 1].flags = st.fields[fi].flags
                added++
            }
        }
    }
    return added
}

def public copy_globals(var mod : Module?; copies : int) : int {
    var originals : array<VariablePtr>
    for_each_global(mod) $(var value) {
        if (!value.flags.generated && empty(value.annotation) && !is_copy(string(value.name))) {
            var init : ExpressionPtr = value.init
            originals |> push(value) if (init == null || !has_uncopyable(init, false))
        }
    }
    var added = 0
    for (value in originals) {
        for (k in range(copies)) {
            var copy <- clone_variable(value)
            copy.name := "{value.name}_scale{k + 1}"
            added += mod |> add_variable(copy) ? 1 : 0
        }
    }
    return added
}

class private CallFinder : AstVisitor {
    found : bool
    def override preVisitExprCall(expr : ExprCall?) : void {
        found = true
    }
    def override preVisitExprInvoke(expr : ExprInvoke?) : void {
        found = true
    }
}

def private has_call(var expr : ExpressionPtr) : bool {
    var finder = new CallFinder()
    make_visitor(*finder) $(adapter) {
        expr = visit(expr, adapter)
    }
    let found = finder.found
    unsafe {
        delete finder
    }
    return found
}

def private is_lane_copy(expr : ExprOp2?) : bool => expr.at.column >= 1000u

class private ExprGrower : AstVisitor {
    copies : int
    depth : int
    grown : int
    def growable(expr : ExprOp2?) : bool {
        return false if (expr.op != "+" && expr.op != "-" && expr.op != "*"
            || expr._type == null || expr.left._type == null || expr.right._type == null)
        let bt = expr._type.baseType
        return (expr._type.isNumeric && !expr._type.isRef && !expr._type.isVectorType
            && expr.left._type.baseType == bt && expr.right._type.baseType == bt)
    }
    def override preVisitExprOp2(expr : ExprOp2?) : void {
        depth++
    }
    def override visitExprOp2(var expr : ExprOp2?) : ExpressionPtr {
        depth--
        var whole : ExpressionPtr = expr
        return <- expr if (depth != 0 || !growable(expr) || is_lane_copy(expr)
            || has_uncopyable(whole, false) || has_call(whole))
        var res : ExpressionPtr = expr
        for (_k in range(copies)) {
            res = new ExprOp2(at = expr.at, op := expr.op, left = res,
                right = clone_expression(expr))
        }
        grown++
        return <- res
    }
}

def public grow_expressions(var func : FunctionPtr; copies : int) : int {
    var grower = new ExprGrower(copies = copies)
    make_visitor(*grower) $(adapter) {
        visit(func, adapter)
    }
    let grown = grower.grown
    unsafe {
        delete grower
    }
    if (grown > 0) {
        func.not_inferred()
    }
    return grown
}

def public chain_structures(var mod : Module?; copies : int) : int {
    var originals <- plain_structures(mod)
    var added = 0
    for (st in originals) {
        var prev : Structure? = st
        for (k in range(copies)) {
            var copy <- clone_structure(st)
            copy.name := "{st.name}_scale_chain{k + 1}"
            var link <- new TypeDecl(at = st.at, baseType = Type.tStructure, structType = prev)
            copy |> add_structure_field("scale_prev", link, null)
            prev = copy
            added += mod |> add_structure(copy) ? 1 : 0
        }
    }
    return added
}

enum private Forward {
    none
    copy
    move
}

class private ValueReturnFinder : AstVisitor {
    value : bool
    moves : bool
    def override preVisitExprReturn(expr : ExprReturn?) : void {
        value ||= expr.subexpr != null
        moves ||= expr.returnFlags.moveSemantics
    }
}

def private forward_kind(var func : FunctionPtr) : Forward {
    if (!func.result.isAuto) {
        return Forward.none if (func.result.isVoid)
        return func.result.canCopy ? Forward.copy : Forward.move
    }
    var finder = new ValueReturnFinder()
    make_visitor(*finder) $(adapter) {
        visit(func, adapter)
    }
    let kind = !finder.value ? Forward.none : finder.moves ? Forward.move : Forward.copy
    unsafe {
        delete finder
    }
    return kind
}

def private forward_to(var func : FunctionPtr; target : string; kind : Forward) {
    var call = new ExprCall(at = func.at, name := target)
    for (arg in func.arguments) {
        call.arguments |> emplace_new <| new ExprVar(at = func.at, name := arg.name)
    }
    var body = new ExprBlock(at = func.at)
    if (kind != Forward.none) {
        var ret = new ExprReturn(at = func.at, subexpr = call)
        ret.returnFlags.moveSemantics = kind == Forward.move
        body.list |> emplace_new(ret)
    } else {
        body.list |> emplace_new(call)
    }
    func.body = body
    func.not_inferred()
}

def private chain_one(var mod : Module?; var func : FunctionPtr; tag : string; copies : int;
                      generic : bool) : int {
    let kind = forward_kind(func)
    var added = 0
    for (k in range(1, copies + 1)) {
        var link <- clone_function(func)
        link.name := "{tag}{k}"
        if (k < copies) {
            forward_to(link, "{tag}{k + 1}", kind)
        } else {
            link.not_inferred()
        }
        let ok = generic ? mod |> add_generic(link) : mod |> add_function(link)
        added += ok ? 1 : 0
    }
    forward_to(func, "{tag}1", kind)
    return added
}

def public chain_functions(var mod : Module?; copies : int) : int {
    var originals, instances : array<FunctionPtr>
    for_each_function(mod, "") $(var func) {
        if (is_copy(string(func.name))) {
            pass
        } elif (copyable_function(func)) {
            originals |> push(func)
        } elif (func.fromGeneric != null && func.body != null && func.fromGeneric._module == mod) {
            instances |> push(func)
        }
    }
    var generics : array<FunctionPtr>
    for_each_generic(mod) $(var func) {
        if (func.body != null && plain_annotations(func) && !func.flags.isClassMethod
                && !is_copy(string(func.name))) {
            generics |> push(func)
        }
    }
    var added = 0
    for (index, func in count(), originals) {
        added += chain_one(mod, func, "{func.name}_scale_chain{index}_", copies, false)
    }
    var tags : table<Function?; string>
    for (index, func in count(), generics) {
        let tag = "{func.name}_scale_chain_generic{index}_"
        added += chain_one(mod, func, tag, copies, true)
        tags[func] = tag
    }
    for (inst in instances) {
        let tag = tags?[inst.fromGeneric] ?? ""
        forward_to(inst, "{tag}1", forward_kind(inst)) if (!empty(tag))
    }
    return added
}
