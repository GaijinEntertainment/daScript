options gen2
options no_aot

//! a child for the size build test: one ordinary function, and one
//! `optnone` function, which a size build leaves unmarked. The counts
//! are globals, so nothing folds the calls

var private steps = 100
var private start = 6

[hint(noinline)]
def total(n : int) : int {
    var sum = 0
    for (i in range(n)) {
        sum += i
    }
    return sum
}

[hint(noinline, optnone)]
def plain(n : int) : int => n + 1

[export]
def main {
    print("SIZE_BUILD {total(steps)} {plain(start)}\n")
}
