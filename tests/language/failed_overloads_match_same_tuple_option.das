//! two generics whose option types accept the same tuple are
//! ambiguous, also when their other options have a different number
//! of elements
options gen2
expect 30341

def pick(x : tuple<auto; auto; auto> | tuple<auto; auto>) {
    return 1
}

def pick(x : tuple<auto; auto> | array<auto>) {
    return 2
}

def ambiguous() {
    return pick((1, 2))
}
