options gen2

require daslib/ast
require daslib/rtti
require daslib/ast_boost
require dastest/testing_boost public
require strings
require daslib/strings_boost
require _optimized_body_helper

let private MAIN = "[export]\ndef main() \{\n    pass\n\}\n"

[test(description = "a module with both options strict_math and fast_math does not compile, nor does a fast_math module under the policy strict_math, and each error says which")]
def test_strict_and_fast_exclude_each_other(t : T?) {
    for (head, policy, refusal in
            ["options strict_math\noptions fast_math\n", "options fast_math\n"],
            [false, true],
            ["options strict_math and options fast_math exclude each other",
                "options fast_math in a program compiled with the strict_math policy"]) {
        using() $(var cop : CodeOfPolicies) {
            cop.strict_math = policy
            compile("both", "options gen2\n{head}{MAIN}", cop) $(ok; _program; issues) {
                t |> success(!ok, "'{head}' under the policy {policy} compiles")
                t |> success(contains("{issues}", refusal), "the error: {issues}")
            }
        }
    }
}

[test(description = "the module flags strictMath and fastMath follow the options and the policies, never both, options strict_math and the policy strict_math each beat the policy fast_math, and a module cannot switch the policy strict_math off")]
def test_module_float_flags(t : T?) {
    let strict_option = "options strict_math\n"
    let fast_option = "options fast_math\n"
    for (head, strict_policy, fast_policy, strict, fast in
            ["", strict_option, fast_option, "", "", strict_option,
                "options strict_math = false\n", ""],
            [false, false, false, true, false, false, true, true],
            [false, false, false, false, true, true, false, true],
            [false, true, false, true, false, true, true, true],
            [false, false, true, false, true, false, false, false]) {
        with_compiled(t, "options gen2\n{head}{MAIN}", $(var cop : CodeOfPolicies) {
            cop.strict_math = strict_policy
            cop.fast_math = fast_policy
        }) $(program, _log) {
            let flags = get_this_module(program).moduleFlags
            let where_ = "'{head}', policies strict {strict_policy} fast {fast_policy}"
            t |> equal(flags.strictMath, strict, "strictMath under {where_}")
            t |> equal(flags.fastMath, fast, "fastMath under {where_}")
        }
    }
}

[test(description = "a shared module that another compile left in the process is strict in a program under the policy strict_math and stays without a mode in the programs before and after it")]
def test_strict_policy_compiles_its_own_shared_modules(t : T?) {
    let library = ("options gen2\nmodule strict_policy_shared shared public\n" +
        "[export]\ndef same(x : float) : float => x\n")
    let source = ("options gen2\nrequire strict_policy_shared\n" +
        "[export]\ndef target(x : float) : float => same(x)\n")
    for (policy in [false, true, false]) {
        with_compiled(t, source, {"strict_policy_shared" => library}, $(var cop : CodeOfPolicies) {
            cop.strict_math = policy
        }) $(program, _log) {
            let shared_module = find_module(program, "strict_policy_shared")
            t |> equal(shared_module.moduleFlags.strictMath, policy, "under the policy {policy}")
            t |> success(!shared_module.moduleFlags.fastMath, "fast under the policy {policy}")
        }
    }
}

[test(description = "under the policy strict_math a module that a compile without it left in the module group is refused by name, and the group still compiles without the policy")]
def test_strict_policy_refuses_a_plain_module_of_the_group(t : T?) {
    var inscope access <- make_file_access("")
    set_file_source(access, "strict_group_lib.das",
        "options gen2\nmodule strict_group_lib public\n" +
        "[export]\ndef same(x : float) : float => x\n")
    set_file_source(access, "strict_group_main.das",
        "options gen2\nrequire strict_group_lib\n" +
        "[export]\ndef target(x : float) : float => same(x)\n")
    let refusal = "module 'strict_group_lib' was compiled without strict_math"
    using() $(var mg : ModuleGroup) {
        for (policy in [false, true, false]) {
            using() $(var cop : CodeOfPolicies) {
                cop.strict_math = policy
                let root = "strict_group_main.das"
                compile_file(root, access, unsafe(addr(mg)), cop) $(ok; _program; issues) {
                    t |> equal(ok, !policy, "under the policy {policy}: {issues}")
                    t |> equal(contains("{issues}", refusal), policy,
                        "the error under the policy {policy}: {issues}")
                }
            }
        }
    }
}

[test(description = "x * 0.0 stays a product in a module with options strict_math under the policy fast_math, and folds to a constant in a module without the option")]
def test_strict_keeps_the_fast_math_folds_off(t : T?) {
    for (head, folds in ["options strict_math\n", ""], [false, true]) {
        let source = ("options gen2\n{head}[export]\n" +
            "def target(x : float) : float => x * 0.0\n")
        with_compiled(t, source, $(var cop : CodeOfPolicies) {
            cop.fast_math = true
        }) $(program, _log) {
            let body = described(program, "target")
            t |> equal(!contains(body, "*"), folds, "'{head}': {body}")
        }
    }
}

let private FLOAT_MODES = fixed_array("plain", "strict", "fast")

def private float_mode_options(mode : string) : string =>
    mode == "plain" ? "" : "options {mode}_math\n"

def private float_mode_library(mode : string) : string {
    return build_string() $(w) {
        w |> write("options gen2\n{float_mode_options(mode)}module {mode}_library public\n")
        w |> write("[inline]\ndef {mode}_must(x : float) : float => x * 3.0 + 1.0\n")
        w |> write("[try_inline]\ndef {mode}_tried(x : float) : float => x * 5.0 + 1.0\n")
        w |> write("def {mode}_generic(x : auto(TT)) : TT => x * TT(7.0) + TT(1.0)\n")
    }
}

//! the body of `target` in a program of the mode `caller` that calls
//! into a library of each of `modes`
def private float_mode_target(t : T?; caller : string; modes : array<string>;
                              strict_policy : bool = false) : string {
    let libraries <- {for (mode in modes); "{mode}_library" => float_mode_library(mode)}
    let main_source = build_string() $(w) {
        w |> write("options gen2\n{float_mode_options(caller)}")
        for (mode in modes) {
            w |> write("require {mode}_library\n")
        }
        w |> write("[export]\ndef target(var r : array<float>; x : float) \{\n")
        for (mode in modes) {
            w |> write("    r |> push({mode}_must(x))\n    r |> push({mode}_tried(x))\n")
            w |> write("    r |> push({mode}_generic(x))\n")
        }
        w |> write("\}\n")
    }
    var body = ""
    with_compiled(t, main_source, libraries, $(var cop : CodeOfPolicies) {
        cop.strict_math = strict_policy
    }) $(program, _log) {
        body = described(program, "target")
    }
    t |> success(!empty(body), "the body of target is found")
    return body
}

[test(description = "an [inline] and a [try_inline] function splice into a caller of another module unless their module has options strict_math and the caller does not, or theirs has fast_math and the caller strict_math; the instance of a generic takes the caller's mode and always splices")]
def test_no_splice_across_float_modes(t : T?) {
    for (caller in FLOAT_MODES) {
        let body = float_mode_target(t, caller, [for (mode in FLOAT_MODES); mode])
        for (callee in FLOAT_MODES) {
            let stays = (caller == "strict" ? callee == "fast"
                : callee == "strict")
            for (kind in ["must", "tried"]) {
                t |> equal(contains(body, "{callee}_{kind}"), stays,
                    "{callee}_{kind} in a {caller} caller: {body}")
            }
            t |> success(!contains(body, "{callee}_generic"),
                "{callee}_generic in a {caller} caller: {body}")
        }
    }
}

[test(description = "under the policy strict_math a module without an option is strict, so the functions of a strict_math module splice into it")]
def test_strict_policy_makes_one_float_mode(t : T?) {
    let body = float_mode_target(t, "plain", ["plain", "strict"], true)
    for (callee in ["plain", "strict"]) {
        for (kind in ["must", "tried", "generic"]) {
            t |> success(!contains(body, "{callee}_{kind}"), "{callee}_{kind} is spliced: {body}")
        }
    }
}

[test(description = "the optimizer's log says why an [inline] call across float modes stays a call: it names the callee, its module and the option")]
def test_declined_splice_names_the_option(t : T?) {
    for (option, caller_option, reason in
            ["strict_math", "fast_math"], ["", "options strict_math\n"],
            ["has options strict_math and the caller does not",
                "has options fast_math and the caller has options strict_math"]) {
        let library = ("options gen2\noptions {option}\nmodule lib public\n" +
            "[inline]\ndef tripled(x : float) : float => x * 3.0 + 1.0\n")
        let caller = ("options gen2\n{caller_option}require lib\n" +
            "[export]\ndef target(x : float) : float => tripled(x)\n")
        with_compiled(t, caller, {"lib" => library}, $(var cop : CodeOfPolicies) {
            cop.strict_math = false
        }) $(_program, log) {
            t |> success(contains(log, "INLINE  declined tripled - module lib {reason}"), log)
        }
    }
}

let private HASHED = ("options gen2\nrequire math\n" +
    "[export]\ndef target(a, b, c : float) : float => mad(a, b, c)\n")

def private target_hash(t : T?; strict_policy : bool) : uint64 {
    var hash = 0ul
    with_compiled(t, HASHED, $(var cop : CodeOfPolicies) {
        cop.strict_math = strict_policy
    }) $(program, _log) {
        simulate(program) $(ready; _ctx; errors) {
            t |> success(ready, "{errors}")
            return if (!ready)
            with_first_function(program, "target") $(fn) {
                hash = get_function_aot_hash(program, fn)
            }
        }
    }
    return hash
}

[test(description = "one function has another hash under the policy strict_math, and the same hash in two compiles without it")]
def test_strict_changes_the_function_hash(t : T?) {
    let plain = target_hash(t, false)
    t |> equal(plain, target_hash(t, false), "two plain compiles")
    t |> success(plain != target_hash(t, true), "strict and plain share the hash {plain}")
}
