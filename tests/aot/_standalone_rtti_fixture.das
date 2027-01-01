options gen2
options rtti

// options rtti in a program that reads no RTTI: the option alone
// keeps the debug info of the globals and a field's declared default

var g_counter = 0

struct Step {
    size : int = 7
}

var g_step = Step()

[export]
def count_up : int {
    g_counter++
    return g_counter
}
