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
        && !func.flags._lambda && !func.flags._generator && plain_annotations(func))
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
