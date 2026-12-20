//! apply over two values rejects a block that uses return to skip a
//! field.
options gen2
expect 50503

require daslib/apply

struct Pair {
    a : int
    b : int
}

def sum_skip_b(x, y : Pair) : int {
    var n = 0
    apply(x, y) $(name, fx, fy) {
        if (name == "b") return
        n += fx + fy
    }
    return n
}

[export]
def main {
    let p = Pair(a = 1, b = 2)
    print("{sum_skip_b(p, p)}\n")
}
