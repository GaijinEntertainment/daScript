options gen2
options indenting = 4
options no_aot     // invokes the compiler at runtime (compile_file) — not AOT-linkable

require daslib/ast
require strings
require dastest/testing_boost public

//! Boundary tests for daslib/flatten: each `_err_*.das` fixture trips a
//! supported-subset boundary; we compile it and assert the specific loud
//! `flatten:` error fires (rather than silently emitting wrong output).

[test(description = "each fixture that crosses a supported-subset boundary fails to compile with its specific flatten error")]
def test_flatten_boundaries(t : T?) {
    t |> run("recursion is rejected") @(t : T?) {
        let issues = compile_issues("{get_das_root()}/tests/flatten/_err_recursion.das").issues
        t |> success(find(issues, "recursion through") >= 0, "expected recursion error, got: {issues}")
    }
    t |> run("non-constant range loop is rejected") @(t : T?) {
        let issues = compile_issues("{get_das_root()}/tests/flatten/_err_loop.das").issues
        t |> success(find(issues, "constant range(N)") >= 0, "expected non-constant-loop error, got: {issues}")
    }
    t |> run("while loop is rejected") @(t : T?) {
        let issues = compile_issues("{get_das_root()}/tests/flatten/_err_while.das").issues
        t |> success(find(issues, "while loops are not supported") >= 0, "expected while error, got: {issues}")
    }
    t |> run("try, goto, finally and invoke are rejected") @(t : T?) {
        let issues = compile_issues("{get_das_root()}/tests/flatten/_err_statement.das").issues
        for (kind in ["try / recover", "goto", "a finally section", "invoke"]) {
            let refusal = find(issues, "flatten: {kind} cannot be flattened")
            t |> success(refusal >= 0, "{kind}: {issues}")
        }
        let reference = find(issues, "'chosen', a reference to something other than a variable")
        t |> success(reference >= 0, issues)
    }
    t |> run("a store that may be skipped into an array<T> or a table is rejected") @(t : T?) {
        let issues = compile_issues("{get_das_root()}/tests/flatten/_err_statement.das").issues
        for (holder in ["numbers", "slots", "lamps", "firsts"]) {
            t |> success(find(issues, "a store into '{holder}'") >= 0, "{holder}: {issues}")
        }
    }
    t |> run("a store into the result of a call or into a ?: is rejected") @(t : T?) {
        let issues = compile_issues("{get_das_root()}/tests/flatten/_err_statement.das").issues
        for (target in ["pick(a,1)", "((x > 2) ? a : b)"]) {
            let refusal = find(issues, "a store into '{target}', which is not a part of a variable")
            t |> success(refusal >= 0, "{target}: {issues}")
        }
    }
    t |> run("non-whitelisted builtin is rejected") @(t : T?) {
        let issues = compile_issues("{get_das_root()}/tests/flatten/_err_builtin.das").issues
        t |> success(find(issues, "not on the whitelist") >= 0, "expected whitelist error, got: {issues}")
    }
    t |> run("non-whitelisted builtin in an argument is rejected") @(t : T?) {
        let issues = compile_issues("{get_das_root()}/tests/flatten/_err_arg_builtin.das").issues
        t |> success(find(issues, "not on the whitelist") >= 0, "expected whitelist error, got: {issues}")
    }
    t |> run("move (<-) is rejected") @(t : T?) {
        let issues = compile_issues("{get_das_root()}/tests/flatten/_err_move.das").issues
        t |> success(find(issues, "cannot be predicated") >= 0, "expected move/clone error, got: {issues}")
    }
    t |> run("a whitelisted builtin writing through a by-ref argument is rejected") @(t : T?) {
        let issues = compile_issues("{get_das_root()}/tests/flatten/_err_ref_arg.das").issues
        t |> success(find(issues, "writes through by-reference argument") >= 0, "expected ref-argument error, got: {issues}")
    }
    t |> run("a call writing through a by-ref argument that is a ?: is rejected") @(t : T?) {
        let issues = compile_issues("{get_das_root()}/tests/flatten/_err_ref_select.das").issues
        t |> success(find(issues, "'raised' writes through by-reference argument") >= 0, issues)
    }
    t |> run("a pointer is rejected, in the function and in one it calls") @(t : T?) {
        let issues = compile_issues("{get_das_root()}/tests/flatten/_err_pointer.das").issues
        t |> success(find(issues, "'reads_one_flat' uses the pointer 'p'") >= 0, issues)
        t |> success(find(issues, "'lit_value' uses the pointer 'g_lit'") >= 0, issues)
    }
    t |> run("over-cap loop unrolling is rejected") @(t : T?) {
        let issues = compile_issues("{get_das_root()}/tests/flatten/_err_unroll.das").issues
        t |> success(find(issues, "exceeds max_unroll") >= 0, "expected unroll-cap error, got: {issues}")
    }
    t |> run("[flatten(max_unroll=N)] override is honored") @(t : T?) {
        let issues = compile_issues(
            "{get_das_root()}/tests/flatten/_err_unroll_override.das").issues
        t |> success(find(issues, "exceeds max_unroll=8") >= 0, "expected lowered-cap error, got: {issues}")
    }
    t |> run("parallel for sources of unequal length are rejected") @(t : T?) {
        let issues = compile_issues("{get_das_root()}/tests/flatten/_err_parallel_len.das").issues
        t |> success(find(issues, "same length") >= 0, "expected parallel-length error, got: {issues}")
    }
}

[test(description = "an invoke used as a value and a whitelisted call that returns nothing each fail to compile with their flatten error")]
def test_flatten_refused_values(t : T?) {
    t |> run("invoke as a value is rejected: returned, kept in a local, in a verify") @(t : T?) {
        let issues = compile_issues("{get_das_root()}/tests/flatten/_err_invoke_value.das").issues
        let refusal = "flatten: invoke cannot be flattened"
        let refused = (length(issues) - length(replace(issues, refusal, ""))) / length(refusal)
        t |> equal(refused, 3, issues)
    }
    t |> run("a whitelisted call that returns nothing is rejected") @(t : T?) {
        let issues = compile_issues("{get_das_root()}/tests/flatten/_err_kept_void.das").issues
        let refusal = find(issues, "'g_void_writer(x)', a whitelisted call that returns nothing")
        t |> success(refusal >= 0, issues)
    }
}

[test(description = "a write where a value is computed fails to compile: an increment, a call that writes a global or a variable of its caller, the condition of a verify, a read of a table element, a reference to one and one passed by reference, an element of an array literal that no iteration reads")]
def test_flatten_pure_expressions(t : T?) {
    let issues = compile_issues("{get_das_root()}/tests/flatten/_err_effect.das").issues
    for (writer in ["'i++' writes", "'g_counter++' writes", "'next' writes 'i'",
            "'bump' writes 'g_counter'", "'next' writes a local of its caller",
            "'counts' writes 'g_checks'", "'g_slots[key]' may add a key",
            "'slot', a reference to 'g_slots[key]', may add a key",
            "'g_slots[key]', passed to 'size_after', may add a key", "'turn++' writes"]) {
        let refusal = find(issues, "flatten: {writer} where a value is computed")
        t |> success(refusal >= 0, "{writer}: {issues}")
    }
}
