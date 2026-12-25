//! A type expression has no value, so a function bound from C++ can
//! not take one (30264). A script function that does not read the
//! argument still can.
options gen2
expect 30264:3
require math

[unused_argument(x)]
def size_of_type(x : auto(TT)) : int {
    return typeinfo sizeof(x)
}

[export]
def main() {
    print("{length(type<array<int>>)}\n")
    print("{int(type<float>)}\n")
    print("{sin(type<float>)}\n")
    print("{size_of_type(type<double>)}\n")
}
