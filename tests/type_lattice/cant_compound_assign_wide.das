//! A compound assignment on a wide vector must not compile: the first
//! cut has `+ - * /` and no `+=`.
options gen2
options no_aot
expect 30341

[export]
def main() {
    var a = vfloat8(1.0)
    let b = vfloat8(2.0)
    a += b
    print("{a[0]}\n")
}
