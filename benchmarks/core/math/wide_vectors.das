options gen2
options persistent_heap
options no_aot     // the AOT emitter has no code for a wide vector value

require dastest/testing_boost

//! Wide vectors against float4 and scalar float: an axpy and a dot
//! product, each timed per pass over LANES floats, and a call that
//! is not inlined taking and returning the vector by value.

let LANES = 4096

var g_wide_sink = 0.0

def private make_floats(base : float) : array<float> =>
    <- [for (i in range(LANES)); base + float(i & 15) * 0.125]

def private make_float4s(base : float) : array<float4> =>
    <- [for (i in range(LANES / 4)); float4(base + float(i & 3) * 0.5)]

def private make_vfloat8s(base : float) : array<vfloat8> =>
    <- [for (i in range(LANES / 8)); vfloat8(base + float(i & 3) * 0.5)]

def private make_vfloat16s(base : float) : array<vfloat16> =>
    <- [for (i in range(LANES / 16)); vfloat16(base + float(i & 3) * 0.5)]

[never_inline, hint(noinline)]
def private axpy(var y : array<auto(TT)>; x : array<TT>; a : TT) {
    for (yi, xi in y, x) {
        yi = a * xi + yi
    }
}

[benchmark]
def wide_axpy(b : B?) {
    let x1 <- make_floats(1.0)
    var y1 <- make_floats(0.0)
    let x4 <- make_float4s(1.0)
    var y4 <- make_float4s(0.0)
    let x8 <- make_vfloat8s(1.0)
    var y8 <- make_vfloat8s(0.0)
    let x16 <- make_vfloat16s(1.0)
    var y16 <- make_vfloat16s(0.0)
    b |> run("axpy/float") {
        axpy(y1, x1, 0.0)
    }
    b |> run("axpy/float4") {
        axpy(y4, x4, float4(0.0))
    }
    b |> run("axpy/vfloat8") {
        axpy(y8, x8, vfloat8(0.0))
    }
    b |> run("axpy/vfloat16") {
        axpy(y16, x16, vfloat16(0.0))
    }
    g_wide_sink = y1[0] + y4[0].x + y8[0][0] + y16[0][0]
}

[never_inline, hint(noinline)]
def private dot_float(x, y : array<float>) : float {
    var acc = 0.0
    for (xi, yi in x, y) {
        acc += xi * yi
    }
    return acc
}

[never_inline, hint(noinline)]
def private dot_float4(x, y : array<float4>) : float {
    var acc = float4(0.0)
    for (xi, yi in x, y) {
        acc += xi * yi
    }
    return acc.x + acc.y + acc.z + acc.w
}

[never_inline, hint(noinline)]
def private dot_vfloat8(x, y : array<vfloat8>) : float {
    var acc = vfloat8(0.0)
    for (xi, yi in x, y) {
        acc = acc + xi * yi
    }
    var total = 0.0
    for (i in range(8)) {
        total += acc[i]
    }
    return total
}

[never_inline, hint(noinline)]
def private dot_vfloat16(x, y : array<vfloat16>) : float {
    var acc = vfloat16(0.0)
    for (xi, yi in x, y) {
        acc = acc + xi * yi
    }
    var total = 0.0
    for (i in range(16)) {
        total += acc[i]
    }
    return total
}

[benchmark]
def wide_dot(b : B?) {
    let x1 <- make_floats(1.0)
    let y1 <- make_floats(2.0)
    let x4 <- make_float4s(1.0)
    let y4 <- make_float4s(2.0)
    let x8 <- make_vfloat8s(1.0)
    let y8 <- make_vfloat8s(2.0)
    let x16 <- make_vfloat16s(1.0)
    let y16 <- make_vfloat16s(2.0)
    b |> run("dot/float") {
        g_wide_sink = dot_float(x1, y1)
    }
    b |> run("dot/float4") {
        g_wide_sink = dot_float4(x4, y4)
    }
    b |> run("dot/vfloat8") {
        g_wide_sink = dot_vfloat8(x8, y8)
    }
    b |> run("dot/vfloat16") {
        g_wide_sink = dot_vfloat16(x16, y16)
    }
}

[never_inline, hint(noinline)]
def private step(v, k : auto(TT)) : TT => v * k + k

let CALLS = 1024

[benchmark]
def wide_call(b : B?) {
    b |> run("call/float4", CALLS) {
        var v = float4(1.0)
        let k = float4(0.5)
        for (_ in range(CALLS)) {
            v = step(v, k)
        }
        g_wide_sink = v.x
    }
    b |> run("call/vfloat8", CALLS) {
        var v = vfloat8(1.0)
        let k = vfloat8(0.5)
        for (_ in range(CALLS)) {
            v = step(v, k)
        }
        g_wide_sink = v[0]
    }
    b |> run("call/vfloat16", CALLS) {
        var v = vfloat16(1.0)
        let k = vfloat16(0.5)
        for (_ in range(CALLS)) {
            v = step(v, k)
        }
        g_wide_sink = v[0]
    }
}
