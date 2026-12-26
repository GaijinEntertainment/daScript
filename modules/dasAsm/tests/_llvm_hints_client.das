options gen2
options indenting = 4

// Functions and loops with the hints LLVM reads, for the test of what
// those hints do under the dasAsm JIT

var g_seed = 3

[hint(alwaysinline)]
def hinted_sum(n : int) : int {
    var total = g_seed
    for (i in range(n)) {
        total += i
    }
    return total
}

[hint(alwaysinline = false)]
def plain_sum(n : int) : int {
    var total = g_seed
    for (i in range(n)) {
        total += i
    }
    return total
}

[hint(alwaysinline), never_inline]
def kept_sum(n : int) : int => g_seed + n

[export]
def target_hinted(n : int) : int => hinted_sum(n)

[export]
def target_plain(n : int) : int => plain_sum(n)

[export]
def target_kept(n : int) : int => kept_sum(n)

[export]
def target_unroll_full() : int {
    var total = g_seed
    for [unroll_full] (i in range(12)) {
        total += i
    }
    return total
}

[export, sideeffects]
def target_annotated(v : int) : int {
    var total = v
    for [unroll_full] (i in range(6)) {
        total += i * v
    }
    return total
}

[export]
def target_no_unroll() : int {
    var total = g_seed
    for (i in range(12)) {
        total += i
    }
    return total
}

[export]
def main {
    print("HINT {target_hinted(4)} {target_plain(4)} {target_kept(4)}\n")
    print("HINT {target_unroll_full()} {target_no_unroll()}\n")
}
