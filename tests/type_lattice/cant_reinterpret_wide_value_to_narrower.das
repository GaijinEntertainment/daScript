//! A reinterpret of a wide vector value to a type of another size
//! must not compile: only a variable can be read through another
//! type.
options gen2
options no_aot
expect 30133

[export]
def main() {
    let a = vfloat8(1.0)
    let lo = unsafe(reinterpret<float4>(a + a))
    print("{lo}\n")
}
