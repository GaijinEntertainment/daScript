//! apply rejects a call with three values.
options gen2
expect 50503

require daslib/apply

struct Pair {
    a : int
    b : int
}

def sum3(x, y, z : Pair) : int {
    var n = 0
    apply(x, y, z) $(name, fx, fy, fz) {
        n += fx + fy + fz
    }
    return n
}

[export]
def main {
    let p = Pair(a = 1, b = 2)
    print("{sum3(p, p, p)}\n")
}
