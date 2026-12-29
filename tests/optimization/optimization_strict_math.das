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
