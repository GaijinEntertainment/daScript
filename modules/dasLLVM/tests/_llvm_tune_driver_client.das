options gen2

require daslib/tune

// The client of llvm_tune.das's JIT driver test: one [tune] function
// with a fallback, so a compile that stamps at all stamps this one

[tune_perm(k = 0), tune_perm(k = 2),
 tune(gen = "llvm_code_selftest::add_plus_k", fallback = "k2")]
def driver_add(a, b : int) : int => a + b

[export]
def main {
    print("{driver_add(1, 2)}\n")
}
