options gen2
options indenting = 4

module _vector_values

//! values the tests of vectors work on, and what tells two results
//! apart

//! `h` with the bytes of `v` folded in, FNV-1a
def fold(h : uint64; v : auto(VT)) : uint64 {
    var c = v
    var res = h
    unsafe {
        let p = addr<uint8?>(c)
        for (i in range(typeinfo sizeof(c))) {
            res = (res ^ uint64(p[i])) * 1099511628211ul
        }
    }
    return res
}

//! the bytes of `v` from a seed; every third run of four bytes is the
//! same for every seed, so two patterns have equal lanes too
def private pattern(var v : auto(VT)&; seed : int) {
    unsafe {
        var p = addr<uint8?>(v)
        for (i in range(typeinfo sizeof(v))) {
            let s = (i / 4) % 3 == 0 ? 1 : seed
            p[i] = uint8(((i * 37 + s * 101) * (s + 3) + (i >> 2)) & 255)
        }
    }
}

def patterned(v : auto(VT); seed : int) : VT {
    var res = v
    pattern(res, seed)
    return res
}

def private float_value(seed, i : int) : float {
    let n = (i * 37 + seed * 101) * (seed + 3) + (i >> 2)
    return float(n % 4001 - 2000) / 8.0 if (seed < 3)
    // 0 to 4.2e9: past int, inside uint
    return float(n % 211) * 2.0e7 if (seed == 3)
    return float(n % 199 - 99) * 2.1e7 if (seed < 6)
    return float(n % 4001 - 2000) / 7.0
}

def private int_value(seed, i : int) : int {
    let n = (i * 37 + seed * 101) * (seed + 3) + (i >> 2)
    return seed < 2 ? n % 4001 - 2000 : n * 7919 * 7907
}

//! seeds of `lane_value`: 0 and 1 give small numbers of both signs, 2
//! and up integers no narrow lane holds, 3 floats no int holds, 5
//! NaNs of half floats, 6 and 7 floats whose sum is rounded another
//! way when they are added in another order
let SEEDS = 8

//! lane `i` of the values of `seed`, 0 to `SEEDS` - 1, in the type of
//! the last argument
def lane_value(seed, i : int; _what : float) : float => float_value(seed, i)
def lane_value(seed, i : int; _what : double) : double => double(float_value(seed, i)) + 0.25lf
def lane_value(seed, i : int; _what : float16) : float16 =>
    (seed == 5 && (i & 3) == 1
        ? unsafe(reinterpret<float16>(uint16(0x7e00 | ((i & 4) << 13))))
        : float16(float_value(seed, i)))
def lane_value(seed, i : int; _what : int) : int => int_value(seed, i)
def lane_value(seed, i : int; _what : uint) : uint => uint(int_value(seed, i))
def lane_value(seed, i : int; _what : int8) : int8 => int8(int_value(seed, i))
def lane_value(seed, i : int; _what : uint8) : uint8 => uint8(int_value(seed, i))
def lane_value(seed, i : int; _what : int16) : int16 => int16(int_value(seed, i))
def lane_value(seed, i : int; _what : uint16) : uint16 => uint16(int_value(seed, i))
def lane_value(seed, i : int; _what : int64) : int64 => int64(int_value(seed, i)) * 320255973501901l
def lane_value(seed, i : int; _what : uint64) : uint64 => uint64(lane_value(seed, i, 0l))

//! a number every integer lane holds
def small_value(seed, i : int; _what : float) : float => float((i * 37 + seed * 101) % 509) / 4.0
def small_value(seed, i : int; _what : double) : double => double(small_value(seed, i, 0.0))

//! a vector of the type of `what`, whose lanes are of the type of
//! `lane`: the values of `seed` from lane `first` on
def vector_value(seed, first : int; what : auto(VT); lane : auto(LT)) : VT {
    var res = what
    unsafe {
        var p = addr<LT -const?>(res)
        for (i in range(typeinfo sizeof(what) / typeinfo sizeof(lane))) {
            p[i] = lane_value(seed, first + i, lane)
        }
    }
    return res
}
