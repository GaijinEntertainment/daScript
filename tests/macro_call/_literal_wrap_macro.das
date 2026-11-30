options gen2
module _literal_wrap_macro shared

require daslib/ast_boost
require daslib/templates_boost
require daslib/macro_boost

[call_macro(name = "wrap_literal")]
class WrapLiteral : AstCallMacro {
    //! `wrap_literal(x)` emits `[x]`
    def override visit(prog : ProgramPtr; mod : Module?;
                       var expr : ExprCallMacro?) : ExpressionPtr =>
                           <- qmacro([$e(expr.arguments[0])])
}

[call_macro(name = "wrap_literal_generated")]
class WrapLiteralGenerated : AstCallMacro {
    //! `wrap_literal_generated(x)` emits `[x]`, marked generated
    def override visit(prog : ProgramPtr; mod : Module?;
                       var expr : ExprCallMacro?) : ExpressionPtr {
        var res <- qmacro([$e(expr.arguments[0])])
        res |> force_generated(true)
        return <- res
    }
}

[call_macro(name = "wrap_literal_moved")]
class WrapLiteralMoved : AstCallMacro {
    //! `wrap_literal_moved(x)` emits `[<- x]`, marked generated
    def override visit(prog : ProgramPtr; mod : Module?;
                       var expr : ExprCallMacro?) : ExpressionPtr {
        var res <- qmacro([ <- $e(expr.arguments[0])])
        res |> force_generated(true)
        return <- res
    }
}
