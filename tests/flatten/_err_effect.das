options gen2
options indenting = 4

require daslib/flatten

//! An expression of a `[flatten]` function is pure: each function
//! here writes where a value is computed.

var g_counter = 0
var g_checks = 0
var g_slots : table<int; int>

def next(var i : int&) : int {
    i ++
    return i - 1
}

def bump() : int {
    g_counter ++
    return g_counter
}

def counts() : bool {
    g_checks ++
    return true
}

def reads_and_steps_its_copy(var a : int) : int => a + next(a)

[flatten]
def with_increment_in_a_source(x : int) : int {
    var i = x
    var a = fixed_array(10, 20, 30)
    a[0] = i++
    return a[0] + i
}

[flatten]
def with_increment_in_a_skipped_local(told : bool) : int {
    if (told) {
        let k = g_counter++
        return k
    }
    return g_counter
}

[flatten]
def with_call_that_writes_an_argument(x : int) : int {
    var i = x
    let was = next(i)
    return was + i
}

[flatten]
def with_call_that_writes_a_global(x : int) : int => x + bump()

[flatten]
def with_call_that_writes_in_a_callee(x : int) : int => reads_and_steps_its_copy(x)

[flatten]
def with_verify_that_writes(x : int) : int {
    verify(counts())
    return x
}

[flatten]
def with_table_read(key : int) : int => unsafe(g_slots[key])

[flatten]
def with_reference_to_a_table_element(key : int) : int {
    var slot & = unsafe(g_slots[key])
    slot = 5
    return key
}

def size_after(var _slot : int&) : int => length(g_slots)

[flatten]
def with_table_element_as_an_argument(key : int) : int => size_after(unsafe(g_slots[key]))

[flatten]
def with_increment_in_an_unread_element() : int {
    var turn = 1
    var rounds = 0
    for (_unread in [turn++, turn++]) {
        rounds ++
    }
    return rounds + turn
}

[export]
def main {
    print("{with_increment_in_a_source(1)} {with_increment_in_a_skipped_local(true)}\n")
    print("{with_call_that_writes_an_argument(1)} {with_call_that_writes_a_global(1)}\n")
    print("{with_call_that_writes_in_a_callee(1)} {with_verify_that_writes(1)}\n")
    print("{with_table_read(1)} {with_reference_to_a_table_element(1)}\n")
    print("{with_table_element_as_an_argument(1)} {with_increment_in_an_unread_element()}\n")
}
