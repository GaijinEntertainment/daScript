//! With promote_folded_int_constants off, a module-scope named int
//! constant beside a float in a binary operator must not compile
//! (30406): only a literal adapts.
options gen2
options promote_folded_int_constants = false

expect 30406

let N = 3

[export]
def test {
    let f = 1.5
    return f * N > 0.0
}
