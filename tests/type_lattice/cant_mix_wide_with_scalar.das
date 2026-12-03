//! A wide vector times a scalar must not compile: the arithmetic
//! takes two wide vectors of one type.
options gen2
options no_aot
expect 30341

[export]
def main() {
    let a = vfloat8(1.0)
    let c = a * 2.0
    print("{c[0]}\n")
}
