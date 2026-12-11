options gen2

// A one-line helper is part of the caller's condition. Every integer
// width, including int, is a bitvector: arithmetic wraps, and bitwise
// operators are translated. A wrap guard stays reachable.

def neg(x : int) : int => -x

def bad_neg(a : int) {
    if (a > 0 && a < 100) {
        if (neg(a) > 0) {                                   // smt_expect SMT001
            return
        }
    }
}

def bad_uint(a : uint) {
    if (a == 3000000000u) {
        if (a + 1u == 0u) {                                 // smt_expect SMT001
            return
        }
    }
}

def good_narrow_wrap(a : uint) : uint {
    let b = a + 1u
    if (b < a) {
        return 0u
    }
    return b
}

def bad_bitwise(a : uint) {
    if ((a & 1u) == 0u) {
        if ((a & 1u) == 1u) {                               // smt_expect SMT001
            return
        }
    }
}

def bad_int_wrap(a : int) {
    if (a == 2147483647) {
        if (a + 1 > a) {                                    // smt_expect SMT001
            return
        }
    }
}

def overflow_guard(a : int) : int {
    let b = a + 1
    if (b < a) {
        return 0
    }
    return b
}
