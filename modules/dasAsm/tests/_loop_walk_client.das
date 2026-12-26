options gen2
options indenting = 4
options disable_auto_inline = true
options _optimize_loops = true
options no_global_variables = false

require _loop_walk_module

// The client of the loop-walk test: one function a shape, its name
// ending in how many pointers the rewrite makes walk in it. The
// program prints what each answers

struct Cell {
    a : float
    b : int
    c : int64
}

var g_off = 1l

[never_inline, sideeffects]
def bump_global() : int {
    g_off ++
    return 1
}

[never_inline, sideeffects]
def three_more(n : int64) : int64 => n + 3l

let g_fixed = three_more(0l)

//! a function of this file named as the builtin one
def range64(c : Cell) : range64 => range64(c.c, 9l)

[never_inline]
def twice(b : block<() : int>) : int => invoke(b) + invoke(b)

[sideeffects, unsafe_deref]
def two_arrays_2(var o : int?; p : int const?; n : int64) {
    for (i in range64(n)) {
        unsafe {
            o[i] = p[i] * 3
        }
    }
}

[sideeffects, unsafe_deref]
def nested_2(a, b : int const?; n, m : int64) : int {
    var acc = 0
    for (i in range64(m)) {
        for (j in range64(m)) {
            for (k in range64(n)) {
                unsafe {
                    acc = acc * 3 + a[i * n + k] * b[k * m + j]
                }
            }
        }
    }
    return acc
}

[sideeffects, unsafe_deref]
def through_let_1(p : int8 const?; n : int64) : int {
    var acc = 0
    for (b in range64(n / 8l)) {
        let base = b * 8l
        for (k in range64(8l)) {
            let at = base + 7l - k
            acc = acc * 5 + int(unsafe(p[at]))
        }
    }
    return acc
}

[sideeffects, unsafe_deref]
def constant_apart_1(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(1l, n / 2l)) {
        unsafe {
            acc = acc * 3 + p[2l * i] - p[2l * i + 1l] + p[2l * i - 2l]
        }
    }
    return acc
}

[sideeffects]
def pointer_sum_1(p : int const?; n, stride : int64) : int {
    var acc = 0
    for (r in range64(3l)) {
        for (j in range64(n)) {
            unsafe {
                acc = acc * 3 + *(p + r * stride + j)
            }
        }
    }
    return acc
}

[sideeffects, unsafe_deref]
def int_index_1(p : int const?; n, from : int) : int {
    var acc = 0
    for (i in range(from, n)) {
        acc = acc * 3 + unsafe(p[i - from])
    }
    return acc
}

[sideeffects, unsafe_deref]
def struct_fields_1(var p : Cell?; n : int64) : int64 {
    var acc = 0l
    for (i in range64(n)) {
        unsafe {
            p[i].b += int(p[i].a)
            acc += p[i].c * int64(p[i].b)
        }
    }
    return acc
}

[sideeffects, unsafe_deref]
def leaves_early_1(p : int const?; n : int64) : int64 {
    for (i in range64(n)) {
        if (unsafe(p[i]) > 40) {
            return i
        }
        break if (unsafe(p[i]) == 33)
    }
    return -1l
}

[sideeffects, unsafe_deref]
def two_sources_2(p, q : int const?; n : int64) : int {
    var acc = 0
    for (i, j in range64(n), range64(5l, n + 5l)) {
        unsafe {
            acc = acc * 3 + p[i] - q[j]
        }
    }
    return acc
}

[sideeffects, unsafe_deref]
def variable_step_1(p : int const?; n, step : int64) : int {
    var acc = 0
    var from = 1l
    from += step
    for (i in range64(n)) {
        acc = acc * 3 + unsafe(p[i * step * 2l + from])
    }
    return acc
}

[sideeffects, unsafe_deref]
def steps_back_1(p : Cell const?; n, step : int) : int {
    var acc = 0
    for (i in range(n)) {
        acc = acc * 3 + unsafe(p[(n - i) * step]).b
    }
    return acc
}

[sideeffects, unsafe_deref]
def factors_in_any_order_1(p : int const?; a, b : int64) : int {
    var acc = 0
    for (i in range64(a)) {
        acc = acc * 3 + unsafe(p[a * b + i]) - unsafe(p[b * a + i + 1l])
    }
    return acc
}

[sideeffects, unsafe_deref]
def other_factors_2(p : int const?; a, b : int64) : int {
    var acc = 0
    for (i in range64(a)) {
        acc = acc * 3 + unsafe(p[a * b + i]) - unsafe(p[a * a + i])
    }
    return acc
}

[sideeffects, unsafe_deref]
def far_apart_2(p : int const?; n, step : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        unsafe {
            acc = acc * 3 + p[i * step] - p[i * step + step] + p[i * step + 2l]
        }
    }
    return acc
}

[sideeffects, unsafe_deref]
def step_moves_0(p : int const?; n : int64) : int {
    var acc = 0
    var step = 1l
    for (i in range64(n)) {
        acc = acc * 3 + unsafe(p[i * step])
        step = 3l - step
    }
    return acc
}

[sideeffects, unsafe_deref]
def under_an_if_0(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        if ((i & 3l) == 1l) {
            acc = acc * 3 + unsafe(p[i])
        } else {
            acc ^= unsafe(p[i + 1l])
        }
    }
    return acc
}

[sideeffects, unsafe_deref]
def under_a_choice_0(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        acc = acc * 3 + ((i & 3l) == 1l ? unsafe(p[i]) : unsafe(p[i + 1l]))
    }
    return acc
}

[sideeffects, unsafe_deref]
def under_a_default_0(p : int const?; n : int64; other : int?) : int {
    var acc = 0
    for (i in range64(n)) {
        acc = acc * 3 + (other ?? unsafe(p[i]))
    }
    return acc
}

[sideeffects, unsafe_deref]
def under_an_and_assign_0(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        var odd = (i & 1l) == 1l
        odd &&= unsafe(p[i]) > 7
        acc = acc * 3 + (odd ? 1 : 2)
    }
    return acc
}

[sideeffects, unsafe_deref]
def under_an_or_assign_0(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        var odd = (i & 1l) == 1l
        odd ||= unsafe(p[i]) > 7
        acc = acc * 3 + (odd ? 1 : 2)
    }
    return acc
}

[sideeffects, unsafe_deref]
def under_an_and_0(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        let odd = (i & 1l) == 1l && unsafe(p[i]) > 7
        acc = acc * 3 + (odd ? 1 : 2)
    }
    return acc
}

[sideeffects, unsafe_deref]
def condition_joins_1(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        if ((i & 3l) == 1l) {
            acc = acc * 3 + unsafe(p[i + 2l])
        }
        acc += unsafe(p[i])
    }
    return acc
}

[sideeffects, unsafe_deref]
def index_of_index_1(p, at : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        unsafe {
            acc = acc * 3 + p[at[i] & 15]
        }
    }
    return acc
}

[sideeffects]
def null_check_stays_0(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        acc = acc * 3 + unsafe(p[i])
    }
    return acc
}

[sideeffects, unsafe_deref]
def unsigned_index_0(p : int const?; n : uint) : int {
    var acc = 0
    for (i in urange(n)) {
        acc = acc * 3 + unsafe(p[i])
    }
    return acc
}

[sideeffects, unsafe_deref]
def skips_a_pass_0(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        continue if ((i & 1l) == 0l)
        acc = acc * 3 + unsafe(p[i])
    }
    return acc
}

[sideeffects, unsafe_deref]
def squared_0(p : int const?) : int {
    var acc = 0
    for (i in range64(7l)) {
        acc = acc * 3 + unsafe(p[i * i])
    }
    return acc
}

[sideeffects, unsafe_deref]
def pointer_moves_0(p : int const?; n : int64) : int {
    var acc = 0
    var q = p
    for (i in range64(n)) {
        unsafe {
            acc = acc * 3 + q[i]
            q += 1
        }
    }
    return acc
}

[sideeffects, unsafe_deref]
def offset_moves_0(p : int const?; n : int64) : int {
    var acc = 0
    var off = 0l
    for (i in range64(n)) {
        acc = acc * 3 + unsafe(p[i + off])
        off += i & 1l
    }
    return acc
}

[sideeffects, unsafe_deref]
def offset_moves_in_a_block_0(p : int const?; n : int64) : int {
    var acc = 0
    var off = 0l
    let bump <- $ {
        off ++
    }
    for (i in range64(n)) {
        acc = acc * 3 + unsafe(p[i + off])
        invoke(bump)
    }
    return acc
}

[never_inline]
def moved_on(var off : int64&; n : int64) : int64 {
    off += 3l
    return n
}

[sideeffects, unsafe_deref]
def offset_moves_in_the_source_0(p : int const?; n : int64) : int {
    var acc = 0
    var off = 1l
    for (i in range64(moved_on(off, n))) {
        acc = acc * 3 + unsafe(p[i + off])
    }
    return acc
}

[sideeffects, unsafe_deref]
def local_moves_0(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        var at = i
        at += i & 3l
        acc = acc * 3 + unsafe(p[at])
    }
    return acc
}

[sideeffects, unsafe_deref]
def outer_loop_0(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        var left = 2
        while (left > 0) {
            left --
            acc = acc * 3 + unsafe(p[i])
        }
    }
    return acc
}

[sideeffects, unsafe_deref]
def moved_by_hand_0(p : int const?; by : int) : int {
    var q = p
    var acc = 0
    unsafe {
        q += 2
        acc = acc * 5 + *q
        q += 3l
        acc = acc * 5 + q[1] - q[-2]
        q -= 1u
        acc = acc * 5 + *q
        q -= 2l
        acc = acc * 5 + *q
        q += -1
        acc = acc * 5 + *q
        q += by
        acc = acc * 5 + *q
        q ++
        acc = acc * 5 + q[int64(by)]
    }
    return acc
}

[sideeffects, unsafe_deref]
def many_terms_0(p : int const?; n, a, b, c, d, e, f, g, h : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        acc = acc * 3 + unsafe(p[i + a + b + c + d + e + f + g + h + a * b + a * c + a * d
                                 + a * e + a * f + a * g + a * h + b * c + b * d + b * e])
    }
    return acc
}

//! the 16 terms of an index leave no room for a 17th while the other
//! index is subtracted from it
[sideeffects, unsafe_deref]
def many_terms_apart_2(p : int const?; n, a, b, c, d, y : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        acc = acc * 3 + unsafe(p[y + i + a + b + c + d + a * a + a * b + a * c + a * d
                                 + b * b + b * c + b * d + c * c + c * d + d * d])
        acc = acc * 3 + unsafe(p[i + 1l + a + b + c + d + a * a + a * b + a * c + a * d
                                 + b * b + b * c + b * d + c * c + c * d + d * d])
    }
    return acc
}

[sideeffects, unsafe_deref]
def source_steps_the_offset_0(p : int const?) : int {
    var acc = 0
    var off = 30
    for (i in range(off++)) {
        acc = acc * 3 + unsafe(p[i + off])
    }
    return acc
}

[sideeffects, unsafe_deref]
def source_steps_the_step_0(p : int const?) : int {
    var acc = 0
    var step = 10l
    for (i in range64(0l, ++step)) {
        acc = acc * 3 + unsafe(p[i * step])
    }
    return acc
}

[sideeffects, unsafe_deref]
def second_source_steps_the_offset_0(p : int const?; n : int64) : int {
    var acc = 0
    var off = 3l
    for (i, j in range64(n), range64(off++, 100l)) {
        acc = acc * 3 + unsafe(p[i + off]) + int(j)
    }
    return acc
}

[sideeffects, unsafe_deref]
def source_calls_1(p : int const?; n, off : int64) : int {
    var acc = 0
    for (i in range64(three_more(n))) {
        acc = acc * 3 + unsafe(p[i + off])
    }
    return acc
}

//! each `let` reads the one before it three times
[sideeffects, unsafe_deref]
def deep_lets_1(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        let v1 = i + i - i
        let v2 = v1 + v1 - v1
        let v3 = v2 + v2 - v2
        let v4 = v3 + v3 - v3
        let v5 = v4 + v4 - v4
        let v6 = v5 + v5 - v5
        let v7 = v6 + v6 - v6
        let v8 = v7 + v7 - v7
        let v9 = v8 + v8 - v8
        let v10 = v9 + v9 - v9
        let v11 = v10 + v10 - v10
        let v12 = v11 + v11 - v11
        let v13 = v12 + v12 - v12
        let v14 = v13 + v13 - v13
        let v15 = v14 + v14 - v14
        let v16 = v15 + v15 - v15
        let v17 = v16 + v16 - v16
        let v18 = v17 + v17 - v17
        let v19 = v18 + v18 - v18
        let v20 = v19 + v19 - v19
        let v21 = v20 + v20 - v20
        let v22 = v21 + v21 - v21
        let v23 = v22 + v22 - v22
        let v24 = v23 + v23 - v23
        let v25 = v24 + v24 - v24
        let v26 = v25 + v25 - v25
        let v27 = v26 + v26 - v26
        let v28 = v27 + v27 - v27
        let v29 = v28 + v28 - v28
        let v30 = v29 + v29 - v29
        acc = acc * 3 + unsafe(p[v30])
    }
    return acc
}

[sideeffects, unsafe_deref]
def eight_factors_1(p : int const?; n, c : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        let c2 = c * c
        let c4 = c2 * c2
        acc = acc * 3 + unsafe(p[i + c4 * c4])
    }
    return acc
}

[sideeffects, unsafe_deref]
def nine_factors_0(p : int const?; n, c : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        let c2 = c * c
        let c4 = c2 * c2
        acc = acc * 3 + unsafe(p[i + c4 * c4 * c])
    }
    return acc
}

//! `at` moves by one `int` a pass, the sum over it in steps of two
[sideeffects, unsafe_deref]
def stride_of_its_own_1(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        let at = unsafe(p + i)
        acc = acc * 3 + *unsafe(reinterpret<int const?>(unsafe(i_das_ptr_add(at, i, 8))))
    }
    return acc
}

[sideeffects, unsafe_deref]
def range_of_a_range_0(p : int const?; r : range) : int {
    var acc = 0
    for (i in range(r)) {
        acc = acc * 3 + unsafe(p[i])
    }
    return acc
}

[sideeffects, unsafe_deref]
def range64_of_a_range64_0(p : int const?; r : range64) : int {
    var acc = 0
    for (i in range64(r)) {
        acc = acc * 3 + unsafe(p[i])
    }
    return acc
}

[sideeffects, unsafe_deref]
def product_moves_0(p : int const?; n : int64) : int {
    var acc = 0
    var step = 1l
    for (i in range64(n)) {
        acc = acc * 3 + unsafe(p[i + i * step])
        step = 3l - step
    }
    return acc
}

[sideeffects, unsafe_deref]
def own_range_0(p : int const?; c : Cell) : int {
    var acc = 0
    for (i in range64(c)) {
        acc = acc * 3 + unsafe(p[i])
    }
    return acc
}

[sideeffects, unsafe_deref]
def under_an_or_0(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        let odd = (i & 1l) == 1l || unsafe(p[i]) > 7
        acc = acc * 3 + (odd ? 1 : 2)
    }
    return acc
}

[sideeffects, unsafe_deref]
def in_a_block_0(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        acc = acc * 3 + twice() {
            return unsafe(p[i])
        }
    }
    return acc
}

[sideeffects, unsafe_deref]
def goto_0(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        if ((i & 1l) == 0l) {
            goto label 0
        }
        acc = acc * 3 + unsafe(p[i])
        label 0:
        acc ++
    }
    return acc
}

[sideeffects, unsafe_deref]
def try_0(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        try {
            acc = acc * 3 + unsafe(p[i])
        } recover {
            acc = 1
        }
    }
    return acc
}

[sideeffects, unsafe_deref]
def array_index_0(a : array<int>; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        acc = acc * 3 + a[i]
    }
    return acc
}

[sideeffects, unsafe_deref]
def fixed_index_0(a : int[256]; n : int) : int {
    var acc = 0
    for (i in range(n)) {
        acc = acc * 3 + a[i]
    }
    return acc
}

[sideeffects, unsafe_deref]
def by_reference_0(p : int const?; a : int64&; var b : int64&; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        acc = acc * 3 + unsafe(p[i + a])
        b ++
    }
    return acc
}

[sideeffects, unsafe_deref]
def block_argument_0(p : int const?; n : int64) : int {
    var acc = 0
    let f <- $(q : int const?) {
        for (i in range64(n)) {
            acc = acc * 3 + unsafe(q[i])
        }
    }
    invoke(f, p)
    return acc
}

[sideeffects, unsafe_deref]
def loop_in_a_block_1(p : int const?; n : int64) : int {
    var acc = 0
    let f <- $ {
        for (i in range64(n)) {
            acc = acc * 3 + unsafe(p[i])
        }
    }
    invoke(f)
    return acc
}

[sideeffects, unsafe_deref]
def global_fixed_1(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        acc = acc * 3 + unsafe(p[i + g_fixed])
    }
    return acc
}

[sideeffects, unsafe_deref]
def global_moves_0(p : int const?; n : int64) : int {
    var acc = 0
    g_off = 1l
    for (i in range64(n)) {
        acc = acc * 3 + unsafe(p[i + g_off])
        acc += bump_global()
    }
    return acc
}

[sideeffects, unsafe_deref]
def constant_range_1(p : int const?) : int {
    var acc = 0
    for (i in range(2, 9)) {
        acc = acc * 3 + unsafe(p[i])
    }
    return acc
}

[sideeffects, unsafe_deref]
def constant_range64_1(p : int const?) : int {
    var acc = 0
    for (i in range64(2l, 9l)) {
        acc = acc * 3 + unsafe(p[i])
    }
    return acc
}

[sideeffects, unsafe_deref]
def over_an_array_0(p : int const?; at : array<int>) : int {
    var acc = 0
    for (i in at) {
        acc = acc * 3 + unsafe(p[i])
    }
    return acc
}

[sideeffects, unsafe_deref]
def step_of_two_terms_1(p : int const?; n, step : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        acc = acc * 3 + unsafe(p[i * 2l + i * step])
    }
    return acc
}

[sideeffects, unsafe_deref]
def far_step_1(p : int const?; n : int64) : int64 {
    var acc = 0l
    for (i in range64(n)) {
        acc = acc * 3l + int64(intptr(unsafe(p + i * 1073741824l)) - intptr(p))
    }
    return acc
}

[sideeffects, unsafe_deref]
def far_step_back_1(p : int const?; n : int64) : int64 {
    var acc = 0l
    for (i in range64(n)) {
        acc = acc * 3l + int64(intptr(unsafe(p + (n - i * 1073741824l))) - intptr(p))
    }
    return acc
}

[sideeffects, unsafe_deref]
def int_constant_1(p : int const?; n : int) : int {
    var acc = 0
    for (i in range(n)) {
        acc = acc * 3 + unsafe(p[i + 2])
    }
    return acc
}

[sideeffects, unsafe_deref]
def widened_1(p : int const?; n : int) : int {
    var acc = 0
    for (i in range(n)) {
        acc = acc * 3 + unsafe(p[int64(i) * 2l + 1l])
    }
    return acc
}

[sideeffects, unsafe_deref]
def unsigned_offset_0(p : int const?; n : int64; off : uint) : int {
    var acc = 0
    for (i in range64(n)) {
        acc = acc * 3 + unsafe(p[i + int64(off)])
    }
    return acc
}

[sideeffects, unsafe_deref]
def pointer_let_1(p : int const?; n, stride : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        let q = unsafe(p + stride)
        acc = acc * 3 + unsafe(q[i])
    }
    return acc
}

[sideeffects, unsafe_deref]
def pointer_of_the_pass_0(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        var q = unsafe(p + (i & 3l)) // nolint:LINT003 - no `let`: it can change
        acc = acc * 3 + unsafe(q[i])
    }
    return acc
}

[sideeffects, unsafe_deref]
def taken_away_1(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        unsafe {
            acc = acc * 3 + (p - 2l)[i]
        }
    }
    return acc
}

[sideeffects, unsafe_deref]
def stands_still_0(p : int const?; n, at : int64) : int {
    var acc = 0
    for (_ in range64(n)) {
        acc = acc * 3 + unsafe(p[at])
    }
    return acc
}

[sideeffects, no_jit, unsafe_deref]
def not_compiled_0(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        acc = acc * 3 + unsafe(p[i])
    }
    return acc
}

[sideeffects, unsafe_deref]
def two_speeds_2(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        unsafe {
            acc = acc * 3 + p[i] - p[2l * i]
        }
    }
    return acc
}

[sideeffects, unsafe_deref]
def apart_by_two_terms_2(p : int const?; n, k : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        unsafe {
            acc = acc * 3 + p[i] - p[i + 1l + k]
        }
    }
    return acc
}

[sideeffects, unsafe_deref]
def too_far_apart_2(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        unsafe {
            acc = acc * 3 + p[i] - p[i + 2000000l]
        }
    }
    return acc
}

[sideeffects, unsafe_deref]
def finally_0(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        acc = acc * 3 + unsafe(p[i])
    } finally {
        acc += 5
    }
    return acc
}

[sideeffects, unsafe_deref]
def nested_sum_1(p : int const?; n, k : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        unsafe {
            acc = acc * 3 + *(p + i + k)
        }
    }
    return acc
}

[sideeffects, unsafe_deref]
def sums_apart_1(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        unsafe {
            acc = acc * 3 + *(p + i) - *(p + i + 1l)
        }
    }
    return acc
}

[sideeffects, unsafe_deref]
def after_a_choice_1(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        acc += (i & 1l) == 0l ? 1 : 2
        acc = acc * 3 + unsafe(p[i])
    }
    return acc
}

[sideeffects, unsafe_deref]
def after_an_and_1(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        let odd = (i & 1l) == 1l && acc > 7
        acc = acc * 3 + unsafe(p[i]) + (odd ? 1 : 2)
    }
    return acc
}

[sideeffects, unsafe_deref]
def after_a_default_1(p : int const?; n : int64; other : int?) : int {
    var acc = 0
    for (i in range64(n)) {
        acc = acc * 3 + (other ?? 5)
        acc += unsafe(p[i])
    }
    return acc
}

[sideeffects, unsafe_deref]
def reference_let_0(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        let at & = unsafe(i)
        acc = acc * 3 + unsafe(p[at])
    }
    return acc
}

[sideeffects, unsafe_deref]
def moved_let_0(var p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        let q <- unsafe(p + 1l)
        acc = acc * 3 + unsafe(q[i])
    }
    return acc
}

def edges(p, q : int const?; ints : array<int>; fixed : int[256]) {
    print("WALK many_terms_0 {many_terms_0(p, 20l, 1l, 2l, 3l, 1l, 2l, 3l, 1l, 2l)}\n")
    print("WALK many_terms_apart_2 {many_terms_apart_2(p, 20l, 1l, 0l, 0l, 0l, 7l)}\n")
    print("WALK range_of_a_range_0 {range_of_a_range_0(p, range(3, 20))}\n")
    print("WALK range64_of_a_range64_0 {range64_of_a_range64_0(p, range64(3l, 20l))}\n")
    print("WALK source_steps_the_offset_0 {source_steps_the_offset_0(p)}\n")
    print("WALK source_steps_the_step_0 {source_steps_the_step_0(p)}\n")
    print("WALK second_source_steps_the_offset_0 {second_source_steps_the_offset_0(p, 40l)}\n")
    print("WALK source_calls_1 {source_calls_1(p, 40l, 5l)}\n")
    print("WALK deep_lets_1 {deep_lets_1(p, 40l)}\n")
    print("WALK eight_factors_1 {eight_factors_1(p, 40l, -1l)}\n")
    print("WALK nine_factors_0 {nine_factors_0(q, 40l, -1l)}\n")
    print("WALK stride_of_its_own_1 {stride_of_its_own_1(p, 40l)}\n")
    print("WALK product_moves_0 {product_moves_0(p, 20l)}\n")
    print("WALK own_range_0 {own_range_0(p, Cell(c = 4l))}\n")
    print("WALK under_an_or_0 {under_an_or_0(p, 40l)}\n")
    print("WALK in_a_block_0 {in_a_block_0(p, 40l)}\n")
    print("WALK goto_0 {goto_0(p, 40l)}\n")
    print("WALK try_0 {try_0(p, 40l)}\n")
    print("WALK array_index_0 {array_index_0(ints, 40l)}\n")
    print("WALK fixed_index_0 {fixed_index_0(fixed, 40)}\n")
    var moving = 1l
    print("WALK by_reference_0 {by_reference_0(p, moving, moving, 40l)}\n")
    print("WALK block_argument_0 {block_argument_0(p, 40l)}\n")
    print("WALK loop_in_a_block_1 {loop_in_a_block_1(p, 40l)}\n")
    print("WALK global_fixed_1 {global_fixed_1(p, 40l)}\n")
    print("WALK global_moves_0 {global_moves_0(p, 40l)}\n")
    print("WALK constant_range_1 {constant_range_1(p)}\n")
    print("WALK constant_range64_1 {constant_range64_1(p)}\n")
    print("WALK over_an_array_0 {over_an_array_0(p, ints)}\n")
    print("WALK step_of_two_terms_1 {step_of_two_terms_1(p, 20l, 3l)}\n")
    print("WALK far_step_1 {far_step_1(p, 4l)}\n")
    print("WALK far_step_back_1 {far_step_back_1(p, 4l)}\n")
    print("WALK int_constant_1 {int_constant_1(p, 40)}\n")
    print("WALK widened_1 {widened_1(p, 40)}\n")
    print("WALK unsigned_offset_0 {unsigned_offset_0(p, 40l, 3u)}\n")
    print("WALK pointer_let_1 {pointer_let_1(p, 40l, 6l)}\n")
    print("WALK pointer_of_the_pass_0 {pointer_of_the_pass_0(p, 40l)}\n")
    print("WALK taken_away_1 {taken_away_1(q, 40l)}\n")
    print("WALK stands_still_0 {stands_still_0(p, 40l, 5l)}\n")
    print("WALK not_compiled_0 {not_compiled_0(p, 40l)}\n")
    print("WALK two_speeds_2 {two_speeds_2(p, 40l)}\n")
    print("WALK apart_by_two_terms_2 {apart_by_two_terms_2(p, 40l, 6l)}\n")
    print("WALK too_far_apart_2 {too_far_apart_2(p, 0l)}\n")
    print("WALK finally_0 {finally_0(p, 40l)}\n")
    print("WALK nested_sum_1 {nested_sum_1(p, 40l, 6l)}\n")
    print("WALK sums_apart_1 {sums_apart_1(p, 40l)}\n")
    print("WALK after_a_choice_1 {after_a_choice_1(p, 40l)}\n")
    print("WALK after_an_and_1 {after_an_and_1(p, 40l)}\n")
    print("WALK after_a_default_1 {after_a_default_1(p, 40l, null)}\n")
    print("WALK reference_let_0 {reference_let_0(p, 40l)}\n")
    var from = p
    print("WALK moved_let_0 {moved_let_0(from, 40l)}\n")
}

[export]
def main {
    let ints <- [for (i in range(256)); (i * 7 + 3) % 31]
    let bytes <- [for (i in range(256)); int8((i * 11) % 200 - 100)]
    var cells <- [for (i in range(256)); Cell(a = float(i % 9), b = i, c = int64(i * i))]
    var o : array<int>
    o |> resize(256)
    var fixed : int[256]
    for (f, v in fixed, ints) {
        f = v
    }
    unsafe {
        let p = addr(ints[0])
        let q = addr(ints[100])
        two_arrays_2(addr(o[0]), p, 100l)
        two_arrays_2(null, null, 0l)
        var sum = 0
        for (v in o) {
            sum = sum * 3 + v
        }
        print("WALK two_arrays_2 {sum}\n")
        print("WALK nested_2 {nested_2(p, q, 9l, 7l)}\n")
        print("WALK through_let_1 {through_let_1(addr(bytes[0]), 256l)}\n")
        print("WALK constant_apart_1 {constant_apart_1(p, 200l)}\n")
        print("WALK pointer_sum_1 {pointer_sum_1(p, 40l, 50l)}\n")
        print("WALK int_index_1 {int_index_1(p, 90, 30)} {int_index_1(null, 3, 30)}\n")
        print("WALK struct_fields_1 {struct_fields_1(addr(cells[0]), 200l)}\n")
        print("WALK leaves_early_1 {leaves_early_1(p, 200l)}\n")
        print("WALK two_sources_2 {two_sources_2(p, q, 100l)}\n")
        print("WALK without_the_option_0 {without_the_option_0(p, 100l)}\n")
        print("WALK variable_step_1 {variable_step_1(p, 20l, 3l)}\n")
        let first = addr(cells[0])
        print("WALK steps_back_1 {steps_back_1(first, 30, 7)} {steps_back_1(null, 0, 7)}\n")
        print("WALK factors_in_any_order_1 {factors_in_any_order_1(p, 9l, 7l)}\n")
        print("WALK other_factors_2 {other_factors_2(p, 9l, 7l)}\n")
        print("WALK far_apart_2 {far_apart_2(p, 40l, 5l)} {far_apart_2(q, 20l, -5l)}\n")
        print("WALK step_moves_0 {step_moves_0(p, 50l)}\n")
        print("WALK under_an_if_0 {under_an_if_0(p, 100l)}\n")
        print("WALK under_a_choice_0 {under_a_choice_0(p, 100l)}\n")
        print("WALK under_an_and_0 {under_an_and_0(p, 100l)}\n")
        print("WALK under_a_default_0 {under_a_default_0(p, 100l, null)}\n")
        print("WALK under_an_and_assign_0 {under_an_and_assign_0(p, 100l)}\n")
        print("WALK under_an_or_assign_0 {under_an_or_assign_0(p, 100l)}\n")
        print("WALK condition_joins_1 {condition_joins_1(p, 100l)}\n")
        print("WALK index_of_index_1 {index_of_index_1(p, q, 50l)}\n")
        print("WALK null_check_stays_0 {null_check_stays_0(p, 50l)}\n")
        print("WALK unsigned_index_0 {unsigned_index_0(p, 50u)}\n")
        print("WALK skips_a_pass_0 {skips_a_pass_0(p, 50l)}\n")
        print("WALK squared_0 {squared_0(p)}\n")
        print("WALK pointer_moves_0 {pointer_moves_0(p, 50l)}\n")
        print("WALK offset_moves_0 {offset_moves_0(p, 50l)}\n")
        print("WALK offset_moves_in_a_block_0 {offset_moves_in_a_block_0(p, 50l)}\n")
        print("WALK offset_moves_in_the_source_0 {offset_moves_in_the_source_0(p, 50l)}\n")
        print("WALK local_moves_0 {local_moves_0(p, 50l)}\n")
        print("WALK outer_loop_0 {outer_loop_0(p, 50l)}\n")
        print("WALK moved_by_hand_0 {moved_by_hand_0(p, 7)}\n")
        edges(p, q, ints, fixed)
    }
}
