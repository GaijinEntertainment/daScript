options gen2
options no_aot

require UnitTest

//! `wide_bump_no_intrinsic` takes and returns a wide vector by value
//! and the JIT has no intrinsic for it: the program runs interpreted
//! and must fail to compile under -jit.

[export]
def main() {
    var v : vint8
    for (i in range(8)) {
        v[i] = i + 1
    }
    print("WIDE_BUMP {wide_bump_no_intrinsic(v)}\n")
}
