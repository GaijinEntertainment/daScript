options gen2

module _llvm_tune_fat_shared_lib2 public

require daslib/tune public
require _llvm_tune_fat_shared_lib

// The second kernel module of llvm_tune.das's split fat test.
def template fat_two_template(a, b : int; k : int = 0) : int => fat_shared_scale(a - b) + k * 100

//! `cold`: its baseline clone calls the helper across the link
[hint(cold), tune_perm(k = 1), tune_perm(k = 5), tune(src = "fat_two_template", fallback = "k1")]
def fat_two(a, b : int) : int => a - b
