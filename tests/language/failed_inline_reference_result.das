//! an [inline] function that returns a reference must only forward a
//! parameter: one that picks between two places has no expression to
//! graft, so the demanded inline does not compile
options gen2
expect 50501:1

struct Pair {
    a : int
    b : int
}

[inline]
def pick(var p : Pair; first : bool) : int& {
    unsafe {
        if (first) {
            return p.a
        }
        return p.b
    }
}

[export]
def main() {
    var p : Pair
    pick(p, true) = 1
}
