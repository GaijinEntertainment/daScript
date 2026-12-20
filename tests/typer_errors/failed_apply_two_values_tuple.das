//! apply over two values rejects two tuples: the form is for
//! structs.
options gen2
expect 50503

require daslib/apply

def sum2(x, y : tuple<a : int; b : int>) : int {
    var n = 0
    apply(x, y) $(name, fx, fy) {
        n += fx + fy
    }
    return n
}

[export]
def main {
    let p = (a = 1, b = 2)
    print("{sum2(p, p)}\n")
}
