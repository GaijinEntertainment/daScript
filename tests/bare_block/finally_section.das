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
