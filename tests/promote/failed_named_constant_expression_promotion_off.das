//! With promote_folded_int_constants off, an expression over a named
//! int constant beside a float must not compile (30406): the value
//! of a named constant is not a literal.
options gen2
options promote_folded_int_constants = false

expect 30406

let N = 3

[export]
def test {
    let f = 1.5
    return f * (N + 0) > 0.0
}
