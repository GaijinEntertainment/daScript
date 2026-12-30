options gen2
options strict_math

require math
require daslib/math_bits
require _exe_strict_calls_mod

//! child of llvm_exe.das: a strict root beside a module without the
//! option

//! a fused runtime rounds the sine of this angle one bit down
var g_angle = -4.0
//! a runtime for SSE4 adds the squares of these in another order
var g_lanes = float3(5167.0, 7178.0, -4013.0)
var g_inv_length_sq = inv_length_sq(g_lanes)
var g_nan = uint_bits_to_float(0x7fc00000)

[export]
def main {
    var s, c : float
    sincos(g_angle, s, c)
    print("strict sine {float_bits_to_uint(s)} inverse {float_bits_to_uint(g_inv_length_sq)}\n")
    let sine = float_bits_to_uint(sine_there(g_angle))
    print("plain sine {sine} inverse {float_bits_to_uint(inv_length_sq_there(g_lanes))}\n")
    sincos(g_nan, s, c)
    let lost = inv_length_sq(float3(g_nan, 1.0, 1.0))
    print("strict nan sine {is_nan(s)} cosine {is_nan(c)} inverse {is_nan(lost)}\n")
}
