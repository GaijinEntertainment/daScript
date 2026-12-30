options gen2

//! a body and a global's initializer clone one handled type: in a
//! split exe the initializer finds the slot the body's partition made

[sideeffects]
def with_two(work : block<(var from, to : das_string) : void>) : int {
    var same = 0
    using() $(var from : das_string) {
        using() $(var to : das_string) {
            from := "hello!"
            invoke(work, from, to)
            same = to == "hello!" ? 6 : 0
        }
    }
    return same
}

def in_a_body(n : int) : int {
    return n + with_two() $(var from, to : das_string) {
        to := from
    }
}

var from_an_initializer = with_two() $(var from, to : das_string) {
    to := from
}

[export]
def main {
    print("CLONED {in_a_body(from_an_initializer)}\n")
}
