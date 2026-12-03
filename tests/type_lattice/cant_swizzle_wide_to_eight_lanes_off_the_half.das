//! Eight lanes in order that start in the middle of a 16-lane wide
//! vector must not compile: only its low or its high half is wide.
options gen2
options no_aot
expect 30246

[export]
def main() {
    let v = vint16(1)
    let middle = v.s456789ab
    print("{middle[0]}\n")
}
