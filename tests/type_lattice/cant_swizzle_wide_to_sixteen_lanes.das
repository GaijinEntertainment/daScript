//! A swizzle of a 16-lane wide vector that yields all sixteen lanes
//! must not compile: only its low or its high half is wide.
options gen2
options no_aot
expect 30246

[export]
def main() {
    let v = vfloat16(1.0)
    let whole = v.s0123456789abcdef
    print("{whole[0]}\n")
}
