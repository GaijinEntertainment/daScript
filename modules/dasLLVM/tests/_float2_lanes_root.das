options gen2

require math

[never_inline, hint(noinline)]
def carried_chain(cx, cy : float; steps : int) : float {
    let c = float2(cx, cy)
    var z = c
    for (_step in range(steps)) {
        z = float2(z.x * z.x - z.y * z.y, z.x * z.y + z.y * z.x) + c
    }
    return length(z)
}

[never_inline, hint(noinline)]
def scalar_chain(cx, cy : float; steps : int) : float {
    var zx = cx
    var zy = cy
    for (_step in range(steps)) {
        let nx = zx * zx - zy * zy
        let ny = zx * zy + zy * zx
        zx = nx + cx
        zy = ny + cy
    }
    return sqrt(zx * zx + zy * zy)
}

[never_inline, hint(noinline)]
def add_arrays(var r : array<float2>; a, c : array<float2>) {
    for (ri, ai, ci in r, a, c) {
        ri = ai + ci
    }
}

[never_inline, hint(noinline)]
def every_operator(ax, ay, bx, by : float) : float {
    let a = float2(ax, ay)
    let b = float2(bx, by)
    var w = a * b - a / b
    w += a
    w -= b
    w *= a
    w /= b
    w = -w
    return dot(w, b)
}

[never_inline, hint(noinline)]
def every_operator_scalar(ax, ay, bx, by : float) : float {
    var wx = ax * bx - ax / bx
    var wy = ay * by - ay / by
    wx += ax
    wy += ay
    wx -= bx
    wy -= by
    wx *= ax
    wy *= ay
    wx /= bx
    wy /= by
    wx = -wx
    wy = -wy
    return wx * bx + wy * by
}

[never_inline, hint(noinline)]
def every_length(ax, ay, bx, by : float) : float {
    let a = float2(ax, ay)
    let b = float2(bx, by)
    return (length_sq(a) + length(b) + inv_length(a) + inv_distance_sq(a, b)
        + dot(normalize(a), fast_normalize(b)))
}

var g_x = 0.25
var g_y = 0.5
var g_steps = 5

[export]
def main {
    var r, a, c : array<float2>
    r |> resize(8)
    a |> resize(8)
    c |> resize(8)
    for (i in range(8)) {
        a[i] = float2(float(i), g_x)
        c[i] = float2(g_y, float(i))
    }
    add_arrays(r, a, c)
    let same = carried_chain(g_x, g_y, g_steps) == scalar_chain(g_x, g_y, g_steps)
    print("LANES chain_matches_scalar={same} sum={r[3].x + r[3].y}\n")
    let bx = g_y
    let by = g_x + 1.0
    let ops = every_operator(g_x, g_y, bx, by) == every_operator_scalar(g_x, g_y, bx, by)
    let lengths = every_length(g_x, g_y, bx, by) > 0.0
    print("LANES operators_match_scalar={ops} lengths_positive={lengths}\n")
}
