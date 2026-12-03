//! An invoke by name with a wide vector argument must not compile:
//! the callee is found at run time and that path fills one slot per
//! argument.
options gen2
options no_aot
expect 30107

var g_name = "takes_wide"

[export]
def takes_wide(v : vfloat8) : void {
    print("{v[0]}\n")
}

[export]
def main() {
    let v = vfloat8(1.0)
    unsafe {
        invoke(g_name, v)
    }
}
