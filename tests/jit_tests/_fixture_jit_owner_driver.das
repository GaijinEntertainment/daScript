options gen2

module _fixture_jit_owner_driver

require daslib/ast_boost

//! a JIT driver that takes every program it is asked about and
//! compiles nothing, so the program's functions stay interpreted
[simulate_macro(name = "fixture_owner")]
class FixtureOwner : AstSimulateMacro {
    def override simulateFunctions(prog : Program?; var ctx : Context?) : bool {
        return !is_compiling_macros()
    }
}
