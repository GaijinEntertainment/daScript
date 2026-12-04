options gen2

[export]
def wide_splat(x : float) : vfloat8 => vfloat8(x)

[export]
def wide_ramp(x : float) : vfloat8 {
    var r = vfloat8(x)
    for (i in range(8)) {
        r[i] += float(i)
    }
    return r
}

[export]
def wide_lane_sum(v : vfloat8; scale : float) : float {
    var total = 0.
    for (i in range(8)) {
        total += v[i]
    }
    return total * scale
}
