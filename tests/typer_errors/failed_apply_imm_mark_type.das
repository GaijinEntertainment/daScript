//! apply_imm rejects a mark argument whose type no field annotation
//! can hold, and stops there.
options gen2
expect 50503

require daslib/apply

struct Pair {
    @size = 2 a : int
    b : int
}

def sum_sizes(p : Pair) : int {
    var n = 0
    apply_imm(p) $(name, field; always : bool; size : int2) {
        n += always ? size.x : 0
    }
    return n
}

[export]
def main {
    print("{sum_sizes(Pair(a = 1, b = 2))}\n")
}
