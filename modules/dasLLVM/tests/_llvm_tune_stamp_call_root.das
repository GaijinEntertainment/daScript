options gen2

require daslib/tune

// test_llvm_tune_stamped_kernel_call runs this under -jit: the stamp
// of stamp_call calls a never-inlined helper: the compile fails. The
// test's hint(cold) copy (check skips it) runs. argv: nothing folds.

[never_inline, hint(noinline)]
def stamp_call_helper(x : int) : int => x * 3

def template stamp_call_template(a : int; k : int = 0) : int => stamp_call_helper(a) + k

[tune_perm(k = 1), tune(src = "stamp_call_template", fallback = "k1")]
def stamp_call(a : int) : int => a

[export]
def main {
    let n = length(get_command_line_arguments())
    print("CALL {stamp_call(n) - 3 * n}\n")
}
