options gen2
require daslib/f16_cvt

//! each step needs the one before it, so the loop stays scalar
[never_inline, hint(noinline, unsafe_range_check)]
def half_chain(halves : uint16 const?; n : int64) : float {
    var acc = 0.0
    for (i in range64(n)) {
        acc = acc * 0.5 + f16_to_f32(uint(unsafe(halves[i])))
    }
    return acc
}

[export]
def main {
    let halves = fixed_array(uint16(0x3c00), uint16(0x4000), uint16(0xc200), uint16(0x3800))
    print("HALF_CHAIN {half_chain(unsafe(addr<uint16 const?>(halves[0])), 4l)}\n")
}
