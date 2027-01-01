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

[export]
def main {
    print("{with_try(1.0)} {with_goto(1.0)} {with_finally(1.0)} {with_invoke(1.0)}\n")
}
