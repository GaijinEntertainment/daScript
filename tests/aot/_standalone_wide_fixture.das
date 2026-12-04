options gen2

[never_inline]
def scale_wide(v : vfloat8; k : float) : vfloat8 => v * vfloat8(k)

[never_inline]
def scale_plain(v : float; k : float) : float => v * k

[export]
def entry(v : vfloat8; k : float) : vfloat8 {
    return scale_wide(v, scale_plain(k, 2.0))
}
