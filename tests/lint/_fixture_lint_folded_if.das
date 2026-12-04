options gen2

require daslib/lint
require daslib/style_lint

let FOLD_ON = true
let FOLD_OFF = false

def stored_in_branch(k : int) : string {
    var picked = ""
    if (FOLD_ON) {
        picked = "on{k}"
    } elif (FOLD_OFF) {
        picked = "off{k}"
    } else {
        picked = "neither{k}"
    }
    return picked
}

def returns_from_both() : int {
    if (FOLD_ON) {
        return 1
    } else {
        return 2
    }
}

def returns_from_else() : int {
    if (FOLD_OFF) {
        return 1
    } else {
        return 2
    }
}

def count_valid(a : array<int>) : int {
    var n = 0
    for (x in a) {
        if (x < 0) {
            print("skipping {x}\n") if (FOLD_OFF)
            continue
        }
        n++
    }
    return n
}

def dead_branch_never_typed(x : int) : int {
    if (FOLD_OFF) {
        function_that_does_not_exist()
    }
    return x
}

[export]
def main() {
    let shape = "{stored_in_branch(1)} {returns_from_both()} {returns_from_else()}"
    print("{shape} {count_valid([1, -2, 3])} {dead_branch_never_typed(5)}\n")
}
