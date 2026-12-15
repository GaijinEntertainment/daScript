//! A failed re-infer after relocation keeps its internal error.
options gen2
expect 50503, 50631

require _malformed_tree_macros

def relocate_reinfer_refuses(x : bool) : int {
    if (x) {
        return 2
    }
    var a = 1
    return a
} finally {
    print("{a}\n")
}

[export]
def main {
    print("{relocate_reinfer_refuses(false)}\n")
}
