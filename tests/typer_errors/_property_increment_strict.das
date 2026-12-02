//! With strict_properties, ++ on a property must not compile, and
//! the error does not offer a compound assignment, which the option
//! refuses too.
options gen2
options strict_properties

expect 30905

struct Packed {
    bits : uint
}

def operator . low(p : Packed) : uint => p.bits & 0xffu

def operator . low :=(var p : Packed; value : uint) {
    p.bits = (p.bits & ~0xffu) | (value & 0xffu)
}

[export]
def main {
    var p = Packed(bits = 5u)
    p.low++
    print("{p.bits}\n")
}
