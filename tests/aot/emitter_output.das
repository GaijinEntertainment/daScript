options gen2
options no_aot     // runs the AOT emitter in-process; an AOT build tests nothing

require daslib/aot_cpp
require daslib/ast
require daslib/fio
require strings
require dastest/testing_boost public

var g_anchor = 17

def private emit_const_ptr(pvalue : void?) : string {
    var emitted = ""
    ast_gc_guard() {
        emitted = build_string() $(writer) {
            var gen = new CppAot(ss = unsafe(addr(writer)))
            var cptr = new ExprConstPtr(value = pvalue)
            gen->visitExprConstPtr(cptr)
            unsafe {
                delete gen.collector
                delete gen
            }
        }
    }
    return emitted
}

def private paren_balance(text : string) : int {
    var balance = 0
    peek_data(text) $(bytes) {
        for (byte in bytes) {
            let ch = int(byte)
            if (ch == '(') {
                balance ++
            } elif (ch == ')') {
                balance --
            }
        }
    }
    return balance
}

[test(description = "The emitter spells a null pointer constant as nullptr and a non-null one as a balanced ((void *) 0x...) cast")]
def test_const_ptr_emit(t : T?) {
    t |> run("null pointer constant emits nullptr") @(t : T?) {
        t |> equal(emit_const_ptr(null), "nullptr")
    }
    t |> run("non-null pointer constant is a balanced cast expression") @(t : T?) {
        let emitted = emit_const_ptr(unsafe(addr<void?>(g_anchor)))
        t |> success(starts_with(emitted, "((void *) 0x"), "got {emitted}")
        t |> equal(paren_balance(emitted), 0, "unbalanced parentheses in {emitted}")
    }
}

[test(description = "Emitting a module with a template member produces C++ with no unresolved auto or alias type", timeout = 1200)]
def test_template_member_emit(t : T?) {
    var cpp = ""
    using() $(var cop : CodeOfPolicies) {
        cop.aot_macros = true
        cop.aot_module = true
        cpp = aot("{get_das_root()}/tests/aot/_template_member_fixture.das", false, false, cop)
    }
    t |> success(!empty(cpp), "emitter produced output")
    t |> success(find(cpp, "DAS_COMMENT(auto)") < 0, "no unresolved auto type in output")
    t |> success(find(cpp, "DAS_COMMENT(alias)") < 0, "no unresolved alias type in output")
}

[test(description = "Emitting a program that constructs a struct writes each field's copy, and the in-process emit leaves no AST node for the exit leak check", timeout = 1200)]
def test_make_struct_emit(t : T?) {
    var cpp = ""
    using() $(var cop : CodeOfPolicies) {
        cpp = aot("{get_das_root()}/tests/aot/_make_struct_fixture.das", false, false, cop)
    }
    t |> success(find(cpp, ".x),(1));") >= 0, "field x is copied")
    t |> success(find(cpp, ".y),(2));") >= 0, "field y is copied")
}

[test(description = "With remove_unused_symbols = false, every uncalled function gets one C++ wrapper of its own and an unused global's initializer is emitted as code", timeout = 1200)]
def test_kept_unused_symbols_emit(t : T?) {
    var cpp = ""
    using() $(var cop : CodeOfPolicies) {
        cpp = aot("{get_das_root()}/tests/aot/_unused_symbols_kept_fixture.das", false, false, cop)
    }
    t |> success(!empty(cpp), "emitter produced output")
    t |> success(find(cpp, "/* das_global") < 0, "no global initializer is commented out")
    t |> success(find(cpp, "das_fn_by_mnh(__context__,/*twice") >= 0,
        "g_unused = @@twice is emitted")
    var wraps : table<string>
    peek_data(cpp) $(text) {
        var at = find(text, "static vec4f __wrap_")
        while (at >= 0) {
            let name = slice(text, at, find(text, " (", at))
            t |> success(!key_exists(wraps, name), "{name} is defined once")
            wraps |> insert(name)
            at = find(text, "static vec4f __wrap_", at + 1)
        }
    }
    //! twice, show, half x2 and the two doubled instances
    let keptFunctions = 6
    t |> success(length(wraps) >= keptFunctions,
        "at least {keptFunctions} wrappers, got {length(wraps)}")
}

[test(description = "The emitter opens a fast-math region around a function of an options fast_math module, and under the policy fast_math around one of a module without an option, but never around one of an options strict_math module", timeout = 1200)]
def test_fast_math_regions_follow_the_float_mode(t : T?) {
    let made = create_temp_directory_result("aot_float_mode")
    if (!(made is value)) {
        t |> failure("no temporary folder")
        return
    }
    let folder = made as value
    let path = path_join(folder, "float_mode.das")
    for (head, by_option, by_policy in ["", "options fast_math\n", "options strict_math\n"],
            [false, true, false], [true, true, false]) {
        fwrite(path, "options gen2\n{head}[export]\ndef tripled(x : float) : float => x * 3.0\n")
        for (policy, expected in [false, true], [by_option, by_policy]) {
            using() $(var cop : CodeOfPolicies) {
                cop.fast_math = policy
                let cpp = aot(path, false, false, cop)
                t |> success(!empty(cpp), "emitter produced output")
                t |> equal(find(cpp, "DAS_FAST_MATH_PUSH") >= 0, expected,
                    "'{head}', policy fast_math {policy}")
            }
        }
    }
    rmdir_rec(folder)
}

[test(description = "A program struct or enum named like a runtime, std or bound C++ name gets the _S or _E prefix in AOT C++; any other name stays as written", timeout = 1200)]
def test_runtime_names_are_prefixed(t : T?) {
    var cpp = ""
    using() $(var cop : CodeOfPolicies) {
        cpp = aot("{get_das_root()}/tests/aot/_runtime_names_fixture.das", false, false, cop)
    }
    t |> success(!empty(cpp), "emitter produced output")
    t |> success(find(cpp, "struct _Spair") >= 0, "a std name is prefixed")
    t |> success(find(cpp, "struct _Sbuiltin_print") >= 0,
        "a bound function's C++ name is prefixed")
    t |> success(find(cpp, "struct _Sbuiltin_sort") >= 0, "a bound template's name is prefixed")
    t |> success(find(cpp, "struct _SFILE") >= 0, "a handled type's C++ name is prefixed")
    t |> success(find(cpp, "struct _Sdas_local") >= 0, "a das_ name is prefixed")
    t |> success(find(cpp, "struct _SDAS_LOCAL") >= 0, "a DAS_ name is prefixed")
    t |> success(find(cpp, "struct _Sv_local") >= 0, "a v_ name is prefixed")
    t |> success(find(cpp, "_EContext") >= 0, "an enum named like a runtime type is prefixed")
    t |> success(find(cpp, "struct Point") >= 0,
        "a name the runtime does not spell stays as written")
}
