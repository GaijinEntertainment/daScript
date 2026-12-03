//! A wide vector built from a scalar of another type must not
//! compile: the constructor takes the lane type only.
options gen2
options no_aot
expect 30341

[export]
def main() {
    let a = vfloat8(1)
    print("{a[0]}\n")
}
