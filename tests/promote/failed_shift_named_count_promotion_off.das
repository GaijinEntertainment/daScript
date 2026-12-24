//! With promote_folded_int_constants off, a literal shifted by a
//! named constant of the other signedness must not compile (30406):
//! only a literal count adapts, and the shifted value keeps its type.
options gen2
options promote_folded_int_constants = false

expect 30406

let N = 5

[export]
def test : uint {
    return 1u << N
}
