//! A swizzle of a short8 that yields sixteen lanes must not
//! compile: only float, int and uint lanes have a 16-lane type.
options gen2
expect 30246

[export]
def main() {
    let v = short8(1)
    let wide = v.s0123456701234567
    print("{wide[0]}\n")
}
