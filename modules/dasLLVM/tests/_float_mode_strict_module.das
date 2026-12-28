options gen2
options strict_math

module _float_mode_strict_module public

[never_inline, hint(noinline)]
def public strict_mac(a, b, c : double) : double => a * b + c

[never_inline]
def public strict_hinted_sum(values : array<float>) : float {
    var sum = 0.0
    for [vectorize] (value in values) {
        sum += value
    }
    return sum
}

[never_inline]
def public strict_wide_sum(values : array<float>) : float {
    var sum = 0.0
    for [vectorize_width = 4] (value in values) {
        sum += value
    }
    return sum
}

var g_large = 1.0e8

def large() : float => g_large

//! 3.0 is lost twice in 1e8 + 3 + 3, and 6.0 is not
let public STRICT_GLOBAL_SUM = (large() + 3.0) + 3.0

def applied(blk : block<(x : float) : float>) : float => invoke(blk, large())

let public STRICT_BLOCK_SUM = applied($(x) => (x + 3.0) + 3.0)
