options gen2
options indenting = 4

require daslib/flatten

[flatten]
def returns_an_invoke(x : float; blk : block<(v : float) : float>) : float => invoke(blk, x)

[flatten]
def keeps_an_invoke(x : float; blk : block<(v : float) : float>) : float {
    let kept = invoke(blk, x)
    return kept + 1.0
}

[flatten]
def verifies_an_invoke(x : float; blk : block<(v : float) : bool>) : float {
    verify(invoke(blk, x))
    return x
}

[export]
def main {
    let doubled = returns_an_invoke(1.0) $(v) => v * 2.0
    let kept = keeps_an_invoke(1.0) $(v) => v * 2.0
    let checked = verifies_an_invoke(1.0) $(v) => v > 0.0
    print("{doubled} {kept} {checked}\n")
}
