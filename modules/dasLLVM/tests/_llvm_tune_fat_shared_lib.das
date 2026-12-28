options gen2
options strict_math

module _llvm_tune_fat_shared_lib public

require daslib/tune public

// Library of llvm_tune.das's split fat test: kernels of two modules
// call one always-inline helper, so each module's object holds its
// own class copy of it.
[tune_scope(name = "llvm_tune_fat_shared_probe", defaults = "./llvm_tune_profiles_defaults",
    covers = "_llvm_tune_fat_shared_lib2")]
struct private ScopeDecl {}

//! two multiplies that fast math makes one
[hint(alwaysinline)]
def fat_shared_scale(x : int) : int => int(double(x) * 2.5lf * 4.0lf)

[hint(noinline)]
def private fat_shared_each(n : int; blk : block<(v : int) : void>) {
    for (i in range(n)) {
        invoke(blk, i)
    }
}

def fat_shared_count(n : int) : int {
    var count = 0
    fat_shared_each(n) $(_v) {
        count++
    }
    return count
}

def template fat_one_template(a, b : int; k : int = 0) : int => fat_shared_scale(a + b) + k * 100

[tune_perm(k = 1), tune_perm(k = 5), tune(src = "fat_one_template", fallback = "k1")]
def fat_one(a, b : int) : int => a + b
