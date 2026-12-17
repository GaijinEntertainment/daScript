options gen2
options indenting = 4
options rtti

require dastest/testing_boost public
require asm/asm_x64
require jit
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

