options gen2

module _exe_strict_calls_mod

require math

//! sincos and inv_length_sq in a module without `options strict_math`

[never_inline]
def public sine_there(x : float) : float {
    var s, c : float
    sincos(x, s, c)
    return s
}

[never_inline]
def public inv_length_sq_there(v : float3) : float => inv_length_sq(v)
