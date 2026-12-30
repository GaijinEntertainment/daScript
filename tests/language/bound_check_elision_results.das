options gen2
options bound_check_elision
require dastest/testing_boost public

[export] def elided_array_sum : int {
    var a : array<int>
    a |> resize(16)
    for (i in range(length(a))) {
        a[i] = i * 3
    }
    var s = 0
    for (i in range(length(a))) {   // nolint:PERF018
        s += a[i]
    }
    return s
}

[export] def elided_fixed_sum : int {
    var a : int[8]
    for (i in range(8)) {
        a[i] = i + 1
    }
    var s = 0
    for (i in urange(8u)) {
        s += a[i]
    }
    return s
}

[export] def elided_vector_sum : float {
    var v = float4(1.0, 2.0, 3.0, 4.0)
    for (i in range(4)) {
        v[i] *= 2.0
    }
    let w = int3(5, 6, 7)
    var s = 0.0
    for (i in range(4)) {
        s += v[i]
    }
    for (i in range(3)) {
        s += float(w[i])
    }
    return s
}

def array_at(a : array<int>; i : int) : int => a[i]

def fixed_at(a : int[4]; i : int) : int => a[i]

def vector_at(v : float4; i : int) : float => v[i]

def panics(blk : block<() : void>) : bool {
    var caught = false
    try {
        invoke(blk)
    } recover {
        caught = true
    }
    return caught
}

[test(description = "an index proven in range reads and writes the right elements")]
def test_elided_index_results(t : T?) {
    t |> equal(elided_array_sum(), 360)
    t |> equal(elided_fixed_sum(), 36)
    t |> equal(elided_vector_sum(), 38.0)
}

[test(description = "an array index not proven in range still panics out of range")]
def test_unproven_array_index_checked(t : T?) {
    var a : array<int>
    a |> resize(4)
    t |> equal(array_at(a, 3), 0)
    let caught1 = panics() {
        let _r = array_at(a, 4)
    }
    t |> success(caught1)
    let caught2 = panics() {
        let _r = array_at(a, -1)
    }
    t |> success(caught2)
}

[test(description = "a fixed array or vector index not proven in range still panics")]
def test_unproven_dim_and_vector_index_checked(t : T?) {
    let f : int[4]
    let v = float4(1.0)
    let caught3 = panics() {
        let _r = fixed_at(f, 4)
    }
    t |> success(caught3)
    let caught4 = panics() {
        let _r = vector_at(v, 4)
    }
    t |> success(caught4)
}

[export] def elided_small_int_sum : int {
    var bytes : array<uint8>
    bytes |> resize(16)
    for (i in range(length(bytes))) {
        bytes[i] = uint8(i * 3)
    }
    var chars : int8[8]
    for (i in range(8)) {
        chars[i] = int8(i - 4)
    }
    var s = 0
    for (i in range(length(bytes))) {   // nolint:PERF018
        s += int(bytes[i])
    }
    for (i in urange(8u)) {
        s += int(chars[i])
    }
    return s
}

[test(description = "a small int element read through an index proven in range has the right value and sign")]
def test_elided_small_int_reads(t : T?) {
    t |> equal(elided_small_int_sum(), 356)
}

[never_inline]
def operator <(_a : uint; _b : int64) : bool => true

[never_inline]
def under_own_comparison(a : int[4]; i : uint) : int {
    if (i < 4l) return a[i]
    return -1
}

[test(description = "a program's own < before an index does not prove it: the index past the end still panics")]
def test_own_comparison_does_not_prove_an_index(t : T?) {
    let a = fixed_array(1, 2, 3, 4)
    t |> equal(under_own_comparison(a, 3u), 4)
    t |> success(panics() $ { let _x = under_own_comparison(a, 7u); }, "index past the end")
}

var private g_index = 1u

[never_inline]
def private move_index {
    g_index = 9u
}

def private read_after_the_move : int {
    let a : int[5]
    if (g_index >= 5u) return -1
    move_index()
    return a[g_index]
}

[never_inline]
def private read_behind_a_cast(u : uint) : int {
    let a : int[5]
    if (int(u) < 5) return a[u]
    return -1
}

[never_inline]
def private read_below_the_largest(i : int64) : int {
    let a : int[5]
    if (i >= 0l) {
        if (i <= 9223372036854775807l) return a[i]
    }
    return -1
}

[never_inline]
def private read_above_the_largest(i : int64) : int {
    let a : int[5]
    if (i >= 0l) {
        if (9223372036854775807l >= i) return a[i]
    }
    return -1
}

[test(description = "an index a call moved out of range, or behind a guard a huge value passes - on int(u), or against the largest int64 - still panics")]
def test_changed_or_cast_index_checked(t : T?) {
    t |> success(panics() $ { let _x = read_after_the_move(); }, "a call moved the index")
    t |> success(panics() $ { let _x = read_behind_a_cast(0xffffffffu); }, "int(u) is -1")
    t |> success(panics() $ { let _x = read_below_the_largest(1l << 40l); }, "i <= INT64_MAX")
    t |> success(panics() $ { let _x = read_above_the_largest(1l << 40l); }, "INT64_MAX >= i")
}
