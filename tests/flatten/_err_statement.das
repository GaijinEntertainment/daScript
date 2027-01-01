options gen2
options indenting = 4

require daslib/flatten

[flatten]
def with_try(x : float) : float {
    var r = 0.0
    try {
        r = x + 5.0
    } recover {
        r = 1.0
    }
    return r
}

[flatten]
def with_goto(x : float) : float {
    var r = x
    goto label 1
    r = 5.0
    label 1:
    return r
}

[flatten]
def with_finally(x : float) : float {
    var r = x
    if (x > 0.0) {
        r = 1.0
    } finally {
        r = 7.0
    }
    return r
}

[flatten]
def with_invoke(x : float) : float {
    var r = 0.0
    invoke() $ {
        r = x + 5.0
    }
    return r
}

[flatten]
def with_reference_to_select(x : float) : float {
    var a = x
    var b = 1.0
    var chosen & = unsafe(x > 0.0 ? a : b)
    chosen = 7.0
    return a + b
}

[flatten]
def with_skipped_store(var numbers : array<float>; i : int) : float {
    if (i < 3) {
        numbers[i] = 5.0
    }
    return 1.0
}

struct Lamp {
    power : float
}

[flatten]
def with_skipped_field(var lamps : array<Lamp>; i : int) : float {
    if (i < length(lamps)) {
        lamps[i].power = 5.0
    }
    return 1.0
}

def puts_first(var firsts : array<float>) {
    firsts[0] = 5.0
}

[flatten]
def with_skipped_store_in_a_callee(var firsts : array<float>; on : bool) : float {
    if (on) {
        puts_first(firsts)
    }
    return 1.0
}

[flatten]
def with_skipped_insert(var slots : table<int; float>; i : int) : float {
    if (i > 3) {
        return 0.0
    }
    unsafe(slots[i]) += 5.0
    return 1.0
}

def pick(var a : int[3]; i : int) : int& {
    unsafe {
        return a[i]
    }
}

[flatten]
def with_store_into_a_call(x : int) : int {
    var a = fixed_array(1, 2, 3)
    pick(a, 1) = x
    return a[1]
}

[flatten]
def with_store_into_a_select(x : int) : int {
    var a = 1
    var b = 2
    unsafe(x > 2 ? a : b) = x
    return a + b
}

[export]
def main {
    var numbers : array<float>
    var slots : table<int; float>
    print("{with_try(1.0)} {with_goto(1.0)} {with_finally(1.0)} {with_invoke(1.0)}\n")
    print("{with_reference_to_select(1.0)}\n")
    print("{with_skipped_store(numbers, 9)} {with_skipped_insert(slots, 9)}\n")
    var lamps : array<Lamp>
    print("{with_skipped_field(lamps, 9)} {with_skipped_store_in_a_callee(numbers, false)}\n")
    print("{with_store_into_a_call(7)} {with_store_into_a_select(7)}\n")
}
