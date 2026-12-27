options gen2
options fast_math = true

require math

var g_x = float4(0.25, 0.5, -1.0, 3.0)

[never_inline, hint(noinline)]
def fast_tanh(x : float4) : float4 => tanh(x)

[export]
def main() {
    let off = abs(fast_tanh(g_x) - float4(0.244918662, 0.462117157, -0.761594156, 0.995054754))
    print("TANH {fast_tanh(g_x)} CLOSE {max(max(off.x, off.y), max(off.z, off.w)) < 1.0e-6}\n")
}
