options gen2
options fast_math = true

require _strict_floats_mod

var g_x = -1.0
var g_y = 2.0

[export]
def main() {
    print("LOG2 {strict_log2_at_start()}\n")
    print("REST {strict_floats(g_x, g_y)}\n")
}
