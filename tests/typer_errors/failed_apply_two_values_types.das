//! apply over two values rejects values of two different struct
//! types.
options gen2
expect 50503

require daslib/apply

struct Pair {
    a : int
    b : int
}

struct Other {
    a : int
    b : int
}

def sum2(x : Pair; y : Other) : int {
    var n = 0
    apply(x, y) $(name, fx, fy) {
        n += fx + fy
    }
    return n
}

[export]
def main {
    print("{sum2(Pair(a = 1, b = 2), Other(a = 3, b = 4))}\n")
}
