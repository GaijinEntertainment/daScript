options gen2
options fast_math = true

// llvm_jit_hints.das dumps this for the x86-avx2 class and runs it on
// the host: each function is one loop over `math` calls.

require math

[hint(noinline)]
def fast_sum(a, b : array<float>) : float {
    var sum = 0.0
    for (x, y in a, b) {
        sum = mad(x, y, sum)
    }
    return sum
}

[never_fast_math, hint(noinline)]
def ordered_sum(a, b : array<float>) : float {
    var sum = 0.0
    for (x, y in a, b) {
        sum = mad(x, y, sum)
    }
    return sum
}

[never_fast_math, hint(noinline)]
def one_wide_sum(a, b : array<float>) : float {
    var sum = 0.0
    for [vectorize_width = 1] (x, y in a, b) {
        sum = mad(x, y, sum)
    }
    return sum
}

[never_fast_math, hint(noinline)]
def hinted_sum(a, b : array<float>) : float {
    var sum = 0.0
    for [vectorize] (x, y in a, b) {
        sum = mad(x, y, sum)
    }
    return sum
}

[never_fast_math, hint(noinline)]
def wide_sum(a, b : array<float>) : float {
    var sum = 0.0
    for [vectorize_width = 8] (x, y in a, b) {
        sum = mad(x, y, sum)
    }
    return sum
}

[never_fast_math, hint(noinline)]
def nested_sum(a, b : array<float>) : float {
    var sum = 0.0
    for [vectorize] (x, y in a, b) {
        for [unroll_full] (k in range(2)) {
            sum = mad(x + float(k), y, sum)
        }
    }
    return sum
}

[never_fast_math, hint(noinline)]
def nested_while_sum(a, b : array<float>) : float {
    var sum = 0.0
    for [vectorize] (x, y in a, b) {
        var k = 0
        while [unroll_full] (k < 2) {
            sum = mad(x + float(k), y, sum)
            k++
        }
    }
    return sum
}

[never_fast_math, hint(noinline)]
def hinted_while_sum(a, b : array<float>) : float {
    let n = min(length(a), length(b))
    var sum = 0.0
    var i = 0
    while [vectorize] (i < n) {
        sum = mad(a[i], b[i], sum)
        i++
    }
    return sum
}

[never_fast_math, hint(noinline)]
def hinted_bound(a, b, c : float) : int {
    var rounds = 0
    for [vectorize] (_i in range(int(mad(a, b, c)))) {
        rounds++
    }
    return rounds
}

[never_fast_math, hint(noinline)]
def hinted_condition(a, b, c : float) : int {
    var rounds = 0
    while [vectorize] (float(rounds) < mad(a, b, c)) {
        rounds++
    }
    return rounds
}

[hint(noinline)]
def dot_sum(a, b : array<float4>) : float {
    var sum = 0.0
    for (x, y in a, b) {
        sum += dot(x, y)
    }
    return sum
}

[never_fast_math, hint(noinline)]
def sines(a : array<float>; var to : array<float>) {
    for (x, r in a, to) {
        r = sin(x)
    }
}

[never_fast_math, hint(noinline)]
def tangents(a : array<float>; var to : array<float>) {
    for (x, r in a, to) {
        r = tan(x)
    }
}

[never_fast_math, hint(noinline)]
def reciprocals(a : array<float>; var to : array<float>) {
    for (x, r in a, to) {
        r = rcp_est(x)
    }
}

[never_fast_math, hint(noinline)]
def reciprocal_roots(a : array<float>; var to : array<float>) {
    for [vectorize_width = 8] (x, r in a, to) {
        r = rsqrt_est(x)
    }
}

def all_near(values, expected : array<float>) : bool {
    for (v, e in values, expected) {
        return false if (is_nan(v) || abs(v - e) > abs(e) * 1e-5 + 1e-6)
    }
    return true
}

//! small whole numbers, whose sums are exact in any order
[export]
def main {
    let n = 64 + length(get_command_line_arguments())
    let a <- [for (i in range(n)); float(i % 7 + 1)]
    let v <- [for (x in a); float4(x, 1.0, 2.0, 3.0)]
    var squares = 0
    var nested = 0
    for (x in a) {
        squares += int(x) * int(x)
        nested += int(x) * int(x) + (int(x) + 1) * int(x)
    }
    let sums = [fast_sum(a, a), ordered_sum(a, a), hinted_sum(a, a), wide_sum(a, a),
        hinted_while_sum(a, a), one_wide_sum(a, a), nested_sum(a, a), nested_while_sum(a, a),
        dot_sum(v, v)]
    let expected = [float(squares), float(squares), float(squares), float(squares),
        float(squares), float(squares), float(nested), float(nested), float(squares + 14 * n)]
    print("NAN {all_near([unsafe(reinterpret<float>(0x7fc00000u))], [1.0])}\n")
    print("ROUNDS {hinted_bound(a[4], a[5], a[6])} {hinted_condition(a[4], a[5], a[6])}\n")
    print("SUMS {all_near(sums, expected)}: {sums}, expected {expected}\n")
    var r : array<float>
    r |> resize(n)
    sines(a, r)
    let near_sines = all_near(r, [for (x in a); float(sin(double(x)))])
    tangents(a, r)
    let near_tangents = all_near(r, [for (x in a); float(tan(double(x)))])
    reciprocals(a, r)
    let near_reciprocals = all_near(r, [for (x in a); 1.0 / x])
    reciprocal_roots(a, r)
    let near_roots = all_near(r, [for (x in a); 1.0 / sqrt(x)])
    print("NEAR {near_sines} {near_tangents} {near_reciprocals} {near_roots}\n")
}
