options gen2
options fast_math

require _llvm_tune_fat_shared_lib
require _llvm_tune_fat_shared_lib2

// App face of llvm_tune.das's split fat test: each kernel's answer
// less n * 10, which is `SHARED 530 470` when both run k5, then 0:
// n counted through a block literal, less n.

[export, tune_policy(missing = "fallback")]
def main : int {
    let n = length(get_command_line_arguments())
    print("SHARED {fat_one(n, 3) - n * 10} {fat_two(n, 3) - n * 10} {fat_shared_count(n) - n}\n")
    return 0
}
