options gen2

module _fixture_jit_macro_module public

require daslib/ast_boost

//! a plain function of a macro module, so a JIT that takes the
//! module's macro context compiles it; it reads an AST constant of
//! that context
def answer_is_int() : bool {
    var info = typeinfo ast_typedecl(type<int>)
    return info.baseType == Type.tInt
}

[call_macro(name = "jit_fixture_answer")]
class JitFixtureAnswer : AstCallMacro {
    def override visit(prog : ProgramPtr; mod : Module?;
                       var expr : ExprCallMacro?) : ExpressionPtr {
        return new ExprConstInt(at = expr.at, value = answer_is_int() ? 42 : 0)
    }
}
