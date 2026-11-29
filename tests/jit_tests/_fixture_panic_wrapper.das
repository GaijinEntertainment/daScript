options gen2
options no_aot

require _fixture_panic_wrapper_other

//! a child for the panic wrapper test. JIT code calls `inner` with 1,
//! 2 and 5 and `leaf` with 1 and 2, so the branch on 126 in each is
//! one no JIT caller reaches. `interpreted` runs interpreted and
//! calls `inner` too; nothing outside JIT code calls `leaf`.
//! `far_target` is another module's function taken by `@@`

var private seen : int

[hint(noinline)]
def inner(n : int) : int {
    if (n == 126) {
        seen += 123456789
    }
    return n + seen
}

[hint(noinline)]
def leaf(n : int) : int {
    if (n == 126) {
        seen += 987654321
    }
    return n * 2 + seen
}

[no_jit]
def interpreted(n : int) : int => inner(n)

[export]
def main {
    var sum = inner(1) + inner(2) + inner(5) + leaf(1) + leaf(2)
    let far = @@far_target
    sum += invoke(far, 0)
    let args <- get_command_line_arguments()
    for (arg in args) {
        if (arg == "--outside-call") {
            sum += interpreted(3)
        }
    }
    print("PANIC_WRAPPER {sum}\n")
}
