//! an array literal element that names a non-copyable field or
//! variable does not move it out without <-, nor does a ? : element
//! with one such arm
options gen2
expect 30908:3

struct TwoArrays {
    xs : array<int>
    ys : array<int>
}

[export]
def main {
    var s : TwoArrays
    var total = 0
    for (a in [s.xs, s.ys]) {
        total += length(a)
    }
    var b <- [1]
    let pick <- [total > 0 ? b : [7]]
    print("{total} {length(pick)}\n")
}
