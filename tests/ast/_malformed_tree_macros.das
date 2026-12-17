options gen2
options no_aot

// Fixtures for the failed_* tests: each macro either malforms the
// tree or raises an error on a valid one, and the compile must still
// fail. The trigger is a call or function name in the test source, so
// one module serves all the tests.

module _malformed_tree_macros

require daslib/ast
require daslib/ast_boost
require daslib/templates_boost
require strings

def find_named_source(expr : ExprFor?; nm : string) : int {
    for (index, src in count(), expr.sources) {
        if (src is ExprCall) {
            if ((src as ExprCall).name == nm) {
                return index
            }
        }
    }
    return -1
}

def rewrite_to_range(var new_for : ExprFor?; expr : ExprFor?; idx : int) {
    let src_call = expr.sources[idx] as ExprCall
    var range_call = new ExprCall(at = src_call.at, name := "range")
    for (a in src_call.arguments) {
        range_call.arguments |> emplace_new <| clone_expression(a)
    }
    new_for.sources[idx] = range_call
    new_for.iteratorVariables |> clear()
}

// iteratorsAt/iteratorsAka left shorter than iterators (silent OOB before the guard)
[for_loop_macro(name=short_iters_loop)]
class ShortItersLoop : AstForLoopMacro {
    def override visitExprFor(prog : ProgramPtr; mod : Module?; expr : ExprFor?) : ExpressionPtr {
        if (is_in_completion()) return default<ExpressionPtr>
        let idx = find_named_source(expr, "short_iters_range")
        if (idx == -1) return default<ExpressionPtr>
        var new_for_e = clone_expression(expr)
        var new_for = new_for_e as ExprFor
        rewrite_to_range(new_for, expr, idx)
        new_for.iteratorsAka |> clear()
        new_for.iteratorsAt |> clear()
        return new_for_e
    }
}

// for loop with null body
[for_loop_macro(name=nobody_loop)]
class NobodyLoop : AstForLoopMacro {
    def override visitExprFor(prog : ProgramPtr; mod : Module?; expr : ExprFor?) : ExpressionPtr {
        if (is_in_completion()) return default<ExpressionPtr>
        let idx = find_named_source(expr, "nobody_range")
        if (idx == -1) return default<ExpressionPtr>
        var new_for_e = clone_expression(expr)
        var new_for = new_for_e as ExprFor
        rewrite_to_range(new_for, expr, idx)
        new_for.body = default<ExpressionPtr>
        return new_for_e
    }
}

// null entry in ExprLet.variables
[for_loop_macro(name=nullvar_loop)]
class NullVarLoop : AstForLoopMacro {
    def override visitExprFor(prog : ProgramPtr; mod : Module?; expr : ExprFor?) : ExpressionPtr {
        if (is_in_completion()) return default<ExpressionPtr>
        let idx = find_named_source(expr, "nullvar_range")
        if (idx == -1) return default<ExpressionPtr>
        var new_for_e = clone_expression(expr)
        var new_for = new_for_e as ExprFor
        rewrite_to_range(new_for, expr, idx)
        var let_expr = new ExprLet(at = expr.at)
        let_expr.variables |> push(default<VariablePtr>)
        var body = new_for.body as ExprBlock
        body.list |> push(let_expr, 0)
        return new_for_e
    }
}

// valid rewrite, but the macro reports a sticky error — the error must survive
// the repaired-tree re-infer and still fail the compile
[for_loop_macro(name=sticky_loop)]
class StickyLoop : AstForLoopMacro {
    def override visitExprFor(prog : ProgramPtr; mod : Module?; expr : ExprFor?) : ExpressionPtr {
        if (is_in_completion()) return default<ExpressionPtr>
        let idx = find_named_source(expr, "sticky_range")
        if (idx == -1) return default<ExpressionPtr>
        var new_for_e = clone_expression(expr)
        var new_for = new_for_e as ExprFor
        rewrite_to_range(new_for, expr, idx)
        macro_sticky_error(prog, expr.at, "sticky_range: reporting a sticky macro error on a valid tree")
        return new_for_e
    }
}

// generated function with null result type
[structure_macro(name=null_result_fn)]
class NullResultFn : AstStructureAnnotation {
    def override apply(var st : StructurePtr; var group : ModuleGroup;
                       var args : AnnotationArgumentList; var errors : das_string) : bool {
        var fn = qmacro_function("broken`result`fn") $() {
            pass
        }
        fn.result = default<TypeDeclPtr>
        add_function(st._module, fn)
        return true
    }
}

// a plain macro_error from a pass macro fails the compile: no
// re-infer at the infer loop's exit may clear it
[infer_macro]
class InferPassRefuses : AstPassMacro {
    def override apply(prog : ProgramPtr; mod : Module?) : bool {
        let this_mod = prog.getThisModule
        if (find_unique_function(this_mod, "infer_pass_refuses", true) != null) {
            macro_error(prog, LineInfo(), "infer_pass_refuses: a plain infer macro error")
        }
        if (find_unique_function(this_mod, "infer_pass_warns_performance", true) != null) {
            macro_performance_warning(prog, LineInfo(),
                "infer_pass_warns_performance: a performance diagnostic")
        }
        if (find_unique_function(this_mod, "infer_pass_warns_style", true) != null) {
            macro_style_warning(prog, LineInfo(), "infer_pass_warns_style: a style diagnostic")
        }
        return false
    }
}

// does work once, so the post-rewrite macros run
[infer_macro]
class PostRewriteTrigger : AstPassMacro {
    def override apply(prog : ProgramPtr; mod : Module?) : bool {
        let this_mod = prog.getThisModule
        let wanted = find_unique_function(this_mod, "post_rewrite_refuses", true) != null
        let added = find_unique_function(this_mod, "post_rewrite_refuses`added", true) != null
        if (!wanted || added) return false
        var fn = qmacro_function("post_rewrite_refuses`added") $() {
            pass
        }
        add_function(this_mod, fn)
        return true
    }
}

[post_rewrite_macro]
class PostRewriteRefuses : AstPassMacro {
    def override apply(prog : ProgramPtr; mod : Module?) : bool {
        if (find_unique_function(prog.getThisModule, "post_rewrite_refuses", true) != null) {
            macro_error(prog, LineInfo(), "post_rewrite_refuses: a plain post-rewrite macro error")
        }
        return false
    }
}

def private relocated(fn : Function?) : bool {
    if (!(fn.body is ExprBlock)) return false
    let blk = fn.body as ExprBlock
    if (empty(blk.list) || !(blk.list[0] is ExprLet)) return false
    return find(string((blk.list[0] as ExprLet).variables[0].name), "`at`") >= 0
}

def private has_to_array_temp(mod : Module?) : bool {
    var found = false
    for_each_function(mod, "") $(fn) {
        found ||= starts_with(string(fn.name), "builtin`to_array_temp`")
    }
    return found
}

// refuses the tree a relocation or an in-scope pod rewrite leaves,
// so the infer loop's re-infer after that rewrite fails and the
// loop's internal error must be kept
[dirty_infer_macro]
class ReinferRefuses : AstPassMacro {
    def override apply(prog : ProgramPtr; mod : Module?) : bool {
        let this_mod = prog.getThisModule
        let reloc = find_unique_function(this_mod, "relocate_reinfer_refuses", true)
        if (reloc != null && relocated(reloc)) {
            macro_error(prog, LineInfo(), "relocate_reinfer_refuses: the relocated tree is refused")
        }
        let pod = find_unique_function(this_mod, "pod_reinfer_refuses", true)
        if (pod != null && has_to_array_temp(this_mod)) {
            macro_error(prog, LineInfo(), "pod_reinfer_refuses: the in-scope pod tree is refused")
        }
        return false
    }
}
