options gen2

require dastest/testing_boost public
require daslib/ast
require daslib/ast_boost
require daslib/jit_cli

def private compile_only_pinned(t : T?; source : string) : bool {
    var pinned = false
    using() $(var cop : CodeOfPolicies) {
        compile("_jit_compile_only_probe", source, cop) $(ok; program; issues) {
            t |> success(ok, "{issues}")
            pinned = jit_compile_only(JitCliOptions(), get_ptr(program))
        }
    }
    return pinned
}

[test(description = "jit_compile_only reads the options _jit_compile_only pin of the program, and a program without it is not compile-only", timeout = 1200)]
def test_jit_compile_only_reads_the_script_pin(t : T?) {
    let body = "[export]\ndef main \{\n    pass\n\}\n"
    let pinned_source = "options gen2\noptions _jit_compile_only = true\n{body}"
    t |> equal(true, compile_only_pinned(t, pinned_source))
    t |> equal(false, compile_only_pinned(t, "options gen2\n{body}"))
}
