options gen2
options persistent_heap
options force_inscope_pod
options no_coverage

require dastest/testing_boost public

var g_no_fold = 0

struct Wide {
    cells : int[256]
}

[never_inline]
def wide_row(n : int) : array<Wide> {
    var row : array<Wide>
    row |> resize(n)
    for (i, w in count(), row) {
        w.cells[0] = i + 1
    }
    return <- row
}

[never_inline]
def total_of_row(n : int) : int {
    var sum = 0
    for (w in wide_row(n)) {
        sum += w.cells[0]
    }
    return sum
}

[test(description = "a loop over an array a function returns is collected after the loop and leaves the caller's locals as they were, when one element is larger than the array itself")]
def test_returned_loop_source_keeps_the_callers_locals(t : T?) {
    g_no_fold = 0
    var guards : int[64]
    for (g in guards) {
        g = 0x5a5a5a5a
    }
    let before = heap_bytes_allocated()
    let sum = total_of_row(3 + g_no_fold)
    t |> equal(heap_bytes_allocated(), before)
    t |> equal(sum, 6)
    var spoiled = 0
    for (g in guards) {
        spoiled += g == 0x5a5a5a5a ? 0 : 1
    }
    t |> equal(spoiled, 0)
}

[never_inline]
def twice(v : int) : int => v * 2

[never_inline]
def thrice(v : int) : int => v * 3

[test(description = "a local array of function pointers is collected when its scope ends, like any array that owns only its buffer")]
def test_function_pointer_array_is_collected(t : T?) {
    g_no_fold = 0
    var sum = 0
    let before = heap_bytes_allocated()
    for (_ in range(10)) {
        let steps <- [@@twice, @@thrice]
        for (step in steps) {
            sum += invoke(step, 1 + g_no_fold)
        }
    }
    t |> equal(heap_bytes_allocated(), before)
    t |> equal(sum, 50)
}

struct Sum {
    terms : array<int>
}

struct Account {
    sum : Sum
    owner : int
}

var g_sum : Sum

[never_inline]
def longer(sum : Sum; x : int) : Sum {
    var res := sum
    res.terms |> push(x)
    return <- res
}

[never_inline]
def longer_global(x : int) : Sum => longer(g_sum, x)

[never_inline]
def summed_by_name(n : int) : int {
    var sum : Sum
    for (i in range(n)) {
        sum <- longer(sum, i)
    }
    return length(sum.terms)
}

[never_inline]
def summed_by_field(n : int) : int {
    var account : Account
    for (i in range(n)) {
        account.sum <- longer(account.sum, i)
    }
    return length(account.sum.terms)
}

[never_inline]
def summed_by_block(n : int) : int {
    var sum : Sum
    let more = $(x : int) => longer(sum, x)
    for (i in range(n)) {
        sum <- invoke(more, i)
    }
    return length(sum.terms)
}

[never_inline]
def summed_by_global(n : int) : int {
    for (i in range(n)) {
        g_sum <- longer_global(i)
    }
    let count = length(g_sum.terms)
    g_sum <- Sum()
    return count
}

[never_inline]
def moved_onto_itself(n : int) : int {
    var sums : array<Sum>
    sums |> resize(2)
    for (i in range(n)) {
        sums[0] <- longer(sums[0], i)
        sums[g_no_fold] <- sums[0]
    }
    return length(sums[0].terms)
}

[test(description = "a move frees what its target held only after its right side is computed, so the right side can read the target by name, by field, through a block and through a global, and can be the target itself")]
def test_move_reads_its_target(t : T?) {
    g_no_fold = 0
    let n = 5 + g_no_fold
    let before = heap_bytes_allocated()
    t |> equal(summed_by_name(n), 5)
    t |> equal(summed_by_field(n), 5)
    t |> equal(summed_by_block(n), 5)
    t |> equal(summed_by_global(n), 5)
    t |> equal(moved_onto_itself(n), 5)
    t |> equal(heap_bytes_allocated(), before)
}

[never_inline]
def move_place(var sums : array<Sum>; index : int; var from : Sum) {
    sums[index] <- from
}

[never_inline]
def move_result(var sums : array<Sum>; index : int; x : int) {
    sums[index] <- longer(sums[0], x)
}

def panics(blk : block) : bool {
    var caught = false
    try {
        invoke(blk)
    } recover {
        caught = true
    }
    return caught
}

[test(description = "a move whose target is an index out of range panics before it takes the right side: a source variable keeps what it held, and no computed value stays on the heap")]
def test_move_to_a_bad_target(t : T?) {
    g_no_fold = 0
    var sums : array<Sum>
    sums |> resize(1)
    var sum <- longer(sums[0], 7)
    let before = heap_bytes_allocated()
    t |> success(panics() { move_place(sums, 3 + g_no_fold, sum); })
    t |> equal(length(sum.terms), 1)
    t |> success(panics() { move_result(sums, 3 + g_no_fold, 1); })
    t |> equal(heap_bytes_allocated(), before)
}

def growing_lengths(n : int) {
    return <- generator<int> {
        var sum <- Sum()
        for (i in range(n)) {
            sum <- longer(sum, i)
            yield length(sum.terms)
        }
        sum <- longer(sum, n)
        yield length(sum.terms)
        return false
    }
}

[test(description = "a generator moves onto a local that owns heap, at its top scope and in a loop, and the right side reads what the local held")]
def test_move_in_a_generator(t : T?) {
    g_no_fold = 0
    let before = heap_bytes_allocated()
    var expected = 0
    for (got in growing_lengths(4 + g_no_fold)) {
        expected ++
        t |> equal(got, expected)
    }
    t |> equal(expected, 5)
    t |> equal(heap_bytes_allocated(), before)
}

var g_moves_by_the_operator = 0

def operator <-(var dst : array<Wide>&; var src : array<Wide>) {
    g_moves_by_the_operator ++
    dst !<- src
}

def totals_of_rows(n : int) {
    return <- generator<int> {
        for (i in range(n)) {
            var sum = 0
            for (w in wide_row(i)) {
                sum += w.cells[0]
            }
            yield sum
        }
        return false
    }
}

[test(description = "holding the array a loop runs over, in a function and in a generator, does not run the operator <- the program has for that array; in a function the array is collected after the loop")]
def test_held_loop_source_skips_the_move_operator(t : T?) {
    g_no_fold = 0
    g_moves_by_the_operator = 0
    let before = heap_bytes_allocated()
    t |> equal(total_of_row(3 + g_no_fold), 6)
    t |> equal(heap_bytes_allocated(), before)
    let totals <- [for (got in totals_of_rows(4 + g_no_fold)); got]
    t |> equal([0, 1, 3, 6], totals)
    t |> equal(g_moves_by_the_operator, 0)
}
