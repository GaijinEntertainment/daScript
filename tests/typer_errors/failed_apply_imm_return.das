//! apply_imm rejects a block that uses return to skip a field: it
//! always pastes the block and has no invoke fallback, so the return
//! would leave the caller.
options gen2
expect 50503

require daslib/apply

struct Triple {
    a : int
    b : int
    c : int
}

def sum_skip_b(tr : Triple) : int {
    var sum = 0
    apply_imm(tr) $(name : string; field) {
        if (name == "b") return
        sum += field
    }
    return sum
}

[export]
def main {
    print("{sum_skip_b(Triple(a = 1, b = 2, c = 3))}\n")
}
