options gen2
options fast_math = true

require daslib/f16_cvt

var g_double_tying_two_halves = 1.0lf + 1.0lf / 2048.0lf + 1.0lf / 1099511627776.0lf

[never_inline, hint(noinline)]
def half_of_double(d : double) : uint => f32_to_f16(float(d))

[never_inline, hint(noinline)]
def widened(f : float) : double => double(f)

[export]
def main() {
    print("HALF {half_of_double(g_double_tying_two_halves)}\n")
    print("WIDE {widened(float(g_double_tying_two_halves))}\n")
}
