//! A wide vector passed by value to an any-typed argument of a
//! builtin that is not an interop function must not compile.
options gen2
options no_aot
expect 30107

[export]
def main() {
    __builtin_sort_dim_any_cblock(vfloat8(1.0), 4, 8) $(a, b : float) : bool {
        return a < b
    }
}
