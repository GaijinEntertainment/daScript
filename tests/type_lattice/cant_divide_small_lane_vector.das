//! A vector of 8- or 16-bit lanes has no division: byte4 / byte4
//! finds no operator.
options gen2
expect 30341

[export]
def main() {
    let a = byte4(8, 6, 4, 2)
    let b = byte4(2, 2, 2, 2)
    print("{a / b}\n")
}
