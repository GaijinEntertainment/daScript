//! an [inline] function that forwards a parameter by reference is
//! spliced only as an expression: a call whose other argument has an
//! effect needs a local, and the demanded inline does not compile
options gen2
expect 30100:1

struct Cell {
    value : int
}

[never_inline]
def bump(var n : int&) : int {
    n++
    return n
}

[inline]
def value_of(var c : Cell; _stamp : int) : int& {
    unsafe {
        return *addr<int?>(c.value)
    }
}

[export]
def main() {
    var c : Cell
    var n = 0
    value_of(c, bump(n)) = 1
}
