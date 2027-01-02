// test_modules.das — Module system integration tests
//
// Tests the daScript module resolution system by compiling and running
// various module configurations. Each test creates a FileAccess (optionally
// with a .das_project file), compiles a main script, simulates it, and
// invokes the exported "test" function in the child context.
//
// The module source files live in _modules/ (dastest skips _ prefixed dirs).
//
// Test scenarios:
//   1. test_module_main — basic module resolution via project.das_project
//      (requires foo via .das_module, bar.bar via dotted path)
//   2. test_module_main_inc — same project but with #include support
//      (main_inc.das uses #include "sample.inc")
//   3. test_module_main_default — no project file, plain FileAccess
//      (main_default.das uses relative requires that work without a project)
//   4. test_module_alias — module aliasing via third tuple field
//      (requires "sub/event as sub_event", testing alias resolution)
//   5. test_module_cdp — custom "profile" routing in project resolver
//      (profile module always resolved from project root, not relative)
//   6. test_module_unsafe — module_allowed_unsafe permission
//      (allows `implicit` parameters in named modules)
//   7. test_module_failed — module_allowed blocking a require
//      (strings_boost is blocked, compilation must fail)
//   8. test_module_conflict — module name collision detection
//      (two packages provide module "foo", compilation must fail)

options gen2
options multiple_contexts
options no_unused_function_arguments = false
options no_unused_block_arguments = false

require daslib/ast
require daslib/debugger
require daslib/rtti
require daslib/fio
require strings
require daslib/strings_boost
require dastest/testing_boost public
require dastest/review_gate


// Helper: compile a module test scenario and invoke its "test" function.
// Returns true if the compilation, simulation, and invocation all succeed.
// If use_project is true, loads the project.das_project from the given path.
// If use_project is false, uses a plain FileAccess (no project file).
def run_module_test(base_path, main_file : string; use_project : bool) : bool {
    var result = false
    let project_path = use_project ? "{base_path}/project.das_project" : ""
    let file_path = "{base_path}/{main_file}"
    var inscope access <- make_file_access(project_path)
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            cop.threadlock_context = true
            compile_file(file_path, access, unsafe(addr(mg)), cop) $(ok, program, _issues) {
                if (!ok) {
                    return
                }
                simulate(program) $(sok; context; _serrors) {
                    if (!sok) {
                        return
                    }
                    unsafe(invoke_in_context(context, "test"))
                    result = true
                }
            }
        }
    }
    return result
}


// Helper: try to compile a module test scenario expecting FAILURE.
// Returns true if compilation fails (ok == false), meaning the module
// system correctly rejected the script.
def run_module_test_expect_failure(base_path, main_file : string) : bool {
    var result = false
    let project_path = "{base_path}/project.das_project"
    let file_path = "{base_path}/{main_file}"
    var inscope access <- make_file_access(project_path)
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            cop.threadlock_context = true
            compile_file(file_path, access, unsafe(addr(mg)), cop) $(ok, _program, _issues) {
                if (!ok) {
                    // Compilation failed as expected
                    result = true
                }
            }
        }
    }
    return result
}


// Helper: compile a scenario that declares a blocked option and an allowed
// control option, then verify the blocked option was IGNORED — present in
// source but absent from program._options — while the control option WAS
// applied (so the absence check has teeth). Compiles, simulates, and invokes
// "test"; returns true only if every check passes.
def run_module_test_option_ignored(base_path, main_file, ignored_opt, applied_opt : string) : bool {
    var result = false
    let project_path = "{base_path}/project.das_project"
    let file_path = "{base_path}/{main_file}"
    var inscope access <- make_file_access(project_path)
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            cop.threadlock_context = true
            compile_file(file_path, access, unsafe(addr(mg)), cop) $(ok, program, _issues) {
                if (!ok) {
                    return
                }
                var ignored_applied = false
                var control_applied = false
                for (a in program._options) {
                    if (a.name == ignored_opt) {
                        ignored_applied = true
                    }
                    if (a.name == applied_opt) {
                        control_applied = true
                    }
                }
                // blocked option must NOT have been applied; control option must have been
                if (ignored_applied || !control_applied) {
                    return
                }
                simulate(program) $(sok; context; _serrors) {
                    if (!sok) {
                        return
                    }
                    unsafe(invoke_in_context(context, "test"))
                    result = true
                }
            }
        }
    }
    return result
}


[test(description = "modules resolve through project.das_project and the main script runs")]
def test_module_main(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules"
    t |> run("basic module resolution via project.das_project") @(t : T?) {
        t |> success(run_module_test(base, "main.das", true))
    }
}

[test(description = "module resolution works with #include support")]
def test_module_main_inc(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules"
    t |> run("module resolution with #include support") @(t : T?) {
        t |> success(run_module_test(base, "main_inc.das", true))
    }
}

[test(description = "modules resolve without a project file through the default resolver")]
def test_module_main_default(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules"
    t |> run("module resolution without project file") @(t : T?) {
        t |> success(run_module_test(base, "main_default.das", false))
    }
}

[test(description = "a module is reachable under the alias given by the third tuple field")]
def test_module_alias(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/alias"
    t |> run("module aliasing via third tuple field") @(t : T?) {
        t |> success(run_module_test(base, "main.das", true))
    }
}

[test(description = "the project resolver routes requires through a custom profile")]
def test_module_cdp(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/cdp"
    t |> run("custom profile routing in project resolver") @(t : T?) {
        t |> success(run_module_test(base, "main.das", true))
    }
}

[test(description = "module_allowed_unsafe grants permission for implicit parameters")]
def test_module_unsafe(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/unsafe"
    t |> run("module_allowed_unsafe permission for implicit params") @(t : T?) {
        t |> success(run_module_test(base, "main.das", true))
    }
}

[test(description = "module_allowed blocks strings_boost, so the compile fails")]
def test_module_failed(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/failed"
    t |> run("module_allowed blocks strings_boost — compilation must fail") @(t : T?) {
        t |> success(run_module_test_expect_failure(base, "main.das"))
    }
}

[test(description = "the same module name from two packages is a conflict, so the compile fails")]
def test_module_conflict(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/conflict"
    t |> run("same module name from different packages — compilation must fail") @(t : T?) {
        t |> success(run_module_test_expect_failure(base, "main.das"))
    }
}

[test(description = "option_allowed blocks the rtti option, so the compile fails")]
def test_module_option_allowed(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/options"
    t |> run("option_allowed blocks `rtti` — compilation must fail") @(t : T?) {
        t |> success(run_module_test_expect_failure(base, "main.das"))
    }
}

[test(description = "option_blocked tolerates persistent_heap, so the compile succeeds and the option is ignored")]
def test_module_option_blocked(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/options"
    t |> run("option_blocked tolerates `persistent_heap` — compiles, option ignored") @(t : T?) {
        // persistent_heap is blocked (must be absent from program._options);
        // indenting is allowed and not blocked (must be present — control).
        t |> success(run_module_test_option_ignored(base, "main_blocked.das", "persistent_heap", "indenting"))
    }
}

// Dual of test_module_promoted_path_match — same on-disk shared module
// required via different path expressions (`./foo.das` vs `../foo.das`) from
// different files must DEDUP to the same Module after resolver normalization,
// not over-reject and fail with "already created".
[test(description = "different path expressions for the same shared module resolve to one module")]
def test_module_promoted_path_dedup(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/promoted_path_dedup"
    t |> run("different path expressions for the same shared module must dedup") @(t : T?) {
        t |> success(run_module_test(base, "main.das", false))
    }
}

// File-path require tests — exercises ./, ../, %/ resolution in default
// (no-project) mode. main.das requires the same helpers.das module via four
// different paths and must dedup them; main_missing.das has a require to a
// non-existent file and must fail compilation cleanly.
[test(description = "file-path requires starting with ./, ../ or %/ resolve and dedup in default mode")]
def test_module_filepath(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/filepath"
    t |> run("file-path requires (./, ../, %/) resolve and dedup in default mode") @(t : T?) {
        t |> success(run_module_test(base, "main.das", false))
    }
}

// Helper: assert that compile_file on `main_file` (in default mode, no
// project) returns ok == false. Used by the failure-path tests below.
def expect_compile_failure_default(base, main_file : string) : bool {
    var result = false
    let file_path = "{base}/{main_file}"
    var inscope access <- make_file_access("")
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            cop.threadlock_context = true
            compile_file(file_path, access, unsafe(addr(mg)), cop) $(ok, _program, _issues) {
                if (!ok) {
                    result = true
                }
            }
        }
    }
    return result
}

[test(description = "a file-path require of a missing file produces a clean compile error")]
def test_module_filepath_missing(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/filepath"
    t |> run("missing file-path require produces a clean compilation error") @(t : T?) {
        t |> success(expect_compile_failure_default(base, "main_missing.das"))
    }
}

// Security regression: %/ must stay rooted at get_das_root(). %/../etc/x.das
// would normalize to <dasroot>'s parent and escape unless the resolver
// rejects `..` segments in the %/ branch.
[test(description = "a %/ require cannot use .. to escape get_das_root")]
def test_module_filepath_escape(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/filepath"
    t |> run("%/ require with .. cannot escape get_das_root") @(t : T?) {
        t |> success(expect_compile_failure_default(base, "main_escape.das"))
    }
}

//! the diagnostic text when compiling main_ok.das with the named extra modules fails, "" when it compiles
def extra_module_diagnostic(base : string; extras : array<string>) : string {
    var text = ""
    let project_path = "{base}/project.das_project"
    let main_path = "{base}/main_ok.das"
    var inscope access <- make_file_access(project_path)
    for (extra in extras) {
        access |> add_extra_module(extra, "{base}/{extra}.das")
    }
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            cop.threadlock_context = true
            compile_file(main_path, access, unsafe(addr(mg)), cop) $(ok, _program, issues) {
                if (!ok) {
                    text = "{issues}"
                }
            }
        }
    }
    return text
}

def reports_readably(text, must_contain : string) : bool =>
    !empty(text) && find(text, must_contain) >= 0 && find(text, "internal error") < 0

[test(description = "an extra module named math reports its file and the conflicting builtin")]
def test_extra_module_builtin_clash(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/extra_errors"
    let text = extra_module_diagnostic(base, ["math"])
    t |> success(reports_readably(text, "several modules with the same name 'math'"), text)
    t |> success(find(text, "namely '{base}/math.das' and the builtin module 'math'") >= 0, text)
}

[test(description = "an extra module with a registered builtin name reports the conflict even when its file is absent")]
def test_extra_module_registered_builtin_clash(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/extra_errors"
    let text = extra_module_diagnostic(base, ["uriparser"])
    t |> success(reports_readably(text, "several modules with the same name 'uriparser'"), text)
    t |> success(find(text,
        "namely '{base}/uriparser.das' and the builtin module 'uriparser'") >= 0, text)
    t |> success(find(text, "file not found") < 0, text)
}

[test(description = "a builtin clash without a source location leaves the next require error anchored")]
def test_extra_module_builtin_clash_anchor(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/extra_errors"
    let text = extra_module_diagnostic(base, ["math", "req_missing"])
    t |> success(reports_readably(text, "and the builtin module 'math'"), text)
    t |> success(find(text, "missing prerequisite 'no_such_module'; file not found") >= 0, text)
    t |> success(find(text, "req_missing.das:5:") >= 0, text)
}

[test(description = "an extra module with a missing require reports it readably")]
def test_extra_module_missing(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/extra_errors"
    t |> run("extra module with a missing require reports it readably") @(t : T?) {
        t |> success(reports_readably(extra_module_diagnostic(base, ["req_missing"]),
            "missing prerequisite 'no_such_module'; file not found"))
    }
}

[test(description = "an extra module with a circular require reports it readably")]
def test_extra_module_circular(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/extra_errors"
    t |> run("extra module with a circular require reports it readably") @(t : T?) {
        t |> success(reports_readably(extra_module_diagnostic(base, ["circ_a"]),
            "circular dependency 'circ_b'"))
    }
}

[test(description = "an extra module requiring a non-requirable module reports it readably")]
def test_extra_module_private(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/extra_errors"
    t |> run("extra module requiring a non-requirable module reports it readably") @(t : T?) {
        t |> success(reports_readably(extra_module_diagnostic(base, ["uses_private"]),
            "module 'private_mod' can't be required here"))
    }
    t |> run("a require a comment hides from the scan is asked too") @(t : T?) {
        t |> success(reports_readably(extra_module_diagnostic(base, ["uses_hidden_require"]),
            "module 'fio_core' can't be required here"))
    }
    t |> run("a line directive does not change the file the project is asked about") @(t : T?) {
        t |> success(reports_readably(extra_module_diagnostic(base, ["uses_spoofed_origin"]),
            "module 'fio_core' can't be required here"))
    }
}

[test(description = "an extra module requiring a blocked module reports it readably, and a blocked dependency of a native module is named")]
def test_extra_module_blocked(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/extra_errors"
    t |> run("extra module requiring a blocked module reports it readably") @(t : T?) {
        t |> success(reports_readably(extra_module_diagnostic(base, ["uses_blocked"]),
            "module not allowed 'strings_boost'"))
    }
    t |> run("a blocked dependency of a native module is named, not lost") @(t : T?) {
        t |> success(reports_readably(extra_module_diagnostic(base, ["uses_ast"]),
            "module not allowed 'rtti_core'"))
    }
}

[test(description = "an extra module requiring a mis-named module suggests the real name")]
def test_extra_module_wrong_name(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/extra_errors"
    t |> run("extra module requiring a mis-named module suggests the real name") @(t : T?) {
        t |> success(reports_readably(extra_module_diagnostic(base, ["uses_wrongname"]),
            "wrong module name 'wrongref'; did you mean 'the_actual_name'?"))
    }
}

[test(description = "an extra module that pulls two files of one module name reports both")]
def test_extra_module_duplicate(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/extra_errors"
    t |> run("extra module pulling two files of the same module name reports both") @(t : T?) {
        t |> success(reports_readably(extra_module_diagnostic(base, ["uses_dup"]),
            "several modules with the same name"))
    }
}

[test(description = "an extra module requiring one file under two casings reports a conflict")]
def test_extra_module_case_conflict(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/extra_errors"
    t |> run("extra module requiring one nameless file under two casings conflicts") @(t : T?) {
        t |> success(reports_readably(extra_module_diagnostic(base, ["uses_case"]),
            "module name case conflict"))
    }
}

// The trailing newline in the expected text is load-bearing: it pins the
// no-suggestion module-info-not-found phrase to end cleanly, with no stray quote.
[test(description = "an extra module requiring a blank-name resolution reports that module info was not found")]
def test_extra_module_module_info(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/extra_errors"
    t |> run("extra module requiring a blank-name resolution reports module info not found") @(t : T?) {
        t |> success(reports_readably(extra_module_diagnostic(base, ["uses_ghost"]),
            "module info not found\n"))
    }
}

[test(description = "a dependency that failed for one extra module is not reported as circular for the next")]
def test_extra_module_shared_failed_dependency(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/extra_errors"
    t |> run("a dependency that failed for one extra module is not circular for the next") @(t : T?) {
        let text = extra_module_diagnostic(base, ["usex1", "usex2"])
        t |> success(reports_readably(text, "missing prerequisite 'no_such_module'; file not found"))
        t |> success(find(text, "circular dependency") < 0)
    }
}

[test(description = "a call macro of a module the script does not require leaves the script's function of that name alone", timeout = 1200)]
def test_call_macro_needs_a_visible_module(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/call_macro_scope"
    t |> run("the script's `apply` is called, not a hidden module's macro") @(t : T?) {
        t |> success(run_module_test(base, "main.das", false))
    }
}

[test(description = "a require path takes a keyword as its first, middle or last piece, `include` among them", timeout = 1200)]
def test_module_keyword_paths(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/keyword_paths"
    t |> success(run_module_test(base, "main.das", false))
}

[test(description = "every keyword of the gen2 lexer parses as a piece of a require path", timeout = 1200)]
def test_every_keyword_is_a_require_piece(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/keyword_paths/every_keyword"
    let lexer <- gen2_lexer_keywords(fread("{get_das_root()}/src/parser/ds2_lexer.lpp"))
    var words <- [for (word, token in keys(lexer), values(lexer)); word; where !empty(token)]
    t |> success(length(words) > 100, "the lexer's keyword rules are read: {length(words)}")
    var inscope access <- make_file_access("")
    var paths <- [for (word in words); is_cpp_keyword(word) ? "kw/{word}/m_{word}" : "kw/{word}"]
    paths |> push("include/kw_include")
    let main = build_string() $(var w) {
        w |> write("options gen2\n")
        for (path in paths) {
            w |> write("require {path}\n")
        }
    }
    for (path in paths) {
        set_file_source(access, "{base}/{path}.das", "options gen2\n")
    }
    set_file_source(access, "{base}/main.das", main)
    let compiled = compile_issues("{base}/main.das", access)
    t |> success(compiled.ok, compiled.issues)
}

def private shared_twin_module(decl, fn : string) : string =>
    "options gen2\n{decl}\n\ndef public {fn}() : int => 1\n"

def private shared_twin_user(fn : string) : string =>
    "options gen2\nrequire shared_twin\n\n[export]\ndef main \{\n    print(\"\{{fn}()\}\\n\")\n\}\n"

[test(description = "a require that resolves to its own file, while the process holds a shared module of that name from another file, fails to compile and names both files; a require with no file of its own gets the shared module")]
def test_shared_module_name_taken(t : T?) {
    let base = "{get_das_root()}/tests/module_tests/_modules/shared_twin"
    var inscope access <- make_file_access("")
    set_file_source(access, "{base}/first/shared_twin.das",
        shared_twin_module("module shared_twin shared", "first_answer"))
    set_file_source(access, "{base}/first/main.das", shared_twin_user("first_answer"))
    set_file_source(access, "{base}/second/shared_twin.das",
        shared_twin_module("module shared_twin", "second_answer"))
    set_file_source(access, "{base}/second/main.das", shared_twin_user("second_answer"))
    set_file_source(access, "{base}/third/main.das", shared_twin_user("first_answer"))
    let first = compile_issues("{base}/first/main.das", access)
    t |> success(first.ok, first.issues)
    let second = compile_issues("{base}/second/main.das", access)
    t |> success(reports_readably(second.issues,
        "several modules with the same name 'shared_twin'"), second.issues)
    t |> success(find(second.issues, "namely '{base}/second/shared_twin.das' and the shared " +
        "module this process loaded from '{base}/first/shared_twin.das'") >= 0, second.issues)
    let third = compile_issues("{base}/third/main.das", access)
    t |> success(third.ok, third.issues)
}
