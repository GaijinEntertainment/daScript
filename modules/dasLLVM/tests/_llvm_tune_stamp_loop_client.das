options gen2

require daslib/tune

// test_llvm_tune_stamped_kernel_hook runs this under -jit with
// -policy keep_alive. The loop's count comes from argv, so LLVM
// cannot fold it.

def template stamp_loop_template(a : int; k : int = 0) : int {
    var sum = k
    for (i in range(a)) {
        sum += i ^ a
    }
    return sum
}

[tune_perm(k = 1), tune(src = "stamp_loop_template", fallback = "k1")]
def stamp_loop(a : int) : int => a

[export]
def main {
    let n = 1000 + length(get_command_line_arguments())
    var expected = 0
    for (i in range(n)) {
        expected += i ^ n
    }
    print("LOOP {stamp_loop(n) - expected}\n")
}
