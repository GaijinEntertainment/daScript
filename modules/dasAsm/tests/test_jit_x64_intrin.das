options gen2
options indenting = 4
options rtti

require dastest/testing_boost public
require asm/asm_x64
require asm/jit_x64
require daslib/rtti
require jit
require math
require strings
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

[export, sideeffects, no_jit]
def compares_32(f, g : float4; p, q : float3; i, j : int2; u, v : uint4) : uint64 {
    var h = 14695981039346656037ul
    h = fold(h, cmp_eq(f, g))
    h = fold(h, cmp_ne(f, g))
    h = fold(h, cmp_lt(f, g))
    h = fold(h, cmp_le(f, g))
    h = fold(h, cmp_gt(f, g))
    h = fold(h, cmp_ge(f, g))
    h = fold(h, cmp_eq(p, q))
    h = fold(h, cmp_ne(p, q))
    h = fold(h, cmp_lt(p, q))
    h = fold(h, cmp_le(p, q))
    h = fold(h, cmp_gt(p, q))
    h = fold(h, cmp_ge(p, q))
    h = fold(h, cmp_eq(i, j))
    h = fold(h, cmp_ne(i, j))
    h = fold(h, cmp_lt(i, j))
    h = fold(h, cmp_le(i, j))
    h = fold(h, cmp_gt(i, j))
    h = fold(h, cmp_ge(i, j))
    h = fold(h, cmp_eq(u, v))
    h = fold(h, cmp_ne(u, v))
    h = fold(h, cmp_lt(u, v))
    h = fold(h, cmp_le(u, v))
    h = fold(h, cmp_gt(u, v))
    h = fold(h, cmp_ge(u, v))
    h = fold(h, cmp_lt(u, uint4(0x80000000u, 1u, 0xffffffffu, 0u)))
    h = fold(h, cmp_ge(f, float4(0.0, -0.0, 1.0, -1.0)))
    h = fold(h, cmp_gt(int2(-1, 7), i))
    return h
}

[export, sideeffects, no_jit]
def compares_small(s, t : short8; w, x : ushort4; m, n : ushort2; b, c : byte2; d, e : byte3;
                   k, l : ubyte16; o, r : ubyte8; y, z : short3) : uint64 {
    var h = 14695981039346656037ul
    h = fold(h, cmp_eq(s, t))
    h = fold(h, cmp_ne(s, t))
    h = fold(h, cmp_lt(s, t))
    h = fold(h, cmp_le(s, t))
    h = fold(h, cmp_gt(s, t))
    h = fold(h, cmp_ge(s, t))
    h = fold(h, cmp_eq(w, x))
    h = fold(h, cmp_ne(w, x))
    h = fold(h, cmp_lt(w, x))
    h = fold(h, cmp_le(w, x))
    h = fold(h, cmp_gt(w, x))
    h = fold(h, cmp_ge(w, x))
    h = fold(h, cmp_eq(m, n))
    h = fold(h, cmp_ne(m, n))
    h = fold(h, cmp_lt(m, n))
    h = fold(h, cmp_le(m, n))
    h = fold(h, cmp_gt(m, n))
    h = fold(h, cmp_ge(m, n))
    h = fold(h, cmp_eq(b, c))
    h = fold(h, cmp_ne(b, c))
    h = fold(h, cmp_lt(b, c))
    h = fold(h, cmp_le(b, c))
    h = fold(h, cmp_gt(b, c))
    h = fold(h, cmp_ge(b, c))
    h = fold(h, cmp_eq(d, e))
    h = fold(h, cmp_ne(d, e))
    h = fold(h, cmp_lt(d, e))
    h = fold(h, cmp_le(d, e))
    h = fold(h, cmp_gt(d, e))
    h = fold(h, cmp_ge(d, e))
    h = fold(h, cmp_eq(k, l))
    h = fold(h, cmp_ne(k, l))
    h = fold(h, cmp_lt(k, l))
    h = fold(h, cmp_le(k, l))
    h = fold(h, cmp_gt(k, l))
    h = fold(h, cmp_ge(k, l))
    h = fold(h, cmp_eq(o, r))
    h = fold(h, cmp_ne(o, r))
    h = fold(h, cmp_lt(o, r))
    h = fold(h, cmp_le(o, r))
    h = fold(h, cmp_gt(o, r))
    h = fold(h, cmp_ge(o, r))
    h = fold(h, cmp_eq(y, z))
    h = fold(h, cmp_ne(y, z))
    h = fold(h, cmp_lt(y, z))
    h = fold(h, cmp_le(y, z))
    h = fold(h, cmp_gt(y, z))
    h = fold(h, cmp_ge(y, z))
    h = fold(h, cmp_le(w, ushort4(32768, 32767, 0, 65535)))
    h = fold(h, cmp_gt(k, ubyte16(128)))
    return h
}

[export, sideeffects, no_jit]
def compares_wide(f, g : vfloat8; i, j : vint16; u, v : vuint8) : uint64 {
    var h = 14695981039346656037ul
    h = fold(h, cmp_eq(f, g))
    h = fold(h, cmp_ne(f, g))
    h = fold(h, cmp_lt(f, g))
    h = fold(h, cmp_le(f, g))
    h = fold(h, cmp_gt(f, g))
    h = fold(h, cmp_ge(f, g))
    h = fold(h, cmp_eq(i, j))
    h = fold(h, cmp_ne(i, j))
    h = fold(h, cmp_lt(i, j))
    h = fold(h, cmp_le(i, j))
    h = fold(h, cmp_gt(i, j))
    h = fold(h, cmp_ge(i, j))
    h = fold(h, cmp_eq(u, v))
    h = fold(h, cmp_ne(u, v))
    h = fold(h, cmp_lt(u, v))
    h = fold(h, cmp_le(u, v))
    h = fold(h, cmp_gt(u, v))
    h = fold(h, cmp_ge(u, v))
    h = fold(h, cmp_lt(u, vuint8(0x80000000u)))
    return h
}

[export, sideeffects, no_jit]
def compares_wide_small(s, t : short16; w, x : ushort32; b, c : byte32; k, l : ubyte64) : uint64 {
    var h = 14695981039346656037ul
    h = fold(h, cmp_eq(s, t))
    h = fold(h, cmp_ne(s, t))
    h = fold(h, cmp_lt(s, t))
    h = fold(h, cmp_le(s, t))
    h = fold(h, cmp_gt(s, t))
    h = fold(h, cmp_ge(s, t))
    h = fold(h, cmp_eq(w, x))
    h = fold(h, cmp_ne(w, x))
    h = fold(h, cmp_lt(w, x))
    h = fold(h, cmp_le(w, x))
    h = fold(h, cmp_gt(w, x))
    h = fold(h, cmp_ge(w, x))
    h = fold(h, cmp_eq(b, c))
    h = fold(h, cmp_ne(b, c))
    h = fold(h, cmp_lt(b, c))
    h = fold(h, cmp_le(b, c))
    h = fold(h, cmp_gt(b, c))
    h = fold(h, cmp_ge(b, c))
    h = fold(h, cmp_eq(k, l))
    h = fold(h, cmp_ne(k, l))
    h = fold(h, cmp_lt(k, l))
    h = fold(h, cmp_le(k, l))
    h = fold(h, cmp_gt(k, l))
    h = fold(h, cmp_ge(k, l))
    return h
}

[test(description = "cmp_eq, cmp_ne, cmp_lt, cmp_le, cmp_gt and cmp_ge of float, int and uint lanes, of 16-bit and 8-bit lanes signed and unsigned, of three small lanes and of wide vectors compile in place: each lane is -1 where the comparison holds and 0 where not, a NaN lane unequal to everything, an unsigned lane ordered as unsigned; the answers are the interpreter's")]
def test_lane_compares(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let nan = unsafe(reinterpret<float>(0x7fc00000))
    let f = float4(nan, -0.0, 2.5, -7.0)
    let g = float4(1.0, 0.0, 2.5, nan)
    let fw = vfloat8(f, g)
    let gw = vfloat8(g, float4(3.0, -0.0, nan, -7.0))
    let want32 = compares_32(f, g, float3(nan, 1.0, -2.0), float3(nan, 1.0, 3.0),
                             patterned(int2(), 2), patterned(int2(), 3), patterned(uint4(), 4),
                             patterned(uint4(), 5))
    let want_small = compares_small(patterned(short8(), 2), patterned(short8(), 3),
                                    patterned(ushort4(), 4), patterned(ushort4(), 5),
                                    patterned(ushort2(), 6), patterned(ushort2(), 7),
                                    patterned(byte2(), 8), patterned(byte2(), 9),
                                    patterned(byte3(), 10), patterned(byte3(), 11),
                                    patterned(ubyte16(), 12), patterned(ubyte16(), 13),
                                    patterned(ubyte8(), 14), patterned(ubyte8(), 15),
                                    patterned(short3(), 16), patterned(short3(), 17))
    let want_wide = compares_wide(fw, gw, patterned(vint16(), 2), patterned(vint16(), 3),
                                  patterned(vuint8(), 4), patterned(vuint8(), 5))
    let want_wide_small = compares_wide_small(patterned(short16(), 6), patterned(short16(), 7),
                                              patterned(ushort32(), 8), patterned(ushort32(), 9),
                                              patterned(byte32(), 10), patterned(byte32(), 11),
                                              patterned(ubyte64(), 12), patterned(ubyte64(), 13))
    var code = jit_in_place(t, ["compares_32", "compares_small", "compares_wide",
                                "compares_wide_small"],
                         ["cmp_eq", "cmp_ne", "cmp_lt", "cmp_le", "cmp_gt", "cmp_ge"])
    t |> equal(compares_32(f, g, float3(nan, 1.0, -2.0), float3(nan, 1.0, 3.0),
                           patterned(int2(), 2), patterned(int2(), 3), patterned(uint4(), 4),
                           patterned(uint4(), 5)), want32)
    t |> equal(compares_small(patterned(short8(), 2), patterned(short8(), 3),
                              patterned(ushort4(), 4), patterned(ushort4(), 5),
                              patterned(ushort2(), 6), patterned(ushort2(), 7),
                              patterned(byte2(), 8), patterned(byte2(), 9),
                              patterned(byte3(), 10), patterned(byte3(), 11),
                              patterned(ubyte16(), 12), patterned(ubyte16(), 13),
                              patterned(ubyte8(), 14), patterned(ubyte8(), 15),
                              patterned(short3(), 16), patterned(short3(), 17)), want_small)
    t |> equal(compares_wide(fw, gw, patterned(vint16(), 2), patterned(vint16(), 3),
                             patterned(vuint8(), 4), patterned(vuint8(), 5)), want_wide)
    t |> equal(compares_wide_small(patterned(short16(), 6), patterned(short16(), 7),
                                   patterned(ushort32(), 8), patterned(ushort32(), 9),
                                   patterned(byte32(), 10), patterned(byte32(), 11),
                                   patterned(ubyte64(), 12), patterned(ubyte64(), 13)),
               want_wide_small)
    unsafe {
        remove_jit(@@compares_32)
        remove_jit(@@compares_small)
        remove_jit(@@compares_wide)
        remove_jit(@@compares_wide_small)
    }
    release(code)
}

[export, sideeffects, no_jit]
def selects(m : int3; a, b : float3; n : short8; c, d : half8; o, e, g : byte4; q : short3;
            i, j : half3; w : vint8; x, y : vfloat8; z : short32; k, l : half32) : uint64 {
    var h = 14695981039346656037ul
    h = fold(h, select(m, a, b))
    h = fold(h, select(n, c, d))
    h = fold(h, select(o, e, g))
    h = fold(h, select(q, i, j))
    h = fold(h, select(w, x, y))
    h = fold(h, select(z, k, l))
    h = fold(h, select(int3(-1, 0, 0x0ff00ff0), a, float3(1.0, 2.0, 3.0)))
    h = fold(h, select(cmp_lt(x, y), x, y))
    return h
}

[test(description = "select(mask, a, b) of 32-bit lanes, of small lanes in a register, of three small lanes and of wide vectors, half floats among them, compiles in place: each byte comes from a where the mask's byte is set and from b where it is clear; the answers are the interpreter's")]
def test_lane_select(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = selects(patterned(int3(), 2), patterned(float3(), 3), patterned(float3(), 4),
                   patterned(short8(), 5), patterned(half8(), 6), patterned(half8(), 7),
                   patterned(byte4(), 8), patterned(byte4(), 9), patterned(byte4(), 10),
                   patterned(short3(), 11), patterned(half3(), 12), patterned(half3(), 13),
                   patterned(vint8(), 14), patterned(vfloat8(), 15), patterned(vfloat8(), 16),
                   patterned(short32(), 17), patterned(half32(), 18), patterned(half32(), 19))
    var code = jit_in_place(t, ["selects"], ["select"])
    t |> equal(selects(patterned(int3(), 2), patterned(float3(), 3), patterned(float3(), 4),
                       patterned(short8(), 5), patterned(half8(), 6), patterned(half8(), 7),
                       patterned(byte4(), 8), patterned(byte4(), 9), patterned(byte4(), 10),
                       patterned(short3(), 11), patterned(half3(), 12), patterned(half3(), 13),
                       patterned(vint8(), 14), patterned(vfloat8(), 15), patterned(vfloat8(), 16),
                       patterned(short32(), 17), patterned(half32(), 18), patterned(half32(), 19)),
               want)
    unsafe(remove_jit(@@selects))
    release(code)
}

[export, sideeffects, no_jit]
def averages(a, b : ubyte4; c, d : ushort8; e, f : ubyte3; g, i : ubyte64; j, k : ushort32;
             l, m : ushort2) : uint64 {
    var h = 14695981039346656037ul
    h = fold(fold(h, avg(a, b)), sub_sat(a, b))
    h = fold(fold(h, avg(c, d)), sub_sat(c, d))
    h = fold(fold(h, avg(e, f)), sub_sat(e, f))
    h = fold(fold(h, avg(g, i)), sub_sat(g, i))
    h = fold(fold(h, avg(j, k)), sub_sat(j, k))
    h = fold(fold(h, avg(l, m)), sub_sat(l, m))
    h = fold(fold(h, avg(c, ushort8(65535))), sub_sat(ushort8(7), c))
    return h
}

[test(description = "avg and sub_sat of unsigned 8-bit and 16-bit lanes, in a register, as three small lanes and wide, compile in place: the average rounds up, the difference is 0 where b is not below a; the answers are the interpreter's")]
def test_unsigned_lanes(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = averages(patterned(ubyte4(), 2), patterned(ubyte4(), 3), patterned(ushort8(), 4),
                        patterned(ushort8(), 5), patterned(ubyte3(), 6), patterned(ubyte3(), 7),
                        patterned(ubyte64(), 8), patterned(ubyte64(), 9),
                        patterned(ushort32(), 10), patterned(ushort32(), 11),
                        patterned(ushort2(), 12), patterned(ushort2(), 13))
    var code = jit_in_place(t, ["averages"], ["avg", "sub_sat"])
    t |> equal(averages(patterned(ubyte4(), 2), patterned(ubyte4(), 3), patterned(ushort8(), 4),
                        patterned(ushort8(), 5), patterned(ubyte3(), 6), patterned(ubyte3(), 7),
                        patterned(ubyte64(), 8), patterned(ubyte64(), 9),
                        patterned(ushort32(), 10), patterned(ushort32(), 11),
                        patterned(ushort2(), 12), patterned(ushort2(), 13)), want)
    unsafe(remove_jit(@@averages))
    release(code)
}

[export, sideeffects, no_jit]
def lattice_dots(acc : int4; a, b : byte16; u : ubyte16; s, r : short8; wacc : vint8;
                 wa, wb : byte32;
                 wu : ubyte64; wb64 : byte64; ws, wr : short32) : uint64 {
    var h = 14695981039346656037ul
    h = fold(h, idot4(acc, a, b))
    h = fold(h, idot4(acc, u, b))
    h = fold(h, idot4(a, b))
    h = fold(h, idot4(u, b))
    h = fold(h, idot(a, b))
    h = fold(h, idot(u, b))
    h = fold(h, idot2(acc, s, r))
    h = fold(h, idot2(s, r))
    h = fold(h, idot2(s, short8(-32768)))
    h = fold(h, idot4(wacc, wa, wb))
    h = fold(h, idot4(wa, wb))
    h = fold(h, idot4(wu, wb64))
    h = fold(h, idot2(ws, wr))
    h = fold(h, idot4(int4(1, -2, 0x7fffffff, 4), u, byte16(-128)))
    return h
}

[test(description = "idot4, idot and idot2 compile in place: four products of 8-bit lanes, signed or with the first unsigned, summed into each 32-bit lane, all sixteen into one number, two products of 16-bit lanes into each lane, with an accumulator added and wide forms 16 bytes at a time; the answers are the interpreter's")]
def test_integer_dots(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = lattice_dots(patterned(int4(), 2), patterned(byte16(), 3), patterned(byte16(), 4),
                    patterned(ubyte16(), 5), patterned(short8(), 6), patterned(short8(), 7),
                    patterned(vint8(), 8), patterned(byte32(), 9), patterned(byte32(), 10),
                    patterned(ubyte64(), 11), patterned(byte64(), 12), patterned(short32(), 13),
                    patterned(short32(), 14))
    var code = jit_in_place(t, ["lattice_dots"], ["idot4", "idot", "idot2"])
    t |> equal(lattice_dots(patterned(int4(), 2), patterned(byte16(), 3), patterned(byte16(), 4),
                    patterned(ubyte16(), 5), patterned(short8(), 6), patterned(short8(), 7),
                    patterned(vint8(), 8), patterned(byte32(), 9), patterned(byte32(), 10),
                    patterned(ubyte64(), 11), patterned(byte64(), 12), patterned(short32(), 13),
                    patterned(short32(), 14)), want)
    unsafe(remove_jit(@@lattice_dots))
    release(code)
}

[export, sideeffects, no_jit]
def shuffles(lut : byte16; idx : ubyte16; wl : byte32; wi : ubyte32; ll : byte64;
             li : ubyte64) : uint64 {
    var h = 14695981039346656037ul
    h = fold(h, shuffle(lut, idx))
    h = fold(h, shuffle(wl, wi))
    h = fold(h, shuffle(ll, li))
    h = fold(h, shuffle(lut, ubyte16(243)))
    return h
}

[test(description = "shuffle(lut, idx) of 16, 32 and 64 bytes compiles in place: byte i is the byte of its 16 of lut that the low four bits of idx's byte i pick, whatever the high bits; the answers are the interpreter's")]
def test_byte_shuffle(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = shuffles(patterned(byte16(), 2), patterned(ubyte16(), 3), patterned(byte32(), 4),
                        patterned(ubyte32(), 5), patterned(byte64(), 6), patterned(ubyte64(), 7))
    var code = jit_in_place(t, ["shuffles"], ["shuffle"])
    t |> equal(shuffles(patterned(byte16(), 2), patterned(ubyte16(), 3), patterned(byte32(), 4),
                        patterned(ubyte32(), 5), patterned(byte64(), 6), patterned(ubyte64(), 7)),
               want)
    unsafe(remove_jit(@@shuffles))
    release(code)
}

[export, sideeffects, no_jit]
def interleaves(a, b : byte16; c, d : ubyte16) : uint64 {
    var h = 14695981039346656037ul
    h = fold(fold(h, zip_low(a, b)), zip_high(a, b))
    h = fold(fold(h, unzip_even(a, b)), unzip_odd(a, b))
    h = fold(fold(h, zip_low(c, d)), zip_high(c, d))
    h = fold(fold(h, unzip_even(c, d)), unzip_odd(c, d))
    h = fold(h, unzip_odd(c, ubyte16(165)))
    return h
}

[test(description = "zip_low, zip_high, unzip_even and unzip_odd of 16 bytes compile in place: the zips interleave a half of a with the same half of b, the unzips put the even or the odd bytes of a before those of b; the answers are the interpreter's")]
def test_byte_interleaves(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = interleaves(patterned(byte16(), 2), patterned(byte16(), 3), patterned(ubyte16(), 4),
                           patterned(ubyte16(), 5))
    var code = jit_in_place(t, ["interleaves"], ["zip_low", "zip_high", "unzip_even", "unzip_odd"])
    t |> equal(interleaves(patterned(byte16(), 2), patterned(byte16(), 3), patterned(ubyte16(), 4),
                           patterned(ubyte16(), 5)), want)
    unsafe(remove_jit(@@interleaves))
    release(code)
}

struct WidePair {
    a : vfloat8
    b : vfloat8
}

[export, sideeffects, no_jit]
def compares_behind_pointers(p : WidePair; arr : array<vfloat8>) : uint64 {
    var h = 14695981039346656037ul
    h = fold(h, cmp_lt(p.a, p.b))
    h = fold(h, cmp_gt(arr[1], arr[0]))
    h = fold(h, select(cmp_le(arr[0], p.b), p.a, arr[1]))
    return h
}

[test(description = "a lane compare or select whose wide operands are fields of a struct behind a pointer or elements of an array compiles in place and reads each operand where it lies; the answers are the interpreter's")]
def test_lane_operands_behind_pointers(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let p = WidePair(a = patterned(vfloat8(), 2), b = patterned(vfloat8(), 3))
    let arr <- [patterned(vfloat8(), 4), patterned(vfloat8(), 5)]
    let want = compares_behind_pointers(p, arr)
    var code = jit_in_place(t, ["compares_behind_pointers"],
                            ["cmp_lt", "cmp_gt", "cmp_le", "select"])
    t |> equal(compares_behind_pointers(p, arr), want)
    unsafe(remove_jit(@@compares_behind_pointers))
    release(code)
}

struct WideMask {
    m : vint8
}

[export, sideeffects, no_jit]
def masks_behind_pointers(var h : WideMask; a, b : vint8) : vint8 {
    h.m = cmp_ge(a, b)
    return cmp_lt(a, b)
}

[test(description = "a wide lane compare stored into a field of a struct behind a pointer, or returned through the result the caller passes, compiles in place and writes every lane where its consumer reads it; the answers are the interpreter's")]
def test_lane_results_behind_pointers(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let a = patterned(vint8(), 7)
    let b = patterned(vint8(), 8)
    var want_h : WideMask
    let want = masks_behind_pointers(want_h, a, b)
    var code = jit_in_place(t, ["masks_behind_pointers"], ["cmp_ge", "cmp_lt"])
    var got_h : WideMask
    let got = masks_behind_pointers(got_h, a, b)
    t |> equal(got, want)
    t |> equal(got_h.m, want_h.m)
    unsafe(remove_jit(@@masks_behind_pointers))
    release(code)
}

[export, sideeffects, no_jit]
def copies_of_constant_sizes(var d : array<uint8>; s : array<uint8>) {
    unsafe {
        memcpy(addr(d[0]), addr(s[3]), 0)
        memcpy(addr(d[1]), addr(s[5]), 1)
        memcpy(addr(d[4]), addr(s[7]), 2u)
        memcpy(addr(d[8]), addr(s[9]), 3l)
        memcpy(addr(d[13]), addr(s[11]), 4ul)
        memcpy(addr(d[19]), addr(s[13]), 5)
        memcpy(addr(d[26]), addr(s[15]), 7)
        memcpy(addr(d[35]), addr(s[17]), 8)
        memcpy(addr(d[45]), addr(s[19]), 9)
        memcpy(addr(d[56]), addr(s[21]), 15)
        memcpy(addr(d[73]), addr(s[23]), 16)
        memcpy(addr(d[91]), addr(s[25]), 17)
        memcpy(addr(d[110]), addr(s[27]), 31)
        memcpy(addr(d[143]), addr(s[29]), 32)
        memcpy(addr(d[177]), addr(s[31]), 33)
        memcpy(addr(d[212]), addr(s[33]), 100)
        memcpy(addr(d[314]), addr(s[35]), 128)
        memmove(addr(d[620]), addr(d[622]), 3)
        memmove(addr(d[630]), addr(d[627]), 7u)
        memmove(addr(d[640]), addr(d[644]), 13l)
        memmove(addr(d[660]), addr(d[655]), 16ul)
        memmove(addr(d[680]), addr(d[683]), 29)
        memmove(addr(d[720]), addr(d[711]), 32)
    }
}

[export, sideeffects, no_jit]
def copies_of_other_sizes(var d : array<uint8>; s : array<uint8>; n : int) {
    unsafe {
        memcpy(addr(d[444]), addr(s[37]), 129)
        memcpy(addr(d[575]), addr(s[39]), n)
        memmove(addr(d[760]), addr(d[750]), 33)
        memmove(addr(d[800]), addr(d[790]), n)
    }
}

[test(description = "memcpy and memmove of a constant size up to 128 and 32 bytes, of every size type, compile in place; every copy, of overlapping bytes in either direction and of a larger or variable size too, gives the runtime's bytes, and the bytes around each copy stay as they were")]
def test_memory_copies(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let s <- [for (i in range(256)); uint8(i * 37 + 11)]
    var want <- [for (i in range(900)); uint8(i * 13 + 5)]
    var got := want
    copies_of_constant_sizes(want, s)
    copies_of_other_sizes(want, s, 21)
    var code = jit_in_place(t, ["copies_of_constant_sizes"], ["memcpy", "memmove"])
    var other = jit_these(t, ["copies_of_other_sizes"])
    copies_of_constant_sizes(got, s)
    copies_of_other_sizes(got, s, 21)
    for (w, g, i in want, got, count()) {
        t |> equal(g, w, "byte {i}")
    }
    unsafe {
        remove_jit(@@copies_of_constant_sizes)
        remove_jit(@@copies_of_other_sizes)
    }
    release(code)
    release(other)
}

[export, sideeffects, no_jit]
def fills_of_each_width(var d : array<uint8>; n : int) {
    unsafe {
        memset8(addr(d[1]), uint8(0xa5), 0)
        memset8(addr(d[3]), uint8(0xa5), 1)
        memset8(addr(d[6]), uint8(0x5a), 7)
        memset8(addr(d[15]), uint8(0x3c), 31)
        memset8(addr(d[50]), uint8(0xc3), 128)
        memset16(addr(d[340]), uint16(0x1234), 1)
        memset16(addr(d[345]), uint16(0xfedc), 3)
        memset16(addr(d[353]), uint16(0x0102), 13)
        memset16(addr(d[381]), uint16(0xabcd), n)
        memset32(addr(d[430]), 0x89abcdefu, 1)
        memset32(addr(d[437]), 0x01020304u, 7)
        memset32(addr(d[467]), 0xdeadbeefu, n)
        memset64(addr(d[560]), 0x0102030405060708ul, 3)
        memset64(addr(d[587]), 0xf0e0d0c0b0a09080ul, n)
        memset128(addr(d[760]), uint4(1u, 0x80000000u, 0xffu, 7u), 2)
        memset128(addr(d[795]), uint4(0x11223344u, 5u, 6u, 0xffffffffu), n)
        memset128(addr(d[1140]), uint4(9u, 8u, 7u, 6u), 0)
        memset32(addr(d[1160]), 0x55555555u, 0)
    }
}

[export, sideeffects, no_jit]
def fills_of_bytes_by_count(var d : array<uint8>; n : int) {
    unsafe {
        memset8(addr(d[180]), uint8(0x77), 130)
        memset8(addr(d[312]), uint8(0x66), n)
    }
}

[test(description = "memset16 to memset128 of any count and memset8 of a constant count up to 128 compile in place; every fill, memset8 of a variable or larger count too, leaves count copies of the value at the pointer, and no byte past the fill changes")]
def test_memory_fills(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    for (n in fixed_array(0, 1, 2, 3, 5, 15, 21)) {
        var inscope want <- [for (i in range(1200)); uint8(i * 7 + 3)]
        var inscope got := want
        fills_of_each_width(want, n)
        fills_of_bytes_by_count(want, n)
        var code = jit_in_place(t, ["fills_of_each_width"],
                                ["memset8", "memset16", "memset32", "memset64", "memset128"])
        var other = jit_these(t, ["fills_of_bytes_by_count"])
        fills_of_each_width(got, n)
        fills_of_bytes_by_count(got, n)
        for (w, g, i in want, got, count()) {
            t |> equal(g, w, "count {n}, byte {i}")
        }
        unsafe {
            remove_jit(@@fills_of_each_width)
            remove_jit(@@fills_of_bytes_by_count)
        }
        release(code)
        release(other)
    }
}

[export, sideeffects, no_jit]
def lengths_of(s : string; a : array<int>; tab : table<int; int>) : int {
    var total = 0
    unsafe {
        let p = reinterpret<uint8?>(s)
        for (k in range(length(s) + 1)) {
            let tail = reinterpret<string>(p + k)
            total += length(tail) * (k + 1) + (empty(tail) ? 1000000 : 0)
        }
    }
    let none : string
    return (total + length(none) + (empty(none) ? 7 : 0) + length(a) * 11 + (empty(a) ? 13 : 0)
        + length(tab) * 17 + (empty(tab) ? 19 : 0))
}

[test(description = "length and empty compile in place: length of a string counts its bytes up to the zero from any alignment, null and empty strings are length zero and empty, and length and empty of an array or a table read the size in its header; every answer is the interpreter's")]
def test_lengths_and_emptiness(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let texts <- [for (n in range(70)); repeat("x", n)]
    var want : array<int>
    want |> reserve(length(texts))
    for (text, n in texts, count()) {
        var inscope a <- [for (i in range(n % 5)); i]
        var inscope tab <- {for (i in range(n % 5)); i => i}
        want |> push(lengths_of(text, a, tab))
    }
    var code = jit_in_place(t, ["lengths_of"], ["length", "empty"])
    for (text, n, w in texts, count(), want) {
        var inscope a <- [for (i in range(n % 5)); i]
        var inscope tab <- {for (i in range(n % 5)); i => i}
        t |> equal(lengths_of(text, a, tab), w, "length {n}")
    }
    unsafe(remove_jit(@@lengths_of))
    release(code)
}

variant Case {
    whole : float
    pair : float2
    text : string
}

[export, sideeffects, no_jit]
def variant_cases(var v : Case; k : int; p : void?) : int {
    let before = variant_index(v)
    prefetch(p)
    unsafe(set_variant_index(v, k))
    let after = variant_index(v)
    unsafe(set_variant_index(v, 0))
    return before * 100 + after * 10 + variant_index(v) + (is_standalone_exe() ? 1000 : 0)
}

[test(description = "variant_index, set_variant_index, prefetch and is_standalone_exe compile in place: variant_index reads the number of a variant's case and set_variant_index writes it, prefetch changes nothing the program sees, and is_standalone_exe is false, as the interpreter answers")]
def test_variant_cases_and_hints(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var a = Case(pair = float2(1., 2.))
    var b = Case(text = "x")
    var nothing : void?
    let want_a = variant_cases(a, 2, nothing)
    let want_b = variant_cases(b, 1, unsafe(addr(a)))
    t |> equal(want_a, 120)
    var code = jit_in_place(t, ["variant_cases"],
                            ["variant_index", "set_variant_index", "prefetch", "is_standalone_exe"])
    var c = Case(pair = float2(1., 2.))
    var e = Case(text = "x")
    t |> equal(variant_cases(c, 2, nothing), want_a)
    t |> equal(variant_cases(e, 1, unsafe(addr(c))), want_b)
    unsafe(remove_jit(@@variant_cases))
    release(code)
}

[export, sideeffects, no_jit]
def counts_and_products(x : uint; y : uint64; a, b : uint64) : uint64 {
    let p = mul128(a, b)
    let q = mul128(0xfffffffffffffffful, 0xfffffffffffffffful)
    return (uint64(popcnt(x)) + popcnt(y) * 100ul + uint64(popcnt(0xf0f0f0f0u)) * 10000ul
        + popcnt(0x8000000000000001ul) * 1000000ul + p.x * 3ul + p.y * 5ul + q.x * 7ul + q.y * 11ul)
}

[test(description = "popcnt and mul128 compile in place: popcnt of 32 and 64 bits is the count of set bits, and mul128 is the full 128-bit product split into its low and high halves, for constants and values alike")]
def test_bit_counts_and_wide_products(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let xs = fixed_array(0u, 1u, 0xffffffffu, 0x80000000u, 0x12345678u)
    let ys = fixed_array(0ul, 0xfffffffffffffffful, 0x8000000000000000ul, 0x0123456789abcdeful,
                         1ul)
    let want <- [for (x, y in xs, ys); counts_and_products(x, y, y, ~y + 3ul)]
    var code = jit_in_place(t, ["counts_and_products"], ["popcnt", "mul128"])
    for (x, y, w in xs, ys, want) {
        t |> equal(counts_and_products(x, y, y, ~y + 3ul), w, "{x} {y}")
    }
    unsafe(remove_jit(@@counts_and_products))
    release(code)
}

[export, sideeffects, no_jit]
def hashes_of(s : string; i8 : int8; u8 : uint8; i16 : int16; u16 : uint16; i : int; u : uint;
              i64 : int64; u64 : uint64; f : float; d : double; p : void?) : array<uint64> {
    return <- [hash(s), hash(i8), hash(u8), hash(i16), hash(u16), hash(i), hash(u), hash(i64),
               hash(u64), hash(f), hash(d), hash(p)]
}

[test(description = "hash compiles in place: hash of a string is the runtime's FNV-1a over pairs of bytes, null and empty strings included, and hash of a number of every width is the runtime's wyhash of its bytes; every answer is the interpreter's")]
def test_hashes(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let strings = fixed_array("", "a", "ab", "abc", "\xff\x80", "the quick brown fox jumps over",
                              "0123456789abcdef0123456789abcdef!")
    let none : string
    var args : array<string>
    args |> push(none)
    args |> push_from(strings)
    var rows : array<array<uint64>>
    rows |> reserve(length(args))
    for (s, k in args, count()) {
        let v = int64(k) * 320255973501901l - 3l
        rows |> emplace(hashes_of(s, int8(v), uint8(v), int16(v), uint16(v), int(v), uint(v), v,
                                  uint64(v), float(v) * 0.25, double(v) * 0.125lf,
                                  unsafe(reinterpret<void?>(v))))
    }
    var code = jit_in_place(t, ["hashes_of"], ["hash"])
    for (s, k, w in args, count(), rows) {
        let v = int64(k) * 320255973501901l - 3l
        var inscope g <- hashes_of(s, int8(v), uint8(v), int16(v), uint16(v), int(v), uint(v), v,
                           uint64(v), float(v) * 0.25, double(v) * 0.125lf,
                           unsafe(reinterpret<void?>(v)))
        for (x, y, j in g, w, count()) {
            t |> equal(x, y, "string {k}, hash {j}")
        }
    }
    unsafe(remove_jit(@@hashes_of))
    release(code)
}

[export, sideeffects, no_jit]
def left_to_the_runtime(text : string) : int => to_int(text)

[test(description = "a builtin the JIT has no code of its own for stays a call of the runtime, and the code's dump names it: the name every test here checks a builtin against")]
def test_runtime_calls_are_named(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var prog = JitProgram(dump = true)
    jit_globals(prog, this_context())
    jit_into(t, prog, ["left_to_the_runtime"])
    let called <- called_by(prog)
    t |> success(called |> key_exists("to_int"), "to_int is a call of the runtime")
}
