options gen2
options indenting = 4
options loop_unroll_full = false

// A file that sets `loop_unroll_full` itself: the dasAsm JIT leaves
// the option as it is

var g_seed = 3

[export]
def target_own_choice() : int {
    var total = g_seed
    for [unroll_full] (i in range(12)) {
        total += i
    }
    return total
}

[export]
def main {
    print("HINT {target_own_choice()}\n")
}
