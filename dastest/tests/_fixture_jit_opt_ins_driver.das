options gen2

module _fixture_jit_opt_ins_driver

require daslib/ast_boost

//! a JIT driver for uncategorized.das: the simulate of a program it
//! drives fails unless both opt-ins of a JIT driver reached its
//! compile
[simulate_macro(name = "fixture_jit_opt_ins")]
class FixtureJitOptIns : AstSimulateMacro {
    def override simulate(prog : Program?; var ctx : Context?) : bool {
        return true if (is_compiling_macros() || is_folding() || is_in_completion())
        return prog.policies.jit_self && prog.policies.jit_macro_modules
    }
}
