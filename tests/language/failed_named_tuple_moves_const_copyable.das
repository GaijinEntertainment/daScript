//! a named tuple field written with <- does not move out of a
//! constant, even when the value can be copied
options gen2
expect 30949:1

struct Pair {
    name : string
    n : int
}

def pack(pair : Pair) {
    let tup = (first <- pair, k = 1)
    return tup.first.n
}

[export]
def main {
    print("{pack(Pair(name = "a", n = 1))}\n")
}
