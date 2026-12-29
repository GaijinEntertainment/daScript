options gen2
module _macro_scope_caller shared private

require daslib/ast_boost
require daslib/templates_boost

[variant_macro(name = "scope_caller")]
class ScopeVariant : AstVariantMacro {
    def override visitExprAsVariant(prog : ProgramPtr; mod : Module?;
                                    expr : ExprAsVariant?) : ExpressionPtr =>
        expr.name == "macro_scope" ? quote(2) : null
}

[for_loop_macro(name = "scope_loop_caller")]
class ScopeLoop : AstForLoopMacro {
    def override visitExprFor(prog : ProgramPtr; mod : Module?; expr : ExprFor?) : ExpressionPtr {
        return null if (length(expr.sources) != 1 || expr.iterators[0] != "_macro_scope"
            || !(expr.sources[0] is ExprConstRange64))
        var loop = clone_expression(expr) as ExprFor
        loop.sources |> clear()
        loop.sources |> push(quote(range(2)))
        return loop
    }
}
