//! two constant calls of a function that fails to simulate are
//! reported as its error; the second call is not run
options gen2
// a coverage call makes the function impure, and the fold skips it
options no_coverage = true
expect 50300:2

require dastest/testing_boost public

[never_inline]
def out_of_range(n : int) : int {
    var a : int[3]
    a[0] = n
    a[3] = n > 3 ? 7 : a[3]
    return a[0]
}

[export]
def two_constant_calls() {
    print("{out_of_range(2)} {out_of_range(3)}\n")
}
