options gen2

module _fixture_jit_asm_pins_module public

//! functions with loop heads, so a run's alignment pins change the
//! size of the code the x86-64 JIT emits

def pins_sum(n : int) : int {
    var s = 0
    for (i in range(n)) {
        s += i * 3
    }
    return s
}

def pins_odd(n : int) : int {
    var c = 0
    for (i in range(n)) {
        if ((i & 1) != 0) {
            c ++
        }
    }
    return c
}

def pins_mix(a, b : int) : int => a * 7 + b
