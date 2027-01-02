options gen2
options indenting = 4
options rtti

require dastest/testing_boost public
require asm/asm_x64
require asm/jit_x64
require daslib/rtti
require jit
require math
require daslib/math_bits
require _jit_x64_common
require _vector_forms
require daslib/debugger
require daslib/ast_boost

[export, sideeffects, no_jit]
def halves_of(a, b : float16) : uint => unsafe(reinterpret<uint>(half2(a, b)))

[test(description = "a vector of half floats built from half floats is the runtime's trip through a float and back: every value is kept, and a NaN comes out with its lowest bit set")]
def test_half_lanes_of_halves(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let nan = unsafe(reinterpret<float16>(uint16(0x7e00)))
    let one = float16(1.5)
    let want = halves_of(nan, one)
    t |> equal(want & 0xffffu, 0x7e01u, "the interpreter sets the NaN's lowest bit")
    jit_these(t, ["halves_of"])
    t |> equal(halves_of(nan, one), want)
    unsafe(remove_jit(@@halves_of))
}

[export, sideeffects, no_jit]
def mixes_wide_lanes(n, k : int) : int {
    var b = byte32(n)
    var s : ushort16
    var h : half16
    var l : byte64
    for (i in range(32)) {
        b[i] = int8(i * n)
        s[i & 15] = uint16(i * n * 300)
        h[i & 15] = float16(float(i) * 0.5)
        l[i * 2 + 1] = int8(i * n * 5)
    }
    b += byte32(3)
    let q = s.yzw
    return (int(b[k]) + int(b[31 - k]) * 3 + int(s[k & 15]) * 5 + int(q.z) * 7
        + int(float(h[(k + 3) & 15])) * 11 + int(l[61 - k * 2]) * 13)
}

[test(description = "a function on vectors of 32 and 64 bytes of 8-bit and 16-bit lanes compiles: a lane is read and written at its own width and a swizzle picks lanes of that width; the answer is the interpreter's")]
def test_wide_small_lanes(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = mixes_wide_lanes(g_seven, 5)
    jit_these(t, ["mixes_wide_lanes"])
    t |> success(has_jit_fastpath(@@mixes_wide_lanes), "the function is native")
    t |> equal(mixes_wide_lanes(g_seven, 5), want)
    unsafe(remove_jit(@@mixes_wide_lanes))
}

[test(description = "a set of features that names AVX2, FMA or F16C is built as one that names AVX: each of them alone turns AVX and the VEX encoding on, a set of SSE4.2 alone gets neither, and code built for the x86-avx2 class, which names the three and no AVX, answers as the interpreter does")]
def test_avx_follows_its_extensions(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    for (extension in fixed_array(CpuFeatures.avx2, CpuFeatures.fma, CpuFeatures.f16c)) {
        var prog = JitProgram(features = CpuFeatures.sse4_2 | extension)
        jit_globals(prog, this_context())
        t |> success(prog.features.avx && prog.a.vex,
                     "AVX and VEX are on for a set that names {cpu_features_text(extension, ";")}")
    }
    var sse_only = JitProgram(features = CpuFeatures.sse4_2)
    jit_globals(sse_only, this_context())
    t |> success(!sse_only.features.avx && !sse_only.a.vex, "SSE4.2 alone gets no AVX and no VEX")
    let class_set : CpuFeatures = (jit_cpu_class_row(CpuClass.x86_avx2).features
        & ASM_JIT_FEATURES)
    t |> success(class_set.avx2 && class_set.fma && class_set.f16c && !class_set.avx,
                 "the class names AVX2, FMA and F16C and no AVX")
    if ((host_features() & class_set) != class_set) {
        t |> skip("this process is not built for every feature of the x86-avx2 class")
        return
    }
    let want = mixes_wide_lanes(g_seven, 5)
    jit_these_for(t, ["mixes_wide_lanes"], class_set)
    t |> success(has_jit_fastpath(@@mixes_wide_lanes), "the function is native")
    t |> equal(mixes_wide_lanes(g_seven, 5), want)
    unsafe(remove_jit(@@mixes_wide_lanes))
}

[export, sideeffects, no_jit]
def negated_wide_lanes(b : byte32; s : short16; u : ubyte32) : uint64 =>
    fold(fold(fold(14695981039346656037ul, -b), -s), -u)

[test(description = "the negation of a vector of 32 bytes of 8-bit or 16-bit lanes negates each lane at its own width, wrapping the least value; the answers are the interpreter's")]
def test_negated_wide_small_lanes(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var b = patterned(byte32(), 2)
    b[5] = int8(-128)
    let s = patterned(short16(), 3)
    let u = patterned(ubyte32(), 4)
    let want = negated_wide_lanes(b, s, u)
    jit_these(t, ["negated_wide_lanes"])
    t |> equal(negated_wide_lanes(b, s, u), want)
    unsafe(remove_jit(@@negated_wide_lanes))
}

[export, sideeffects, no_jit]
def wrapping_wide_lanes(b, c : byte32; s, r : short16; n : int) : uint64 {
    var d = b + c
    d += byte32(n)
    return fold(fold(fold(fold(14695981039346656037ul, d), s * r), s - r), byte32(90) + byte32(100))
}

[test(description = "an operator on two vectors of 32 bytes of 8-bit or 16-bit lanes works each lane at its own width: a sum or product that overflows a lane wraps within it and carries nothing into the next; the answers are the interpreter's")]
def test_wrapping_wide_small_lanes(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let b = patterned(byte32(), 5)
    let c = patterned(byte32(), 6)
    let s = patterned(short16(), 7)
    let r = patterned(short16(), 8)
    let want = wrapping_wide_lanes(b, c, s, r, g_seven * 17)
    jit_these(t, ["wrapping_wide_lanes"])
    t |> equal(wrapping_wide_lanes(b, c, s, r, g_seven * 17), want)
    unsafe(remove_jit(@@wrapping_wide_lanes))
}

[export, sideeffects, no_jit]
def lanes_from_doubles(a, b : double) : float =>
    (float2(a, b).x * 3.0 + float2(a, b).y + float(int4(a, b, -a, 0.5lf).z) * 7.0
        + float(uint2(b, a).x))

[export, sideeffects, no_jit]
def lanes_narrowed(v : int4; w : uint4) : int {
    let b = byte4(v)
    let s = byte4_sat(v)
    let u = ubyte4_sat(w)
    let h = short4_sat(v)
    return (int(b.x) + int(b.w) * 3 + int(s.y) * 5 + int(s.z) * 7 + int(u.x) * 11 + int(u.w) * 13
        + int(h.z) * 17)
}

[export, sideeffects, no_jit]
def lanes_widened(v : byte8; w : ubyte16) : int {
    let s = short8(v)
    let u = ushort16(w)
    let i = vint16(w)
    return int(s[0]) + int(s[7]) * 3 + int(u[15]) * 5 + i[9] * 7
}

[export, sideeffects, no_jit]
def lanes_joined(a, b : float2; c : int3; n : int) : float {
    let f = float4(a, b)
    let k = int4(n, c)
    let w = byte32(byte16(n), byte16(-n))
    let x = vfloat8(f, float4(b, a))
    return f.w + float(k.y + k.w * 3) + float(int(w[3]) + int(w[30]) * 5) + x[5] * 7.0
}

[test(description = "a vector built from scalars and vectors whose lanes add up to its own converts each lane as C converts it: doubles to float and integer lanes, integer lanes narrowed to their low bits or with _sat clamped to the lane's range, small lanes widened by their sign, and vectors joined into a longer one; the answers are the interpreter's")]
def test_lane_conversions(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let v = int4(300, -300, 70000, -5)
    let w = uint4(255u, 256u, 7u, 4000000000u)
    var bytes : byte8
    var ubytes : ubyte16
    for (i in range(16)) {
        ubytes[i] = uint8(250 - i * 13)
        bytes[i & 7] = int8(i * 37 - 128)
    }
    let want_doubles = lanes_from_doubles(2.75lf, 1e9lf)
    let want_narrowed = lanes_narrowed(v, w)
    let want_widened = lanes_widened(bytes, ubytes)
    let want_joined = lanes_joined(float2(1.5, -2.25), float2(8.0, 0.125), int3(4, -9, 12), 77)
    jit_these(t, ["lanes_from_doubles", "lanes_narrowed", "lanes_widened",
                             "lanes_joined"])
    t |> equal(lanes_from_doubles(2.75lf, 1e9lf), want_doubles)
    t |> equal(lanes_narrowed(v, w), want_narrowed)
    t |> equal(lanes_widened(bytes, ubytes), want_widened)
    t |> equal(lanes_joined(float2(1.5, -2.25), float2(8.0, 0.125), int3(4, -9, 12), 77),
               want_joined)
    unsafe {
        remove_jit(@@lanes_from_doubles)
        remove_jit(@@lanes_narrowed)
        remove_jit(@@lanes_widened)
        remove_jit(@@lanes_joined)
    }
}

//! leaves bytes of all ones on the machine stack where the next
//! compiled call lays its frame
[export, sideeffects, no_jit]
def dirty_stack(k : int) : int {
    var cells : int[64]
    for (i in range(64)) {
        cells[i] = -1 - k
    }
    return cells[k & 63]
}

[export, sideeffects, no_jit]
def zero_and_joined(a, b : half8; k : int) : uint64 {
    var z = byte32()
    z[k & 31] = int8(k)
    let h = half16(a, b)
    let w = half32(h, h)
    return fold(fold(fold(14695981039346656037ul, z), h), w)
}

[test(description = "a wide vector of small lanes built from nothing over a dirty stack is zero in every lane but the one written, and a vector of half floats joined from two shorter ones keeps every lane's bits; the answers are the interpreter's")]
def test_zero_and_joined_halves(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var a, b : half8
    for (i in range(8)) {
        a[i] = float16(float(i) * 1.25)
        b[i] = float16(float(i) * -0.75)
    }
    let want = zero_and_joined(a, b, 11)
    jit_these(t, ["zero_and_joined", "dirty_stack"])
    t |> equal(dirty_stack(11), -12)
    t |> equal(zero_and_joined(a, b, 11), want)
    unsafe {
        remove_jit(@@zero_and_joined)
        remove_jit(@@dirty_stack)
    }
}

struct WideHolder {
    w : byte32
    v : vfloat8
}

[export, sideeffects, no_jit]
def built_behind_pointers(var h : WideHolder; n : int; f : float4) : byte32 {
    h.w = byte32(byte16(-n), byte16(n * 3))
    h.v = vfloat8(f, float4(f.w, f.z, f.y, f.x))
    return byte32(byte16(n), byte16(-n))
}

[test(description = "a wide vector built from two shorter ones into a field of a struct behind a pointer, or into the result the caller passes, lands where its consumer reads it; the answers are the interpreter's")]
def test_vectors_built_behind_pointers(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let f = float4(1.5, -2.25, 8.0, 0.125)
    var want_h : WideHolder
    let want_r = built_behind_pointers(want_h, 77, f)
    jit_these(t, ["built_behind_pointers"])
    var got_h : WideHolder
    let got_r = built_behind_pointers(got_h, 77, f)
    let basis = 14695981039346656037ul
    t |> equal(fold(basis, got_r), fold(basis, want_r))
    t |> equal(fold(basis, got_h.w), fold(basis, want_h.w))
    t |> equal(fold(basis, got_h.v), fold(basis, want_h.v))
    unsafe(remove_jit(@@built_behind_pointers))
}

[export, sideeffects, no_jit]
def floats_from_ints(n : int) : uint64 =>
    fold(fold(14695981039346656037ul, vfloat8(n)), vfloat16(-n * 3))

[test(description = "a wide vector of floats built from one int converts it to a float in every lane; the answers are the interpreter's")]
def test_wide_floats_from_ints(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = floats_from_ints(-37)
    jit_these(t, ["floats_from_ints"])
    t |> equal(floats_from_ints(-37), want)
    unsafe(remove_jit(@@floats_from_ints))
}

[export, sideeffects, no_jit]
def uints_from_floats(x, y : float; d, e : double) : uint64 =>
    fold(fold(14695981039346656037ul, uint2(x, y)), uint4(d, e, d * 0.5lf, 7.0lf))

[test(description = "an unsigned 32-bit lane converted from a float or a double of 2^31 and up keeps its high bit; the answers are the interpreter's")]
def test_unsigned_lanes_from_floats(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = uints_from_floats(3.5e9, 1.75e9, 4.1e9lf, 2.5e9lf)
    jit_these(t, ["uints_from_floats"])
    t |> equal(uints_from_floats(3.5e9, 1.75e9, 4.1e9lf, 2.5e9lf), want)
    unsafe(remove_jit(@@uints_from_floats))
}

[export, sideeffects, no_jit]
def shifted_lanes(v : int4; c : int4; u : uint3; cu : int3) : uint64 {
    var h = fold(14695981039346656037ul, v << c)
    h = fold(fold(h, v >> c), int2(v.x, v.y) << int2(c.z, c.w))
    return fold(fold(h, u >> uint3(cu)), u << uint3(cu))
}

[test(description = "a vector of integers shifted by a vector of counts shifts each lane by its own count masked to 31: a left shift is logical, a right shift is arithmetic for signed lanes and logical for unsigned ones; the answers are the interpreter's")]
def test_lanes_shifted_by_lanes(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let v = int4(-7, 0x40000001, INT_MIN, 12345)
    let c = int4(1, 31, 33, -1)
    let u = uint3(0x80000001u, 7u, 0xffffffffu)
    let cu = int3(31, 32, 4)
    let want = shifted_lanes(v, c, u, cu)
    jit_these(t, ["shifted_lanes"])
    t |> success(has_jit_fastpath(@@shifted_lanes), "the function is native")
    t |> equal(shifted_lanes(v, c, u, cu), want)
    unsafe(remove_jit(@@shifted_lanes))
}

[sideeffects]
def lane_madd(u : ubyte32; s : byte32) : short16 {
    var r : short16
    for (j in range(16)) {
        let sum = int(u[2 * j]) * int(s[2 * j]) + int(u[2 * j + 1]) * int(s[2 * j + 1])
        r[j] = int16(clamp(sum, -32768, 32767))
    }
    return r
}

[export, sideeffects]
def lanes_in_one_sum(k : int) : int {
    var u : ubyte32
    var s : byte32
    for (i in range(32)) {
        u[i] = uint8(i * 7 + k)
        s[i] = int8(i - 16)
    }
    let r = lane_madd(u, s)
    var h = 0
    for (j in range(16)) {
        h = h * 31 + int(r[j])
    }
    return h
}

[test(description = "lane reads by index that fill the register pool in one expression compile to the interpreter's answer")]
def test_lane_reads_fill_the_pool(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = lanes_in_one_sum(g_seven)
    jit_these(t, ["lane_madd", "lanes_in_one_sum"])
    t |> success(has_jit_fastpath(@@lanes_in_one_sum), "lanes_in_one_sum runs native code")
    t |> equal(lanes_in_one_sum(g_seven), want)
    unsafe {
        remove_jit(@@lane_madd)
        remove_jit(@@lanes_in_one_sum)
    }
}

[export, sideeffects, no_jit]
def lanes_of_their_own_type(a : int8; b : uint8; s : int16; u : uint16; h : float16) : uint64 {
    let narrow = fold(fold(fold(fold(14695981039346656037ul, byte2(a, a)), ubyte4(b, b, b, b)),
        short3(s, s, s)), ushort8(u))
    let splats = fold(fold(fold(narrow, byte16(a)), half4(h)), half8(h, h, h, h, h, h, h, h))
    return fold(fold(fold(fold(fold(fold(splats, byte32(a)), ubyte64(b)), short16(s)), ushort32(u)),
        half16(h)), half32(h))
}

[test(description = "a vector built from scalars of its own lane type - int8, uint8, int16, uint16 or float16, one per lane or one copied to every lane, at 2 to 64 lanes - compiles native, a half16 or half32 from one float16 with no call of the runtime, and keeps every lane's bits; the answer is the interpreter's")]
def test_lanes_of_their_own_type(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let a = int8(-g_seven * 17)
    let b = uint8(g_seven * 33)
    let s = int16(-g_seven * 4000)
    let u = uint16(g_seven * 9000)
    let h = float16(float(g_seven) * 0.375)
    let want = lanes_of_their_own_type(a, b, s, u, h)
    jit_in_place(t, ["lanes_of_their_own_type"], ["half16", "half32"])
    t |> success(has_jit_fastpath(@@lanes_of_their_own_type), "the function is native")
    t |> equal(lanes_of_their_own_type(a, b, s, u, h), want)
    unsafe(remove_jit(@@lanes_of_their_own_type))
}

[export, sideeffects, no_jit]
def wide_arithmetic(x, y : float; p, q, n : int) : uint64 {
    let a = vfloat8(x)
    let b = vfloat8(y)
    let c = vint8(p)
    let d = vint8(q)
    let f = a * b + a - b
    let i = c * d + c - d
    let same = (f == a ? 1 : 0) + (i == -c ? 2 : 0) + (-f == f ? 4 : 0) + (c == vint8(n) ? 8 : 0)
    return fold(fold(14695981039346656037ul, f), i) + uint64(same)
}

//! how many loads of 32 unaligned bytes the code of `name` holds when
//! it is built for `features`, or with `stores` how many stores of
//! them: 10 or 11 after a VEX prefix that names 256 bits, no first
//! source and none of f2, f3 and 66. With `debug` the code is built
//! as under the debugger
def private wide_loads_for(t : T?; name : string; features : CpuFeatures;
                           stores : bool = false; debug : bool = false) : int {
    let opcode = stores ? 0x11u8 : 0x10u8
    return places_in(t, name, features, debug) $(code : array<uint8>; at : int) {
        return code[at] == opcode && vex_map0f_at(code, at, 0x7fu, 0x7cu)
    }
}

//! how many sums and differences of 32 bytes of lanes the code of
//! `name` holds when it is built for `features`, of float lanes or
//! with `ints` of 32-bit integer ones: the opcode after a VEX prefix
//! of map 0F that names 256 bits, with no prefix for floats and 66
//! for integers
def private wide_steps_for(t : T?; name : string; features : CpuFeatures; ints : bool) : int {
    return places_in(t, name, features, false) $(code : array<uint8>; at : int) {
        let op = uint(code[at])
        let adds = ints ? (op == 0xfeu || op == 0xfau) : (op == 0x58u || op == 0x5cu)
        return adds && vex_map0f_at(code, at, 7u, ints ? 5u : 4u)
    }
}

[test(description = "an operator on two wide vectors of 32-bit lanes reads 32 bytes a step where the code is built for AVX - for AVX2 when the lanes are integers - and 16 bytes a step where it is not; built for the host's features and for none above SSE4.2 the answers are the interpreter's")]
def test_wide_vectors_step_by_features(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let avx = CpuFeatures.sse4_2 | CpuFeatures.avx
    for (ints in fixed_array(false, true)) {
        t |> equal(wide_steps_for(t, "wide_arithmetic", CpuFeatures.sse4_2, ints), 0,
                   "no 32-byte step in code built for SSE4.2")
    }
    t |> success(wide_steps_for(t, "wide_arithmetic", avx, false) > 0,
                 "vectors of floats take 32 bytes a step under AVX")
    t |> equal(wide_steps_for(t, "wide_arithmetic", avx, true), 0,
               "vectors of integers take 16 bytes a step under AVX alone")
    t |> success(wide_steps_for(t, "wide_arithmetic", avx | CpuFeatures.avx2, true) > 0,
                 "vectors of integers take 32 bytes a step under AVX2")
    let x = float(g_seven) * 0.75
    let y = float(g_seven) * -1.5
    let p = g_seven * 100003
    let q = -g_seven * 70001
    for (n in fixed_array(p, 3)) {
        let want = wide_arithmetic(x, y, p, q, n)
        for (features in fixed_array(CpuFeatures.sse4_2, host_features())) {
            jit_these_for(t, ["wide_arithmetic"], features)
            t |> success(has_jit_fastpath(@@wide_arithmetic), "the function is native")
            t |> equal(wide_arithmetic(x, y, p, q, n), want)
            unsafe(remove_jit(@@wide_arithmetic))
        }
    }
}

[export, sideeffects, no_jit]
def wide_in_registers(x, y : float; p, n : int) : int {
    let a = vfloat8(x)
    let b = vfloat8(y)
    var f = a * b + a
    f += b
    f *= x
    f = f - a
    let fs = ((x * y + x) + y) * x - x
    var c = vint8(p)
    c += vint8(n)
    c <<= 3
    c ^= vint8(p)
    var i = c
    i *= n
    i = -i
    let cs = ((p + n) << 3) ^ p
    let u = vuint8(i)
    let w = unsafe(reinterpret<vint8>(u))
    var z : vfloat8
    z -= b
    return ((f == vfloat8(fs) ? 1 : 0) + (c == vint8(cs) ? 2 : 0) + (i == vint8(-cs * n) ? 4 : 0)
        + (w == i ? 8 : 0) + (z == vfloat8(-y) ? 16 : 0) + (f == b ? 32 : 0))
}

[export, sideeffects, no_jit]
def wide_across_calls(x, y : float; p : int) : uint64 {
    let a = vfloat8(x)
    var f = a + vfloat8(y)
    var h = fold(14695981039346656037ul, f)
    f += a
    var g = f * a
    g[3] = y
    h = fold(h, g)
    let k = f - g
    var m : vint8[2]
    m[1] = vint8(p) + vint8(p)
    let q = m[1]
    m[0] = q * q
    return fold(fold(fold(fold(h, k), f + g), m[0]), q)
}

//! the features of code built for AVX and nothing above it, or on a
//! host that cannot run that for none above SSE4.2
def private avx_alone_or_less() : CpuFeatures =>
    host_features().avx ? CpuFeatures.sse4_2 | CpuFeatures.avx : CpuFeatures.sse4_2

var private g_makes_wide : function<(n : int) : vfloat8>
var private g_takes_wide : function<(v : vfloat8; same : bool) : int>

[export, sideeffects, no_jit]
def makes_wide(n : int) : vfloat8 => vfloat8(float(n))

[export, sideeffects, no_jit]
def takes_wide(v : vfloat8; same : bool) : int => int(v.s0) + int(v.s7) * 10 + (same ? 100 : 0)

[export, sideeffects, no_jit]
def wide_fork_for_invoke(p : vfloat8?; n : int; a, b : half8) : int =>
    invoke(g_takes_wide, n > 3 ? *p : invoke(g_makes_wide, n), a == b)

[test(description = "a wide vector a `?:` picks for an invoke keeps its upper half while a comparison of half floats, which clears the upper halves of the registers it used, runs for the next argument, in a function where nothing else takes or makes a wide vector: built for the host's features, for AVX alone where the host has it and for none above SSE4.2")]
def test_wide_fork_beside_halves(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    g_makes_wide = @@makes_wide
    g_takes_wide = @@takes_wide
    var seven = vfloat8(7.0)
    let one = half8(1.0)
    for (features in fixed_array(CpuFeatures.sse4_2, avx_alone_or_less(), host_features())) {
        jit_these_for(t, ["wide_fork_for_invoke"], features)
        t |> success(has_jit_fastpath(@@wide_fork_for_invoke), "wide_fork_for_invoke is native")
        unsafe {
            t |> equal(wide_fork_for_invoke(addr(seven), 4, one, one), 177, "the read arm")
            t |> equal(wide_fork_for_invoke(addr(seven), 2, one, one), 122, "the made arm")
            remove_jit(@@wide_fork_for_invoke)
        }
    }
}

[test(description = "a 32-byte wide vector is a value in a ymm register where the code is built for AVX2: variables that are read and written whole, the operators, the operators that assign, a constructor from one scalar, a sign reinterpret and a cast between them move no 32 bytes to or from memory with a load or a store; a variable with a call in its scope, or one whose lane is written, lives in memory; built for the host's features and for none above SSE4.2 the answers are the interpreter's")]
def test_wide_vectors_in_registers(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let avx2 = CpuFeatures.sse4_2 | CpuFeatures.avx | CpuFeatures.avx2
    t |> equal(wide_loads_for(t, "wide_in_registers", avx2), 0,
               "no wide vector is read from memory")
    t |> equal(wide_loads_for(t, "wide_in_registers", avx2, true), 0,
               "no wide vector is written to memory")
    t |> success(wide_loads_for(t, "wide_across_calls", avx2, true) > 0,
                 "a wide vector that lives across a call is in memory")
    let x = float(g_seven) * 0.75
    let y = float(g_seven) * -1.5
    let p = g_seven * 100003
    t |> equal(wide_in_registers(x, y, p, g_seven), 31, "the interpreter's answer")
    let want = wide_across_calls(x, y, p)
    for (features in fixed_array(CpuFeatures.sse4_2, avx_alone_or_less(), host_features())) {
        jit_these_for(t, ["wide_in_registers", "wide_across_calls"], features)
        t |> success(has_jit_fastpath(@@wide_in_registers), "wide_in_registers is native")
        t |> success(has_jit_fastpath(@@wide_across_calls), "wide_across_calls is native")
        t |> equal(wide_in_registers(x, y, p, g_seven), 31)
        t |> equal(wide_across_calls(x, y, p), want)
        unsafe {
            remove_jit(@@wide_in_registers)
            remove_jit(@@wide_across_calls)
        }
    }
}

[test(description = "under the debugger every wide variable lives in the frame, whatever the code is built for: each of the eight wide locals of a function that keeps them all in registers otherwise is stored there, and with interpreter frames and calls made the interpreter's way the answers are still the interpreter's, built for the host's features, for AVX alone where the host has it and for none above SSE4.2")]
def test_wide_vectors_under_debugger(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let avx2 = CpuFeatures.sse4_2 | CpuFeatures.avx | CpuFeatures.avx2
    t |> equal(wide_loads_for(t, "wide_in_registers", avx2, true), 0,
               "without the debugger no wide local is stored")
    t |> success(wide_loads_for(t, "wide_in_registers", avx2, true, true) >= 8,
                 "under the debugger each wide local is stored in the frame")
    let x = float(g_seven) * 0.75
    let y = float(g_seven) * -1.5
    let p = g_seven * 100003
    let want = wide_across_calls(x, y, p)
    for (features in fixed_array(CpuFeatures.sse4_2, avx_alone_or_less(), host_features())) {
        var prog <- compiled(t, ["wide_in_registers", "wide_across_calls"], features, false, true)
        jit_install(prog, this_context())
        t |> success(is_jit_function(@@wide_in_registers)
                     && !has_jit_fastpath(@@wide_in_registers),
                     "wide_in_registers is native and runs in an interpreter frame")
        t |> success(is_jit_function(@@wide_across_calls)
                     && !has_jit_fastpath(@@wide_across_calls),
                     "wide_across_calls is native and runs in an interpreter frame")
        t |> equal(wide_in_registers(x, y, p, g_seven), 31)
        t |> equal(wide_across_calls(x, y, p), want)
        unsafe {
            remove_jit(@@wide_in_registers)
            remove_jit(@@wide_across_calls)
        }
    }
}

[export, sideeffects, no_jit]
def three_operands(x, y : float; p, q : int) : int {
    let a = float4(x, y, x, y)
    let b = float4(y)
    let s = (a + b) * a - b / a
    let fa = vfloat8(x)
    let fb = vfloat8(y)
    let fs = (fa + fb) * fa - fb / fa
    let ia = vint8(p)
    let ib = vint8(q)
    let iz = (((ia + ib) * ia - ib) & (ia | ib)) ^ ib
    let c = int4(p)
    let d = int4(q)
    let e = (((c + d) * c - d) & (c | d)) ^ d
    let ss = (x + y) * x - y / x
    let es = (((p + q) * p - q) & (p | q)) ^ q
    let sy = (y + y) * y - y / y // nolint:LINT007 the second lane divides y by itself
    return ((s.x == ss ? 1 : 0) + (fs == vfloat8(ss) ? 2 : 0) + (iz == vint8(es) ? 4 : 0)
        + (e.x == es && e.w == es ? 8 : 0) + (s.y == sy ? 16 : 0))
}

//! how many instructions of the code of `name`, built for `features`,
//! name three vector registers and write the first of them from the
//! other two: a VEX prefix, an opcode, and a ModRM byte of two
//! registers whose destination is not the first source. A first
//! source of xmm0 is not told from none, and is not counted
def private three_register_forms(t : T?; name : string; features : CpuFeatures) : int {
    return places_in(t, name, features, false) $(code : array<uint8>; at : int) {
        let short_vex = code[at - 2] == 0xc5u8
        return false if (!short_vex && (at < 3 || code[at - 3] != 0xc4u8))
        let modrm = uint(code[at + 1])
        let first = (~uint(code[at - 1]) >> 3u) & 15u
        let high = ~uint(code[short_vex ? at - 1 : at - 2]) >> 7u
        let dst = ((high & 1u) << 3u) | ((modrm >> 3u) & 7u)
        return (modrm & 0xc0u) == 0xc0u && first != 0u && first != dst
    }
}

[test(description = "in code built for AVX an operator on variables that live in registers reads each where it is and makes its answer in another register, one instruction of three registers - vectors of floats and of integers, 16 bytes and 32 - and code built for SSE4.2 has no such form; built for the host's features, for AVX alone where the host has it and for none above SSE4.2 the answers are the interpreter's")]
def test_three_operand_operators(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let avx2 = CpuFeatures.sse4_2 | CpuFeatures.avx | CpuFeatures.avx2
    t |> success(three_register_forms(t, "three_operands", avx2) >= 12,
                 "each operator on two variables is one instruction of three registers")
    t |> equal(three_register_forms(t, "three_operands", CpuFeatures.sse4_2), 0,
               "code built for SSE4.2 has none")
    let x = float(g_seven) * 0.75
    let y = float(g_seven) * -1.5
    for (features in fixed_array(CpuFeatures.sse4_2, avx_alone_or_less(), host_features())) {
        jit_these_for(t, ["three_operands"], features)
        t |> success(has_jit_fastpath(@@three_operands), "the function is native")
        t |> equal(three_operands(x, y, g_seven * 1003, g_seven - 90), 31)
        unsafe(remove_jit(@@three_operands))
    }
}

[export, sideeffects, no_jit]
def wide_pick(x, y : float; n : int) : vfloat8 {
    let a = vfloat8(x)
    let b = vfloat8(y)
    return n > 3 ? a + b : a - b
}

[export, sideeffects, no_jit]
def wide_forks(x, y : float; n : int) : int {
    let a = vfloat8(x)
    let b = vfloat8(y)
    let m = (n > 3 ? a + b : a - b) * x
    let k = n > 100 ? m : (n > 5 ? m + a : m - a)
    let ms = (n > 3 ? x + y : x - y) * x
    let ks = n > 100 ? ms : (n > 5 ? ms + x : ms - x)
    return (m == vfloat8(ms) ? 1 : 0) + (k == vfloat8(ks) ? 2 : 0)
}

[export, sideeffects, no_jit]
def wide_pick_called(x, y : float; n : int) : int =>
    wide_pick(x, y, n) == vfloat8(n > 3 ? x + y : x - y) ? 4 : 0

[test(description = "the two arms of a `?:` of wide vectors that ride leave their value in one ymm register, and a returned `?:` returns from each arm: built for AVX2 neither loads or stores 32 bytes, but for the interpreter's entry of the one that returns a wide vector, which writes it where the interpreter reads it; built for the host's features, for AVX alone where the host has it and for none above SSE4.2 each arm gives the interpreter's answer")]
def test_wide_conditional_in_registers(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let avx2 = CpuFeatures.sse4_2 | CpuFeatures.avx | CpuFeatures.avx2
    for (name in fixed_array("wide_pick", "wide_forks")) {
        t |> equal(wide_loads_for(t, name, avx2), 0, "{name} reads no wide vector from memory")
    }
    t |> equal(wide_loads_for(t, "wide_forks", avx2, true), 0,
               "wide_forks writes no wide vector to memory")
    t |> equal(wide_loads_for(t, "wide_pick", avx2, true), 1,
               "the one store of wide_pick is its interpreter's entry writing the result")
    let x = float(g_seven) * 0.75
    let y = float(g_seven) * -1.5
    for (features in fixed_array(CpuFeatures.sse4_2, avx_alone_or_less(), host_features())) {
        jit_these_for(t, ["wide_pick", "wide_forks", "wide_pick_called"], features)
        t |> success(has_jit_fastpath(@@wide_forks) && has_jit_fastpath(@@wide_pick_called),
                     "the functions are native")
        for (n in fixed_array(2, 4, 7, 200)) {
            t |> equal(wide_forks(x, y, n), 3, "both forks at {n}")
            t |> equal(wide_pick_called(x, y, n), 4, "the returned fork at {n}")
        }
        unsafe {
            remove_jit(@@wide_pick)
            remove_jit(@@wide_forks)
            remove_jit(@@wide_pick_called)
        }
    }
}

[export, sideeffects, no_jit]
def adds_scaled(a, b : vfloat8; k : float) : vfloat8 => (a + b) * k

[export, sideeffects, no_jit]
def forwards_wide(a, b : vfloat8; c : bool; k : float) : vfloat8 {
    if (c) return a - b
    return adds_scaled(a, b, k)
}

[export, sideeffects, no_jit]
def passes_last_use(x, y : float) : vfloat8 {
    let v = vfloat8(x) + vfloat8(y)
    let r = adds_scaled(v, vfloat8(y), x)
    return r * x
}

[export, sideeffects, no_jit]
def passes_in_a_loop(x, y : float; n : int) : vfloat8 {
    let v = vfloat8(x) + vfloat8(y)
    var sum = vfloat8(0.0)
    for (_ in range(n)) {
        sum += adds_scaled(v, vfloat8(y), x)
    }
    return sum
}

[export, sideeffects, no_jit]
def reads_beside_the_call(x, y : float) : vfloat8 {
    let v = vfloat8(x) + vfloat8(y)
    return v * adds_scaled(v, vfloat8(y), x)
}

[export, sideeffects, no_jit]
def passes_twice(x, y : float) : vfloat8 {
    let v = vfloat8(x) + vfloat8(y)
    return adds_scaled(v, v, x)
}

[export, sideeffects, no_jit]
def last_uses(x, y : float) : int {
    let p = passes_last_use(x, y)
    let q = forwards_wide(p, vfloat8(y), false, x)
    let n = forwards_wide(p, vfloat8(y), true, x)
    let ps = ((x + y) + y) * x * x
    let once = ((x + y) + y) * x
    let looped = passes_in_a_loop(x, y, 3)
    let beside = reads_beside_the_call(x, y)
    let twice = passes_twice(x, y)
    return ((p == vfloat8(ps) ? 1 : 0) + (q == vfloat8((ps + y) * x) ? 2 : 0)
        + (n == vfloat8(ps - y) ? 4 : 0) + (looped == vfloat8((once + once) + once) ? 8 : 0)
        + (beside == vfloat8((x + y) * once) ? 16 : 0)
        + (twice == vfloat8(((x + y) + (x + y)) * x) ? 32 : 0))
}

[test(description = "a variable keeps its register up to a call that ends its use: a parameter a function only hands on to the call it returns, and a variable whose last read is an argument of a call - but not one a loop reads again, one read beside the call in its statement, or one the call takes twice. Built for AVX2 neither is written to the frame and read back - the 32-byte loads and stores left are those of the interpreter's entry; built for the host's features, for AVX alone where the host has it and for none above SSE4.2 the answers are the interpreter's")]
def test_registers_end_at_a_call(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let avx2 = CpuFeatures.sse4_2 | CpuFeatures.avx | CpuFeatures.avx2
    t |> equal(wide_loads_for(t, "forwards_wide", avx2), 2,
               "the entry the interpreter takes reads the two wide parameters, the code none")
    t |> equal(wide_loads_for(t, "forwards_wide", avx2, true), 1,
               "the interpreter's entry of forwards_wide writes the result, and its code nothing")
    t |> equal(wide_loads_for(t, "passes_last_use", avx2), 0,
               "passes_last_use reads no wide vector from memory")
    t |> equal(wide_loads_for(t, "passes_last_use", avx2, true), 1,
               "the interpreter's entry of passes_last_use writes the result, and its code nothing")
    let x = float(g_seven) * 0.75
    let y = float(g_seven) * -1.5
    t |> equal(last_uses(x, y), 63, "the interpreter's answer")
    let names = ["adds_scaled", "forwards_wide", "passes_last_use", "passes_in_a_loop",
                 "reads_beside_the_call", "passes_twice", "last_uses"]
    for (features in fixed_array(CpuFeatures.sse4_2, avx_alone_or_less(), host_features())) {
        jit_these_for(t, names, features)
        t |> success(has_jit_fastpath(@@last_uses), "the function is native")
        t |> equal(last_uses(x, y), 63)
        unsafe {
            remove_jit(@@adds_scaled)
            remove_jit(@@forwards_wide)
            remove_jit(@@passes_last_use)
            remove_jit(@@passes_in_a_loop)
            remove_jit(@@reads_beside_the_call)
            remove_jit(@@passes_twice)
            remove_jit(@@last_uses)
        }
    }
}

[export, sideeffects, no_jit]
def takes_vectors(a : float4; b : vfloat8; c : int4; d : vint8; s : float; n : int) : vfloat8 =>
    (b + vfloat8(a.x + a.w + s)) * vfloat8(float(c.y + d[3] + n))

[export, sideeffects, no_jit]
def takes_many(i0, i1, i2, i3, i4, i5, i6, i7 : int; v0, v1, v2, v3, v4, v5, v6 : float4;
               w0, w1, w2, w3, w4, w5, w6 : vint8) : vint8 {
    let ints = i0 + 2 * i1 + 3 * i2 + 4 * i3 + 5 * i4 + 6 * i5 + 7 * i6 + 8 * i7
    let floats = v0 + v1 * 2. + v2 * 3. + v3 * 4. + v4 * 5. + v5 * 6. + v6 * 7.
    return (w0 + w1 * 2 + w2 * 3 + w3 * 4 + w4 * 5 + w5 * 6 + w6 * 7
        + vint8(ints + int(floats.x + floats.w)))
}

[export, sideeffects, no_jit]
def takes_sixteen(a : vfloat16; k : float; b : vint16) : vfloat16 =>
    a * k + vfloat16(float(b[0] + b[15]))

[export, sideeffects, no_jit]
def floats_past_registers(i0, i1, i2, i3, i4, i5, i6, i7 : int; f : float; d : double;
                          g : float) : double {
    var sum = 0lf
    for (k in range(i6 & 3)) {
        sum += double(f) * d + double(g * float(k + i7))
    }
    return sum + double(i0 + 2 * i1 + 3 * i2 + 4 * i3 + 5 * i4 + 6 * i5 + 7 * i6 + 8 * i7)
}

[export, sideeffects]
def drops_a_type(a : vfloat8; _t : type<vfloat8>; n : int) : vfloat8 => a * float(n)

[export, sideeffects, no_jit]
def calls_with_vectors(x : float; n : int) : uint64 {
    let a = float4(x, x + 1., x + 2., x + 3.)
    let b = vfloat8(x * 2.)
    let c = int4(n, n + 1, n + 2, n + 3)
    let d = vint8(n * 7)
    var h = fold(14695981039346656037ul, takes_vectors(a, b, c, d, x, n))
    let w = vint8(n)
    h = fold(h, takes_many(n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7,
                           a, a * 2., a * 3., a * 4., a * 5., a * 6., a * 7.,
                           w, w + d, d, w * 3, d * 5, w - d, d + d))
    h = fold(h, drops_a_type(b, type<vfloat8>, n))
    h = fold(h, floats_past_registers(n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7, x,
                                      double(x) * 0.5lf, x + 1.))
    return fold(h, takes_sixteen(vfloat16(x), x * 0.5, vint16(n)))
}

[test(description = "a native entry takes a vector of 12 or 16 bytes in an xmm register and a 32-byte wide one that rides in a ymm, from xmm2 up; a wide one that does not ride by its address; whole numbers and floats in the general registers; what is past the registers of its kind, a float and a double among them, in the caller's outgoing arguments; and a parameter nothing reads nowhere, in the layout and in a call. Under Windows four vectors go in registers, none in one a callee keeps, and the functions compile for it. A wide result that rides comes back in ymm0, any other through an address. Calls made that way, to compiled code and through the thunk to the interpreter, give the interpreter's answers")]
def test_vector_parameters(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let avx2 = CpuFeatures.sse4_2 | CpuFeatures.avx | CpuFeatures.avx2
    var shape = NativeShape()
    var rides <- native_of_function("takes_vectors", avx2, shape)
    t |> success(shape.native && shape.result == ResultWay.in_ymm && shape.takes_ymm
                 && shape.stack == 0, "built for AVX2 the wide result rides and nothing is stacked")
    t |> equal("{[for (p in rides); p.reg]}",
               "{[Reg.xmm2, Reg.ymm3, Reg.xmm4, Reg.ymm5, Reg.rdi, Reg.rsi]}")
    t |> equal("{[for (p in rides); p.slot]}", "{[0, 1, 3, 4, 6, 7]}")
    var plain <- native_of_function("takes_vectors", CpuFeatures.sse4_2, shape)
    t |> success(shape.native && shape.result == ResultWay.in_memory && !shape.takes_ymm,
                 "built for SSE4.2 the wide result is built at an address")
    t |> equal("{[for (p in plain); p.reg]}",
               "{[Reg.xmm2, Reg.rsi, Reg.xmm3, Reg.rdx, Reg.rcx, Reg.r8]}")
    t |> equal("{[for (p in plain); p.copied]}", "{[0, 32, 0, 32, 0, 0]}")
    var many <- native_of_function("takes_many", avx2, shape)
    t |> equal(shape.stack, 2 + 1 + 7 * 2,
               "two integers, a float4 and the seven wide vectors are stacked")
    let stacked = [-1, -1, -1, -1, -1, -1, 0, 1, -1, -1, -1, -1, -1, -1, 2, 3, 5, 7, 9, 11, 13, 15]
    t |> equal("{[for (p in many); p.stack]}", "{stacked}")
    var sixteen <- native_of_function("takes_sixteen", avx2, shape)
    t |> success(shape.result == ResultWay.in_memory, "a 64-byte result is built at an address")
    t |> equal("{[for (p in sixteen); p.copied]}", "{[64, 0, 64]}")
    var dropped <- native_of_function("drops_a_type", avx2, shape)
    t |> equal("{[for (p in dropped); p.way]}",
               "{[ParamWay.vector, ParamWay.nowhere, ParamWay.general]}")
    t |> equal(dropped[2].reg, Reg.rdi, "the register goes to the next parameter that is passed")
    let x = float(g_seven) * 0.75
    let want = calls_with_vectors(x, g_seven)
    let windows <- native_of_function("takes_many", avx2, shape, true)
    t |> equal("{[for (i in range(8, 15)); windows[i].stack < 0]}",
               "{[true, true, true, true, false, false, false]}",
               "under Windows four vectors go in registers, and none in one a callee keeps")
    var win = JitProgram(features = host_features())
    win.win64 = true
    jit_globals(win, this_context())
    jit_into(t, win, ["takes_vectors", "takes_many", "takes_sixteen", "drops_a_type",
                      "calls_with_vectors", "adds_scaled", "forwards_wide", "wide_pick",
                      "wide_forks"])
    let callees = ["takes_vectors", "takes_many", "takes_sixteen", "drops_a_type",
                   "floats_past_registers"]
    for (features in fixed_array(CpuFeatures.sse4_2, avx_alone_or_less(), host_features())) {
        for (thunked in fixed_array(false, true)) {
            var prog = JitProgram(features = features)
            jit_globals(prog, this_context())
            if (!thunked) {
                jit_into(t, prog, callees)
            }
            jit_into(t, prog, ["calls_with_vectors"])
            jit_install(prog, this_context())
            t |> success(has_jit_fastpath(@@calls_with_vectors), "the caller is native")
            t |> equal(calls_with_vectors(x, g_seven), want,
                       thunked ? "through the thunk" : "to compiled code")
            unsafe {
                remove_jit(@@calls_with_vectors)
                if (!thunked) {
                    remove_jit(@@takes_vectors)
                    remove_jit(@@takes_many)
                    remove_jit(@@takes_sixteen)
                    remove_jit(@@drops_a_type)
                    remove_jit(@@floats_past_registers)
                }
            }
        }
    }
}

[export, sideeffects, no_jit]
def unaligned_moves(var p : int8?; var q : float?) : int {
    unsafe {
        let a = vload(p, type<byte32>)
        let b = vload(p + 3l, type<int4>)
        let c = vload(q, type<float>)
        let d = vload(p + 1l, type<vint16>)
        let e = vload(q + 1l, type<float3>)
        let f = vload(p + 7l, type<vint8>)
        vstore(p + 32l, a)
        vstore(p + 80l, b)
        vstore(q + 8l, c)
        vstore(p + 128l, d)
        vstore(q + 12l, e)
        vstore(p + 200l, f + f)
        return int(a[5]) + b.y + int(c) + d[15] + int(e.z)
    }
}

//! `unaligned_moves` over fresh bytes and floats, and a hash of what
//! it left in them
def private unaligned_moves_over() : uint64 {
    var bytes : int8[256]
    var floats : float[32]
    for (i in range(256)) {
        bytes[i] = int8(i)
    }
    for (i in range(32)) {
        floats[i] = float(i) * 1.5
    }
    var h = 14695981039346656037ul
    unsafe {
        h = fold(h, unaligned_moves(addr(bytes[0]), addr(floats[0])))
    }
    for (b in bytes) {
        h = fold(h, int(b))
    }
    for (f in floats) {
        h = fold(h, f)
    }
    return h
}

[test(description = "vload and vstore of a scalar, a float3, a 16-byte vector and wide vectors of 32 and 64 bytes compile to the load and the store themselves, with no call of the functions they are written as; built for the host's features, for AVX alone where the host has it and for none above SSE4.2 the bytes read and written are the interpreter's")]
def test_unaligned_load_and_store(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = unaligned_moves_over()
    for (features in fixed_array(CpuFeatures.sse4_2, avx_alone_or_less(), host_features())) {
        var prog <- compiled(t, ["unaligned_moves"], features)
        t |> equal(length(prog.called), 0, "the code calls no daslang function")
        jit_install(prog, this_context())
        t |> success(has_jit_fastpath(@@unaligned_moves), "the function is native")
        t |> equal(unaligned_moves_over(), want)
        unsafe(remove_jit(@@unaligned_moves))
    }
}

[export, sideeffects, no_jit]
def small_lane_operators(n, c : int) : uint64 {
    var b, d : byte32
    var u : ubyte32
    var s, r : short16
    var w : ushort16
    var q : byte16
    var p : ubyte16
    var e : short8
    var three : byte3
    var four : ubyte4
    for (i in range(32)) {
        b[i] = int8(i * n - 90)
        d[i] = int8(n - i * 7)
        u[i] = uint8(i * n * 3)
        s[i & 15] = int16(i * n * 300 - 9000)
        r[i & 15] = int16(n * 77 - i * 1000)
        w[i & 15] = uint16(i * n * 500)
        q[i & 15] = int8(i * n + 3)
        p[i & 15] = uint8(i * n * 9)
        e[i & 7] = int16(i * n * 1111)
        three[i % 3] = int8(i - n)
        four[i & 3] = uint8(i * n)
    }
    var h = 14695981039346656037ul
    h = fold(fold(fold(h, b + d), b - d), b * d)
    h = fold(fold(fold(h, b & d), b | d), b ^ d)
    h = fold(fold(fold(h, b << c), b >> c), u >> c)
    h = fold(fold(fold(h, u << 3), b >> 2), u >> 5)
    h = fold(fold(fold(h, s * r), s >> c), w >> c)
    h = fold(fold(fold(h, s << 3), w >> 9), s >> 4)
    h = fold(fold(fold(h, q * q), q >> c), p >> c)
    h = fold(fold(fold(h, p * p), -q), -b)
    h = fold(fold(fold(h, e * e), e << c), -s)
    h = fold(fold(fold(h, three + three), three * three), three >> 1)
    h = fold(fold(fold(h, -three), four * four), four >> c)
    b += d
    b *= d
    b -= d
    b <<= c
    b >>= 1
    b &= d
    b |= d
    b ^= d
    s *= r
    s >>= c
    u >>= c
    u <<= 2
    q += q
    q *= q
    q >>= 3
    three *= three
    three <<= c
    four += four
    four >>= 1
    h = fold(fold(fold(h, b), s), u)
    return fold(fold(fold(h, q), three), four)
}

[export, sideeffects, no_jit]
def wide_lane_operators(x : float; n, c : int) : uint64 {
    var f = vfloat8(x)
    var g = vfloat8(x)
    var i = vint8(n)
    var j = vint8(n)
    var m = vuint8(uint(n))
    for (k in range(8)) {
        f[k] = x * float(k + 1)
        g[k] = x * 0.5 + float(k) + 1.
        i[k] = n * (k - 3)
        j[k] = k * 5 - n
        m[k] = uint(k * n) * 40503u
    }
    var h = 14695981039346656037ul
    h = fold(fold(fold(h, f * 2.5), 2.5 * f), f / 3.)
    h = fold(fold(fold(h, 3. / g), i * 7), 7 * i)
    h = fold(fold(fold(h, i & j), i | j), i ^ j)
    h = fold(fold(fold(h, i << c), i >> c), m >> c)
    h = fold(fold(fold(h, i << j), i >> j), m >> m)
    f += g
    f -= g
    f *= g
    f /= g
    f *= 1.5
    f /= 2.
    i += j
    i -= j
    i *= j
    i *= 3
    i &= j
    i |= j
    i ^= j
    i <<= c
    i >>= 2
    m >>= c
    return fold(fold(fold(h, f), i), m)
}

[test(description = "the operators of a vector of 8-bit or 16-bit integers and of a wide vector - sums, differences and products, a product of 8-bit lanes among them, the bit operators, shifts by a constant and by a count the code computes, signed and unsigned, a wide vector times and over a scalar, and each one's form that assigns - compile with no call of the runtime, built for the host's features and for none above SSE4.2; the answers are the interpreter's")]
def test_laned_operators_in_place(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let operators <- ["+", "-", "*", "/", "&", "|", "^", "<<", ">>", "+=", "-=", "*=", "/=", "&=",
        "|=", "^=", "<<=", ">>="]
    let x = float(g_seven) * 0.375
    for (c in fixed_array(3, 0, 13)) {
        let want_small = small_lane_operators(g_seven, c)
        let want_wide = wide_lane_operators(x, g_seven * 1009, c)
        for (features in fixed_array(CpuFeatures.sse4_2, host_features())) {
            var inscope names = ["small_lane_operators", "wide_lane_operators"]
            jit_in_place(t, names, operators, features)
            t |> success(has_jit_fastpath(@@small_lane_operators), "the function is native")
            t |> equal(small_lane_operators(g_seven, c), want_small)
            t |> equal(wide_lane_operators(x, g_seven * 1009, c), want_wide)
            unsafe {
                remove_jit(@@small_lane_operators)
                remove_jit(@@wide_lane_operators)
            }
        }
    }
}

struct BuiltVectors {
    pad : uint8
    b : byte64
    s : short32
    h : half8
    q : ubyte16
    f : vfloat16
    i : vint8
    u : vuint16
    d : short3
}

[export, sideeffects, no_jit]
def vectors_of_constants(var r : BuiltVectors; seed : int) : uint64 {
    r.i = vint8(1, -2, 3, -4, 5, INT_MIN, 7, 8)
    r.f = vfloat16(0.5, -1.0, 2.0, -0.0, 4.0, 5.0, 6.0, 7.0,
                   8.0, 9.0, 1e9, 11.0, 12.0, 13.0, 14.0, -15.5)
    r.q = ubyte16(1u8, 255u8, 3u8, 4u8, 5u8, 6u8, 7u8, 8u8,
                  9u8, 10u8, 11u8, 12u8, 13u8, 128u8, 15u8, 16u8)
    let s = short4(1, -2, 300, -30000)
    let b = ubyte2(200, 100)
    let m = vuint8(1u, 2u, 3u, uint(seed), 5u, 6u, 7u, 0xffffffffu)
    let x = vfloat8(1, 2, 3, 4, 5, 6, 7, -8)
    let res = fold(fold(fold(fold(14695981039346656037ul, s), b), m), x)
    let cut = fold(fold(res, byte4(1.5, -2.5, 3.5, 100.25)), short4(1.5, -2.5, 3.5, 100.25))
    return fold(fold(cut, short4(-1, 2, -3, 4)), byte4(-1, -2, 3, 4))
}

[export, sideeffects, no_jit]
def vectors_of_scalars(var r : BuiltVectors; seed : int; f : float; d : double; k : int8;
                       g : float16) : uint64 {
    let n = seed * 1000003
    let p = float(seed) * 1.5
    let q = double(seed) * 31.25lf
    r.u = vuint16(uint4(n, 1, n, -2), uint4(p, p, 3.5e9, 1.0), uint4(q, 2.0lf, q, q), uint4(7u))
    r.f = vfloat16(f, 1.0, f, 2.0, -f, f, 3.0, f, f, f, 5.0, f, 6.0, f, f, f * 2.0)
    r.h = half8(f, 1.5, -f, 2.5, f, f, 65504.0, f)
    let h = half8(n, 2, 3, -n, 5, 6, 7, 8)
    let e = half4(d, 1.0lf, -d, d)
    let u = half8(uint(n), 2u, 3u, 4u, 5u, 6u, 7u, 8u)
    let v = half4(uint(n), 2u, uint(seed), 4u)
    let w = half3(g, float16(1.5), g)
    let b = byte8(k, int8(n), k, int8(3), k, k, int8(-1), k)
    let c = ubyte4(p, 2.5, p, 200.0)
    let s = short8(q, 1.5lf, q, q, 2.5lf, q, q, -q)
    var res = fold(fold(fold(fold(14695981039346656037ul, h), e), u), v)
    res = fold(fold(fold(fold(res, w), b), c), s)
    return fold(fold(res, float4(n, 3, n, -n)), float2(uint(n), 7u))
}

[export, sideeffects, no_jit]
def vectors_of_vectors(var r : BuiltVectors; b, c : byte16; s : short8; h : half8; x : float2;
                       y : float3; z : float4; seed : int) : uint64 {
    let w = byte32(b, c)
    r.b = byte64(byte32(c, b), w)
    r.s = short32(short16(s, s), short16(b))
    r.f = vfloat16(vfloat8(z, z), vfloat8(float4(y, 1.0), float4(2.0, y)))
    r.i = vint8(int4(1, int3(seed, 7, -9)), int4(int2(seed, 5), 3, seed))
    r.u = vuint16(vuint8(uint4(z), uint4(seed)), vuint8(3u))
    let n = float(seed)
    var res = fold(fold(14695981039346656037ul, half16(h, h)), float4(x, x))
    res = fold(res, float4(n, x, 3.0))
    res = fold(fold(res, float4(x, 1.0, n)), int3(seed, int2(x)))
    res = fold(res, uint4(uint2(x), uint2(7u, 8u)))
    //! as many vectors in the pool at once as one expression holds
    return fold(res, w + byte32(c, c) * (byte32(b, b) - byte32(c, b)))
}

[export, sideeffects, no_jit]
def vectors_converted(var r : BuiltVectors; f : vfloat16; i : vint16; u : vuint16; z : float4;
                      seed : int) : uint64 {
    r.f = vfloat16(i)
    r.u = vuint16(f)
    r.i = vint8(f.lo)
    let c = vfloat8(u.hi) * vfloat8(i.lo)
    var res = fold(fold(fold(14695981039346656037ul, vfloat16(u)), vint16(f)), c)
    res = fold(res, vuint8(f.hi))
    res = fold(fold(fold(res, float4(uint4(z))), int4(z)), uint2(z.zw))
    return fold(res, float3(uint3(z.xyz)) + float3(int3(z.yzw)) * float(seed))
}

[export, sideeffects, no_jit]
def vectors_widened(var r : BuiltVectors; b : byte32; u : ubyte16; s : short16; w : ushort8;
                    k : byte8; seed : int) : uint64 {
    r.s = short32(b)
    r.i = vint8(k)
    r.u = vuint16(u)
    r.d = short3(byte3(k[1], k[2], k[3]))
    var res = fold(fold(fold(14695981039346656037ul, vint16(s)), vuint8(w)), int4(byte4(seed)))
    res = fold(fold(fold(res, uint4(w.hi)), short8(k)), ushort4(u.lo.lo))
    return fold(fold(res, int2(s.lo.lo.yx)), ushort16(u))
}

[export, sideeffects, no_jit]
def vectors_narrowed(var r : BuiltVectors; i : vint16; u : vuint16; s : short32; w : ushort32;
                     k : short16; z : int4) : uint64 {
    r.q = ubyte16(u)
    r.d = short3(z.xyz)
    r.b = byte64(byte32(s), byte32_sat(s))
    var res = fold(fold(fold(14695981039346656037ul, byte16(i)), short16(i)), ushort16(u))
    res = fold(fold(fold(res, byte16_sat(i)), ubyte16_sat(u)), short16_sat(i))
    res = fold(fold(fold(res, ushort16_sat(u)), ubyte32(w)), ubyte32_sat(w))
    res = fold(fold(fold(res, byte8(i.lo)), ubyte8_sat(u.hi)), ushort8_sat(u.lo))
    res = fold(fold(fold(res, byte8_sat(k.lo)), byte16(k)), short4_sat(z))
    return fold(fold(fold(res, byte4(z)), byte4_sat(z)), ushort4_sat(uint4(z)))
}

[export, sideeffects, no_jit]
def lanes_picked(var r : BuiltVectors; b : byte32; h : half4; f : vfloat16; u : ubyte2;
                 z : short3; seed : int) : uint64 {
    r.i = vint8(vint16(f).sba98, vint8(f.lo).wzyx)
    r.b[3] = b.y
    r.d = z.zyx
    var res = fold(fold(14695981039346656037ul, b.wzyx), b.yxwz)
    res = fold(fold(fold(res, r.q.s76543210), r.q.sfedcba9876543210), h.wzyx)
    res = fold(fold(fold(res, f.sba98), f.lo.yxwz), u.yx)
    res = fold(fold(fold(res, z.yx), r.s.xxxx), (b + b).yxwz)
    return fold(fold(fold(res, (f * f).wzyx), vint8(seed).yx), h.xxxx)
}

[test(description = "a vector built from constants, from scalars and from vectors, converted, widened, narrowed and picked, kept in a variable, in a field behind a pointer or as an operand of a larger expression, has the interpreter's bits in code built for SSE alone, for AVX alone and for the host")]
def test_vectors_built_in_registers(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let names = ["vectors_of_constants", "vectors_of_scalars", "vectors_of_vectors",
        "vectors_converted", "vectors_widened", "vectors_narrowed", "lanes_picked"]
    var want <- built_answers()
    for (features in fixed_array(CpuFeatures.sse4_2, avx_alone_or_less(), host_features())) {
        jit_these_for(t, names, features)
        t |> success(has_jit_fastpath(@@vectors_of_constants), "the functions are native")
        for (got, w, i in built_answers(), want, count()) {
            t |> equal(got, w, "{names[i % 7]}, seed {i / 7}, {features}")
        }
        unsafe {
            remove_jit(@@vectors_of_constants)
            remove_jit(@@vectors_of_scalars)
            remove_jit(@@vectors_of_vectors)
            remove_jit(@@vectors_converted)
            remove_jit(@@vectors_widened)
            remove_jit(@@vectors_narrowed)
            remove_jit(@@lanes_picked)
        }
    }
}

struct ThreeShorts {
    d : short3
}

struct ThreeShortsHolder {
    p : ThreeShorts?
}

[export, sideeffects, no_jit]
def ints_returned(n : int) : vint8 => vint8(n, 1, n, 2, n, 3, n, 4)

[export, sideeffects, no_jit]
def floats_returned(f : float4) : vfloat16 =>
    vfloat16(f.x, 1.0, f.y, 2.0, f.z, 3.0, f.w, 4.0, f.x, 5.0, f.y, 6.0, f.z, 7.0, f.w, 8.0)

[export, sideeffects, no_jit]
def vectors_of_sums(a, b : byte8; s, u : short8; x : float2; h : ThreeShortsHolder) : uint64 {
    let res = fold(fold(14695981039346656037ul, vint8(a + b)), vint8(s + u))
    return fold(fold(res, float4(float2(1.5, 2.5), x)), int3(h.p.d))
}

[test(description = "a wide vector of variables and constants returned by a function, a vector of eight small lanes computed and then widened, a vector whose first half is a constant and three small lanes read through a pointer inside a struct have the interpreter's bits, in code built for SSE alone, for AVX alone and for the host")]
def test_vectors_of_computed_values(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let f = float4(1.5, -2.25, 8.0, 0.125)
    var three = ThreeShorts(d = short3(-7, 300, -30000))
    let h = ThreeShortsHolder(p = unsafe(addr(three)))
    let a = vector_value(2, 0, byte8(), int8(0))
    let b = vector_value(2, 9, byte8(), int8(0))
    let s = vector_value(2, 1, short8(), int16(0))
    let u = vector_value(2, 11, short8(), int16(0))
    let basis = 14695981039346656037ul
    let ints = fold(basis, ints_returned(-77))
    let floats = fold(basis, floats_returned(f))
    let sums = vectors_of_sums(a, b, s, u, f.xy, h)
    for (features in fixed_array(CpuFeatures.sse4_2, avx_alone_or_less(), host_features())) {
        jit_these_for(t, ["ints_returned", "floats_returned", "vectors_of_sums"], features)
        t |> equal(fold(basis, ints_returned(-77)), ints, "{features}")
        t |> equal(fold(basis, floats_returned(f)), floats, "{features}")
        t |> equal(vectors_of_sums(a, b, s, u, f.xy, h), sums, "{features}")
        unsafe {
            remove_jit(@@ints_returned)
            remove_jit(@@floats_returned)
            remove_jit(@@vectors_of_sums)
        }
    }
}

//! what each of the functions above answers and leaves in the struct,
//! for every seed of `lane_value`
def private built_answers() : array<uint64> {
    var res : array<uint64>
    res |> reserve(SEEDS * 7)
    for (seed in range(SEEDS)) {
        let b = vector_value(seed, 0, byte32(), int8(0))
        let c = vector_value(seed, 2, byte16(), int8(0))
        let s = vector_value(seed, 3, short32(), int16(0))
        let k = vector_value(seed, 4, short16(), int16(0))
        let i = vector_value(seed, 5, vint16(), 0)
        let u = vector_value(seed, 7, vuint16(), 0u)
        let f = vector_value(seed, 9, vfloat16(), 0.0)
        let h = vector_value(seed, 11, half8(), float16(0.0))
        let x = lane_value(seed, 2, 0.0)
        let y = lane_value(seed, 4, 0.0lf)
        let g = lane_value(seed, 5, float16(0.0))
        res |> push(built(seed) $(var r) => vectors_of_constants(r, seed))
        res |> push(built(seed) $(var r) => vectors_of_scalars(r, seed, x, y, b[3], g))
        res |> push(built(seed) $(var r) => vectors_of_vectors(r, c, byte16(k), k.lo, h, f.lo.xy,
                                                              f.hi.xyz, f.lo.xyzw, seed))
        res |> push(built(seed) $(var r) => vectors_converted(r, f, i, u, f.hi.xyzw, seed))
        res |> push(built(seed) $(var r) => vectors_widened(r, b, ubyte16(c), k, ushort8(k.hi),
                                                           c.hi, seed))
        res |> push(built(seed) $(var r) => vectors_narrowed(r, i, u, s, ushort32(s), k, i.lo.xyzw))
        res |> push(built(seed) $(var r) => lanes_picked(r, b, h.hi, f, ubyte2(b.xy), s.xyz, seed))
    }
    return <- res
}

//! what `body` answers, with the fields it leaves in a struct whose
//! vectors `seed` filled
def private built(seed : int; body : block<(var r : BuiltVectors) : uint64>) : uint64 {
    var r = BuiltVectors(pad = 7u8, b = patterned(byte64(), seed),
                         s = patterned(short32(), seed + 1))
    let h = invoke(body, r)
    let res = fold(fold(fold(fold(h, r.b), r.s), r.h), r.q)
    return fold(fold(fold(fold(fold(res, r.f), r.i), r.u), r.d), r.pad)
}

//! every constructor and swizzle of a vector, every shift of one and
//! the negation of one of numbers
def private made_forms() : array<VectorForm> {
    let forms <- builtin_forms()
    var res <- swizzle_forms(forms)
    for (form in forms) {
        if (is_constructor(form) || is_shift(form) || negates_numbers(form)) {
            res |> push_clone(form)
        }
    }
    return <- res
}

//! the functions `names` of `program` compiled for `features` against
//! its context, none of them left to the interpreter
def private forms_compiled(t : T?; program : smart_ptr<Program>; var ctx : Context;
                           names : array<string>; features : CpuFeatures;
                           win64 : bool = host_is_win64()) : JitProgram {
    var prog = JitProgram(features = features, win64 = win64)
    jit_globals(prog, ctx)
    for (name in names) {
        t |> equal(jit_function(prog, function_named(program, name)), "", name)
    }
    return <- prog
}

//! runs `body` on the context of `program` with the functions
//! `names` native, built for `features`, and the others interpreted
def private with_native(t : T?; program : smart_ptr<Program>; names : array<string>;
                        features : CpuFeatures;
                        body : block<(var ctx : Context) : void>) {
    simulate(program) $(ok; ctx; errors) {
        t |> success(ok, "the program is ready to run: {errors}")
        var prog <- forms_compiled(t, program, *ctx, names, features)
        jit_install(prog, *ctx)
        invoke(body, *ctx)
    }
}

//! what `answers` of the program of `count` forms writes for the
//! seeds of `lane_value`, one after another, with the functions
//! `names` native, built for `features`, and the others interpreted
def private answers_of(t : T?; program : smart_ptr<Program>; count : int; names : array<string>;
                       features : CpuFeatures) : array<uint64> {
    var res : array<uint64>
    res |> resize(SEEDS * count)
    with_native(t, program, names, features) $(ctx) {
        for (seed in range(SEEDS)) {
            unsafe {
                invoke_in_context(ctx, "answers", seed, addr(res[seed * count]))
            }
        }
    }
    return <- res
}

[test(description = "every constructor of a vector, every shift of one, the negation and a few swizzles of every vector type give the interpreter's bits, by a call and in place, for small numbers, NaNs of half floats and, but where a constructor cuts floats one by one, numbers no lane of the result holds, in code built for SSE alone, for AVX with and without AVX2, and for the host")]
def test_every_form_as_the_interpreter(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let forms <- made_forms()
    let count = length(forms)
    let names <- [for (i in range(2 * count)); i < count ? "f_{i}" : "h_{i - count}"]
    let base = CpuFeatures.sse4_2
    with_program(t, forms_program(forms, true)) $(program) {
        let want <- answers_of(t, program, count, array<string>(), base)
        for (features in fixed_array(base, base | CpuFeatures.avx,
                                     base | CpuFeatures.avx | CpuFeatures.f16c,
                                     base | CpuFeatures.avx | CpuFeatures.avx2, host_features())) {
            continue if ((features & host_features()) != features)
            for (g, w, i in answers_of(t, program, count, names, features), want, count()) {
                t |> equal(g, w, "{forms[i % count].name}, seed {i / count}, {features}")
            }
        }
    }
}

//! what `rows` of the strict program writes with the functions
//! `names` native
def private strict_rows_of(t : T?; program : smart_ptr<Program>;
                           names : array<string>) : array<float4> {
    var res : array<float4>
    res |> resize(7)
    with_native(t, program, names, CpuFeatures.sse4_2) $(ctx) {
        unsafe {
            invoke_in_context(ctx, "rows", addr(res[0]))
        }
    }
    return <- res
}

[test(description = "in a strict module dot, fast_normalize and normalize of a float3 and hadd and normalize of a float4 add the lanes x + y first and then z, or z + w, interpreted and native, for vectors that give another float in every other order; reflect, inv_length_sq and sincos, which the code calls in the runtime, give the bits of their strict bodies; rsqrt_est, which strict math leaves alone, gives the bits of a plain module, in code built without FMA too; the native code compiles for Windows too")]
def test_strict_math_has_one_answer(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let v = float3(5167.0, 7178.0, -4013.0)
    let q = float4(6778.0, 5661.0, 286.0, -2237.0)
    let vv = v * v
    let qq = q * q
    let sum = (vv.x + vv.y) + vv.z
    let sum4 = (qq.x + qq.y) + (qq.z + qq.w)
    let root = sqrt(sum)
    let root4 = sqrt(sum4)
    let unit = float4(v.x / root, v.y / root, v.z / root, 0.0)
    let sincos_bits = uint_bits_to_float(uint4(0x3f41bdd0, 0xbf275530, 0xbf167dcd, 0xbf4f1852))
    let want = fixed_array(float4(sum, sum4, 0.0, 0.0), unit, unit,
        float4(q.x / root4, q.y / root4, q.z / root4, q.w / root4),
        float4(v - (v * sum + v * sum), 1.0 / sum), sincos_bits, rsqrt_est(qq))
    let names <- ["s_dot", "s_fast", "s_norm3", "s_norm4", "s_hadd", "s_reflect",
        "s_inv_length_sq", "s_sincos", "s_rsqrt_est"]
    with_program(t, strict_math_program()) $(program) {
        for (g, w, i in strict_rows_of(t, program, array<string>()), want, count()) {
            t |> equal(g, w, "row {i}, interpreted")
        }
        for (g, w, i in strict_rows_of(t, program, names), want, count()) {
            t |> equal(g, w, "row {i}, native")
        }
        simulate(program) $(ok; ctx; errors) {
            t |> success(ok, "the strict program is ready to compile: {errors}")
            let prog <- forms_compiled(t, program, *ctx, names, CpuFeatures.sse4_2, true)
            t |> success(!empty(prog.a.code), "the code for Windows is laid down")
        }
    }
}

[export, sideeffects, no_jit]
def cut_of_floats(xs : array<float>; ds : array<double>; first : int) : uint64 {
    let a = xs[first]
    let b = xs[first + 1]
    let c = xs[first + 2]
    let d = xs[first + 3]
    let h = fold(fold(fold(1ul, uint2(a, b)), uint3(b, c, d)), uint4(a, b, c, d))
    let p = ds[first]
    let q = ds[first + 1]
    let r = ds[first + 2]
    let k = fold(fold(h, uint4(d, 5e9, c, -3e9)), uint4(p, q, r, ds[first + 3]))
    let narrow = fold(fold(k, byte4(a, b, c, d)), ubyte3(b, 300.0, d))
    return fold(fold(narrow, short4(d, c, -40000.0, a)), ushort4(p, 70000.0lf, q, r))
}

//! the whole number of `x`, 0 for one that 64 bits do not hold
def private whole(x : float) : int64 => abs(x) < 9e18 ? int64(x) : 0l

//! the whole number `n` as an int, INT_MIN for one that no int holds
def private whole_int(n : int64) : int => n == int64(int(n)) ? int(n) : INT_MIN

//! what `cut_of_floats` answers by the rule: a lane has the low bits
//! of the whole number, one narrower than 32 bits those of an int
def private cut_by_rule(xs : array<float>; first : int) : uint64 {
    let a = whole(xs[first])
    let b = whole(xs[first + 1])
    let c = whole(xs[first + 2])
    let d = whole(xs[first + 3])
    let four = uint4(uint(a), uint(b), uint(c), uint(d))
    let h = fold(fold(fold(1ul, uint2(uint(a), uint(b))), uint3(uint(b), uint(c), uint(d))), four)
    let k = fold(fold(h, uint4(uint(d), uint(5000000000l), uint(c), uint(-3000000000l))), four)
    let i = whole_int(a)
    let j = whole_int(b)
    let m = whole_int(c)
    let n = whole_int(d)
    let bytes = byte4(int8(i), int8(j), int8(m), int8(n))
    let ubytes = ubyte3(uint8(j), 44u8, uint8(n))
    let shorts = short4(int16(n), int16(m), int16(25536), int16(i))
    let ushorts = ushort4(uint16(i), uint16(4464), uint16(j), uint16(m))
    return fold(fold(fold(fold(k, bytes), ubytes), shorts), ushorts)
}

[test(description = "a vector made of floats or of doubles, variables and constants among them, has in a uint lane the low bits of the whole number, 0 for one past 64 bits, an infinity and a NaN, and in a lane of 8 or 16 bits the low bits of the number as an int, INT_MIN for one no int holds, in code built for SSE alone and for the host")]
def test_uints_of_any_float(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let nan = unsafe(reinterpret<float>(0x7fc00000))
    let infinity = unsafe(reinterpret<float>(0x7f800000))
    let xs <- [-3e9, 5e9, nan, 1e20, -1.0, 3e9, 4294967040.0, 300.0, -2147483648.0, infinity, 0.75,
        -7.5, 70000.0, 2147483648.0]
    let ds <- [for (x in xs); double(x)]
    for (features in fixed_array(CpuFeatures.sse4_2, host_features())) {
        jit_these_for(t, ["cut_of_floats"], features)
        for (i in range(length(xs) - 3)) {
            t |> equal(cut_of_floats(xs, ds, i), cut_by_rule(xs, i), "from number {i}, {features}")
        }
        unsafe(remove_jit(@@cut_of_floats))
    }
}

//! true when the byte at `at` of `code` is the opcode of an
//! instruction on 32-byte registers that AVX and F16C do not have:
//! the integer ones and `vpermq`. The subtractions, which nothing
//! here is made with, are left out: their opcodes are what a prefix
//! of two bytes ends with
def private needs_avx2(code : array<uint8>; at : int) : bool {
    let op = uint(code[at])
    if (vex_map0f_at(code, at, 7u, 5u)) {
        return (op >= 0x60u && op <= 0x6du) || (op >= 0x70u && op <= 0x76u) || (
            op >= 0xd1u && op != 0xd6u && op != 0xe6u && op != 0xe7u && (op & 0xfcu) != 0xf8u)
    }
    return false if (at < 3 || code[at - 3] != 0xc4u8 || (uint(code[at - 1]) & 7u) != 5u)
    let map = uint(code[at - 2]) & 0x1fu
    return map == 2u ? op <= 0x0bu || (op >= 0x1cu && op <= 0x47u) : map == 3u && op <= 2u
}

[test(description = "code built for AVX and F16C without AVX2 makes no constructor of a vector and no shift of one with an instruction of AVX2 on 32-byte registers, and code built with it does")]
def test_avx_alone_gets_no_avx2(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let forms <- [for (form in builtin_forms()); clone_to_move(form);
                  where is_constructor(form) || is_shift(form)]
    let alone = CpuFeatures.sse4_2 | CpuFeatures.avx | CpuFeatures.f16c
    var with_avx2 = 0
    with_program(t, forms_program(forms, false)) $(program) {
        simulate(program) $(ok; ctx; errors) {
            t |> success(ok, "{errors}")
            for (form, i in forms, count()) {
                for (features in fixed_array(alone, alone | CpuFeatures.avx2)) {
                    let prog <- forms_compiled(t, program, *ctx, ["f_{i}"], features, false)
                    var places = 0
                    for (at in range(2, length(prog.a.code))) {
                        places += needs_avx2(prog.a.code, at) ? 1 : 0
                    }
                    if (features == alone) {
                        t |> equal(places, 0, form.name)
                    } else {
                        with_avx2 += places
                    }
                }
            }
        }
    }
    t |> success(with_avx2 > 0, "code built for AVX2 uses it")
}

[test(description = "a vector made a lane at a time is counted in JitProgram.by_lanes: a swizzle that gathers from more than one 16 bytes, of small lanes and of 32-bit ones, and in code built for SSE alone a shift by a vector, wide and not, and a vector of half floats made of floats")]
def test_forms_made_by_lanes_are_counted(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let by_lanes <- { "short16.sfedcba9876543210", "vint16.s0077", "int4 << int4", "vint8 << vint8",
        "half4(float, float, float, float)" }
    let forms <- [for (form in made_forms()); clone_to_move(form);
                  where key_exists(by_lanes, form.name)]
    t |> equal(length(forms), length(by_lanes))
    with_program(t, forms_program(forms, false)) $(program) {
        simulate(program) $(ok; ctx; errors) {
            t |> success(ok, "{errors}")
            for (form, i in forms, count()) {
                let prog <- forms_compiled(t, program, *ctx, ["f_{i}"], CpuFeatures.sse4_2)
                t |> equal(prog.by_lanes, 1, form.name)
            }
        }
    }
}

[test(description = "code built for AVX2 makes no constructor of a vector, no shift of one, no negation and none of a few swizzles of every vector type whose lanes sit in one 16 bytes of the source a lane at a time")]
def test_no_form_is_made_by_lanes(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let forms <- made_forms()
    let features = CpuFeatures.sse4_2 | CpuFeatures.avx | CpuFeatures.avx2 | CpuFeatures.f16c
    with_program(t, forms_program(forms, false)) $(program) {
        simulate(program) $(ok; ctx; errors) {
            t |> success(ok, "{errors}")
            for (form, i in forms, count()) {
                for (win64 in fixed_array(false, true)) {
                    let prog <- forms_compiled(t, program, *ctx, ["f_{i}"], features, win64)
                    let kept = prog.by_lanes == 0 || form.scattered
                    t |> success(kept, "{form.name} is made by lanes")
                }
            }
        }
    }
}

[test(description = "every function the tests here run compiles for Windows too, where a float has four registers of the pool and a callee keeps xmm6 and up: built for the host's features and for none above SSE4.2")]
def test_lanes_compile_for_windows(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    for (features in fixed_array(CpuFeatures.sse4_2, host_features())) {
        compiles_for_windows(t, features)
    }
}
