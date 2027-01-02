//! a copy of a temporary pointer stays temporary: `:=` with no type
//! and an array comprehension copy the address, not the value there;
//! a move written in a comprehension over a temporary is refused,
//! and so are both as a member of a tuple element
options gen2
expect 30343:3, 30341:2, 31025:4, 30915:1, 30941:1

require daslib/safe_addr

def by_untyped_clone() : int? {
    var local = 5
    var copy := safe_addr(local)
    return copy
}

def by_comprehension() : array<int?> {
    var local = 5
    return <- [for (_ in range(1)); safe_addr(local)]
}

typedef distinct Handle = int?

def by_distinct_pointer(handle : Handle#) : Handle {
    let copy := handle
    return copy
}

def by_written_move(var rows : array<array<int>>#) : int {
    let moved <- [for (row in rows); <- row]
    return length(moved)
}

def by_pointer_member() : int {
    var local = 5
    let pairs <- [for (i in range(1)); (safe_addr(local), i)]
    return length(pairs)
}

def by_moved_member(var rows : array<array<int>>#) : int {
    let moved <- [for (row in rows); (cells <- row, count = 1)]
    return length(moved)
}

[export]
def main {
    print("{by_untyped_clone() != null} {length(by_comprehension())}\n")
    let handle = by_distinct_pointer(unsafe(reinterpret<Handle#>(Handle(null))))
    print("{handle == Handle(null)}\n")
    var rows <- [[1], [2, 3]]
    print("{by_written_move(unsafe(reinterpret<array<array<int>>#>(rows)))}\n")
    print("{by_pointer_member()}\n")
    print("{by_moved_member(unsafe(reinterpret<array<array<int>>#>(rows)))}\n")
}
