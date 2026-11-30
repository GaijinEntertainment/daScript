//! an array literal element written with <- does not move out of a
//! constant, even when the value can be copied
options gen2
expect 30341:1

struct Pair {
    name : string
    n : int
}

def pack(pair : Pair) : int {
    let pairs <- [ <- pair]
    return pairs[0].n
}

[export]
def main {
    print("{pack(Pair(name = "a", n = 1))}\n")
}
