//! apply rejects an @has mark argument that is not a bool.
options gen2
expect 50503

require daslib/apply

struct Pair {
    @rows = "id" a : int
    b : int
}

def count_rows(p : Pair) : int {
    var n = 0
    apply(p) $(name, field; @has = "rows" numbered : string) {
        n += empty(numbered) ? 0 : 1
    }
    return n
}

[export]
def main {
    print("{count_rows(Pair(a = 1, b = 2))}\n")
}
