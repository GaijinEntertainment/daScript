//! A failed re-infer after the pod rewrite keeps its internal error.
options gen2
options force_inscope_pod = true
expect 50503, 50630

require _malformed_tree_macros

def pod_reinfer_refuses(a : array<int>) : int {
    var s = 0
    for (x in a) {
        s += x
    }
    return s
}

[export]
def main {
    print("{pod_reinfer_refuses([1, 2, 3])}\n")
}
