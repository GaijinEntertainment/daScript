options gen2

module _llvm_tune_fat_tpl_lib public

require daslib/tune public
require llvm/daslib/llvm_tune public

// Library of llvm_tune.das's fat-mode template tests: a class-profile
// scope, a template over a generic always-inline helper. A fat clone
// over baseline owns a helper copy; jit_converts_halves() per class.
[tune_scope(name = "llvm_tune_fat_tpl_probe", defaults = "./llvm_tune_profiles_defaults")]
struct private ScopeDecl {}

[hint(alwaysinline)]
def fat_tpl_scale(x : auto(T)) : T => x * T(10) + (jit_converts_halves() ? T(1) : T(0))

def template fat_tpl_template(a, b : int; k : int = 0) : int => fat_tpl_scale(a + b) + k * 100

[tune_perm(k = 1), tune_perm(k = 5), tune(src = "fat_tpl_template", fallback = "k1")]
def fat_tpl(a, b : int) : int => a + b
