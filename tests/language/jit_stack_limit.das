options gen2
options jit_max_stack_size = 65536

require dastest/testing_boost public
require strings
require _jit_stack_limit_recursers

//! The recursers live in a no_aot module, so this file runs under AOT
//! as well: there, and in the interpreter, the das stack ends their
//! recursion. Under a JIT they are native code and the option does.

def private overflowed(t : T?; why, what : string) {
    t |> success(why != "", "{what} must panic, reached {g_deepest}")
    if (jit_enabled()) {
        t |> success(find(why, "jit_max_stack_size 65536 exceeded") >= 0, "{what}: {why}")
    }
}

[test(description = "an endless recursion ends in a panic recover catches, whether the calls are by name, through a function pointer, a class method or a lambda; under a JIT the panic names jit_max_stack_size")]
def test_endless_recursion_panics(t : T?) {
    overflowed(t, panic_text() $ { by_name(0) }, "by name")
    g_by_address = @@by_address
    overflowed(t, panic_text() $ { by_address(0) }, "through a function pointer")
    overflowed(t, panic_text() $ { by_method() }, "through a class method")
    overflowed(t, panic_text() $ { by_lambda(0) }, "through a lambda")
}

[test(description = "an endless recursion that goes through an interpreted function at every other level ends in a panic too, and leaves the limit where it was")]
def test_recursion_through_the_interpreter(t : T?) {
    let why = panic_text() $ { through_a_hop(0) }
    t |> success(why != "", "it must panic, reached {g_deepest}")
    t |> equal(sum_to(100), 5050, "a recursion within the limit runs after it")
    overflowed(t, panic_text() $ { by_name(0) }, "by name, after it")
}

[test(description = "a recursion within the limit runs, and runs again after one that overflowed was recovered")]
def test_recursion_within_the_limit(t : T?) {
    t |> equal(sum_to(100), 5050)
    let why = panic_text() $ { by_name(0) }
    t |> success(why != "", "the endless one panics")
    t |> equal(sum_to(100), 5050, "the limit is where it was after the panic")
}

[test(description = "under a JIT the limit counts from each entry into native code: an endless recursion entered a hundred interpreted calls down gets as deep as one entered from the test, so no entry leaves its limit behind"), no_jit]
def test_limit_counts_from_each_entry(t : T?) {
    let shallow = depth_from_inside(0)
    let deep = depth_from_inside(100)
    t |> success(shallow > 0 && deep > 0, "both recursions ran: {shallow}, {deep}")
    if (jit_enabled()) {
        t |> equal(deep, shallow, "a hundred interpreted calls down, the same depth")
    }
}
