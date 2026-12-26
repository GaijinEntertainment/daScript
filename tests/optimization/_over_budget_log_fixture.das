options gen2
options auto_inline_functions = true
options log_optimization = true

require math

//! functions for test_auto_inline_log: over the heuristic budget, by
//! each limit and at each kind of site; and fitting ones, plain and
//! under [hint], [deprecated], [unused_argument] and [sideeffects]

def over_nodes(a, b : int) : int {
    if ((abs(a) >> 14) >= abs(b)) {
        return (a ^ b) < 0 ? -2147483647 : 2147483647
    }
    let c = (int64(a) << 16l) / int64(b)
    let d = c + int64(a) - int64(b) + c * 2l - c / 3l
    return int(c) + int(d - d)
}

def over_loop(n : int) : int {
    var s = 0
    for (i in range(n)) {
        s += i
    }
    return s
}

def over_loop_of_known_passes() : int {
    var s = 0
    for (i in range(3)) {
        s += i
    }
    return s
}

def over_locals(a : int) : int {
    var buf : int[200]
    buf[a & 127] = a
    return buf[0] + a
}

def over_in_fenced_caller(n : int) : int {
    var s = 1
    for (i in range(n)) {
        s += i
    }
    return s
}

[sideeffects]
def fenced_caller(n : int) : int => over_in_fenced_caller(n) + 1

def private over_once(n : int) : int {
    var s = 2
    for (i in range(n)) {
        s += i
    }
    return s
}

struct Tally {
    total : int
}

def operator +(a, b : Tally) : Tally {
    var sum = a
    for (i in range(b.total)) {
        sum.total ++
    }
    return sum
}

def fits(a, b : int) : int => a * b

[hint(hot)]
def hinted_callee(a, b : int) : int => a * b + 3

[hint(hot)]
def hinted_caller(a : int) : int => fits(a, 2)

[deprecated]
def old_fits(a, b : int) : int => a * b + 1

[unused_argument(b)]
def spare_fits(a, b : int) : int => a + 1

[sideeffects]
def kept_call(a, b : int) : int => a * b + 2

[export]
def main() : int {
    var s = over_nodes(1, 2)
    s += over_nodes(3, 4)
    s += over_loop(3)
    s += over_loop_of_known_passes()
    s += over_locals(2)
    s += fits(2, 3)
    s += hinted_callee(2, 3) + hinted_caller(4)
    s += old_fits(2, 3)
    s += spare_fits(2, 3)
    s += kept_call(2, 3)
    s += fenced_caller(3)
    s += over_once(3)
    let tally = Tally(total = 1) + Tally(total = 2)
    s += tally.total
    return s
}
