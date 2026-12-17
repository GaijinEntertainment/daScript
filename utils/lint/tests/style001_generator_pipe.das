//! STYLE001 is reported for `generator<T>() <| $ { ... }` and
//! STYLE002 for `generator<T>() <| $() { ... }`, in a function and
//! in a generic body nothing instantiates. STYLE002 is off here, so
//! the expected count is STYLE001's alone.
options gen2
options auto_inline_functions = false   // lint fixtures assert SOURCE shapes; splices rewrite them
options _nolint = "STYLE002"

expect 31209:2

require daslib/style_lint

def bad_generator_pipe() : iterator<int> {
    return <- generator<int>() <| $ {
        yield 1
        return false
    }
}

def bad_generator_pipe_dollar() : iterator<int> {
    return <- generator<int>() <| $() {
        yield 1
        return false
    }
}

def bad_generic_generator_pipe(x) {
    return <- generator<int>() <| $ {
        yield x
        return false
    }
}

def bad_generic_generator_pipe_dollar(x) {
    return <- generator<int>() <| $() {
        yield x
        return false
    }
}

def good_generator() : iterator<int> {
    return <- generator<int> {
        yield 1
        return false
    }
}
