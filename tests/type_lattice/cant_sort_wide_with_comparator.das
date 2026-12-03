//! A comparator block with wide vector arguments handed to a builtin
//! sort must not compile: the builtin fills one slot per block
//! argument.
options gen2
options no_aot
expect 30107

[export]
def main() {
    var a <- [vfloat8(2.0), vfloat8(1.0)]
    stable_sort(a) $(x, y : vfloat8) : bool {
        return x[0] < y[0]
    }
    print("{a[0][0]}\n")
}
