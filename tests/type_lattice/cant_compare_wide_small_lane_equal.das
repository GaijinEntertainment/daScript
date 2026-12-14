//! A vector of 32 or 64 lanes of 8 or 16 bits has no == operator:
//! byte32 == byte32 finds none; cmp_eq is the lane-wise compare.
options gen2
expect 30341

[export]
def main() {
    let a = byte32(1)
    let b = byte32(2)
    print("{a == b}\n")
}
