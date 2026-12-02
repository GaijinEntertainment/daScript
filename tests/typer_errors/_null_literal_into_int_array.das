//! A literal of nulls for a destination that holds no pointers must
//! report the type mismatch.
options gen2

expect 30344

[export]
def main {
    var cells : int[2] = fixed_array(null, null)
    print("{cells[0]}\n")
}
