options gen2

module _nested_compile_macro shared

require daslib/ast_boost

[simulate_macro]
class NestedCompileProbe : AstSimulateMacro {
    def override preSimulate(prog : Program?; ctx : Context?) : bool => true
    def override simulate(prog : Program?; ctx : Context?) : bool => is_compiling()
}
