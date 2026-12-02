//! The value of ++ or -- on a property must not compile: the getter
//! and setter cannot produce it, and the error names the statement to
//! write.
options gen2

expect 30905:2

struct S {
    bits : uint
}

def operator . low(s : S) : uint => s.bits & 7u

def operator . low :=(var s : S; v : uint) {
    s.bits = (s.bits & ~7u) | (v & 7u)
}

[export]
def main {
    var s : S
    let before = s.low++
    let after = --s.low
    print("{before} {after}\n")
}
