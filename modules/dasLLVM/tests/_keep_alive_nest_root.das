options gen2

//! test_keep_alive_counts_a_nest_behind_an_operator dumps this: one
//! slow body behind a function and behind two operators, each run by
//! a loop that is short on its own

struct Seed {
    x : int
}

[never_inline, hint(noinline)]
def mix(a, x : int) : int {
    var s = a
    for (i in range(64)) {
        for (j in range(64)) {
            s = (s ^ (x + i)) * 3 + j
        }
    }
    return s
}

[never_inline, hint(noinline)]
def operator +(a : int; s : Seed) : int => mix(a, s.x)

[never_inline, hint(noinline)]
def operator -(s : Seed) : int => mix(1, s.x)

[never_inline, hint(noinline)]
def nest_by_call(s : Seed) : int {
    var r = 1
    for (_ in range(64)) {
        r = mix(r, s.x)
    }
    return r
}

[never_inline, hint(noinline)]
def nest_by_operator(s : Seed) : int {
    var r = 1
    for (_ in range(64)) {
        r = r + s
    }
    return r
}

[never_inline, hint(noinline)]
def nest_by_unary(s : Seed) : int {
    var r = 1
    for (i in range(64)) {
        r = (r ^ i) + -s
    }
    return r
}

[never_inline, hint(noinline)]
def short_loop(s : Seed) : int {
    var r = 1
    for (i in range(64)) {
        r = (r ^ s.x) * 3 + i
    }
    return r
}

[export]
def main {
    let s = Seed(x = 7 + length(get_command_line_arguments()))
    print("NEST {nest_by_call(s) == nest_by_operator(s)} ")
    print("{nest_by_unary(s) != 0} {short_loop(s) != 0}\n")
}
