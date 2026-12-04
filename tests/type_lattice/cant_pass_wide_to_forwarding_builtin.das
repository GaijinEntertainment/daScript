//! A wide vector passed by value to a builtin that forwards its
//! arguments into another call must not compile: the builtin fills
//! one slot for it.
options gen2
expect 30107

require debugapi

[export]
def takes_wide(v : vfloat8) : void {
    print("{v[0]}\n")
}

[export]
def main() {
    let v = vfloat8(1.0)
    unsafe {
        invoke_debug_agent_method("wide_agent", "takes_wide", v)
    }
}
