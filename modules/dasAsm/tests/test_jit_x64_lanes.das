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

