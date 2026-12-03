//! Eight lanes of a 16-lane wide vector that are not in order must
//! not compile: only its low or its high half is wide.
options gen2
options no_aot
expect 30246

[export]
def main() {
    let v = vfloat16(1.0)
    let odd = v.s02468ace
    print("{odd[0]}\n")
}
