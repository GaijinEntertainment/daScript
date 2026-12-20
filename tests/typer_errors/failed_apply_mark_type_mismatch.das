//! apply rejects a mark argument typed string when a field carries
//! that annotation as an int.
options gen2
expect 50503

require daslib/apply

struct Pair {
    @size = 2 a : int
    b : int
}

def sizes(p : Pair) : string {
    var text = ""
    apply(p) $(name, field; size : string) {
        text += size
    }
    return text
}

[export]
def main {
    print("{sizes(Pair(a = 1, b = 2))}\n")
}
