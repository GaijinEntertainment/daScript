options gen2
options fast_math = false

require _float_mode_strict_module
require _float_mode_fast_module

var g_a = 1.5lf
var g_b = 2.5lf
var g_c = 0.25lf

[never_inline, hint(noinline)]
def plain_mac(a, b, c : double) : double => a * b + c

[never_inline, hint(noinline)]
def plain_hinted_sum(values : array<float>) : float {
    var sum = 0.0
    for [vectorize] (value in values) {
        sum += value
    }
    return sum
}

[no_jit]
def ordered_sum(values : array<float>) : float {
    var sum = 0.0
    for (value in values) {
        sum += value
    }
    return sum
}

[export]
def main() {
    let values <- [for (i in range(1000)); 1.0 / float(i + 1)]
    let sum = ordered_sum(values)
    print("SUMS {strict_hinted_sum(values) == sum} {strict_wide_sum(values) == sum}\n")
    print("HINTED {plain_hinted_sum(values)}\n")
    let plain = plain_mac(g_a, g_b, g_c)
    print("MODES {plain} {strict_mac(g_a, g_b, g_c)} {fast_module_mac(g_a, g_b, g_c)}\n")
}
