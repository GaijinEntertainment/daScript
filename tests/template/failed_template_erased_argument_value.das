//! Reading the value of an argument that [template] erases must not
//! compile (30264): in the plain body, in a static_if branch that
//! waits for a generic call's result, and as an argument of a call.
options gen2
expect 30264:3

require daslib/templates

def is_positive(x : auto) {
    return x > 0
}

def identity(x : int) : int {
    return x
}

[template(t), unused_argument(t)]
def erased_in_plain_body(x : int; t : auto(TT)) : int {
    return x + t
}

[template(t), unused_argument(t)]
def erased_in_late_branch(x : int; t : auto(TT)) : int {
    static_if (!typeinfo is_pointer(is_positive(x))) {
        return x + t
    }
    return x
}

[template(t), unused_argument(t)]
def erased_passed_on(x : int; t : auto(TT)) : int {
    return x + identity(t)
}

[export]
def main() {
    print("{erased_in_plain_body(1, type<int>)}\n")
    print("{erased_in_late_branch(1, type<int>)}\n")
    print("{erased_passed_on(1, type<int>)}\n")
}
