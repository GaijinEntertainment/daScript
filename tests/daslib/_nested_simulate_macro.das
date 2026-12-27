options gen2

module _nested_simulate_macro shared

require daslib/ast_boost
require daslib/rtti

var private g_inside = false

//! simulates a program that asks the same macro, its own array and
//! string alive around it; all in one function, for a JIT that takes
//! macro modules leaves a `[macro_function]` to the interpreter
[simulate_macro]
class NestedSimulateProbe : AstSimulateMacro {
    def override simulate(prog : Program?; ctx : Context?) : bool {
        return true if (g_inside || is_compiling_macros())
        g_inside = true
        let held <- [for (i in range(1000)); i]
        let name = "held {length(held)}"
        var simulated = false
        var inscope access <- make_file_access("")
        using() $(var mg : ModuleGroup) {
            using() $(var cop : CodeOfPolicies) {
                cop.macro_context_collect = true
                compile_file("{get_das_root()}/tests/daslib/_nested_simulate_program.das",
                             access, unsafe(addr(mg)), cop) $(ok; program; _issues) {
                    return if (!ok)
                    simulate(program) $(sok; _context; _serrors) {
                        simulated = sok
                    }
                }
            }
        }
        g_inside = false
        let taken <- [for (_i in range(1000)); -1]
        let other = "took {length(taken)}"
        return (simulated && held[999] == 999 && taken[999] == -1
            && name == "held 1000" && other == "took 1000")
    }
}
