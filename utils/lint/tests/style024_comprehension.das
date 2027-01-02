//! STYLE024 and STYLE025 on an array comprehension: it needs no
//! unsafe by itself, only when its elements have an unsafe
//! operator =
options gen2
options no_unused_block_arguments = false
options no_unused_function_arguments = false

expect 31209:3

require daslib/style_lint

def bad_comprehension(values : array<int>) : int {
    unsafe {                                          // STYLE024 - a comprehension is safe
        let picked <- [for (value in values); value]
        return length(picked)
    }
}

def bad_two_comprehensions(values : array<int>) : int {
    unsafe {                                          // STYLE024
        let picked <- [for (value in values); value]
        let nested <- [for (i in range(2)); [for (value in values); value + i]]
        return length(picked) + length(nested)
    }
}

struct UnsafeSlot {
    id : int
}

[unsafe_operation]
def operator =(var dst : UnsafeSlot&; src : UnsafeSlot) {
    dst.id = src.id
}

def good_comprehensions_of_unsafe_slots(slots : array<UnsafeSlot>) : int {
    unsafe {
        let picked <- [for (slot in slots); slot]
        let again <- [for (i in range(2)); slots[i]]
        return length(picked) + length(again)
    }
}

def bad_comprehension_of_unsafe_slots(slots : array<UnsafeSlot>) : int {
    unsafe {                                          // STYLE025 - only the comprehension
        let picked <- [for (slot in slots); slot]
        return length(picked)
    }
}
