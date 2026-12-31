options gen2

require dastest/testing_boost public
require daslib/ast
require daslib/ast_boost
require daslib/jit_cli
require daslib/c_api_header
require strings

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


[test(description = "the C header of each library kind and the daslang bindings say how long the text of a failed create is valid", timeout = 60)]
def test_c_header_states_create_error_lifetime(t : T?) {
    let names = CNames(prefix = "lib")
    var exports : array<CExport>
    for (runs_fileinfo in [false, true]) {
        let header = build_c_header(exports, names, "lib.das", "lib", "", runs_fileinfo)
        let lifetime = "valid until the next failed lib_create or lib_shutdown_runtime"
        t |> success(find(header, lifetime) >= 0, "runs_fileinfo={runs_fileinfo}:\n{header}")
    }
    let bindings = build_das_bindings(exports, names, DasBindings(library = "lib"), "test")
    let bound_lifetime = "valid until the next failed create or lib_shutdown_runtime"
    t |> success(find(bindings, bound_lifetime) >= 0, bindings)
}
