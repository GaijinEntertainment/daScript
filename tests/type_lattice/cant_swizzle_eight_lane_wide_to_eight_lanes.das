//! A swizzle of an 8-lane wide vector that yields all eight lanes
//! must not compile: only a half of a 16-lane vector is wide.
options gen2
options no_aot
expect 30246

[export]
def main() {
    let e = vuint8(2u)
    let whole = e.s01234567
    print("{whole[0]}\n")
}
