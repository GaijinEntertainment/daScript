options gen2
options indenting = 4
options no_aot     // invokes the compiler at runtime (compile_file) — not AOT-linkable
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends

require dastest/testing_boost public
require daslib/ast
require strings   // nolint:STYLE030,LINT019 — used only inside the das_metal static_if half

// The @role derivation's whole-buffer rule: a tracked buffer handed
// WHOLE to a helper - the compiling module's, else a required
// module's - takes its direction from the callee's PARAMETER:
// `var` means the callee may store
// through it, anything else is read-only, which is exactly what the emitters lower it to
// (`device` vs `device const`). Both directions are gated here: the read fixture compiles
// clean against its declared roles, the write fixture must be REFUSED because the declared
// @role contradicts what the `var` parameter derives. Fixtures live in a non-globbed subdir.

//! `compile_issues` (dastest's) with the lint pass on: the un-lensed census is a [lint_macro], off on a plain compile
def private compile_issues_linted(file_path : string) : tuple<ok : bool; issues : string> {
    var okFlag = false
    var issuesText = ""
    var inscope access <- make_file_access("")
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            cop.threadlock_context = true
            cop.lint_check = true
            compile_file(file_path, access, unsafe(addr(mg)), cop) $(ok, _program, issues) {
                okFlag = ok
                issuesText := issues
            }
        }
    }
    return (ok = okFlag, issues = issuesText)
}

def private fixture(name : string) : string => "{get_das_root()}/modules/dasLLAMA/tests/_role_fixtures/{name}.das"

[test(description = "The Metal kernel lens grid micro-grammar compiles a fixture with literal grid dims and refuses one carrying the token 4l, naming the bad token rather than truncating it through to_int")]
def test_grid_micro_grammar(t : T?) {
    t |> run("the grid micro-grammar folds integer literals and refuses malformed tokens") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            // the shared mk_grid_dim (dasllama_kernel_access) folds ANY digit token — the metal
            // lens folded only "1" before the hoist; "4l" must fall to the name path and fail
            let good = compile_issues(fixture("_rf_grid_literal"))
            t |> success(good.ok, "grid = \"4, n/4\" compiles (literal dim + literal coverage): {good.issues}")
            let bad = compile_issues(fixture("_rf_grid_badtok"))
            t |> success(!bad.ok, "grid = \"4l\" must be refused, not truncated through to_int")
            t |> success(find(bad.issues, "4l") >= 0, "the refusal names the bad token")
            if (bad.ok) {
                to_log(LOG_ERROR, "ROLE-INFER: bad grid token compiled clean\n")
            }
        } else {
            feint("das_metal is not built on this platform; the lens does not load\n")
        }
    }
}

[test(description = "The @role derivation reads a buffer handed whole, by pointer, by inline addr, through a generic or a method chain off the callee parameter: matching fixtures compile, contradicting ones are refused with the declared-vs-derived message")]
def test_role_whole_buffer_rule(t : T?) {   // nolint:STYLE038 — parallel per-shape cells of one rule; a split would scatter the rule's coverage
    t |> run("a buffer passed whole to a helper takes the callee parameter's direction") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            let good = compile_issues(fixture("_rf_read_through"))
            t |> success(good.ok, "read-only helper parameter derives 'read': {good.issues}")
            let bad = compile_issues(fixture("_rf_write_through"))
            t |> success(!bad.ok, "a `var` helper parameter derives 'write' - the declared 'read' must be refused")
            t |> success(find(bad.issues, "declares @role='read' but the body derives 'write'") >= 0,
                "the refusal names the contradiction")
            if (bad.ok) {
                to_log(LOG_ERROR, "ROLE-INFER: write-through fixture compiled clean\n")
            }
        } else {
            feint("das_metal is not built on this platform; the lens does not load\n")
        }
    }
    t |> run("a helper of a required module decides the direction too; one declared below the class is refused by name") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            let good = compile_issues(fixture("_rf_module_through"))
            t |> success(good.ok, "a required module's `var` helper parameter derives 'write': {good.issues}")
            let bad = compile_issues(fixture("_rf_module_wrong"))
            t |> success(!bad.ok, "the declared 'read' against that module's `var` parameter must be refused")
            t |> success(find(bad.issues, "declares @role='read' but the body derives 'write'") >= 0,
                "the refusal names the contradiction: {bad.issues}")
            let below = compile_issues(fixture("_rf_helper_below"))
            t |> success(!below.ok, "a helper declared below the class cannot give its parameter's direction")
            t |> success(find(below.issues, "declared above the class that calls it or in a required module") >= 0,
                "the refusal says where a helper goes: {below.issues}")
        } else {
            t |> skip("das_metal is not built on this platform; the lens does not load")
        }
    }
    t |> run("a POINTER into a tracked buffer takes the callee's pointee const") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            // an advancing `var p : T const?` is still a read; only a mutable POINTEE is a write.
            // Keying on the pointer's own const would call the read side a write and miss this.
            let good = compile_issues(fixture("_rf_ptr_through"))
            t |> success(good.ok, "pointer local reads, inline addr() writes: {good.issues}")
            let bad = compile_issues(fixture("_rf_ptr_wrong"))
            t |> success(!bad.ok, "a mutable-pointee pointer derives 'write' - the declared 'read' must be refused")
            t |> success(find(bad.issues, "declares @role='read' but the body derives 'write'") >= 0,
                "the refusal names the contradiction")
            if (bad.ok) {
                to_log(LOG_ERROR, "ROLE-INFER: pointer write-through fixture compiled clean\n")
            }
        } else {
            feint("das_metal is not built on this platform; the lens does not load\n")
        }
    }
    t |> run("the staged-GEMM deva step derives its inline-addr A pointer as a read") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            // the production spelling: tmm2d_tg_step_deva(acc, unsafe(addr(src[...])), ...) -
            // the step's special case claims only pointer LOCALS; the inline addr read must
            // still arrive through the generic conservative pass
            let good = compile_issues(fixture("_rf_deva_read"))
            t |> success(good.ok, "declared 'read' matches the derived deva read: {good.issues}")
            let bad = compile_issues(fixture("_rf_deva_wrong"))
            t |> success(!bad.ok, "a 'write' declaration on the deva A buffer must be refused")
            t |> success(find(bad.issues, "declares @role='write' but the body derives 'read'") >= 0,
                "the refusal names the contradiction")
            if (bad.ok) {
                to_log(LOG_ERROR, "ROLE-INFER: deva wrong-role fixture compiled clean\n")
            }
        } else {
            feint("das_metal is not built on this platform; the lens does not load\n")
        }
    }
    t |> run("the device-pair step and the store derive their inline-addr operands") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            // a store arm claiming pointer LOCALS alone derives tmm2d_tg_store's inline-addr buffer 'read': no write hazard declared
            let good = compile_issues(fixture("_rf_devab_store"))
            t |> success(good.ok, "two device reads and an inline-addr store match their declared roles: {good.issues}")
            let bad = compile_issues(fixture("_rf_devab_store_wrong"))
            t |> success(!bad.ok, "a 'read' declaration on the store's inline-addr buffer must be refused")
            t |> success(find(bad.issues, "declares @role='read' but the body derives 'write'") >= 0,
                "the refusal names the contradiction")
            if (bad.ok) {
                to_log(LOG_ERROR, "ROLE-INFER: inline-addr store fixture compiled clean under a 'read' role\n")
            }
        } else {
            t |> skip("das_metal is not built on this platform; the lens does not load")
        }
    }
    t |> run("a GENERIC helper resolves by base name, not by its mangled instance") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            // lensed: the classifier runs PRE-infer, so the call still carries its bare name
            let bad = compile_issues(fixture("_rf_generic_wrong"))
            t |> success(!bad.ok, "a `var` parameter on a generic still derives 'write'")
            t |> success(find(bad.issues, "declares @role='read' but the body derives 'write'") >= 0,
                "the refusal names the contradiction, not an unresolvable callee")
            // un-lensed: the lint-time census runs POST-infer, where the call is mangled
            let ubad = compile_issues_linted(fixture("dasllama_metal_rf_unlensed"))
            t |> success(!ubad.ok, "the un-lensed census resolves the mangled instance name too")
            t |> success(find(ubad.issues, "derives 'write' - fix the stale declaration") >= 0,
                "the census names the stale declaration")
            if (bad.ok || ubad.ok) {
                to_log(LOG_ERROR, "ROLE-INFER: generic-callee fixture compiled clean\n")
            }
        } else {
            feint("das_metal is not built on this platform; the lens does not load\n")
        }
    }
    t |> run("a kernel body that delegates to methods derives roles through the chain") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            // the family shape: base loop + per-format override + a body that only calls run().
            // Before the classifier followed methods this derived NOTHING — every field looked
            // unused, so a class without declared roles would have been staged with no hazards.
            let good = compile_issues(fixture("_rf_method_chain"))
            t |> success(good.ok, "base member and override-only member both derived: {good.issues}")
            let bad = compile_issues(fixture("_rf_method_wrong"))
            t |> success(!bad.ok, "a read-only member declared 'write' must be refused through the chain")
            t |> success(find(bad.issues, "declares @role='write' but the body derives 'read'") >= 0,
                "the refusal names the contradiction")
            if (bad.ok) {
                to_log(LOG_ERROR, "ROLE-INFER: method-chain wrong-role fixture compiled clean\n")
            }
        } else {
            feint("das_metal is not built on this platform; the lens does not load\n")
        }
    }
}
