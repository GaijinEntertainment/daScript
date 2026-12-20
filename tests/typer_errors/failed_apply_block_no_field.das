//! apply rejects a block that has a name argument and no field
//! argument.
options gen2
expect 50503

require daslib/apply

struct Pair {
    a : int
    b : int
}

def count_fields(p : Pair) : int {
    var n = 0
    apply(p) $(name) {
        n++
    }
    return n
}

[export]
def main {
    print("{count_fields(Pair(a = 1, b = 2))}\n")
}
