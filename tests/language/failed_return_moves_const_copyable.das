//! return <- does not move out of a constant, even when the value
//! can be copied
options gen2
expect 30943, 30221

struct Pair {
    name : string
    n : int
}

def take(pair : Pair) : Pair {
    return <- pair
}

[export]
def main {
    print("{take(Pair(name = "a", n = 1)).n}\n")
}
