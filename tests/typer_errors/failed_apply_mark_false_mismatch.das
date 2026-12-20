//! apply rejects a mark argument typed int when a field carries
//! that annotation as an explicit false.
options gen2
expect 50503

require daslib/apply

struct Pair {
    @size = false a : int
    b : int
}

def sizes(p : Pair) : int {
    var total = 0
    apply(p) $(name, field; size : int) {
        total += size
    }
    return total
}

[export]
def main {
    print("{sizes(Pair(a = 1, b = 2))}\n")
}
