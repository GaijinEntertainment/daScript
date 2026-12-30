options gen2
options indenting = 4

require daslib/flatten

//! `raised` writes through its reference argument, and a `?:` names
//! no single variable the twin could write: the call is refused.

def raised(var a : float&) : float {
    a += 2.0
    return a
}

[flatten]
def withselect(x : float) : float {
    var a = x
    var b = 2.0
    let r = raised(x > 0.0 ? a : b)
    return r + a * 10.0 + b * 100.0
}

[export]
def main {
    print("{withselect(0.7)}\n")
}
