options gen2

require dastest/testing_boost public
require daslib/defer

// Regression: a `finally` (here via daslib/defer) runs on EVERY block exit, including
// an early `return` that lexically precedes a later variable's declaration. The
// interpreter zeroes such locals at block entry, but the stack-reuse optimization
// could hand a finally-referenced local's slot to an earlier sub-scope and clobber
// the zero -- so the finally saw garbage (and crashed when it dereferenced a pointer
// local). The stack allocator now disables slot reuse for blocks that have a `finally`,
// so those locals keep distinct, zeroed slots when the finally fires before their
// initializer ran.

var g_seen_int = -1

def private trigger_int(early : bool) {
    if (early) {
        // sub-scope locals occupying the slot `x` would otherwise reuse on this path
        var junk : int[16]
        for (i in range(16)) {
            junk[i] = 0x40000000 + i
        }
        return
    }
    let x = 12345
    defer() {
        g_seen_int = x   // on the early path x is never initialized; must read as 0, not garbage
    }
}

[test(description = "a finally block sees a zeroed local, not stack garbage, when an early return precedes the local's declaration")]
def test_finally_local_zeroed_on_early_exit(t : T?) {
    t |> run("finally sees a zeroed local on an early exit before its declaration") @(t : T?) {
        g_seen_int = -1
        trigger_int(true)
        t |> equal(g_seen_int, 0)
    }
}

var private g_trace = 0

def private block_used_in_defer() {
    let bump = $ {
        g_trace ++
    }
    defer() {
        invoke(bump)    // block invoked from finally - hoisted with its backing in AOT
    }
    invoke(bump)
}

def private block_after_defer() {
    defer() {
        g_trace ++
    }
    let bump = $ {      // block declared after the finally was armed
        g_trace ++
    }
    invoke(bump)
}

def private block_before_early_return(early : bool) {
    defer() {
        invoke(bump)
    }
    let bump = $ {
        g_trace ++
    }
    return if (early)
    g_trace += 10
}

def private block_in_plain_finally() {
    {
        let bump = $ {
            g_trace ++
        }
        invoke(bump)
    } finally {
        invoke(bump)
    }
}

def private block_in_loop() {
    for (i in range(3)) {
        {
            let bump = $ {
                g_trace += i + 1    // captures the loop iterator
            }
            defer() {
                invoke(bump)
            }
            invoke(bump)
        }
    }
}

def private block_sees_later_mutation() {
    var x = 1
    let bump = $ {
        g_trace += x    // blocks capture by reference - reads x at invoke time
    }
    defer() {
        invoke(bump)
    }
    x = 10
}

[test(description = "a block variable invoked from a defer or plain finally works whether it is declared before or after the defer, in a loop, and sees later mutations")]
def test_block_in_finally(t : T?) {
    t |> run("block invoked from defer") @(t : T?) {
        g_trace = 0
        block_used_in_defer()
        t |> equal(g_trace, 2)
    }
    t |> run("block declared after defer") @(t : T?) {
        g_trace = 0
        block_after_defer()
        t |> equal(g_trace, 2)
    }
    t |> run("block declared before an early-return guard") @(t : T?) {
        g_trace = 0
        block_before_early_return(true)
        t |> equal(g_trace, 1)
        block_before_early_return(false)
        t |> equal(g_trace, 12)
    }
    t |> run("block invoked from plain finally") @(t : T?) {
        g_trace = 0
        block_in_plain_finally()
        t |> equal(g_trace, 2)
    }
    t |> run("block in a loop invoked from defer") @(t : T?) {
        g_trace = 0
        block_in_loop()
        t |> equal(g_trace, 12)
    }
    t |> run("finally-invoked block sees later mutations") @(t : T?) {
        g_trace = 0
        block_sees_later_mutation()
        t |> equal(g_trace, 10)
    }
}

var private g_source = 5

def private reference_in_nested_finally(early : bool) {
    if (early) return
    var source & = g_source
    let bump = $ {
        source ++
    }
    if (g_source > 0) {
        source += 10
    } finally {
        source += 100
        invoke(bump)
    }
}

def private reference_inside_defer() {
    defer() {
        for (i in range(3)) {
            if (i == 1) continue
            var source & = g_source
            source += 10
        }
    }
    g_source ++
}

[test(description = "a finally section uses a reference and a block declared before its own block, past an early return, and a reference declared after a continue in a loop inside the finally section")]
def test_reference_a_return_cannot_skip(t : T?) {
    g_source = 5
    reference_in_nested_finally(true)
    t |> equal(g_source, 5)
    reference_in_nested_finally(false)
    t |> equal(g_source, 116)
    reference_inside_defer()
    t |> equal(g_source, 137)
}

def private reference_after_loops() {
    for (i in range(10)) {
        if (i == 3) break
    }
    var i = 0
    while (i < 3) {
        i ++
        if (i == 1) continue
    }
    var source & = g_source
    source ++
} finally {
    source += 10
}

[test(description = "a finally section uses a reference declared after a loop that has a break and a loop that has a continue")]
def test_reference_after_a_left_loop(t : T?) {
    g_source = 5
    reference_after_loops()
    t |> equal(g_source, 16)
}

def private skipped_value_in_generator(skipped : int) {
    return <- generator<int> {
        for (i in range(3)) {
            {
                if (i == skipped) continue
                var x = 5
                feint("{x}")
            } finally {
                g_trace = g_trace * 10 + x
            }
            yield i
        }
        return false
    }
}

[test(description = "a finally section of a block nested in a yielding loop sees zero in a local of that block that a continue skipped")]
def test_skipped_value_in_generator(t : T?) {
    g_trace = 0
    var yielded = 0
    for (i in skipped_value_in_generator(1)) {
        yielded += i
    }
    t |> equal(yielded, 2)
    t |> equal(g_trace, 505)
}

def private reference_after_label(skip : bool) {
    {
        if (skip) {
            goto label 1
        }
        g_source ++
        label 1:
        var source & = g_source
    } finally {
        source += 10
    }
}

def private reference_before_a_jump_back(var passes : int) {
    {
        label 0:
        var source & = g_source
        source += 100
        passes --
        if (passes > 0) {
            goto label 0
        }
    } finally {
        source += 1000
    }
}

def private reference_after_a_jump_back(var passes : int) {
    {
        label 0:
        passes --
        if (passes > 0) {
            goto label 0
        }
        var source & = g_source
    } finally {
        source += 100000
    }
}

def private reference_in_a_jumped_block(skip : bool) {
    {
        if (skip) {
            goto label 1
        }
        {
            var source & = g_source
            source ++
        } finally {
            source += 10000
        }
        label 1:
        pass
    }
}

[test(description = "a finally section uses a reference declared after the label a goto jumps to, one declared before or after a jump back, and one in a block that a goto jumps over whole")]
def test_reference_a_goto_cannot_skip(t : T?) {
    g_source = 5
    reference_after_label(false)
    t |> equal(g_source, 16)
    reference_after_label(true)
    t |> equal(g_source, 26)
    reference_before_a_jump_back(2)
    t |> equal(g_source, 1226)
    reference_in_a_jumped_block(true)
    t |> equal(g_source, 1226)
    reference_in_a_jumped_block(false)
    t |> equal(g_source, 11227)
    reference_after_a_jump_back(2)
    t |> equal(g_source, 111227)
}

def private value_after_goto(skip : bool) {
    {
        if (skip) {
            goto label 1
        }
        var x = 7
        x ++
        label 1:
        pass
    } finally {
        g_seen_int = x
    }
}

def private value_after_computed_goto(to : int) {
    {
        goto to
        label 1:
        var x = 7
        x ++
        label 2:
        pass
    } finally {
        g_seen_int = x
    }
}

def private value_kept_by_a_jump_back() {
    var passes = 0
    {
        label 0:
        passes ++
        if (passes == 2) {
            goto label 1
        }
        var x = 7
        x ++
        if (passes == 1) {
            goto label 0
        }
        label 1:
        pass
    } finally {
        g_seen_int = x
    }
}

[test(description = "a finally section sees zero in a local that a goto or a computed goto jumped over, its value when nothing jumped, and the value of the first run when a goto went back before one jumped over")]
def test_value_a_goto_skipped(t : T?) {
    value_after_goto(true)
    t |> equal(g_seen_int, 0)
    value_after_goto(false)
    t |> equal(g_seen_int, 8)
    value_after_computed_goto(2)
    t |> equal(g_seen_int, 0)
    value_after_computed_goto(1)
    t |> equal(g_seen_int, 8)
    value_kept_by_a_jump_back()
    t |> equal(g_seen_int, 8)
}

var g_passes : string

def private note(what : string) {
    g_passes += what
}

def private skipped_in_for() {
    return <- generator<int> {
        for (i in range(4)) {
            if (i == 2) continue
            let x, y = 50 + i
            yield i
        } finally {
            note("{x}/{y} ")
        }
        return false
    }
}

def private skipped_array_in_while() {
    return <- generator<int> {
        var i = -1
        while (i < 3) {
            i ++
            if (i == 2) continue
            var names <- [i, i]
            yield i
        } finally {
            note("{length(names)} ")
        }
        return false
    }
}

def private skipped_by_goto() {
    return <- generator<int> {
        for (i in range(4)) {
            if (i == 2) {
                goto label 77
            }
            var x = 60 + i
            label 77:
            yield i
        } finally {
            note("{x} ")
        }
        return false
    }
}

def private skipped_beside_a_nested_name() {
    return <- generator<int> {
        for (i in range(4)) {
            {
                let x = 1000 + i
                feint("{x}")
            }
            if (i == 2) continue
            let x = "s{i}"
            let (a, b) = (70 + i, x)
            yield i
        } finally {
            note("{x}/{a}/{b} ")
        }
        return false
    }
}

def private finally_log_of_yielding_loops() : string {
    g_passes = ""
    for (_ in skipped_in_for()) {
        pass
    }
    note("| ")
    for (_ in skipped_array_in_while()) {
        pass
    }
    note("| ")
    for (_ in skipped_by_goto()) {
        pass
    }
    note("| ")
    for (_ in skipped_beside_a_nested_name()) {
        pass
    }
    return g_passes
}

[test(description = "the finally section of a loop body that yields sees zero, not the previous pass's value, in a local a continue or a goto skipped: two of one let, an array, a tuple taken apart, a name a nested block also declares")]
def test_skipped_local_of_a_yielding_loop(t : T?) {
    t |> equal(finally_log_of_yielding_loops(),
        "50/50 51/51 0/0 53/53 | 2 2 0 2 | 60 61 0 63 | s0/70/s0 s1/71/s1 /0/ s3/73/s3 ")
}

def private nested_for_with_finally() {
    return <- generator<int> {
        for (i in range(1, 4)) {
            if (i == 2) continue
            let x = i * 10
            for (j in range(3)) {
                if (j == 1) continue
                let y = x + j + 5
                var bare : int
                bare += j + 1
                yield y
            } finally {
                note("{y},{bare} ")
            }
        } finally {
            note("x{x} ")
        }
        return false
    }
}

def private nested_while_with_finally(first : auto(TT)) {
    return <- generator<TT> {
        var i = 0
        while (i < 2) {
            i ++
            let x := first + i
            var j = 0
            while (j < 3) {
                j ++
                if (j == 2) continue
                let y := x + j * 10
                yield y
            } finally {
                note("{y} ")
            }
        } finally {
            note("x{x} ")
        }
        return false
    }
}

[test(description = "a local skipped in the inner of two yielding loops is zero in the inner finally on every pass, when both loops have a finally")]
def test_skipped_local_of_nested_yielding_loops(t : T?) {
    g_passes = ""
    for (_ in nested_for_with_finally()) {
        pass
    }
    t |> equal(g_passes, "15,1 0,0 17,3 x10 x0 35,1 0,0 37,3 x30 ")
    g_passes = ""
    for (_ in nested_while_with_finally(100)) {
        pass
    }
    t |> equal(g_passes, "111 0 131 x101 112 0 132 x102 ")
}

def private references_and_a_bare_local_in_a_yielding_loop() {
    return <- generator<int> {
        var numbers = fixed_array(10, 20, 30)
        for (i in range(3)) {
            var before & = numbers[i]
            if (i == 1) continue
            var after & = numbers[i]
            var bare : int
            bare = after + 1
            yield bare
        } finally {
            note("{before} {bare} ")
        }
        return false
    }
}

[test(description = "in a yielding loop with a finally, a reference declared before a continue or not used by the finally works, and a skipped local with no initializer is zero")]
def test_references_in_a_yielding_loop(t : T?) {
    g_passes = ""
    for (_ in references_and_a_bare_local_in_a_yielding_loop()) {
        pass
    }
    t |> equal(g_passes, "10 11 20 0 30 31 ")
}

def private twice(blk : block<(n : int) : int>) : int => invoke(blk, 1) + invoke(blk, 2)

def private comprehension_in_a_yielding_loop() {
    return <- generator<int> {
        for (i in range(3)) {
            var names <- [for (k in range(4)); k + i; where k != 1]
            yield names[1]
        } finally {
            note("f ")
        }
        return false
    }
}

def private block_returns_in_a_yielding_loop() {
    return <- generator<int> {
        var i = 0
        while (true) {
            i ++
            let s = twice() $(n) {
                if (n == 1) {
                    return 10
                }
                return n * i
            }
            if (s > 14) {
                return false
            }
            yield s
        } finally {
            note("f ")
        }
        return false
    }
}

[test(description = "a comprehension and a block with its own returns keep them inside a loop body that yields and has a finally section, beside a return of the generator itself")]
def test_block_return_in_a_yielding_loop(t : T?) {
    g_passes = ""
    for (n in comprehension_in_a_yielding_loop()) {
        note("{n} ")
    }
    t |> equal(g_passes, "2 f 3 f 4 f ")
    g_passes = ""
    for (n in block_returns_in_a_yielding_loop()) {
        note("{n} ")
    }
    t |> equal(g_passes, "12 f 14 f f ")
}

def private yields_to(count : int) {
    return <- generator<int> capture(= count) {
        for (i in range(count)) {
            yield i
        }
        return false
    }
}

def private leave_by_goto(var source) {
    for (k in source) {
        note("{k} ")
        if (k == 1) {
            goto label 1
        }
    } finally {
        note("f ")
    }
    label 1:
    note("end ")
}

def private leave_by_goto(var source, also) {
    for (k, z in source, also) {
        note("{k}{z} ")
        if (k == 1) {
            goto label 1
        }
    } finally {
        note("f ")
    }
    label 1:
    note("end ")
}

def private log_of(run : block) : string {
    g_passes = ""
    invoke(run)
    return g_passes
}

[test(description = "a goto out of a loop with a finally section runs it once more and ends the loop, over a range, an array, a fixed array and an iterator, alone and beside a second source")]
def test_goto_leaves_a_loop_with_finally(t : T?) {
    var numbers <- [0, 1, 2, 3]
    var fixed = fixed_array(0, 1, 2, 3)
    let one = "0 f 1 f end "
    t |> equal(log_of($ { leave_by_goto(range(4)); }), one)
    t |> equal(log_of($ { leave_by_goto(numbers); }), one)
    t |> equal(log_of($ { leave_by_goto(fixed); }), one)
    t |> equal(log_of($ { leave_by_goto(yields_to(4)); }), one)
    let two = "00 f 11 f end "
    t |> equal(log_of($ { leave_by_goto(numbers, numbers); }), two)
    t |> equal(log_of($ { leave_by_goto(fixed, fixed); }), two)
    t |> equal(log_of($ { leave_by_goto(yields_to(4), numbers); }), two)
}

def private jumps_out_of_its_own_loop() {
    for (i in range(3)) {
        if (i == 1) {
            goto label 7
        }
    }
    label 7:
    note("j ")
}

def private goto_past_a_finally_that_jumps() {
    for (k in range(4)) {
        note("{k} ")
        if (k == 1) {
            goto label 1
        }
    } finally {
        jumps_out_of_its_own_loop()
    }
    note("not here ")
    label 1:
    note("loop ")
    {
        goto label 2
    } finally {
        for (k in yields_to(2)) {
            note("g{k} ")
        }
    }
    note("not here ")
    label 2:
    note("block")
}

[test(description = "a goto reaches its label when a finally section on the way calls a function with a goto of its own, or runs a generator")]
def test_goto_past_a_finally_that_jumps(t : T?) {
    t |> equal(log_of($ { goto_past_a_finally_that_jumps(); }), "0 j 1 j loop g0 g1 block")
}

def private loop_over_33_sources() {
    for (k, _1, _2, _3, _4, _5, _6, _7, _8, _9, _10, _11, _12, _13, _14, _15, _16, _17,
         _18, _19, _20, _21, _22, _23, _24, _25, _26, _27, _28, _29, _30, _31, _32 in
         range(4), range(4), range(4), range(4), range(4), range(4), range(4), range(4),
         range(4), range(4), range(4), range(4), range(4), range(4), range(4), range(4),
         range(4), range(4), range(4), range(4), range(4), range(4), range(4), range(4),
         range(4), range(4), range(4), range(4), range(4), range(4), range(4), range(4),
         range(4)) {
        note("{k} ")
        if (k == 2) break
    } finally {
        note("f ")
    }
}

[test(description = "a loop over more sources than the interpreter unrolls runs its finally section on every pass")]
def test_finally_of_a_loop_over_33_sources(t : T?) {
    t |> equal(log_of($ { loop_over_33_sources(); }), "0 f 1 f 2 f ")
}

def private return_from_an_inner_loop() {
    return <- generator<int> {
        for (i in range(5)) {
            var k = 0
            while (k < 3) {
                k ++
                for (z in range(2)) {
                    if (i == 1 && k == 2 && z == 1) return false
                }
            } finally {
                note("k{k} ")
            }
            yield i
        } finally {
            note("i{i} ")
        }
        return false
    }
}

def private return_past_two_yielding_loops() {
    return <- generator<int> {
        for (i in range(3)) {
            for (k in range(3)) {
                for (z in range(2)) {
                    if (i == 1 && k == 1 && z == 1) return false
                }
                yield i * 10 + k
            } finally {
                note("k{k} ")
            }
        } finally {
            note("i{i} ")
        }
        return false
    }
}

[test(description = "a return from an inner loop of a generator runs the finally section of every loop around it, whether the loops between yield or not")]
def test_return_from_an_inner_loop(t : T?) {
    g_passes = ""
    for (n in return_from_an_inner_loop()) {
        note("{n} ")
    }
    t |> equal(g_passes, "k1 k2 k3 0 i0 k1 k2 i1 ")
    g_passes = ""
    for (n in return_past_two_yielding_loops()) {
        note("{n} ")
    }
    t |> equal(g_passes, "0 k0 1 k1 2 k2 i0 10 k0 k1 i1 ")
}

def private closes_loudly(count : int) {
    return <- generator<int> capture(= count) {
        for (i in range(count)) {
            yield i
        }
        return false
    } finally {
        note("closed ")
    }
}

def private goto_out_of_a_yielding_for() {
    return <- generator<int> {
        for (i in closes_loudly(4)) {
            if (i == 1) {
                goto label 77
            }
            yield i
        } finally {
            note("f{i} ")
        }
        note("not here ")
        label 77:
        note("end ")
        return false
    }
}

def private goto_out_of_a_yielding_while() {
    return <- generator<int> {
        var i = 0
        while (i < 4) {
            if (i == 1) {
                goto label 77
            }
            yield i
            i ++
        } finally {
            note("f{i} ")
        }
        note("not here ")
        label 77:
        note("end ")
        return false
    }
}

def private goto_past_two_yielding_loops() {
    return <- generator<int> {
        for (i in range(3)) {
            var k = 0
            while (k < 3) {
                for (z in range(2)) {
                    if (i == 1 && k == 1 && z == 1) {
                        goto label 77
                    }
                }
                yield i * 10 + k
                k ++
            } finally {
                note("k{k} ")
            }
        } finally {
            note("i{i} ")
        }
        note("not here ")
        label 77:
        note("end ")
        return false
    }
}

[test(description = "a goto out of a yielding loop runs the finally section of every loop it leaves and closes the iterator before the code after the label")]
def test_goto_leaves_a_yielding_loop(t : T?) {
    t |> equal(log_of($ {
        for (n in goto_out_of_a_yielding_for()) {
            note("{n} ")
        }
    }), "0 f0 f1 closed end ")
    t |> equal(log_of($ {
        for (n in goto_out_of_a_yielding_while()) {
            note("{n} ")
        }
    }), "0 f1 f1 end ")
    t |> equal(log_of($ {
        for (n in goto_past_two_yielding_loops()) {
            note("{n} ")
        }
    }), "0 k1 1 k2 2 k3 i0 10 k1 k1 i1 end ")
}

def private goto_back_before_a_yielding_loop() {
    return <- generator<int> {
        var round = 0
        label 70:
        round ++
        for (i in closes_loudly(3)) {
            if (i == 1 && round < 3) {
                goto label 70
            }
            yield i
        }
        note("end ")
        return false
    }
}

[test(description = "a goto back to before a yielding loop with no finally section closes the iterator of every round it leaves")]
def test_goto_back_closes_the_iterator(t : T?) {
    t |> equal(log_of($ {
        for (n in goto_back_before_a_yielding_loop()) {
            note("{n} ")
        }
    }), "0 closed 0 closed 0 1 2 closed end ")
}

def private computed_goto_in_a_yielding_loop(to : int) {
    return <- generator<int> capture(= to) {
        for (i in range(3)) {
            for (z in range(2)) {
                if (i == 1) {
                    goto to
                }
                yield i * 10 + z
            } finally {
                note("z{z} ")
            }
            label 95:
            note("five ")
        } finally {
            note("i{i} ")
        }
        note("fell ")
        label 77:
        note("end ")
        return false
    }
}

[test(description = "a computed goto in a yielding loop reaches a label in the loop around it and one past both loops, and runs the finally sections of the loops it leaves")]
def test_computed_goto_in_a_yielding_loop(t : T?) {
    t |> equal(log_of($ {
        for (n in computed_goto_in_a_yielding_loop(95)) {
            note("{n} ")
        }
    }), "0 z0 1 z1 five i0 z0 five i1 20 z0 21 z1 five i2 fell end ")
    t |> equal(log_of($ {
        for (n in computed_goto_in_a_yielding_loop(77)) {
            note("{n} ")
        }
    }), "0 z0 1 z1 five i0 z0 i1 end ")
}

def private computed_goto_beside_a_nested_label(to : int) {
    return <- generator<int> capture(= to) {
        for (i in range(3)) {
            if (i < 9) {
                if (i == 0) {
                    goto label 80
                }
                note("n{i} ")
                label 80:
                note("nested ")
            }
            if (i == 1) {
                goto to
            }
            yield i
        } finally {
            note("f{i} ")
        }
        note("fell ")
        label 77:
        note("end ")
        return false
    }
}

def private computed_goto_in_a_plain_loop(to : int) {
    for (i in range(3)) {
        if (i == 1) {
            goto to
        }
        note("{i} ")
    } finally {
        note("f{i} ")
    }
    note("fell ")
    label 77:
    note("end ")
}

[test(description = "a computed goto in a yielding loop leaves the loop beside a label of a block it is not in; a value that is no label in its reach, minus one and the label of that block included, panics before the finally section runs, as it does in a plain loop")]
def test_computed_goto_to_no_label(t : T?) {
    t |> equal(log_of($ {
        for (n in computed_goto_beside_a_nested_label(77)) {
            note("{n} ")
        }
    }), "nested 0 f0 n1 nested f1 end ")
    for (to in [-1, 0, 1, 5, 80, 81, 90, 500]) {
        t |> equal(log_of($ {
            try {
                for (n in computed_goto_beside_a_nested_label(to)) {
                    note("{n} ")
                }
            } recover {
                note("panic")
            }
        }), "nested 0 f0 n1 nested panic")
        t |> equal(log_of($ {
            try {
                computed_goto_in_a_plain_loop(to)
            } recover {
                note("panic")
            }
        }), "0 f0 panic")
    }
}

def private block_literal_in_a_finally() {
    return <- generator<int> {
        for (i in range(2)) {
            yield i
        } finally {
            let twice = invoke($(x : int) : int {
                return x * 2 if (x > 0)
                return 7
            }, i)
            note("f{twice} ")
        }
        return false
    }
}

[test(description = "a return inside a block literal in the finally section of a yielding loop returns from the block")]
def test_block_literal_in_a_finally(t : T?) {
    t |> equal(log_of($ {
        for (n in block_literal_in_a_finally()) {
            note("{n} ")
        }
    }), "0 f7 1 f2 ")
}

def private closes_with(id, count : int) {
    return <- generator<int> capture(= id, = count) {
        for (i in range(count)) {
            yield i
        }
        return false
    } finally {
        for (k in range(3)) {
            continue if (k == 0)
            note("{id}{k} ")
            break if (k == 1)
        }
    }
}

def private leave_by_break() {
    for (a, b in closes_with(1, 9), closes_with(2, 9)) {
        break if (a + b == 2)
    }
    note("end")
}

def private leave_by_return() : int {
    for (a, b in closes_with(1, 9), closes_with(2, 9)) {
        if (a + b == 2) return a + b
    }
    return 0
}

def private leave_by_goto_past_two() {
    for (a, b in closes_with(1, 9), closes_with(2, 9)) {
        if (a + b == 2) {
            goto label 1
        }
    }
    note("not here ")
    label 1:
    note("end")
}

def private leave_one_source() {
    for (a in closes_with(1, 9)) {
        break if (a == 1)
    }
    note("end")
}

[test(description = "a loop left by a break, a return or a goto closes its generators last to first, and the finally section of each runs in full, loops and jumps of its own included")]
def test_early_exit_closes_the_generators(t : T?) {
    t |> equal(log_of($ { leave_one_source(); }), "11 end")
    t |> equal(log_of($ { leave_by_break(); }), "21 11 end")
    t |> equal(log_of($ { leave_by_goto_past_two(); }), "21 11 end")
    t |> equal(log_of($ { note("{leave_by_return()}"); }), "21 11 2")
}

def private leave_in_a_generator(by_return : bool) {
    return <- generator<int> capture(= by_return) {
        for (a, b in closes_with(1, 9), closes_with(2, 9)) {
            if (a == 1) {
                return false if (by_return)
                break
            }
            yield b
        } finally {
            note("f ")
        }
        note("end")
        return false
    }
}

[test(description = "a loop that yields closes its generators last to first when a break or a return leaves it, as a plain loop does")]
def test_close_order_of_a_yielding_loop(t : T?) {
    t |> equal(log_of($ {
        for (n in leave_in_a_generator(false)) {
            note("{n} ")
        }
    }), "0 f f 21 11 end")
    t |> equal(log_of($ {
        for (n in leave_in_a_generator(true)) {
            note("{n} ")
        }
    }), "0 f f 21 11 ")
}

def private yielding_loop_in_a_finally() {
    return <- generator<int> {
        for (i in range(2)) {
            yield i
        } finally {
            for (k in range(4)) {
                if (k == 1) continue
                if (k == 3) break
                yield i * 10 + k
            }
        }
        return false
    }
}

[test(description = "the finally section of a yielding loop holds a loop that yields, with a break and a continue of its own")]
def test_yielding_loop_in_a_finally(t : T?) {
    t |> equal(log_of($ {
        for (n in yielding_loop_in_a_finally()) {
            note("{n} ")
        }
    }), "0 0 2 1 10 12 ")
}
