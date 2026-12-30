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
require daslib/f16_cvt
require daslib/x64_avx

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
    for (features in fixed_array(CpuFeatures.sse4_2, host_features())) {
        jit_in_place(t, ["math_abs_sign"], ["abs", "sign"], features)
        t |> equal(math_abs_sign(fs, ds, ns), want)
        unsafe(remove_jit(@@math_abs_sign))
    }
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
    jit_in_place(t, ["math_bounds"], ["min", "max", "clamp", "saturate"])
    t |> equal(math_bounds(fs, ds, ns), want)
    unsafe(remove_jit(@@math_bounds))
}

[export, sideeffects, no_jit]
def math_mad_lerp() : uint64 {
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
        var w16 = vfloat16(x)
        w16[9] = 0.75
        let m16 = mad(w16, w16, vfloat16(1.0))
        h = fold(fold(fold(h, m16[1]), m16[9]), m16[15])
    }
    for (k in range(-8, 9)) {
        let d = double(k) * 0.375lf
        h = fold(fold(h, mad(d, 1.25lf, 0.5lf)), lerp(d, 2.0lf, 0.25lf))
    }
    return h
}

[export, sideeffects, no_jit]
def math_mad_ints(ns : array<int>) : uint64 {
    var h = 14695981039346656037ul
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

[test(description = "mad and lerp, scalars, vectors with a vector or a scalar operand, doubles, integers and wide vectors, built for SSE4.2 and for the host's features, give the interpreter's bits. They compile in place, but for a mad of floats where the runtime fuses and the code is built without FMA")]
def test_math_mad_lerp(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let ns <- math_ints()
    let want = math_mad_lerp()
    let want_ints = math_mad_ints(ns)
    for (features in fixed_array(CpuFeatures.sse4_2, host_features())) {
        jit_in_place(t, ["math_mad_lerp"],
                     fuses_like_runtime(features) ? ["mad", "lerp"] : ["lerp"], features)
        t |> equal(math_mad_lerp(), want)
        unsafe(remove_jit(@@math_mad_lerp))
        jit_in_place(t, ["math_mad_ints"], ["mad"], features)
        t |> equal(math_mad_ints(ns), want_ints)
        unsafe(remove_jit(@@math_mad_ints))
    }
}

[export, sideeffects, no_jit]
def fused_sums(a, b, c : float; d, e, g : double) : uint64 {
    var h = fold(fold(14695981039346656037ul, mad(a, b, c)), mad(d, e, g))
    h = fold(fold(h, mad(float4(a), float4(b), float4(c))), mad(float3(a), b, float3(c)))
    let w = mad(vfloat8(a), vfloat8(b), vfloat8(c))
    let ws = mad(vfloat16(a), b, vfloat16(c))
    return fold(fold(fold(h, mad(float2(a), float2(b), float2(c))), w), ws)
}

//! what `fused_sums` answers when every `mad` in it gives `single`
//! for the floats and `double_sum` for the doubles
def private sums_of(single : float; double_sum : double) : uint64 {
    var h = fold(fold(14695981039346656037ul, single), double_sum)
    h = fold(fold(h, float4(single)), float3(single))
    return fold(fold(fold(h, float2(single)), vfloat8(single)), vfloat16(single))
}

[test(description = "mad of floats and doubles, scalars, vectors and wide vectors, rounds the sum once where the runtime fuses and the code is built for FMA: on operands whose product does not fit a float or a double it keeps the bits the separate product loses. For a runtime that does not fuse the product is rounded first, with FMA at hand too, and code built without FMA leaves the call to a runtime that fuses")]
def test_mad_is_fused(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let a = 1.0 + 1.0 / 4096.0
    let d = 1.0lf + 1.0lf / 1073741824.0lf
    let separate = sums_of(1.0 / 2048.0, 1.0lf / 536870912.0lf)
    let fused = sums_of(1.0 / 2048.0 + 1.0 / 16777216.0,
                        1.0lf / 536870912.0lf + 1.0lf / 1152921504606846976.0lf)
    for (features in fixed_array(CpuFeatures.sse4_2, host_features())) {
        for (fuses in fixed_array(false, true)) {
            var prog <- compiled(t, ["fused_sums"], features, true, false, host_is_win64(),
                                 fuses)
            let is_call = fuses && !features.fma
            t |> equal(key_exists(called_by(prog), "mad"), is_call,
                       "is mad a call of the runtime")
            t |> equal(prog.replanned, 0, "the function was planned once")
            jit_install(prog, this_context())
            if (!is_call) {
                t |> equal(fused_sums(a, a, -1.0, d, d, -1.0lf), fuses ? fused : separate,
                           "built for a runtime that {fuses ? "fuses" : "does not fuse"}")
            }
            unsafe(remove_jit(@@fused_sums))
        }
    }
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
    jit_in_place(t, ["math_curves"], ["step", "smoothstep", "radians", "degrees"])
    t |> equal(math_curves(fs), want)
    unsafe(remove_jit(@@math_curves))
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

[export, sideeffects, no_jit]
def root_estimate_sum(xs : array<float>) : float {
    var sum = 0.0
    for (x in xs) {
        sum += rsqrt_est(x)
    }
    return sum
}

[test(description = "rcp, rcp_est, rsqrt, rsqrt_est and sqrt of float vectors, built for SSE4.2 and for the host's features, give the interpreter's bits, the estimates included. They compile in place, but for rsqrt_est where the runtime fuses its step and the code is built without FMA; a loop that calls nothing but rsqrt_est is planned once either way")]
def test_math_reciprocals(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let fs <- math_floats()
    let ds <- math_doubles()
    let want = math_reciprocals(fs, ds)
    for (features in fixed_array(CpuFeatures.sse4_2, host_features())) {
        jit_in_place(t, ["math_reciprocals"], (fuses_like_runtime(features)
            ? ["rcp", "rcp_est", "rsqrt", "rsqrt_est", "sqrt"]
            : ["rcp", "rcp_est", "rsqrt", "sqrt"]), features)
        t |> equal(math_reciprocals(fs, ds), want, "built for {features}")
        unsafe(remove_jit(@@math_reciprocals))
        let loop <- compiled(t, ["root_estimate_sum"], features)
        t |> equal(loop.replanned, 0, "the loop of rsqrt_est was planned once for {features}")
    }
}

[export, sideeffects, no_jit]
def root_estimates(xs : array<float>) : array<float2> =>
    [for (x in xs); float2(rsqrt_est(x), rsqrt_est(float4(1.0, x, 2.0, x)).w)]

[test(description = "rsqrt_est of a float and of a float vector, built as for a runtime that rounds the product and the sum of its step each on its own, stays within 1e-6 of one divided by the root")]
def test_math_root_estimates_unfused(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let xs <- [for (i in range(200)); 0.003 + float(i) * 0.37]
    var prog <- compiled(t, ["root_estimates"], CpuFeatures.sse4_2, false, false, host_is_win64(),
                         false)
    jit_install(prog, this_context())
    let got <- root_estimates(xs)
    unsafe(remove_jit(@@root_estimates))
    for (x, pair in xs, got) {
        let want = 1.0lf / sqrt(double(x))
        t |> success(abs(double(pair.x) / want - 1.0lf) < 1e-6lf, "rsqrt_est({x}) = {pair.x}")
        t |> success(abs(double(pair.y) / want - 1.0lf) < 1e-6lf, "of a vector, {x}: {pair.y}")
    }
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

[test(description = "floor, ceil, round, fract and their integer forms compile in place and give the interpreter's bits, on ties, zeros of both signs and values out of the range of int")]
def test_math_rounding(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let fs <- math_floats()
    let ds <- math_doubles()
    let want = math_rounding(fs, ds)
    jit_in_place(t, ["math_rounding"],
                            ["floor", "ceil", "round", "fract", "floori", "ceili", "roundi",
                             "trunci"])
    t |> equal(math_rounding(fs, ds), want)
    unsafe(remove_jit(@@math_rounding))
}

[export, sideeffects, no_jit]
def math_normals(vs : array<float4>; ts : array<float3>) : uint64 {
    var h = 14695981039346656037ul
    for (v in vs) {
        h = fold(fold(h, normalize(v)), fast_normalize(v))
        h = fold(fold(h, normalize(v.xyz)), fast_normalize(v.zxy))
        h = fold(fold(h, normalize(v.xy)), fast_normalize(v.yx))
        h = fold(h, inv_distance_sq(v.xy, float2(v.y, 0.5)))
    }
    for (v in ts) {
        h = fold(fold(h, normalize(v)), fast_normalize(v))
    }
    return h
}

//! `math_normals` of the vectors compiled, with normalize,
//! fast_normalize and inv_distance_sq in place, gives the
//! interpreter's bits
def private normals_match(t : T?; vs : array<float4>; ts : array<float3>) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = math_normals(vs, ts)
    jit_in_place(t, ["math_normals"], ["normalize", "fast_normalize", "inv_distance_sq"])
    t |> equal(math_normals(vs, ts), want)
    unsafe(remove_jit(@@math_normals))
}

[test(description = "normalize, fast_normalize and inv_distance_sq of two lanes compile in place and give the interpreter's bits: the squares are summed in the runtime's order, and normalize gives 0 where the sum is below 4e-19")]
def test_math_normals(t : T?) {
    let fs <- math_floats()
    var vs : array<float4>
    for (x in fs) {
        vs |> push_from([for (y in fs); float4(x, y, 1.5, -0.25)])
    }
    normals_match(t, vs, [float3(1e-20, 0.0, 1e-21)])
}

[test(description = "normalize and fast_normalize compile in place and give the interpreter's bits, on sums of squares that are exact in any order and on sums whose order rounds")]
def test_math_normals_sum_order(t : T?) {
    normals_match(t, [float4(1.0, 2.0, 2.0, 4.0), float4(3.0, -4.0, 12.0, 84.0),
                      float4(-0.5, 8.0, 0.25, 2.0), float4(6.0, 0.0, -1.0, 16.0)],
                  [float3(0.5, 0.5, 0.2), float3(0.5, 0.2, 0.7), float3(0.5, 0.3, 0.7),
                   float3(0.5, 0.7, 0.2)])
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
    jit_in_place(t, ["math_powers"], ["pow_est"])
    t |> equal(math_powers(fs), want)
    unsafe(remove_jit(@@math_powers))
}

[export, sideeffects, no_jit]
def math_exponents(fs : array<float>) : uint64 {
    var h = 14695981039346656037ul
    for (x in fs) {
        let v = float4(x, x * 0.37, 12.5 - x, 0.001 + x)
        h = fold(fold(fold(fold(h, exp(v)), exp2(v)), log(v)), log2(v))
        h = fold(fold(h, exp(float3(x, 2.0, -x))), log2(float2(x, 0.5)))
        for (y in fs) {
            h = fold(h, pow(float4(x, y, -2.0, -0.3), float4(y, x, 3.0, 1.5)))
            h = fold(fold(h, pow(float3(-x), float3(3.0))), pow(float2(-3.0, x), float2(y)))
        }
    }
    return h
}

[test(description = "exp, exp2, log, log2 and pow of float vectors compile in place and give the interpreter's bits: the runtime's exp2 and log2 polynomials, exp and log scaled by log2(e) and ln 2, and pow with the sign of x where the power cut to an integer is odd")]
def test_math_exponents(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let fs <- math_floats()
    let want = math_exponents(fs)
    jit_in_place(t, ["math_exponents"], ["exp", "exp2", "log", "log2", "pow"])
    t |> equal(math_exponents(fs), want)
    unsafe(remove_jit(@@math_exponents))
}

[export, sideeffects, no_jit]
def math_waves(fs : array<float>) : uint64 {
    var h = 14695981039346656037ul
    for (x in fs) {
        for (k in range(8)) {
            let v = float4(x, x * 0.37 + float(k), float(k) * 0.785398 - x, 1000.0 * float(k) + x)
            h = fold(fold(fold(h, sin(v)), cos(v)), tan(v))
            h = fold(fold(h, sin(float3(x, float(k), -x))), cos(float2(x, float(k) * 0.5)))
            h = fold(fold(fold(fold(h, sin(v.y)), cos(v.z)), tan(v.w)), log(v.y))
        }
    }
    return h
}

[test(description = "sin, cos and tan of floats and float vectors, and log of a float, give the interpreter's bits, built for SSE4.2 and for the host's features: the runtime's quadrant and octant reductions and its polynomials. They compile in place, but for sin, cos and tan where the runtime fuses and the code is built without FMA")]
def test_math_waves(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let fs <- math_floats()
    let want = math_waves(fs)
    for (features in fixed_array(CpuFeatures.sse4_2, host_features())) {
        var prog <- compiled(t, ["math_waves"], features, true)
        var inscope called <- called_by(prog)
        for (name in ["sin", "cos", "tan"]) {
            t |> equal(key_exists(called, name), !fuses_like_runtime(features),
                       "{name} is a call of the runtime")
        }
        t |> success(!key_exists(called, "log"), "log is no call of the runtime")
        t |> equal(prog.replanned, 0, "the function was planned once")
        jit_install(prog, this_context())
        t |> equal(math_waves(fs), want)
        unsafe(remove_jit(@@math_waves))
    }
}

[export, sideeffects, no_jit]
def sines_cosines(xs : array<float>) : array<float4> =>
    <- [for (x in xs); float4(sin(float2(x, -x)), cos(float2(x, -x)))]

//! one lane of the runtime's v_sincos where it takes q * pi/2 off in
//! three steps, its `quarter` 0 for the sine and 1 for the cosine
[no_jit]
def private wave_in_three_steps(x : float; quarter : int) : float {
    let whole = int(x * 0.636619772 + (x < 0.0 ? -0.5 : 0.5))
    let q = float(whole)
    let r = ((x - q * 1.5703125) - q * 0.00048375129) - q * 7.54978995489e-8
    let r2 = r * r
    let c = ((-0.0013602249 * r2 + 0.0416566950) * r2 - 0.4999990225) * r2 + 1.0
    let s = ((-0.0001950727 * r2 + 0.0083320758) * r2 - 0.1666665247) * (r2 * r) + r
    let n = (whole & 3) + quarter
    let wave = (n & 1) == 0 ? s : c
    return (n & 2) == 0 ? wave : -wave
}

[test(description = "for a runtime whose sin and cos of float vectors take the quadrant's part of pi/2 off in three steps, code built without FMA takes the same three: its lanes are those of the steps written out, and some of them are not what the two steps give")]
def test_sincos_for_a_split_runtime(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let xs <- [for (i in range(400)); float(i - 200) * 7.3]
    let split <- sines_cosines_built(t, xs, true)
    let two_steps <- sines_cosines_built(t, xs, false)
    var apart = 0
    for (x, got, other in xs, split, two_steps) {
        t |> equal(got, float4(wave_in_three_steps(x, 0), wave_in_three_steps(-x, 0),
                               wave_in_three_steps(x, 1), wave_in_three_steps(-x, 1)), "of {x}")
        apart += got == other ? 0 : 1
    }
    t |> success(apart > 0, "the third step changes {apart} of {length(xs)}")
}

//! `sines_cosines` of `xs` by code built for a runtime that does not
//! fuse, and splits pi/2 in three or in two
def private sines_cosines_built(t : T?; xs : array<float>; split : bool) : array<float4> {
    var prog = JitProgram(features = CpuFeatures.sse4_2, vecmath_fma = false,
                          vecmath_sincos_split = split)
    jit_globals(prog, this_context())
    jit_into(t, prog, ["sines_cosines"])
    jit_install(prog, this_context())
    var waves <- sines_cosines(xs)
    unsafe(remove_jit(@@sines_cosines))
    return <- waves
}

[export, sideeffects, no_jit]
def hyperbolic_tangents(xs : array<float>) : uint64 {
    var h = 14695981039346656037ul
    for (x in xs) {
        h = fold(h, tanh(float4(x, -x, x * 0.01, x + 0.2)))
    }
    return h
}

[test(description = "tanh of float vectors gives the interpreter's bits, near zero, where it reaches 1 and -1 and for a NaN, built for SSE4.2 and for the host's features, and compiles in place, but for code built without FMA where the runtime fuses")]
def test_math_hyperbolic_tangent(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var xs <- [for (i in range(400)); float(i - 200) * 0.0537]
    xs |> push_from([0.0, 1e-7, 0.2499, 0.25, 0.2501, 30.0, -30.0, 3.4e38])
    xs |> push(unsafe(reinterpret<float>(0x7fc00000)))
    let want = hyperbolic_tangents(xs)
    for (features in fixed_array(CpuFeatures.sse4_2, host_features())) {
        jit_in_place(t, ["hyperbolic_tangents"],
                     fuses_like_runtime(features) ? ["tanh"] : array<string>(), features)
        t |> equal(hyperbolic_tangents(xs), want)
        unsafe(remove_jit(@@hyperbolic_tangents))
    }
}

[export, sideeffects, no_jit]
def tangents(xs : array<float>) : array<float2> =>
    [for (x in xs); float2(tan(float4(x, -x, x, -x)).x, tanh(float4(x, -x, x, -x)).w)]

[test(description = "tan and tanh of float vectors, built as for a runtime that rounds each product and each sum, stay within 1e-6 of the double functions")]
def test_math_tangents_unfused(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let xs <- [for (i in range(200)); 0.003 + float(i) * 0.007]
    var prog <- compiled(t, ["tangents"], CpuFeatures.sse4_2, false, false, host_is_win64(), false)
    jit_install(prog, this_context())
    let got <- tangents(xs)
    unsafe(remove_jit(@@tangents))
    for (x, pair in xs, got) {
        let circular = tan(double(x))
        let hyperbolic = -tanh(double(x))
        t |> success(abs(double(pair.x) / circular - 1.0lf) < 1e-6lf, "tan({x}) = {pair.x}")
        t |> success(abs(double(pair.y) / hyperbolic - 1.0lf) < 1e-6lf, "tanh(-{x}) = {pair.y}")
    }
}

[export, sideeffects, no_jit]
def byte_pair_verbs(u : ubyte32; s, w : byte32) : uint64 {
    let pairs = maddubs(u, sign_apply(s, w))
    return fold(fold(14695981039346656037ul, pairs), sign_apply(w, s))
}

[test(description = "maddubs and sign_apply of daslib/x64_avx compile in place at any feature set, with no call of their bodies; over bytes of every sign, zeros and sums that saturate the answers are those bodies' own")]
def test_byte_pair_verbs(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var u : ubyte32
    var s, w : byte32
    for (i in range(32)) {
        u[i] = uint8(i < 4 ? 255 : (i * 67 + 3) % 256)
        s[i] = int8(i < 4 ? 127 : (i * 41 + 9) % 256 - 128)
        w[i] = int8(i % 5 == 0 ? 0 : (i * 29 + 1) % 256 - 128)
    }
    let want = byte_pair_verbs(u, s, w)
    for (features in fixed_array(CpuFeatures.sse4_2, host_features())) {
        var prog <- compiled(t, ["byte_pair_verbs"], features)
        //! `fold` is a function of two types here, and stays a call
        t |> equal(length(prog.called), 2, "the code calls neither verb")
        t |> equal(prog.replanned, 0, "the function was planned once")
        jit_install(prog, this_context())
        t |> equal(byte_pair_verbs(u, s, w), want)
        unsafe(remove_jit(@@byte_pair_verbs))
    }
}

[export, sideeffects, no_jit]
def byte_dot_verbs(w, x, lut : array<int8>; wn : array<uint8>; var sums : array<float>;
                   var bytes : array<int8>) : uint64 {
    var h = 14695981039346656037ul
    unsafe {
        var a = dot4(int4(1, -2, 3, -4), addr(w[0]), addr(x[0]))
        a = dot32(a, addr(w[16]), addr(x[16]))
        a = dot32_mx4(a, addr(lut[0]), addr(wn[0]), addr(x[5]))
        h = fold(fold(h, a), dot32_ps(float4(0.5, 1.5, -2.5, 3.0), addr(w[3]), addr(x[9]), 0.125))
        dot32_acc8(addr(sums[0]), addr(w[7]), addr(x[1]), 0.25)
        mx4_dequant32(addr(lut[0]), addr(wn[1]), addr(bytes[0]))
    }
    for (v in sums) {
        h = fold(h, v)
    }
    for (b in bytes) {
        h = fold(h, b)
    }
    return h
}

[export, sideeffects, no_jit, unsafe_operation]
def one_dot(a : int4; w, x : int8 const?) : int4 {
    let twice = a + a
    return dot32(a, w, x) + twice
}

[test(description = "dot4 of daslib/x64_avx compiles in place at any feature set, and dot32, dot32_ps, dot32_acc8, dot32_mx4 and mx4_dequant32 where the code is built for AVX2, staying calls of their bodies where it is not; over signed bytes of every value but -128 in x, every nibble pair and a table of small bytes, read and written at unaligned addresses, the answers are those bodies' own")]
def test_byte_dot_verbs(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let w <- [for (i in range(64)); int8((i * 37 + 11) % 256 - 128)]
    let x <- [for (i in range(64)); int8((i * 53 + 7) % 255 - 127)]
    let lut <- [for (i in range(16)); int8(i * 3 % 25 - 12)]
    let wn <- [for (i in range(32)); uint8((i * 89 + 5) % 256)]
    var want_sums <- [for (i in range(8)); float(i) * 1.5]
    var want_bytes <- [for (_ in range(32)); int8(0)]
    let want = byte_dot_verbs(w, x, lut, wn, want_sums, want_bytes)
    var want_one : int4
    unsafe {
        want_one = one_dot(int4(5, 6, 7, 8), addr(w[2]), addr(x[4]))
    }
    for (features in fixed_array(CpuFeatures.sse4_2, host_features())) {
        var prog <- compiled(t, ["byte_dot_verbs", "one_dot"], features)
        //! `fold` is a function of four types here, and stays a call
        t |> equal(length(prog.called) - 4, features.avx2 ? 0 : 5,
                   features.avx2 ? "built for AVX2 the code calls no verb"
            : "built without AVX2 the five 32-byte bodies are called")
        t |> equal(prog.replanned, 0,
                   "each function was planned once, one_dot too, whose only call is the body's")
        jit_install(prog, this_context())
        t |> success(has_jit_fastpath(@@byte_dot_verbs), "the function is native")
        var inscope sums <- [for (i in range(8)); float(i) * 1.5]
        var inscope bytes <- [for (_ in range(32)); int8(0)]
        t |> equal(byte_dot_verbs(w, x, lut, wn, sums, bytes), want)
        unsafe {
            t |> equal(one_dot(int4(5, 6, 7, 8), addr(w[2]), addr(x[4])), want_one)
            remove_jit(@@byte_dot_verbs)
            remove_jit(@@one_dot)
        }
    }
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
    for (features in fixed_array(CpuFeatures.sse4_2, host_features())) {
        jit_in_place(t, ["compares_32", "compares_small", "compares_wide",
                                    "compares_wide_small"],
                                ["cmp_eq", "cmp_ne", "cmp_lt", "cmp_le", "cmp_gt", "cmp_ge"],
                                features)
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
    }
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
    for (features in fixed_array(CpuFeatures.sse4_2, host_features())) {
        jit_in_place(t, ["selects"], ["select"], features)
        t |> equal(selects(patterned(int3(), 2), patterned(float3(), 3), patterned(float3(), 4),
                           patterned(short8(), 5), patterned(half8(), 6), patterned(half8(), 7),
                           patterned(byte4(), 8), patterned(byte4(), 9), patterned(byte4(), 10),
                           patterned(short3(), 11), patterned(half3(), 12), patterned(half3(), 13),
                           patterned(vint8(), 14), patterned(vfloat8(), 15), patterned(vfloat8(), 16),
                           patterned(short32(), 17), patterned(half32(), 18), patterned(half32(), 19)),
                   want)
        unsafe(remove_jit(@@selects))
    }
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
    for (features in fixed_array(CpuFeatures.sse4_2, host_features())) {
        jit_in_place(t, ["averages"], ["avg", "sub_sat"], features)
        t |> equal(averages(patterned(ubyte4(), 2), patterned(ubyte4(), 3), patterned(ushort8(), 4),
                            patterned(ushort8(), 5), patterned(ubyte3(), 6), patterned(ubyte3(), 7),
                            patterned(ubyte64(), 8), patterned(ubyte64(), 9),
                            patterned(ushort32(), 10), patterned(ushort32(), 11),
                            patterned(ushort2(), 12), patterned(ushort2(), 13)), want)
        unsafe(remove_jit(@@averages))
    }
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

[test(description = "idot4, idot and idot2 compile in place: four products of 8-bit lanes, signed or with the first unsigned, summed into each 32-bit lane, all sixteen into one number, two products of 16-bit lanes into each lane, with an accumulator added and wide forms, built for SSE4.2 and for the host's features; the answers are the interpreter's")]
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
    for (features in fixed_array(CpuFeatures.sse4_2, host_features())) {
        jit_in_place(t, ["lattice_dots"], ["idot4", "idot", "idot2"], features)
        t |> equal(lattice_dots(patterned(int4(), 2), patterned(byte16(), 3), patterned(byte16(), 4),
                        patterned(ubyte16(), 5), patterned(short8(), 6), patterned(short8(), 7),
                        patterned(vint8(), 8), patterned(byte32(), 9), patterned(byte32(), 10),
                        patterned(ubyte64(), 11), patterned(byte64(), 12), patterned(short32(), 13),
                        patterned(short32(), 14)), want)
        unsafe(remove_jit(@@lattice_dots))
    }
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
    for (features in fixed_array(CpuFeatures.sse4_2, host_features())) {
        jit_in_place(t, ["shuffles"], ["shuffle"], features)
        t |> equal(shuffles(patterned(byte16(), 2), patterned(ubyte16(), 3), patterned(byte32(), 4),
                            patterned(ubyte32(), 5), patterned(byte64(), 6), patterned(ubyte64(), 7)),
                   want)
        unsafe(remove_jit(@@shuffles))
    }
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
    jit_in_place(t, ["interleaves"], ["zip_low", "zip_high", "unzip_even", "unzip_odd"])
    t |> equal(interleaves(patterned(byte16(), 2), patterned(byte16(), 3), patterned(ubyte16(), 4),
                           patterned(ubyte16(), 5)), want)
    unsafe(remove_jit(@@interleaves))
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
    for (features in fixed_array(CpuFeatures.sse4_2, host_features())) {
        jit_in_place(t, ["compares_behind_pointers"],
                                ["cmp_lt", "cmp_gt", "cmp_le", "select"], features)
        t |> equal(compares_behind_pointers(p, arr), want)
        unsafe(remove_jit(@@compares_behind_pointers))
    }
}

[export, sideeffects, no_jit, unsafe_deref]
def bytes_to_a_far_element(p : int const?) : int64 {
    unsafe {
        return int64(intptr(addr(p[600000000l])) - intptr(p))
    }
}

[test(description = "a constant index whose bytes do not fit 32 bits reaches the element the interpreter reaches")]
def test_far_constant_index(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let cells = fixed_array(2, 3, 5, 7)
    let p = unsafe(addr(cells[0]))
    jit_in_place(t, ["bytes_to_a_far_element"], [])
    t |> equal(bytes_to_a_far_element(p), 2400000000l)
    unsafe(remove_jit(@@bytes_to_a_far_element))
}

[export, sideeffects, no_jit]
def fourth_of(p : int const?) : int => unsafe(p[3])

[test(description = "a null pointer read at a constant index other than zero raises the interpreter's panic in a function that checks its pointers")]
def test_null_pointer_at_a_constant(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let cells = fixed_array(2, 3, 5, 7)
    jit_in_place(t, ["fourth_of"], [])
    t |> equal(fourth_of(unsafe(addr(cells[0]))), 7)
    var caught = false
    try {
        fourth_of(null)
    } recover {
        caught = true
    }
    t |> success(caught, "the null pointer reached the check")
    unsafe(remove_jit(@@fourth_of))
}

//! `at` is in the middle of what it reads
[export, sideeffects, no_jit, unsafe_deref]
def constant_pointer_moves(at : int const?; n : int64) : int64 {
    var res = 0l
    unsafe {
        var p = at
        res = res * 31l + int64(p[3]) + int64(p[-2l])
        p += 5
        res = res * 31l + int64(*p) + int64(p[1u])
        p -= 7l
        res = res * 31l + int64(p[0]) + int64(p[2ul])
        p += -3
        res = res * 31l + int64(*p)
        p += 4u
        res = res * 31l + int64(p[-1])
        p += n
        res = res * 31l + int64(p[n])
        p -= 2ul
        res = res * 31l + int64(p[0l])
    }
    return res
}

[test(description = "a pointer moved by a constant count - signed or unsigned, of 32 or 64 bits, added or taken away - and a pointer read at a constant index, a negative one included, compile in place and reach the elements the interpreter reaches")]
def test_constant_pointer_moves(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let cells <- [for (i in range(64)); i * i * 7 + 1]
    let middle = unsafe(addr(cells[32]))
    let want = constant_pointer_moves(middle, 3l)
    jit_in_place(t, ["constant_pointer_moves"], ["i_das_ptr_set_add", "i_das_ptr_set_sub"])
    t |> equal(constant_pointer_moves(middle, 3l), want)
    unsafe(remove_jit(@@constant_pointer_moves))
}

[export, sideeffects, no_jit, unsafe_deref]
def bytes_stepped(at : int8 const?; n, step : int64) : int {
    var res = 0
    var p = at
    for (_ in range64(n)) {
        unsafe {
            res = res * 3 + int(p[0])
            p += step
        }
    }
    return res
}

[test(description = "a pointer to bytes that moves by a number living in a register is one add of a register that is not rcx, and nothing is copied into rcx; it moves forward and back as in the interpreter")]
def test_pointer_moves_by_a_register(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let any_register <- [for (r in range(16)); r]
    let not_rcx <- [for (r in any_register); r; where r != 1]
    t |> equal(moves_between(t, "bytes_stepped", any_register, [1]), 0, "copies into rcx")
    t |> equal(adds_between(t, "bytes_stepped", not_rcx, any_register), 1, "adds to the pointer")
    let cells <- [for (i in range(64)); int8(i * 5 % 100 - 50)]
    let first = unsafe(addr(cells[0]))
    let last = unsafe(addr(cells[63]))
    let wants = fixed_array(bytes_stepped(first, 9l, 7l), bytes_stepped(last, 9l, -7l))
    jit_in_place(t, ["bytes_stepped"], ["i_das_ptr_set_add"])
    t |> equal(bytes_stepped(first, 9l, 7l), wants[0])
    t |> equal(bytes_stepped(last, 9l, -7l), wants[1])
    unsafe(remove_jit(@@bytes_stepped))
}

//! no value of these is read: the pointers leave the array
[export, sideeffects, no_jit, unsafe_deref]
def far_pointers(p : int const?; b : int8 const?) : int64 {
    unsafe {
        var q = p
        q += 600000000l
        let res = int64(intptr(q) - intptr(p))
        var c = b
        c += 4294967295u
        return res * 3l + int64(intptr(c) - intptr(b))
    }
}

struct TwoPointers {
    p : int const?
    b : int8 const?
}

[export, sideeffects, no_jit, unsafe_deref]
def pointers_in_memory(p : int const?; b : int8 const?; n : int64) : int {
    var h = TwoPointers(p = p, b = b)
    var res = 0
    unsafe {
        h.p += 3
        res = res * 5 + *h.p
        h.p ++
        res = res * 5 + *h.p
        h.b += n
        res = res * 5 + int(*h.b)
        res = res * 5 + int(*(b + n)) - int(*(b - n))
    }
    return res
}

[export, sideeffects, no_jit, unsafe_deref]
def products_added(b : int8 const?; n, k : int64) : int {
    unsafe {
        return (int(*(b + n * k)) + int(*(b + k * 2l)) * 2 + int(*(b + n * 3l)) * 3
            + int(*(b - n * k)) * 4 + int(*(b + n * 5l)) * 5 + int(*(b - k * 3l)) * 6
            + int(*(b + k * 7l)) * 7 + int(*(b - n * 2l)) * 8 + int(*(b + k * k)) * 9
            + int(*(b - n * n)) * 10 + int(*(b + n * 4l)) * 11 + int(*(b - k * 5l)) * 12)
    }
}

[test(description = "a constant count whose bytes do not fit 32 bits, an unsigned count above the range of int, a pointer that is a field in memory moved by a constant, by one and by a number in a register, a sum and a difference of a pointer to bytes and a number in a register, and a dozen sums with products in one expression all compile in place and give the interpreter's answers")]
def test_pointer_arithmetic_at_the_edges(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let ints <- [for (i in range(16)); i * i * 7 + 1]
    let bytes <- [for (i in range(256)); int8(i * 5 % 100 - 50)]
    let p = unsafe(addr(ints[0]))
    let b = unsafe(addr(bytes[128]))
    let far = far_pointers(p, b)
    let held = pointers_in_memory(p, b, 9l)
    let moved = products_added(b, 5l, 3l)
    jit_in_place(t, ["far_pointers", "pointers_in_memory", "products_added"],
                 ["i_das_ptr_set_add", "i_das_ptr_set_sub", "i_das_ptr_inc", "i_das_ptr_add",
                  "i_das_ptr_sub"])
    t |> equal(far_pointers(p, b), far)
    t |> equal(pointers_in_memory(p, b, 9l), held)
    t |> equal(products_added(b, 5l, 3l), moved)
    unsafe {
        remove_jit(@@far_pointers)
        remove_jit(@@pointers_in_memory)
        remove_jit(@@products_added)
    }
}

[export, sideeffects, no_jit, unsafe_deref]
def followed_in_place(at : int const?) : int {
    unsafe {
        var p = at
        var res = p[3]
        p += 5
        res += p[-1]
        p -= 2l
        return res + p[0]
    }
}

//! `followed_in_place` with two reads less
[export, sideeffects, no_jit, unsafe_deref]
def followed_once(at : int const?) : int {
    unsafe {
        var p = at
        let res = p[3]
        p += 5
        p -= 2l
        return res
    }
}

[test(description = "a pointer that lives in a register is read at a constant index from that register and moves by a constant count with no register added to it: a function with two more reads of the pointer copies registers as often as the one without them")]
def test_pointer_followed_in_place(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let any_register <- [for (r in range(16)); r]
    let copies = moves_between(t, "followed_in_place", any_register, any_register)
    let copies_once = moves_between(t, "followed_once", any_register, any_register)
    t |> equal(copies, copies_once, "a read copies no register")
    t |> equal(adds_between(t, "followed_in_place", any_register, any_register), 0,
               "a move adds no register")
    let cells <- [for (i in range(16)); i * i * 7 + 1]
    let p = unsafe(addr(cells[4]))
    let want = followed_in_place(p)
    jit_in_place(t, ["followed_in_place"], ["i_das_ptr_set_add", "i_das_ptr_set_sub"])
    t |> equal(followed_in_place(p), want)
    unsafe(remove_jit(@@followed_in_place))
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
    for (features in fixed_array(CpuFeatures.sse4_2, host_features())) {
        jit_in_place(t, ["masks_behind_pointers"], ["cmp_ge", "cmp_lt"], features)
        var got_h : WideMask
        let got = masks_behind_pointers(got_h, a, b)
        t |> equal(got, want)
        t |> equal(got_h.m, want_h.m)
        unsafe(remove_jit(@@masks_behind_pointers))
    }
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
    jit_in_place(t, ["copies_of_constant_sizes"], ["memcpy", "memmove"])
    jit_these(t, ["copies_of_other_sizes"])
    copies_of_constant_sizes(got, s)
    copies_of_other_sizes(got, s, 21)
    for (w, g, i in want, got, count()) {
        t |> equal(g, w, "byte {i}")
    }
    unsafe {
        remove_jit(@@copies_of_constant_sizes)
        remove_jit(@@copies_of_other_sizes)
    }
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
        jit_in_place(t, ["fills_of_each_width"],
                                ["memset8", "memset16", "memset32", "memset64", "memset128"])
        jit_these(t, ["fills_of_bytes_by_count"])
        fills_of_each_width(got, n)
        fills_of_bytes_by_count(got, n)
        for (w, g, i in want, got, count()) {
            t |> equal(g, w, "count {n}, byte {i}")
        }
        unsafe {
            remove_jit(@@fills_of_each_width)
            remove_jit(@@fills_of_bytes_by_count)
        }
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
    jit_in_place(t, ["lengths_of"], ["length", "empty"])
    for (text, n, w in texts, count(), want) {
        var inscope a <- [for (i in range(n % 5)); i]
        var inscope tab <- {for (i in range(n % 5)); i => i}
        t |> equal(lengths_of(text, a, tab), w, "length {n}")
    }
    unsafe(remove_jit(@@lengths_of))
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
    jit_in_place(t, ["variant_cases"],
                            ["variant_index", "set_variant_index", "prefetch", "is_standalone_exe"])
    var c = Case(pair = float2(1., 2.))
    var e = Case(text = "x")
    t |> equal(variant_cases(c, 2, nothing), want_a)
    t |> equal(variant_cases(e, 1, unsafe(addr(c))), want_b)
    unsafe(remove_jit(@@variant_cases))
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
    jit_in_place(t, ["counts_and_products"], ["popcnt", "mul128"])
    for (x, y, w in xs, ys, want) {
        t |> equal(counts_and_products(x, y, y, ~y + 3ul), w, "{x} {y}")
    }
    unsafe(remove_jit(@@counts_and_products))
}

[export, sideeffects, no_jit]
def bit_scans(a : uint; b : uint64) : uint64 =>
    uint64(ctz(a)) + uint64(clz(a)) * 100ul + ctz(b) * 10000ul + clz(b) * 1000000ul

def private bit_scans_size(t : T?; features : CpuFeatures) : int {
    let prog <- compiled(t, ["bit_scans"], features)
    return length(prog.a.code)
}

[test(description = "ctz and clz of 32- and 64-bit numbers compile in place and give what the runtime's functions give - for the lowest bit alone, the highest bit alone, a run of bits in the middle, and zero, where both give the width - built for the host's features and for none above SSE4.2, where the code scans for the bit; a build for BMI1 is shorter than one that scans, one for LZCNT shorter still, and one for both the shortest")]
def test_bit_scans(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let narrow = fixed_array(1u, 0x80000000u, 0x00f0u, 0u)
    let wide = fixed_array(1ul, 0x8000000000000000ul, 0x0000ff0000000000ul, 0ul)
    let want <- [for (a, b in narrow, wide); bit_scans(a, b)]
    t |> equal(want[3], 64643232ul, "of zero: clz and ctz of 64 bits, clz and ctz of 32")
    for (features in fixed_array(CpuFeatures.sse4_2, host_features())) {
        jit_in_place(t, ["bit_scans"], ["ctz", "clz"], features)
        for (a, b, w in narrow, wide, want) {
            t |> equal(bit_scans(a, b), w, "{a} {b}")
        }
        unsafe(remove_jit(@@bit_scans))
    }
    let scans = bit_scans_size(t, CpuFeatures.sse4_2)
    let with_tzcnt = bit_scans_size(t, CpuFeatures.sse4_2 | CpuFeatures.bmi)
    let with_lzcnt = bit_scans_size(t, CpuFeatures.sse4_2 | CpuFeatures.lzcnt)
    let with_both = bit_scans_size(t, CpuFeatures.sse4_2 | CpuFeatures.lzcnt | CpuFeatures.bmi)
    t |> success(with_both < with_lzcnt && with_lzcnt < with_tzcnt && with_tzcnt < scans,
                 "{scans} bytes of scans, {with_tzcnt} with tzcnt, {with_lzcnt} with lzcnt, "
                 + "{with_both} with both")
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
    jit_in_place(t, ["hashes_of"], ["hash"])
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
}

bitfield Marks : uint8 {
    first
    second
    third
}

[export, sideeffects, no_jit]
def small_equalities(n : int; x, y : float; m : Marks) : uint64 {
    var h = 14695981039346656037ul
    let s4 = short4(n, -n, 7, n * 3)
    let t4 = short4(n, -n, 7, n * 3 + (n & 1))
    let b16 = byte16(n)
    var c16 = byte16(n)
    c16[15] = int8(n + (n & 2))
    let u3 = ubyte3(n, 2, 255)
    let v3 = ubyte3(n, 2 + (n & 4), 255)
    let w2 = ushort2(n, 65535)
    let x2 = ushort2(n, 65535)
    let r4 = short4(n, -n, 7, n * 3)
    let h4 = half4(x, y, -0.0, 1.5)
    let g4 = half4(x, x, 0.0, 1.5)
    let h8 = half8(float4(h4), float4(g4))
    let g8 = half8(float4(h4), float4(h4))
    let hx = float16(x)
    let hy = float16(y)
    h = fold(h, (s4 == t4 ? 1 : 0) + (s4 != t4 ? 2 : 0) + (b16 == c16 ? 4 : 0)
        + (b16 != c16 ? 8 : 0))
    h = fold(h, (u3 == v3 ? 1 : 0) + (u3 != v3 ? 2 : 0) + (w2 == x2 ? 4 : 0) + (s4 == r4 ? 8 : 0))
    h = fold(h, (h4 == g4 ? 1 : 0) + (h4 != g4 ? 2 : 0) + (h8 == g8 ? 4 : 0) + (h8 != g8 ? 8 : 0))
    h = fold(h, (hx == hy ? 1 : 0) + (hx != hy ? 2 : 0) + (h4.xy == g4.xy ? 4 : 0)
        + (h4.xyz != g4.xyz ? 8 : 0))
    let w = +vfloat8(x)
    let i = +vint16(n)
    return fold(fold(fold(h, w), i), int(~m))
}

[test(description = "== and != of vectors of 8-bit and 16-bit lanes compare their bytes in place, and of half floats and their vectors compare as floats where the code is built for F16C - a NaN lane unequal to itself, the two zeros equal - staying the runtime's without it; unary plus of a wide vector is the vector, and the complement of an 8-bit bitfield flips its byte; none is a call, and the answers are the interpreter's")]
def test_small_equalities_in_place(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let nan = unsafe(reinterpret<float>(0x7fc00000))
    let floats <- [0.0, -0.0, 1.5, -2.25, nan]
    let marks = Marks.first | Marks.third
    let want <- [for (i in range(30));
        small_equalities(i / 5, floats[i % 5], floats[i / 5 % 5], marks)]
    for (features in fixed_array(CpuFeatures.sse4_2, host_features())) {
        var prog <- compiled(t, ["small_equalities"], features, true)
        var inscope called <- called_by(prog)
        t |> equal(key_exists(called, "=="), !features.f16c, "== of half floats alone is a call")
        t |> equal(key_exists(called, "!="), !features.f16c, "!= of half floats alone is a call")
        t |> success(!key_exists(called, "+") && !key_exists(called, "~"),
                     "unary plus and the complement are no calls")
        t |> equal(prog.replanned, 0, "the function was planned once")
        jit_install(prog, this_context())
        for (i in range(30)) {
            t |> equal(small_equalities(i / 5, floats[i % 5], floats[i / 5 % 5], marks), want[i])
        }
        unsafe(remove_jit(@@small_equalities))
    }
}

[export, sideeffects, no_jit]
def half_lattice(fs : array<float>) : uint64 {
    var h = 14695981039346656037ul
    for (x in fs) {
        let f4 = float4(x, x * 0.5, -x, x + 1.0)
        let h4 = half4(f4)
        let h3 = half3(f4.xyz)
        let h2 = half2(f4.xy)
        var w = vfloat8(x)
        w[5] = 3.25
        let h8 = half8(w)
        let packed = half8(f4, f4 * float4(3.0))
        let s = float16(x)
        h = fold(fold(fold(h, float4(h4)), float3(h3)), float2(h2))
        h = fold(fold(fold(h, vfloat8(h8)), half8_lo(packed)), half8_hi(packed))
        h = fold(fold(h, float(s)), float4(half4(x, 1.5, float(s), 2.0)))
        h = fold(fold(h, float4(h4 + h4 * h4 - h4)), float4(h4 / half4(1.5)))
        h = fold(fold(h, float3(h3 * h3 + h3)), float2(h2 - h2 * h2))
        h = fold(fold(h, vfloat8(h8 * h8 - h8 + packed)), vfloat8(-h8 / half8(0.75)))
        h = fold(fold(h, float4(h4 * s)), float4(-h4))
        let above = float16(x * x + 1.5)
        let apart = half4(x * x + 1.0, 2.0, 3.5, 0.5)
        h = fold(fold(fold(h, float4(h4 / above)), float4(above * h4)), float4(above / apart))
        h = fold(fold(h, float(s * s + s - s / float16(3.0))), float(-s))
        h = fold(h, (s < float16(1.0) ? 1 : 0) + (s <= float16(-1.0) ? 2 : 0)
            + (s > float16(0.5) ? 4 : 0) + (s >= float16(2.5) ? 8 : 0))
        var w16 = vfloat16(x)
        w16[11] = -7.5
        var h4v = h4
        h4v += h4
        h4v *= h4
        h = fold(fold(h, vfloat16(half16(w16))), float4(h4v))
        h = fold(fold(fold(h, half16(x)), half32(double(x) * 0.5lf)), half8(x * 0.25))
    }
    return h
}

[export, sideeffects, no_jit]
def half_compares(fs : array<float>) : uint64 {
    var h = 14695981039346656037ul
    let nan = float16(unsafe(reinterpret<float>(0x7fc00000)))
    for (x in fs) {
        for (y in fs) {
            let a4 = half4(x, y, -x, 0.5)
            let b4 = half4(y, y, 0.25, float(nan))
            let a8 = half8(float4(a4), float4(b4))
            let b8 = half8(float4(b4), float4(a4))
            var a16 = half16(x)
            var b16 = half16(y)
            a16[9] = float16(y)
            b16[14] = nan
            let a32 = half32(a16, b16)
            let b32 = half32(b16, b16)
            h = fold(fold(fold(h, cmp_eq(a4, b4)), cmp_ne(a4, b4)), cmp_lt(a4, b4))
            h = fold(fold(fold(h, cmp_le(a4, b4)), cmp_gt(a4, b4)), cmp_ge(a4, b4))
            h = fold(fold(fold(h, cmp_lt(a4.xy, b4.xy)), cmp_ge(a4.xyz, b4.yzw)), cmp_ne(a8, b8))
            h = fold(fold(fold(h, cmp_le(a8, b8)), cmp_gt(a16, b16)), cmp_eq(a16, b16))
            h = fold(fold(h, cmp_lt(a32, b32)), cmp_ge(a32, b32))
        }
    }
    return h
}

[test(description = "the conversions between half floats and floats - scalars, vectors of two, three, four, eight and sixteen lanes, the pack and the halves of eight, a wide vector of half floats from one float or double - the lane compares of half floats, a NaN lane unequal to everything, and the sum, difference, product, quotient, negation and order of half floats, a vector with one half float among them, compile with no call of the runtime where the code is built for F16C; built without it the operators, the scalar conversions, half8_lo and the compares are calls of the runtime; over numbers that stay numbers the answers are the interpreter's bits either way, and jit_converts_halves answers which it is")]
def test_half_floats_in_place(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let fs <- [0.0, -0.0, 1.0, -1.0, 0.5, 2.5, -2.5, 0.1, 0.33333334, 1e-5, 6e-8, 250.75, -150.5]
    let want = half_lattice(fs)
    let want_compares = half_compares(fs)
    for (features in fixed_array(CpuFeatures.sse4_2, host_features())) {
        var prog <- compiled(t, ["half_lattice", "half_compares", "halves_converted"], features,
                             true)
        var inscope called <- called_by(prog)
        for (name in ["jit_half_op", "jit_float_to_half", "jit_half_to_float", "half8_lo",
                      "half8_hi", "half8", "half4", "half3", "half2", "half16", "half32", "vfloat8",
                      "vfloat16", "cmp_eq", "cmp_ne", "cmp_lt", "cmp_le", "cmp_gt", "cmp_ge"]) {
            t |> success(!features.f16c || !key_exists(called, name),
                         "built for F16C {name} is no call of the runtime")
        }
        for (name in ["jit_half_op", "jit_float_to_half", "jit_half_to_float", "half8_lo",
                      "cmp_lt"]) {
            t |> success(features.f16c || key_exists(called, name),
                         "built without F16C {name} is a call of the runtime")
        }
        t |> equal(prog.replanned, 0, "each function was planned once")
        jit_install(prog, this_context())
        t |> success(has_jit_fastpath(@@half_lattice), "the function is native")
        t |> equal(half_lattice(fs), want)
        t |> equal(half_compares(fs), want_compares)
        t |> equal(halves_converted(), features.f16c)
        unsafe(remove_jit(@@half_lattice))
        unsafe(remove_jit(@@half_compares))
        unsafe(remove_jit(@@halves_converted))
    }
}

[export, sideeffects, no_jit]
def halves_converted() : bool => jit_converts_halves()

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

[export, sideeffects, no_jit]
def half_round_trips(from, count : uint) : uint64 {
    var h = 14695981039346656037ul
    for (i in urange(count)) {
        let bits = (from + i * 37u) & 0xffffu
        continue if ((bits & 0x7fffu) > 0x7c00u)
        let f = f16_to_f32(bits)
        let back = f32_to_f16(f * 1.0009765625)
        h = (h ^ uint64(unsafe(reinterpret<uint>(f)))) * 1099511628211ul
        h = (h ^ uint64(back)) * 1099511628211ul
    }
    return h
}

[test(description = "f16_to_f32 and f32_to_f16 of daslib/f16_cvt compile to the F16C conversions where the code is built for them, with no call, and stay calls of their own bodies where it is not; for every half float that is a number, and for a float a little off each, the answers are those bodies' own")]
def test_half_bits_in_place(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = half_round_trips(1u, 70000u)
    for (features in fixed_array(CpuFeatures.sse4_2, host_features())) {
        var prog <- compiled(t, ["half_round_trips"], features)
        t |> equal(length(prog.called), features.f16c ? 0 : 2,
                   features.f16c ? "built for F16C the code calls nothing"
            : "built without F16C the two bodies are called")
        jit_install(prog, this_context())
        t |> success(has_jit_fastpath(@@half_round_trips), "the function is native")
        t |> equal(half_round_trips(1u, 70000u), want)
        unsafe(remove_jit(@@half_round_trips))
    }
}

[test(description = "every function the tests here run compiles for Windows too, where a float has four registers of the pool: built for the host's features and for none above SSE4.2")]
def test_intrinsics_compile_for_windows(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    for (features in fixed_array(CpuFeatures.sse4_2, host_features())) {
        compiles_for_windows(t, features)
    }
}

[export, sideeffects]
def asm_features_asked() : uint => jit_asm_features()

[export, sideeffects, no_jit]
def asm_features_interpreted() : uint => jit_asm_features()

[test(description = "jit_asm_features answers the features this JIT has encodings for in code it compiled, a constant with no call, and 0 in a function left to the interpreter")]
def test_asm_features_are_told(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    if (other_jit_host()) {
        t |> skip("under another JIT the call reaches that JIT's code")
        return
    }
    var prog <- compiled(t, ["asm_features_asked"])
    t |> equal(length(prog.called), 0, "the code calls no daslang function")
    t |> equal(prog.replanned, 0, "the function was planned once")
    jit_install(prog, this_context())
    t |> equal(asm_features_asked(), uint(ASM_JIT_FEATURES))
    t |> equal(asm_features_interpreted(), 0u)
    unsafe(remove_jit(@@asm_features_asked))
}
