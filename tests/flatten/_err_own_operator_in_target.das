options gen2
options indenting = 4

require daslib/flatten

//! the target of `=` is not lowered, so the program's own `+` stays
//! in it as a call: the twin is refused.

struct Half {
    v : float
}

def operator +(a : Half; b : int) : int => int(a.v) + b

[flatten]
def writes_at_an_own_sum(x : float) : float {
    var a = fixed_array(1.0, 2.0, 3.0)
    let h = Half(v = x)
    a[h + 1] = 5.0
    return a[2]
}

[export]
def main {
    print("{writes_at_an_own_sum(1.0)}\n")
}
