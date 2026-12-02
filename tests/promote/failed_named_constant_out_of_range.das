//! A named int constant that does not fit the other operand must
//! report the range error (30515) and not a numeric type mismatch.
options gen2

expect 30515

let LIMIT = 300

[export]
def test {
    let small = uint8(3)
    return small == LIMIT
}
