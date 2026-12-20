//! apply rejects a mark argument over a tuple, which has no field
//! annotations.
options gen2
expect 50503

require daslib/apply

def count_marked(t : tuple<a : int; b : int>) : int {
    var n = 0
    apply(t) $(name, field; always : bool) {
        n += always ? 1 : 0
    }
    return n
}

[export]
def main {
    print("{count_marked((a = 1, b = 2))}\n")
}
