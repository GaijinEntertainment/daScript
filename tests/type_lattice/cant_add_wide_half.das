//! half16 is storage and conversion only: half16 + half16 finds no
//! operator.
options gen2
expect 30341

[export]
def main() {
    let a = half16(1.0)
    let b = half16(2.0)
    let c = a + b
    print("{c[0]}\n")
}
