options gen2
options indenting = 4
options rtti

require dastest/testing_boost public
require asm/asm_x64
require jit
require math
require _jit_x64_common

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
    var code = jit_these(t, ["halves_of"])
    t |> equal(halves_of(nan, one), want)
    unsafe(remove_jit(@@halves_of))
    release(code)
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
    var code = jit_these(t, ["mixes_wide_lanes"])
    t |> success(has_jit_fastpath(@@mixes_wide_lanes), "the function is native")
    t |> equal(mixes_wide_lanes(g_seven, 5), want)
    unsafe(remove_jit(@@mixes_wide_lanes))
    release(code)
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
    var code = jit_these(t, ["negated_wide_lanes"])
    t |> equal(negated_wide_lanes(b, s, u), want)
    unsafe(remove_jit(@@negated_wide_lanes))
    release(code)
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
    var code = jit_these(t, ["wrapping_wide_lanes"])
    t |> equal(wrapping_wide_lanes(b, c, s, r, g_seven * 17), want)
    unsafe(remove_jit(@@wrapping_wide_lanes))
    release(code)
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
    var code = jit_these(t, ["lanes_from_doubles", "lanes_narrowed", "lanes_widened",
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
    release(code)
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
    var code = jit_these(t, ["zero_and_joined", "dirty_stack"])
    t |> equal(dirty_stack(11), -12)
    t |> equal(zero_and_joined(a, b, 11), want)
    unsafe {
        remove_jit(@@zero_and_joined)
        remove_jit(@@dirty_stack)
    }
    release(code)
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
    var code = jit_these(t, ["built_behind_pointers"])
    var got_h : WideHolder
    let got_r = built_behind_pointers(got_h, 77, f)
    let basis = 14695981039346656037ul
    t |> equal(fold(basis, got_r), fold(basis, want_r))
    t |> equal(fold(basis, got_h.w), fold(basis, want_h.w))
    t |> equal(fold(basis, got_h.v), fold(basis, want_h.v))
    unsafe(remove_jit(@@built_behind_pointers))
    release(code)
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
    var code = jit_these(t, ["floats_from_ints"])
    t |> equal(floats_from_ints(-37), want)
    unsafe(remove_jit(@@floats_from_ints))
    release(code)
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
    var code = jit_these(t, ["uints_from_floats"])
    t |> equal(uints_from_floats(3.5e9, 1.75e9, 4.1e9lf, 2.5e9lf), want)
    unsafe(remove_jit(@@uints_from_floats))
    release(code)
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
    var code = jit_these(t, ["shifted_lanes"])
    t |> success(has_jit_fastpath(@@shifted_lanes), "the function is native")
    t |> equal(shifted_lanes(v, c, u, cu), want)
    unsafe(remove_jit(@@shifted_lanes))
    release(code)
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
    var code = jit_these(t, ["lane_madd", "lanes_in_one_sum"])
    t |> success(has_jit_fastpath(@@lanes_in_one_sum), "lanes_in_one_sum runs native code")
    t |> equal(lanes_in_one_sum(g_seven), want)
    unsafe {
        remove_jit(@@lane_madd)
        remove_jit(@@lanes_in_one_sum)
    }
    release(code)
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
    var code = jit_in_place(t, ["lanes_of_their_own_type"], ["half16", "half32"])
    t |> success(has_jit_fastpath(@@lanes_of_their_own_type), "the function is native")
    t |> equal(lanes_of_their_own_type(a, b, s, u, h), want)
    unsafe(remove_jit(@@lanes_of_their_own_type))
    release(code)
}
