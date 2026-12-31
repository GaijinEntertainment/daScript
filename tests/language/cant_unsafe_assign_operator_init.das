//! an initialization through an [unsafe_operation] operator = outside
//! unsafe does not compile, the same as an assignment through it
// an operator = marked [unsafe_operation] needs an unsafe block at an
// initialization the same way it does at an assignment
options gen2
expect 31013:2

struct Slot {
    v : int
}

[unsafe_operation]
def operator =(var dst : Slot&; src : Slot) {
    dst.v = src.v + 1
}

struct Slots {
    v : int
    items : array<int>
}

[unsafe_operation]
def operator =(var dst : Slots&; src : Slots) {
    dst.v = src.v + 1
}

[export]
def main {
    var other : Slot
    other.v = 6
    let s : Slot = other
    print("{s.v}\n")
    let cannot_copy = Slots(v = 6)
    print("{cannot_copy.v}\n")
}
