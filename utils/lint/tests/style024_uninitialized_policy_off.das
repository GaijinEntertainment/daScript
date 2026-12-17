//! STYLE024 reports unsafe(...) around an uninitialized constructor
//! of a structure that has field initializers once the program
//! turns no_unsafe_uninitialized_structures off - infer allows it
//! bare then.
options gen2
options auto_inline_functions = false   // lint fixtures assert SOURCE shapes; splices rewrite them
options no_unsafe_uninitialized_structures = false

expect 31209:1

require daslib/style_lint

struct Fields {
    a : int
    b : int = -1
}

[export]
def main() : int {
    let f = unsafe(Fields(uninitialized a = 1))
    return f.a + f.b
}
