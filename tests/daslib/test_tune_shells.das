options gen2

require dastest/testing_boost public
require daslib/tune

// The tune annotations: any program spells them and compiles on every
// tier - under the JIT (stamped, or unstamped under
// DAS_TUNE_POLICY=reference) and without it, where the reference body
// IS the function. The gate is that the answer never moves between
// those tiers, so the reference body and the generator agree by
// construction: `llvm_code_selftest::add_plus_k` emits `a + b + k`
// for an (int, int) : int stub, and the k7 perm this grid falls back
// to emits exactly what the body below computes.

[tune_scope(name = "test_tune_shells")]
struct private TuneShellsScope {}

def private ref_add(a, b : int) : int => a + b + 7

[tune_perm(k = 7), tune_perm(k = 0),
 tune(gen = "llvm_code_selftest::add_plus_k", fallback = "k7")]
def shell_add(a, b : int) : int => a + b + 7

[tune_policy(missing = "fallback")]
def private shell_policy_probe(a : int) : int => a * 2

[test(description = "a [tune] kernel computes the same result as the reference function over a small grid", standalone = "declares a [tune_scope] and a [tune_policy], which apply to the whole program")]
def test_tune_shell_result_matches_the_reference(t : T?) {
    for (a in range(-3, 4)) {
        for (b in range(-3, 4)) {
            t |> equal(shell_add(a, b), ref_add(a, b), "shell_add({a}, {b})")
        }
    }
}

[test(description = "a tune policy does not change the result of the function body", standalone = "declares a [tune_scope] and a [tune_policy], which apply to the whole program")]
def test_tune_policy_leaves_the_body_alone(t : T?) {
    t |> equal(shell_policy_probe(21), 42)
}
