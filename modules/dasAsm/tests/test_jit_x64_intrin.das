options gen2
options indenting = 4
options rtti

require dastest/testing_boost public
require asm/asm_x64
require jit
require math
require _jit_x64_common

[export, sideeffects, no_jit]
def math_abs_sign(fs : array<float>; ds : array<double>; ns : array<int>) : uint64 {
    var h = 14695981039346656037ul
    for (x in fs) {
        let v = float4(x, -x, x * 0.5, 1.0)
        h = fold(fold(fold(h, abs(x)), sign(x)), abs(v))
        h = fold(fold(fold(h, sign(v)), sign(v.zxy)), abs(v.yw))
        var w = vfloat8(x)
        w[3] = -1.5
        let aw = abs(w)
        h = fold(fold(h, aw[0]), aw[3])
    }
    for (d in ds) {
        h = fold(fold(h, abs(d)), sign(d))
    }
    for (n in ns) {
        let l = int64(n) * 3l
        h = fold(fold(fold(fold(h, uint(abs(n))), uint(sign(n))), abs(l)), sign(l))
        h = fold(fold(h, abs(uint(n))), sign(uint(n)))
        h = fold(h, int64(sign(uint64(l))))
        h = fold(fold(h, abs(int3(n, -n, 5))), sign(int4(n, -n, 0, 3)))
        h = fold(h, sign(uint4(uint(n), 0u, 1u, 7u)))
        let b3 = abs(byte3(n, -n, -128))
        let b2 = abs(byte2(n, -5))
        let b16 = abs(byte16(n))
        let s4 = abs(short4(n, -n, -32768, 3))
        let s8 = abs(short8(-n))
        h = fold(fold(fold(h, uint(b3.x)), uint(b3.z)), uint(b2.x) + uint(b2.y) * 7u)
        h = fold(fold(fold(h, uint(b16[9])), uint(s4.x)), uint(s4.z) + uint(s8[7]) * 3u)
        var vi = vint8(n)
        vi[5] = -2
        let ai = abs(vi)
        var b32 = byte32(n)
        b32[30] = int8(-128)
        let a32 = abs(b32)
        let a16 = abs(short16(n))
        let au = abs(vuint8(uint(n)))
        h = fold(fold(fold(h, uint(ai[0])), uint(ai[5])), uint(a32[1]) + uint(a32[30]) * 5u)
        h = fold(fold(h, uint(a16[15])), au[2])
    }
    return fold(fold(h, abs(int3(-1, 2, -3))), sign(float4(-0.0, 2.0, -3.0, 0.0)))
}

[test(description = "abs and sign compile in place for floats, doubles, integers of 32 and 64 bits, vectors, vectors of 8- and 16-bit lanes and wide vectors, and give the interpreter's bits: a NaN keeps its payload under abs, a scalar sign of NaN is -1 and a vector one 0, the least integer is its own abs")]
def test_math_abs_sign(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let fs <- math_floats()
    let ds <- math_doubles()
    let ns <- math_ints()
    let want = math_abs_sign(fs, ds, ns)
    var code = jit_in_place(t, ["math_abs_sign"], ["abs", "sign"])
    t |> equal(math_abs_sign(fs, ds, ns), want)
    unsafe(remove_jit(@@math_abs_sign))
    release(code)
}

[export, sideeffects, no_jit]
def math_bounds(fs : array<float>; ds : array<double>; ns : array<int>) : uint64 {
    var h = 14695981039346656037ul
    for (x in fs) {
        for (y in fs) {
            let v = float4(x, y, -x, 0.25)
            let u = float4(y, x, 1.0, -y)
            h = fold(fold(fold(h, min(x, y)), max(x, y)), clamp(x, y, 2.0))
            h = fold(fold(h, min(v, u)), max(v, u))
            h = fold(fold(h, clamp(v.xyz, u.xyz, float3(3.0))), clamp(v, u, v))
        }
        h = fold(fold(h, saturate(float4(x, -x, 0.5, 2.0))), saturate(x))
        h = fold(h, clamp(-1.0, x, 1.0))
    }
    for (d in ds) {
        for (e in ds) {
            h = fold(fold(fold(h, min(d, e)), max(d, e)), clamp(d, e, 0.75lf))
        }
        h = fold(h, saturate(d))
    }
    for (n in ns) {
        for (m in ns) {
            let l = int64(n) * 5l
            let k = int64(m)
            h = fold(fold(fold(h, uint(min(n, m))), uint(max(n, m))), uint(clamp(n, m, 100)))
            h = fold(fold(fold(h, min(uint(n), uint(m))), max(uint(n), 9u)),
                     clamp(uint(n), uint(m), 50u))
            h = fold(fold(fold(h, min(l, k)), max(l, k)), clamp(l, k, 1000l))
            h = fold(h, int64(clamp(uint64(l), uint64(k), 77ul)))
            let a = int4(n, m, -n, 1)
            let b = int4(m, n, 3, -m)
            h = fold(fold(fold(h, min(a.xyz, b.xyz)), max(a, b)), clamp(a, b, int4(4)))
            let ua = uint4(a)
            let ub = uint4(b)
            h = fold(fold(fold(h, min(ua, ub)), max(ua, ub)), clamp(ua, ub, uint4(9u)))
        }
    }
    return h
}

[test(description = "min, max, clamp and saturate compile in place and give the interpreter's bits: scalar and vector min and max keep the runtime's operand order for NaN and signed zero, a scalar clamp is t > a ? min(t, b) : a and a vector one max(min(t, b), a), integers compare by their signedness")]
def test_math_bounds(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let fs <- math_floats()
    let ds <- math_doubles()
    let ns <- math_ints()
    let want = math_bounds(fs, ds, ns)
    var code = jit_in_place(t, ["math_bounds"], ["min", "max", "clamp", "saturate"])
    t |> equal(math_bounds(fs, ds, ns), want)
    unsafe(remove_jit(@@math_bounds))
    release(code)
}

[export, sideeffects, no_jit]
def math_mad_lerp(ns : array<int>) : uint64 {
    var h = 14695981039346656037ul
    for (k in range(-8, 9)) {
        let x = float(k) * 0.25
        let v = float4(x, 1.25, -x, 3.0)
        let u = float4(1.25, x, 0.5, x)
        h = fold(fold(h, mad(x, 1.25, -1.5)), lerp(1.0, x, 0.25))
        h = fold(fold(fold(h, mad(v, u, v)), mad(u, x, float4(1.0, 2.0, 3.0, 4.0))), mad(v, 1.5, u))
        h = fold(fold(h, mad(v.xy, 0.5, u.xy)), lerp(v.xyz, u.xyz, x))
        h = fold(h, lerp(v, u, float4(0.25, x, 0.5, 1.0)))
        var w = vfloat8(x)
        w[6] = 0.5
        let m = mad(w, w, vfloat8(1.0))
        let ms = mad(w, 3.0, w)
        h = fold(fold(fold(h, m[0]), m[6]), ms[6])
    }
    for (k in range(-8, 9)) {
        let d = double(k) * 0.375lf
        h = fold(fold(h, mad(d, 1.25lf, 0.5lf)), lerp(d, 2.0lf, 0.25lf))
    }
    for (n in ns) {
        let a = int4(n, 3, -n, 7)
        h = fold(fold(h, uint(mad(n, 3, -7))), mad(uint(n), 5u, 11u))
        h = fold(fold(h, mad(a.xyz, a.zyx, int3(1, 2, 3))), mad(a, -9, a))
        h = fold(h, mad(uint4(a), 3u, uint4(1u)))
        var vi = vint16(n)
        vi[13] = 12345
        let mi = mad(vi, vi, vint16(-1))
        let mis = mad(vi, 7, vi)
        let mu = mad(vuint8(uint(n)), 3u, vuint8(1u))
        h = fold(fold(fold(h, uint(mi[13])), uint(mis[13])), mu[0] + uint(mi[0]))
    }
    return h
}

[test(description = "mad and lerp compile in place, scalars, vectors with a vector or a scalar operand, doubles, integers and wide vectors 16 bytes at a time, and give the interpreter's answers where a fused and a separate multiply-add agree; integers wrap")]
def test_math_mad_lerp(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let ns <- math_ints()
    let want = math_mad_lerp(ns)
    var code = jit_in_place(t, ["math_mad_lerp"], ["mad", "lerp"])
    t |> equal(math_mad_lerp(ns), want)
    unsafe(remove_jit(@@math_mad_lerp))
    release(code)
}

[export, sideeffects, no_jit]
def math_curves(fs : array<float>) : uint64 {
    var h = 14695981039346656037ul
    for (x in fs) {
        for (y in fs) {
            let v = float4(x, y, 0.5, -x)
            h = fold(fold(h, step(x, y)), smoothstep(x, y, 0.75))
            h = fold(fold(h, smoothstep(0.0, x, y)), step(v, float4(y)))
            h = fold(fold(h, smoothstep(v.xyz, float3(y), float3(0.3))),
                     smoothstep(float4(x), v, v))
        }
        let v = float4(x, -x, 1.0, 360.0)
        h = fold(fold(fold(fold(h, radians(v)), degrees(v)), radians(x)), degrees(x))
    }
    return h
}

[test(description = "step, smoothstep, radians and degrees compile in place and give the interpreter's bits: a scalar smoothstep keeps a NaN where a vector one makes it 1, and the angle factors are the floats the runtime folds")]
def test_math_curves(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let fs <- math_floats()
    let want = math_curves(fs)
    var code = jit_in_place(t, ["math_curves"], ["step", "smoothstep", "radians", "degrees"])
    t |> equal(math_curves(fs), want)
    unsafe(remove_jit(@@math_curves))
    release(code)
}

[export, sideeffects, no_jit]
def math_reciprocals(fs : array<float>; ds : array<double>) : uint64 {
    var h = 14695981039346656037ul
    for (x in fs) {
        let v = float4(x, 2.0, -x, 0.3)
        h = fold(fold(fold(h, rcp(x)), rsqrt(x)), rsqrt_est(x))
        h = fold(fold(fold(h, rcp(v)), rcp_est(v)), rsqrt(v))
        h = fold(fold(fold(h, rsqrt_est(v)), sqrt(v.xyz)), rcp_est(v.xw))
        h = fold(h, rcp_est(x))
    }
    for (d in ds) {
        h = fold(h, rcp(d))
    }
    return fold(fold(h, rsqrt_est(float4(4.0, 2.0, 0.5, 9.0))), rcp(3.0))
}

[test(description = "rcp, rcp_est, rsqrt, rsqrt_est and sqrt of float vectors compile in place and give the interpreter's bits, the estimates included")]
def test_math_reciprocals(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let fs <- math_floats()
    let ds <- math_doubles()
    let want = math_reciprocals(fs, ds)
    var code = jit_in_place(t, ["math_reciprocals"],
                            ["rcp", "rcp_est", "rsqrt", "rsqrt_est", "sqrt"])
    t |> equal(math_reciprocals(fs, ds), want)
    unsafe(remove_jit(@@math_reciprocals))
    release(code)
}

[export, sideeffects, no_jit]
def math_rounding(fs : array<float>; ds : array<double>) : uint64 {
    var h = 14695981039346656037ul
    for (x in fs) {
        let v = float4(x, -x, x + 0.5, x * 0.25)
        h = fold(fold(fold(fold(h, floor(x)), ceil(x)), round(x)), fract(x))
        h = fold(fold(fold(fold(h, floor(v)), ceil(v)), round(v)), fract(v))
        h = fold(fold(fold(fold(h, uint(floori(x))), uint(ceili(x))), uint(roundi(x))),
                 uint(trunci(x)))
        h = fold(fold(fold(fold(h, floori(v)), ceili(v)), roundi(v)), trunci(v))
        h = fold(fold(h, round(v.xy)), floor(v.yzw))
    }
    for (d in ds) {
        h = fold(fold(fold(fold(h, floor(d)), ceil(d)), round(d)), fract(d))
        h = fold(fold(fold(fold(h, uint(floori(d))), uint(ceili(d))), uint(roundi(d))),
                 uint(trunci(d)))
    }
    return fold(h, round(float4(-0.5, 0.5, 1.5, -2.5)))
}

[test(description = "floor, ceil, round, fract and their integer forms compile in place and give the interpreter's bits: doubles round as C does, floats as the host's build of the runtime - out of the range of int an SSE2 build answers -2^31 - and half way rounds away from zero")]
def test_math_rounding(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let fs <- math_floats()
    let ds <- math_doubles()
    let want = math_rounding(fs, ds)
    var code = jit_in_place(t, ["math_rounding"],
                            ["floor", "ceil", "round", "fract", "floori", "ceili", "roundi",
                             "trunci"])
    t |> equal(math_rounding(fs, ds), want)
    unsafe(remove_jit(@@math_rounding))
    release(code)
}

//! `x` with its zeros of either sign taken as one
def private whole(x : float) : float => x == 0.0 ? 0.0 : x

def private whole(v : float4) : float4 => float4(whole(v.x), whole(v.y), whole(v.z), whole(v.w))

[export, sideeffects, no_jit]
def math_whole(fs : array<float>) : uint64 {
    var h = 14695981039346656037ul
    for (x in fs) {
        let v = float4(x, -x, x + 0.5, x * 0.25)
        h = fold(fold(fold(fold(h, whole(floor(x))), whole(ceil(x))), whole(round(x))),
                 whole(fract(x)))
        h = fold(fold(fold(fold(h, whole(floor(v))), whole(ceil(v))), whole(round(v))),
                 whole(fract(v)))
        h = fold(fold(fold(h, uint(floori(x))), uint(ceili(x))), uint(roundi(x)))
        h = fold(fold(fold(h, floori(v)), ceili(v)), roundi(v))
    }
    return h
}

[test(description = "the rounding of floats written for an SSE4 build of the runtime, roundps, gives the interpreter's values wherever the two builds agree: in the range of int, with zeros of either sign taken as one")]
def test_math_rounding_sse4(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let fs <- [0.0, -0.0, 1.0, -1.0, 0.5, -0.5, 2.5, -2.5, 0.49999997, 1.75, -3.25, 1e-20,
               16777217.0, 1e9, -1e9]
    let want = math_whole(fs)
    var code = jit_these(t, ["math_whole"], false, 0, 4)
    t |> equal(math_whole(fs), want)
    unsafe(remove_jit(@@math_whole))
    release(code)
}

[export, sideeffects, no_jit]
def math_normals(fs : array<float>) : uint64 {
    var h = 14695981039346656037ul
    for (x in fs) {
        for (y in fs) {
            let v = float4(x, y, 1.5, -0.25)
            h = fold(fold(h, normalize(v)), fast_normalize(v))
            h = fold(fold(h, normalize(v.xyz)), fast_normalize(v.zxy))
            h = fold(fold(h, normalize(v.xy)), fast_normalize(v.yx))
            h = fold(h, inv_distance_sq(v.xy, float2(y, 0.5)))
        }
    }
    return fold(h, normalize(float3(1e-20, 0.0, 1e-21)))
}

[test(description = "normalize, fast_normalize and inv_distance_sq of two lanes compile in place and give the interpreter's bits: the squares are summed in the host build's order, and normalize gives 0 in each lane whose sum is below 4e-19")]
def test_math_normals(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let fs <- math_floats()
    let want = math_normals(fs)
    var code = jit_in_place(t, ["math_normals"], ["normalize", "fast_normalize", "inv_distance_sq"])
    t |> equal(math_normals(fs), want)
    unsafe(remove_jit(@@math_normals))
    release(code)
}

[export, sideeffects, no_jit]
def normals_sse4(vs : array<float4>; ts : array<float3>) : uint64 {
    var h = 14695981039346656037ul
    for (v in vs) {
        h = fold(fold(h, normalize(v)), fast_normalize(v))
        h = fold(fold(h, normalize(v.xyz)), fast_normalize(v.zxy))
        h = fold(fold(h, normalize(v.xy)), fast_normalize(v.yx))
    }
    for (v in ts) {
        h = fold(h, normalize(v))
    }
    return h
}

[test(description = "normalize and fast_normalize written for an SSE4 build of the runtime compile in place and give the interpreter's bits where the two builds agree: on vectors whose sums of squares are exact in any order, and for normalize of three lanes, which both builds divide by the same sum, on sums whose order rounds")]
def test_math_normals_sse4(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let vs <- [float4(1.0, 2.0, 2.0, 4.0), float4(3.0, -4.0, 12.0, 84.0),
               float4(-0.5, 8.0, 0.25, 2.0),
               float4(6.0, 0.0, -1.0, 16.0)]
    let ts <- [float3(0.5, 0.5, 0.2), float3(0.5, 0.2, 0.7), float3(0.5, 0.3, 0.7),
               float3(0.5, 0.7, 0.2)]
    let want = normals_sse4(vs, ts)
    var code = jit_in_place(t, ["normals_sse4"], ["normalize", "fast_normalize"], 4)
    t |> equal(normals_sse4(vs, ts), want)
    unsafe(remove_jit(@@normals_sse4))
    release(code)
}

[export, sideeffects, no_jit]
def math_powers(fs : array<float>) : uint64 {
    var h = 14695981039346656037ul
    for (x in fs) {
        for (y in fs) {
            h = fold(h, pow_est(float4(x, y, 2.0, 0.3), float4(y, x, 0.0, 1.5)))
            h = fold(fold(h, pow_est(float3(x), float3(2.5))), pow_est(float2(3.0, x), float2(y)))
        }
    }
    return h
}

[test(description = "pow_est of float vectors compiles in place and gives the interpreter's bits: the runtime's polynomial estimates of log2 and exp2, and 1 where the power is 0")]
def test_math_powers(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let fs <- math_floats()
    let want = math_powers(fs)
    var code = jit_in_place(t, ["math_powers"], ["pow_est"])
    t |> equal(math_powers(fs), want)
    unsafe(remove_jit(@@math_powers))
    release(code)
}

