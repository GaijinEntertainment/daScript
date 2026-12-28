options gen2
options fast_math = true

require math
require _float_mode_strict_module

var g_a = 1.5lf
var g_b = 2.5lf
var g_c = 0.25lf
var g_side = 3.0

[never_fast_math, hint(noinline)]
def precise_mac(a, b, c : double) : double => a * b + c

[never_inline, hint(noinline)]
def fast_mac(a, b, c : double) : double => a * b + c

[never_inline, hint(noinline)]
def fast_square(x : float) : float => pow(x, 2.0)

[never_inline, hint(noinline)]
def run_block(x : double; blk : block<(v : double) : double>) : double => invoke(blk, x)

[never_fast_math, hint(noinline)]
def precise_block_mac(a, b, c : double) : double {
    return run_block(a) $ [never_inline] (v : double) : double {
        return v * b + c
    }
}

[export]
def main() {
    print("MACS {precise_mac(g_a, g_b, g_c)} {fast_mac(g_a, g_b, g_c)} {precise_block_mac(g_a, g_b, g_c)}\n")
    print("SQUARE {fast_square(g_side)}\n")
    print("STRICT {strict_mac(g_a, g_b, g_c)}\n")
}
