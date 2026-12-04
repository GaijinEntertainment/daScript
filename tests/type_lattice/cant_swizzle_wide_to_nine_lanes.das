//! A swizzle that yields nine lanes must not compile: no vector
//! type has nine lanes.
options gen2
expect 30246

[export]
def main() {
    let v = vfloat16(1.0)
    let nine = v.s012345678
    print("{nine[0]}\n")
}
