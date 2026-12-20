//! apply rejects a first extra argument with a type that is not a
//! mark type: only an argument with no type is ``annotations``.
options gen2
expect 50503

require daslib/apply

struct Pair {
    @size = 2 a : int
    b : int
}

def count_sizes(p : Pair) : int {
    var n = 0
    apply(p) $(name, field; size : double) {
        n += length(size)
    }
    return n
}

[export]
def main {
    print("{count_sizes(Pair(a = 1, b = 2))}\n")
}
