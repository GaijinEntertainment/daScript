options gen2

module _strict_math_helper public

require math

//! a module without `options strict_math`, for the strict tests

[inline]
def spliced_mad(a, b, c : float) : float => mad(a, b, c)

[never_inline]
def called_mad(a, b, c : float) : float => mad(a, b, c)

def generic_mad(a, b, c : auto(TT)) : TT => mad(a, b, c)

[never_inline]
def called_sine(x : float) : float {
    var s, c : float
    sincos(x, s, c)
    return s
}

[never_inline]
def called_determinant(m : float4x4) : float => determinant(m)

[never_inline]
def called_inverse(m : float4x4) : float4x4 => inverse(m)
