options gen2
options no_unused_function_arguments = false
options no_unused_block_arguments = false
require dastest/testing_boost public
require daslib/coroutines
require _own_operators

[sideeffects]
def checkIt(t : T?; var gen : iterator<int>) {
    var count = 0
    for (x, y in gen, count()) {
        if (y >= 10) {
            t |> failure("output too long")
        }
        t |> equal(x, y)
        count ++
    }
    t |> equal(count, 10)
}

[sideeffects]
def checkSeq(t : T?; var gen : iterator<int>; expected : array<int>) {
    var i = 0
    for (x in gen) {
        if (i >= length(expected)) {
            t |> failure("output too long")
            return
        }
        t |> equal(x, expected[i])
        i ++
    }
    t |> equal(i, length(expected))
}

def test_yield(t : T?) {
    var gen <- generator<int> {
        yield 0
        yield 1
        yield 2
        yield 3
        yield 4
        yield 5
        yield 6
        yield 7
        yield 8
        yield 9
        return false
    }
    checkIt(t, gen)
}

def test_local(t : T?) {
    var gen <- generator<int> {
        var t = 0
        yield t++
        yield t++
        yield t++
        yield t++
        yield t++
        yield t++
        yield t++
        yield t++
        yield t++
        yield t++
        return false
    }
    checkIt(t, gen)
}

def test_local_ref(t : T?) {
    var gen <- generator<int> {
        var t = 0
        var T : int& = t
        yield t++
        yield T++
        yield t++
        yield T++
        yield t++
        yield T++
        yield t++
        yield T++
        yield t++
        yield T++
        return false
    }
    checkIt(t, gen)
}

def test_if(t : T?) {
    var gen <- generator<int> {
        var t = 0
        yield t++
        if (t == 1) {
            yield t++
        }
        if (t == 2) {
            yield t++
        } else {
            yield 13
        }
        if (t == 3) {
            if (t < 10) {
                yield t++
            } else {
                yield 13
            }
        } else {
            yield 12
        }
        if (t == 13) {
            yield 0
        } elif (t == 4) {
            yield t++
        } else {
            yield -1
        }
        yield t++
        yield t++
        yield t++
        yield t++
        yield t++
        return false
    }
    checkIt(t, gen)
}

def test_while(t : T?) {
    var gen <- generator<int> {
        var t = 0
        while (t < 10) {
            yield t ++
        }
        return false
    }
    checkIt(t, gen)
}

def test_while_break(t : T?) {
    var gen <- generator<int> {
        var t = 0
        while (t < 100) {
            if (t == 10) {
                break
            }
            yield t ++
        }
        return false
    }
    checkIt(t, gen)
}

def test_while_continue(t : T?) {
    var gen <- generator<int> {
        var t = 0
        while (t < 100) {
            if (t >= 10) {
                t ++
                continue
            }
            yield t ++
        }
        return false
    }
    checkIt(t, gen)
}

def test_while_nested(t : T?) {
    var gen <- generator<int> {
        var q = 0
        while (q < 2) {
            var t = 0
            while (t < 5) {
                yield q * 5 + t ++
            }
            q ++
        }
        return false
    }
    checkIt(t, gen)
}

def test_while_finally(t : T?) {
    // per-iteration semantics: finally runs at the end of every iteration
    // of the body, NOT once after the loop. `yield 9` fires interleaved
    // after each body yield. cond becomes false -> finally does NOT run
    // for that phantom iteration.
    var gen <- generator<int> {
        var t = 0
        while (t < 9) {
            yield t ++
        } finally {
            yield 9
        }
        return false
    }
    checkSeq(t, gen, [0, 9, 1, 9, 2, 9, 3, 9, 4, 9, 5, 9, 6, 9, 7, 9, 8, 9])
}

def test_while_finally_break(t : T?) {
    // break routes through finally once (current iteration's finally),
    // then exits
    var gen <- generator<int> {
        var t = 0
        while (t < 100) {
            yield t ++
            if (t == 3) {
                break
            }
        } finally {
            yield 99
        }
        return false
    }
    // iter 0: yield 0 -> t=1, no break, finally yields 99
    // iter 1: yield 1 -> t=2, no break, finally yields 99
    // iter 2: yield 2 -> t=3, break, finally yields 99, exit
    checkSeq(t, gen, [0, 99, 1, 99, 2, 99])
}

def test_while_finally_continue(t : T?) {
    // continue routes through finally (same as normal end of iter), then
    // loops back
    var gen <- generator<int> {
        var t = 0
        while (t < 5) {
            t ++
            if (t % 2 == 0) {
                continue
            }
            yield t
        } finally {
            yield 99
        }
        return false
    }
    // t=1: odd, yield 1, finally 99
    // t=2: even, continue, finally 99
    // t=3: odd, yield 3, finally 99
    // t=4: even, continue, finally 99
    // t=5: odd, yield 5, finally 99
    // t<5 false, exit without finally
    checkSeq(t, gen, [1, 99, 99, 3, 99, 99, 5, 99])
}

def test_while_finally_empty(t : T?) {
    // empty loop: body never enters, finally never runs
    var gen <- generator<int> {
        while (false) {
            yield 1
        } finally {
            yield 99
        }
        return false
    }
    checkSeq(t, gen, [])
}

def test_for(t : T?) {
    var gen <- generator<int> {
        for (t in range(10)) {
            yield t
        }
        return false
    }
    checkIt(t, gen)
}

def test_for_break(t : T?) {
    var gen <- generator<int> {
        for (t in range(100)) {
            if (t == 10) {
                break
            }
            yield t
        }
        return false
    }
    checkIt(t, gen)
}

def test_for_continue(t : T?) {
    var gen <- generator<int> {
        for (t in range(100)) {
            if (t >= 10) {
                continue
            }
            yield t
        }
        return false
    }
    checkIt(t, gen)
}

def test_for_nested(t : T?) {
    var gen <- generator<int> {
        for (q in range(2)) {
            for (t in range(5)) {
                yield q * 5 + t
            }
        }
        return false
    }
    checkIt(t, gen)
}

def test_for_finally(t : T?) {
    // per-iteration semantics: finally runs at mid_loop (after body,
    // before iterator_next) for N iterations we get N body yields and N
    // finally yields, interleaved. On iterator exhaustion: initial !loop
    // check jumps past finally (skipped for empty or post-last).
    var gen <- generator<int> {
        for (t in range(9)) {
            yield t
        } finally {
            yield 9
        }
        return false
    }
    checkSeq(t, gen, [0, 9, 1, 9, 2, 9, 3, 9, 4, 9, 5, 9, 6, 9, 7, 9, 8, 9])
}

def test_for_finally_break(t : T?) {
    var gen <- generator<int> {
        for (t in range(100)) {
            yield t
            if (t == 2) {
                break
            }
        } finally {
            yield 99
        }
        return false
    }
    // iter 0: yield 0, t!=2, finally 99
    // iter 1: yield 1, t!=2, finally 99
    // iter 2: yield 2, t==2 break, finally 99, exit
    checkSeq(t, gen, [0, 99, 1, 99, 2, 99])
}

def test_for_finally_continue(t : T?) {
    var gen <- generator<int> {
        for (t in range(5)) {
            if (t % 2 == 0) {
                continue
            }
            yield t
        } finally {
            yield 99
        }
        return false
    }
    // t=0 even continue, finally 99
    // t=1 odd, yield 1, finally 99
    // t=2 even continue, finally 99
    // t=3 odd, yield 3, finally 99
    // t=4 even continue, finally 99
    checkSeq(t, gen, [99, 1, 99, 99, 3, 99, 99])
}

def test_for_range_flavors(t : T?) {
    var gen <- generator<int> {
        for (u in urange(3u)) {
            yield int(u)
        }
        for (l in range64(3l, 7l)) {
            yield int(l)
        }
        for (ul in urange64(7ul, 10ul)) {
            yield int(ul)
        }
        return false
    }
    checkIt(t, gen)
}

def test_for_two_ranges(t : T?) {
    var gen <- generator<int> {
        for (a, _b in range(10), range(100, 200)) {
            yield a
        }
        return false
    }
    checkIt(t, gen)
}

def test_for_range_and_iterator(t : T?) {
    var gen <- generator<int> {
        for (c, _i in "0123456789", range(10)) {
            yield c - 48
        }
        return false
    }
    checkIt(t, gen)
}

def test_for_finally_empty(t : T?) {
    // empty iterator: body never enters, finally never runs
    var gen <- generator<int> {
        for (t in range(0)) {
            yield t
        } finally {
            yield 99
        }
        return false
    }
    checkSeq(t, gen, [])
}

[test(description = "yields after try/recover and non-yielding finalizers remain resumable")]
def test_generator_yield_after_scopes(t : T?) {
    var gen <- generator<int> {
        var value = 0
        try {
            try {
                value = 1
            } recover {
                value = 2
            }
        } recover {
            value = 3
        }
        yield value
        {
            value = 4
        } finally {
            value ++
        }
        yield value
        return false
    }
    checkSeq(t, gen, [1, 5])
}

[test(description = "a generator body finalizer leaves its yields resumable")]
def test_generator_body_finally(t : T?) {
    var gen <- generator<int> {
        yield 1
        yield 2
        return false
    } finally {
        feint("generator finalized")
    }
    checkSeq(t, gen, [1, 2])
}

struct WithPair {
    a : int
    b : int
}

def test_with_in_while(t : T?) {
    var gen <- generator<int> {
        var p = WithPair(a = 1, b = 2)
        var i = 0
        while (i < 3) {
            with (p) {
                yield a + b * i
            }
            i ++
        }
        return false
    }
    checkSeq(t, gen, [1, 3, 5])
}

def test_with_in_if(t : T?) {
    var gen <- generator<int> {
        var p = WithPair(a = 1, b = 2)
        var i = 0
        while (i < 3) {
            if (i != 1) {
                with (p) {
                    yield a + b * i
                }
            }
            i ++
        }
        return false
    }
    checkSeq(t, gen, [1, 5])
}

def test_with_in_for(t : T?) {
    var gen <- generator<int> {
        var p = WithPair(a = 1, b = 2)
        for (i in range(3)) {
            with (p) {
                yield a + b * i
            }
        }
        return false
    }
    checkSeq(t, gen, [1, 3, 5])
}

[test(description = "generators resume through branches, loops, loop finalizers and with scopes")]
def test_generators(t : T?) {
    t |> run("yield explicit values") @(t : T?) { test_yield(t); }
    t |> run("local variable in generator") @(t : T?) { test_local(t); }
    t |> run("local ref in generator") @(t : T?) { test_local_ref(t); }
    t |> run("if/elif/else in generator") @(t : T?) { test_if(t); }
    t |> run("while loop in generator") @(t : T?) { test_while(t); }
    t |> run("while break in generator") @(t : T?) { test_while_break(t); }
    t |> run("while continue in generator") @(t : T?) { test_while_continue(t); }
    t |> run("nested while in generator") @(t : T?) { test_while_nested(t); }
    t |> run("while finally in generator") @(t : T?) { test_while_finally(t); }
    t |> run("while finally + break in generator") @(t : T?) { test_while_finally_break(t); }
    t |> run("while finally + continue in generator") @(t : T?) { test_while_finally_continue(t); }
    t |> run("while finally empty in generator") @(t : T?) { test_while_finally_empty(t); }
    t |> run("for loop in generator") @(t : T?) { test_for(t); }
    t |> run("for break in generator") @(t : T?) { test_for_break(t); }
    t |> run("for continue in generator") @(t : T?) { test_for_continue(t); }
    t |> run("nested for in generator") @(t : T?) { test_for_nested(t); }
    t |> run("for finally in generator") @(t : T?) { test_for_finally(t); }
    t |> run("for finally + break in generator") @(t : T?) { test_for_finally_break(t); }
    t |> run("for finally + continue in generator") @(t : T?) { test_for_finally_continue(t); }
    t |> run("for finally empty in generator") @(t : T?) { test_for_finally_empty(t); }
    t |> run("for over every range flavor") @(t : T?) { test_for_range_flavors(t); }
    t |> run("for over two ranges") @(t : T?) { test_for_two_ranges(t); }
    t |> run("for over range and iterator") @(t : T?) { test_for_range_and_iterator(t); }
    t |> run("with inside a while in generator") @(t : T?) { test_with_in_while(t); }
    t |> run("with inside an if in generator") @(t : T?) { test_with_in_if(t); }
    t |> run("with inside a for in generator") @(t : T?) { test_with_in_for(t); }
}

// the inliner binds a block-literal argument to a local holder when
// the callee reads it more than once or under a loop (ast_inline.cpp,
// makeArgTemp); a generator lifts its locals into its capture
// structure, where a block can never live, so the site declines
// inside a generator
def private transform_sum(n : int; blk : block<(v : int) : int>) : int {
    // reads the block under a loop, which is what forces the holder path
    var total = 0
    for (v in range(n)) {
        total += invoke(blk, v)
    }
    return total
}

def private pick(blk : block<(v : int) : int>) : int {
    // reads the block twice, the other holder trigger
    return invoke(blk, 1) + invoke(blk, 2)
}

[test(description = "a generator body calls a function taking a block literal, read under a loop or twice, and yields its results")]
def test_generator_block_argument(t : T?) {
    t |> run("block literal under a callee loop") @(t : T?) {
        var g <- generator<int> {
            yield transform_sum(4, $(v : int) { return v * 2; })
            yield 7
            return false
        }
        let got <- [for (x in g); x]
        t |> equal(got, [12, 7])
    }
    t |> run("block literal read twice by the callee") @(t : T?) {
        var g <- generator<int> {
            yield pick($(v : int) { return v * 10; })
            return false
        }
        let got <- [for (x in g); x]
        t |> equal(got, [30])
    }
    t |> run("block argument inside a generator loop") @(t : T?) {
        var g <- generator<int> {
            for (i in range(3)) {
                yield transform_sum(i, $(v : int) { return v + 1; })
            }
            return false
        }
        let got <- [for (x in g); x]
        t |> equal(got, [0, 1, 3])
    }
}

var g_iter_count : int = 0
var g_arr_count : int = 0
var g_bump_count : int = 0

def noisy_iter() : iterator<int> {
    g_iter_count ++
    return <- generator<int> {
        yield 1
        yield 2
        yield 3
        return false
    }
}

def noisy_arr() : array<int> {
    g_arr_count ++
    return <- [10, 20, 30]
}

def bump(n : int) : int {
    g_bump_count ++
    return n
}

[coroutine]
def sub_task(_n : int) {
    co_continue()
}

[coroutine]
def awaiting_task() {
    co_await <| sub_task(bump(7))
}

[coroutine]
def delegating_gen() : int {
    yeild_from <| noisy_iter()
    return false
}

[coroutine]
def yieldless_for_sum() : int {
    var total = 0
    for (x in noisy_iter()) {
        total += x
    }
    yield total
    return false
}

[test(description = "a for source is evaluated exactly once - in a yielding generator loop, a zip, co_await, yeild_from, a yieldless coroutine and a comprehension")]
def test_generator_for_source_eval_once(t : T?) {
    t |> run("iterator call in a yielding for-loop runs once") @(t : T?) {
        g_iter_count = 0
        var total = 0
        var gen <- generator<int> {
            for (x in noisy_iter()) {
                yield x
            }
            return false
        }
        for (v in gen) {
            total += v
        }
        t |> equal(g_iter_count, 1)
        t |> equal(total, 6)
    }
    t |> run("zip sources each run once") @(t : T?) {
        g_iter_count = 0
        g_arr_count = 0
        var total = 0
        var gen <- generator<int> {
            for (a, b in noisy_iter(), noisy_arr()) {
                yield a + b
            }
            return false
        }
        for (v in gen) {
            total += v
        }
        t |> equal(g_iter_count, 1)
        t |> equal(g_arr_count, 1)
        t |> equal(total, 66)
    }
    t |> run("co_await argument runs once") @(t : T?) {
        g_bump_count = 0
        var c <- awaiting_task()
        cr_run(c)
        t |> equal(g_bump_count, 1)
    }
    t |> run("yeild_from source runs once") @(t : T?) {
        g_iter_count = 0
        var total = 0
        for (v in delegating_gen()) {
            total += v
        }
        t |> equal(g_iter_count, 1)
        t |> equal(total, 6)
    }
    t |> run("array-returning call runs once") @(t : T?) {
        g_arr_count = 0
        var total = 0
        var gen <- generator<int> {
            for (x in noisy_arr()) {
                yield x
            }
            return false
        }
        for (v in gen) {
            total += v
        }
        t |> equal(g_arr_count, 1)
        t |> equal(total, 60)
    }
    t |> run("for-loop in a yieldless coroutine runs the source once") @(t : T?) {
        g_iter_count = 0
        var res = 0
        for (v in yieldless_for_sum()) {
            res = v
        }
        t |> equal(g_iter_count, 1)
        t |> equal(res, 6)
    }
    t |> run("comprehension source runs once") @(t : T?) {
        g_iter_count = 0
        let vals <- [for (x in noisy_iter()); x]
        t |> equal(g_iter_count, 1)
        t |> equal(length(vals), 3)
    }
}

// the end-of-loop path closes ALL zipped sources, so first() must run
// on every source even after an earlier one comes up empty: closing a
// never-opened container iterator unlocks a container whose lock
// magic was already cleared
[test(description = "a generator zipping array or table iterators where one source is empty yields nothing and closes every source cleanly")]
def test_generator_zip_empty_source(t : T?) {
    t |> run("two array iterators, first empty") @(t : T?) {
        let a : array<int>
        var b : array<int>
        b |> push(1)
        var ait <- unsafe(each(a))
        var bit <- unsafe(each(b))
        var g <- generator<int -const> capture(<- ait, <- bit) {
            for (x, y in ait, bit) {
                yield x + y
            }
            return false
        }
        var n = 0
        for (_v in g) {
            n++
        }
        t |> equal(n, 0)
    }
    t |> run("two array iterators, second empty") @(t : T?) {
        var a : array<int>
        let b : array<int>
        a |> push(1)
        var ait <- unsafe(each(a))
        var bit <- unsafe(each(b))
        var g <- generator<int -const> capture(<- ait, <- bit) {
            for (x, y in ait, bit) {
                yield x + y
            }
            return false
        }
        var n = 0
        for (_v in g) {
            n++
        }
        t |> equal(n, 0)
    }
    t |> run("two table iterators, table empty") @(t : T?) {
        let tab : table<int; int>
        var kit <- unsafe(keys(tab))
        var vit <- unsafe(values(tab))
        var g <- generator<tuple<k : int; v : int> -const> capture(<- kit, <- vit) {
            for (k, v in kit, vit) {
                yield (k = k, v = v)
            }
            return false
        }
        var n = 0
        for (_kv in g) {
            n++
        }
        t |> equal(n, 0)
    }
}

[coroutine]
def count_up(n : int) : int {
    for (i in range(1, n + 1)) {
        yield i
    }
    return false
}

[coroutine]
def count_down(n : int) : int {
    var i = n
    while (i > 0) {
        yield i
        i --
    }
    return false
}

[test(description = "a typed [coroutine] yields its values to a for loop counting up, counting down, or not at all")]
def test_typed_coroutine(t : T?) {
    t |> run("count_up via for loop") @(t : T?) {
        let vals <- [for (v in count_up(3)); v]
        t |> equal(length(vals), 3)
        t |> equal(vals[0], 1)
        t |> equal(vals[1], 2)
        t |> equal(vals[2], 3)
    }
    t |> run("count_down via for loop") @(t : T?) {
        let vals <- [for (v in count_down(3)); v]
        t |> equal(length(vals), 3)
        t |> equal(vals[0], 3)
        t |> equal(vals[1], 2)
        t |> equal(vals[2], 1)
    }
    t |> run("empty coroutine") @(t : T?) {
        let vals <- [for (v in count_up(0)); v]
        t |> equal(length(vals), 0)
    }
}

[coroutine]
def yielder() : int {
    yield 10
    yield 20
    yield 30
    return false
}

[test(description = "a coroutine of straight-line yields produces exactly those values in order")]
def test_yielder(t : T?) {
    t |> run("yielder produces exact values") @(t : T?) {
        let vals <- [for (v in yielder()); v]
        t |> equal(length(vals), 3)
        t |> equal(vals[0], 10)
        t |> equal(vals[1], 20)
        t |> equal(vals[2], 30)
    }
}

var g_step_count : int = 0

[coroutine]
def stepper(n : int) {
    for (i in range(n)) {
        g_step_count ++
        co_continue()
    }
}

[test(description = "cr_run drives a void coroutine through every co_continue to completion")]
def test_cr_run(t : T?) {
    t |> run("cr_run drives void coroutine to completion") @(t : T?) {
        g_step_count = 0
        var c <- stepper(5)
        cr_run(c)
        t |> equal(g_step_count, 5)
    }
}

var g_a_count : int = 0
var g_b_count : int = 0

[coroutine]
def worker_a() {
    g_a_count ++
    co_continue()
    g_a_count ++
}

[coroutine]
def worker_b() {
    g_b_count ++
    co_continue()
    g_b_count ++
    co_continue()
    g_b_count ++
}

[test(description = "cr_run_all runs several coroutines of different lengths each to completion")]
def test_cr_run_all(t : T?) {
    t |> run("cr_run_all runs multiple coroutines") @(t : T?) {
        g_a_count = 0
        g_b_count = 0
        var tasks : Coroutines <- [worker_a(), worker_b()]
        cr_run_all(tasks)
        t |> equal(g_a_count, 2)
        t |> equal(g_b_count, 3)
    }
}

[coroutine]
def sub_gen() : int {
    yield 100
    yield 200
    return false
}

[coroutine]
def parent_gen() : int {
    yield 1
    yeild_from <| sub_gen()
    yield 2
    return false
}

[test(description = "yeild_from splices a sub-generator's values into the parent's sequence in place")]
def test_yeild_from(t : T?) {
    t |> run("yeild_from delegates to sub-generator") @(t : T?) {
        let vals <- [for (v in parent_gen()); v]
        t |> equal(length(vals), 4)
        t |> equal(vals[0], 1)
        t |> equal(vals[1], 100)
        t |> equal(vals[2], 200)
        t |> equal(vals[3], 2)
    }
}

var g_main_log : array<string>

[coroutine]
def co_sub_task() {
    g_main_log |> push("sub1")
    co_continue()
    g_main_log |> push("sub2")
}

[coroutine]
def main_task() {
    g_main_log |> push("main_start")
    co_await <| co_sub_task()
    g_main_log |> push("main_end")
}

[test(description = "co_await suspends the caller until the awaited coroutine finishes, then resumes it")]
def test_co_await(t : T?) {
    t |> run("co_await waits for sub-coroutine") @(t : T?) {
        g_main_log |> clear()
        var c <- main_task()
        cr_run(c)
        t |> equal(length(g_main_log), 4)
        t |> equal(g_main_log[0], "main_start")
        t |> equal(g_main_log[1], "sub1")
        t |> equal(g_main_log[2], "sub2")
        t |> equal(g_main_log[3], "main_end")
    }
}

def unsafe_block_locals(n : int) {
    return <- generator<int> {
        for (index in range(n)) {
            unsafe {
                var local = index * 10
                yield local
                var p = addr(local)
                *p = *p + 1
                yield local
            }
        }
        return false
    }
}

[test(description = "a local declared in an unsafe block of a generator keeps its value across a yield")]
def test_generator_unsafe_block_local(t : T?) {
    let got <- [for (x in unsafe_block_locals(3)); x]
    t |> equal(length(got), 6)
    for (i, x in range(6), got) {
        t |> equal(x, (i / 2) * 10 + i % 2)
    }
}

struct SquaresHolder {
    by_root : table<int; int>
}

struct WideSquaresHolder : SquaresHolder {
    width : int
}

struct SquaresRow {
    in_order : int[6]
}

variant SquaresOrCount {
    squares : table<int; int>
    count : int
}

var g_squares_made : int = 0

def make_squares(n : int) : table<int; int> {
    g_squares_made ++
    return <- {for (i in range(n)); i => i * i}
}

def make_squares_holder(n : int) : SquaresHolder =>
    <- SquaresHolder(by_root <- make_squares(n))

def make_wide_squares_holder(n : int) : WideSquaresHolder {
    var wide : WideSquaresHolder
    wide.by_root <- make_squares(n)
    return <- wide
}

def make_squares_pair(n : int) : table<int; int>[2] {
    var pair : table<int; int>[2]
    pair[0] <- make_squares(n)
    return <- pair
}

def make_squares_variant(n : int) : SquaresOrCount =>
    <- SquaresOrCount(squares <- make_squares(n))

def make_squares_row() : SquaresRow {
    var row : SquaresRow
    for (i in range(6)) {
        row.in_order[i] = i * i
    }
    return row
}

def same_container(var container : auto(TT)) : TT& {
    unsafe {
        return container
    }
}

def address_of_squares(var tab : table<int; int>) : table<int; int>? {
    unsafe {
        return addr(tab)
    }
}

def first_squares(var first : table<int; int>; _second : table<int; int>) : table<int; int>& {
    unsafe {
        return first
    }
}

def zero_after_overwriting_stack(seed : int) : int {
    var pad : int[2048]
    for (i in range(2048)) {
        pad[i] = -1 - i - seed
    }
    return pad[seed] + 1 + 2 * seed
}

def sum_over_dead_frames(var gen : iterator<int>) : int {
    var total = 0
    var count = 0
    for (v in gen) {
        count ++
        total += v + zero_after_overwriting_stack(count)
    }
    return total
}

[test(description = "a yielding generator loop over the keys, values or pairs of a table the generator declares needs no unsafe and yields every entry")]
def test_generator_loop_over_a_local_table(t : T?) {
    var gen <- generator<int> {
        var tab <- { 1 => 10, 2 => 20 }
        for (v in values(tab)) {
            yield v
        }
        for (k in keys(tab)) {
            yield k
        }
        for (kv in each_kv(tab)) {
            yield kv.value
        }
        for (k, v in keys(tab), values(tab)) {
            yield k + v
        }
        return false
    }
    t |> equal(sum_over_dead_frames(gen), 96)
}

[test(description = "a table made in the header of a yielding generator loop - by a call, a literal or a conditional - is made once and outlives every yield")]
def test_generator_loop_over_a_temporary(t : T?) {
    t |> run("values of a returned table") @(t : T?) {
        g_squares_made = 0
        t |> equal(sum_over_dead_frames(generator<int> {
            for (v in values(make_squares(6))) {
                yield v
            }
            return false
        }), 55)
        t |> equal(g_squares_made, 1)
    }
    t |> run("keys of a returned table") @(t : T?) {
        t |> equal(sum_over_dead_frames(generator<int> {
            for (k in keys(make_squares(6))) {
                yield k * k
            }
            return false
        }), 55)
    }
    t |> run("pairs of a returned table") @(t : T?) {
        t |> equal(sum_over_dead_frames(generator<int> {
            for (kv in each_kv(make_squares(6))) {
                yield kv.value - kv.key
            }
            return false
        }), 40)
    }
    t |> run("two sources, each over its own returned table") @(t : T?) {
        t |> equal(sum_over_dead_frames(generator<int> {
            for (k, v in keys(make_squares(6)), values(make_squares(6))) {
                yield v - k
            }
            return false
        }), 40)
    }
    t |> run("values of a table literal") @(t : T?) {
        t |> equal(sum_over_dead_frames(generator<int> {
            for (v in values({ 1 => 1, 2 => 4, 3 => 9 })) {
                yield v
            }
            return false
        }), 14)
    }
    t |> run("values of a conditional over two returned tables") @(t : T?) {
        g_squares_made = 0
        let wide = g_squares_made == 0
        t |> equal(sum_over_dead_frames(generator<int> {
            for (v in values(wide ? make_squares(6) : make_squares(3))) {
                yield v
            }
            return false
        }), 55)
        t |> equal(g_squares_made, 1)
    }
    t |> run("a fixed array field of a struct a ?? gives by value") @(t : T?) {
        t |> equal(sum_over_dead_frames(generator<int> {
            var none : SquaresRow?
            for (v in (none ?? make_squares_row()).in_order) {
                yield v
            }
            return false
        }), 55)
    }
}

[test(description = "a table made in the header of a yielding generator loop outlives every yield when the source reaches it through a field, an index, a variant, a cast, a pointer or a call that returns a reference")]
def test_generator_loop_reaches_a_temporary(t : T?) {
    t |> run("under a call that returns a reference") @(t : T?) {
        t |> equal(sum_over_dead_frames(generator<int> {
            for (v in values(same_container(make_squares(6)))) {
                yield v
            }
            return false
        }), 55)
    }
    t |> run("two tables under one call that returns a reference") @(t : T?) {
        t |> equal(sum_over_dead_frames(generator<int> {
            for (v in values(first_squares(make_squares(6), make_squares(3)))) {
                yield v
            }
            return false
        }), 55)
    }
    t |> run("a field of a returned struct") @(t : T?) {
        t |> equal(sum_over_dead_frames(generator<int> {
            for (v in values(make_squares_holder(6).by_root)) {
                yield v
            }
            return false
        }), 55)
    }
    t |> run("a field of a struct literal") @(t : T?) {
        t |> equal(sum_over_dead_frames(generator<int> {
            for (v in values(SquaresHolder(by_root <- make_squares(6)).by_root)) {
                yield v
            }
            return false
        }), 55)
    }
    t |> run("an element of a returned fixed array") @(t : T?) {
        t |> equal(sum_over_dead_frames(generator<int> {
            for (v in values(make_squares_pair(6)[0])) {
                yield v
            }
            return false
        }), 55)
    }
    t |> run("an alternative of a returned variant") @(t : T?) {
        t |> equal(sum_over_dead_frames(generator<int> {
            for (v in values(make_squares_variant(6) as squares)) {
                yield v
            }
            return false
        }), 55)
    }
    t |> run("the base part of a returned struct") @(t : T?) {
        t |> equal(sum_over_dead_frames(generator<int> {
            for (v in values(cast<SquaresHolder>(make_wide_squares_holder(6)).by_root)) {
                yield v
            }
            return false
        }), 55)
    }
    t |> run("behind a pointer a call returns") @(t : T?) {
        t |> equal(sum_over_dead_frames(generator<int> {
            for (v in values(*address_of_squares(make_squares(6)))) {
                yield v
            }
            return false
        }), 55)
    }
    t |> run("behind a pointer on the left of a ??") @(t : T?) {
        t |> equal(sum_over_dead_frames(generator<int> {
            var other <- make_squares(2)
            for (v in values(address_of_squares(make_squares(6)) ?? other)) {
                yield v
            }
            return false
        }), 55)
    }
}

[test(description = "a yielding generator loop over an array or a table a call returns by reference, or a conditional picks, reads the owner's storage and leaves the owner its contents")]
def test_generator_loop_leaves_the_owner_its_contents(t : T?) {
    t |> run("an array returned by reference") @(t : T?) {
        t |> equal(sum_over_dead_frames(generator<int> {
            var owner <- [1, 2, 3]
            for (v in same_container(owner)) {
                yield v
            }
            yield 100 * length(owner)
            return false
        }), 306)
    }
    t |> run("a table returned by reference") @(t : T?) {
        t |> equal(sum_over_dead_frames(generator<int> {
            var owner <- make_squares(4)
            for (v in values(same_container(owner))) {
                yield v
            }
            yield 100 * length(owner)
            return false
        }), 414)
    }
    t |> run("one of two local tables, picked by a conditional") @(t : T?) {
        t |> equal(sum_over_dead_frames(generator<int> {
            var narrow <- make_squares(3)
            var wide <- make_squares(4)
            for (v in values(length(narrow) < length(wide) ? wide : narrow)) {
                yield v
            }
            yield 100 * length(wide) + 1000 * length(narrow)
            return false
        }), 3414)
    }
}

var g_captured_finalized = 0

struct CapturedTracker {
    id : int
}

def finalize(var tracker : CapturedTracker) {
    tracker.id = 0
    g_captured_finalized ++
}

def make_trackers() : array<CapturedTracker> =>
    <- [CapturedTracker(id = 1), CapturedTracker(id = 2), CapturedTracker(id = 3)]

def generator_moving_trackers() : iterator<int> {
    var trackers <- make_trackers()
    return <- generator<int> capture(<- trackers) {
        yield length(trackers)
        return false
    }
}

def generator_cloning_trackers(trackers : array<CapturedTracker>) : iterator<int> {
    return <- generator<int> capture(:= trackers) {
        yield length(trackers)
        return false
    }
}

def generator_with_let_trackers() : iterator<int> {
    return <- generator<int> {
        let trackers <- make_trackers()
        yield length(trackers)
        return false
    }
}

def generator_moving_inner() : iterator<int> {
    var src <- generator_moving_trackers()
    return <- generator<int> capture(<- src) {
        for (x in src) {
            yield x
        }
        return false
    }
}

[test(description = "a generator finalizes an array it captured with <- whether it is deleted unread or read to its end, an array it cloned with := from a const parameter when deleted unread while the source keeps its length, and an inner generator it captured with <- (closing it) when deleted unread; a let array local of its body is finalized once it is read to its end")]
def test_generator_finalizes_moved_and_cloned_captures(t : T?) {
    t |> run("moved array, deleted unread") @(t : T?) {
        g_captured_finalized = 0
        var it <- generator_moving_trackers()
        delete it
        t |> equal(g_captured_finalized, 3)
    }
    t |> run("moved array, read to its end") @(t : T?) {
        g_captured_finalized = 0
        var total = 0
        for (v in generator_moving_trackers()) {
            total += v
        }
        t |> equal(total, 3)
        t |> equal(g_captured_finalized, 3)
    }
    t |> run("array cloned from a const parameter, deleted unread") @(t : T?) {
        var trackers <- make_trackers()
        g_captured_finalized = 0
        var it <- generator_cloning_trackers(trackers)
        delete it
        t |> equal(g_captured_finalized, 3)
        t |> equal(length(trackers), 3)
        delete trackers
    }
    t |> run("let array local, read to its end") @(t : T?) {
        g_captured_finalized = 0
        var total = 0
        for (v in generator_with_let_trackers()) {
            total += v
        }
        t |> equal(total, 3)
        t |> equal(g_captured_finalized, 3)
    }
    t |> run("moved inner generator, deleted unread") @(t : T?) {
        g_captured_finalized = 0
        var it <- generator_moving_inner()
        delete it
        t |> equal(g_captured_finalized, 3)
    }
}

[test(description = "the loops and branches of a generator run the built-in operators on their own flags and counters when the program has overloads for bool and int, one of them with the built-in's own signature")]
def test_generator_among_own_operators(t : T?) {
    g_own_operator_calls = 0
    t |> equal([for (x in loops_among_own_operators()); x], [0, 1, 2, 10, 11, 20, 21, 30, 50])
    t |> equal(g_own_operator_calls, 0)
}

[test(description = "a goto leaves a loop that yields only when the program takes it, when the program has its own == for int")]
def test_generator_goto_among_own_operators(t : T?) {
    g_own_operator_calls = 0
    t |> equal([for (x in goto_out_of_a_loop_among_own_operators(false)); x], [0, 1, 10, 20])
    t |> equal([for (x in goto_out_of_a_loop_among_own_operators(true)); x], [0, 20])
    t |> equal(g_own_operator_calls, 0)
}

def low_numbered_labels() : iterator<int> {
    return <- generator<int> {
        yield 1
        goto label 1
        yield 99
        label 1:
        yield 2
        for (i in range(3)) {
            if (i == 1) {
                goto label 0
            }
            yield 10 + i
        }
        label 0:
        yield 3
        return false
    }
}

[test(description = "a generator's own labels 0 and 1 do not meet the labels its yields and loops are flattened into")]
def test_generator_with_low_numbered_labels(t : T?) {
    t |> equal([1, 2, 10, 3], [for (x in low_numbered_labels()); x])
}

def private computed_goto_past_a_yield(target : int) : iterator<int> {
    return <- generator<int> capture(= target) {
        yield 1
        goto target
        yield 2
        label 77:
        yield 3
        return false
    }
}

def private computed_goto_in_nested_loops(target : int) : iterator<int> {
    return <- generator<int> capture(= target) {
        for (i in range(2)) {
            if (i == 0) {
                yield 1
                label 80:
                yield 2
            }
            for (j in range(2)) {
                if (j == 1) {
                    goto target
                }
                yield 10 * (i + 1)
            }
            label 70:
            yield 7
        }
        label 60:
        yield 6
        return false
    }
}

let private PANICKED = -1
let private MAX_VALUES = 12

def private values_until_panic(var source : iterator<int>) : array<int> {
    var seen : array<int>
    try {
        for (x in source) {
            seen |> push(x)
            break if (length(seen) == MAX_VALUES)
        }
    } recover {
        seen |> push(PANICKED)
    }
    return <- seen
}

[test(description = "a computed goto in a generator reaches the labels the program wrote around it and panics for any other value, the numbers of the labels made for the yields and the loops included")]
def test_generator_computed_goto_reaches_only_its_own_labels(t : T?) {
    t |> equal([1, 3], values_until_panic(computed_goto_past_a_yield(77)))
    t |> equal([1, 2, 10, 7, 20, 7, 6], values_until_panic(computed_goto_in_nested_loops(70)))
    t |> equal([1, 2, 10, 6], values_until_panic(computed_goto_in_nested_loops(60)))
    let into_a_block <- values_until_panic(computed_goto_in_nested_loops(80))
    t |> equal([1, 2, 10, PANICKED], into_a_block, "a label of a block the goto is not in")
    for (target in range(-1, 24)) {
        var inscope past_a_yield <- values_until_panic(computed_goto_past_a_yield(target))
        t |> equal([1, PANICKED], past_a_yield, "no label {target}")
        var inscope in_loops <- values_until_panic(computed_goto_in_nested_loops(target))
        t |> equal([1, 2, 10, PANICKED], in_loops, "no label {target}, in loops")
    }
    for (target in range(81, 100)) {
        var inscope past_a_yield <- values_until_panic(computed_goto_past_a_yield(target))
        t |> equal([1, PANICKED], past_a_yield, "no label {target}")
        var inscope in_loops <- values_until_panic(computed_goto_in_nested_loops(target))
        t |> equal([1, 2, 10, PANICKED], in_loops, "no label {target}, in loops")
    }
}

def private computed_goto_back(target : int) : iterator<int> {
    return <- generator<int> capture(= target) {
        var n = 0
        label 4:
        label 5:
        n ++
        yield n
        if (n == 3) {
            return false
        }
        goto bump(target)
    }
}

def private state_machine(state : int) : iterator<int> {
    return <- generator<int> capture(= state) {
        yield 1
        goto state
        label 0:
        yield 10
        return false
        label 1:
        yield 11
        return false
        label 2:
        yield 12
        return false
    }
}

[test(description = "labels 0, 1 and 2 that only a computed goto reaches do not meet the labels made for a generator's yields")]
def test_generator_state_machine_from_label_zero(t : T?) {
    for (state in range(3)) {
        var inscope seen <- values_until_panic(state_machine(state))
        t |> equal([1, 10 + state], seen, "state {state}")
    }
}

def private computed_goto_in_a_block_literal(target : int) : iterator<int> {
    return <- generator<int> capture(= target) {
        yield 1
        label 4:
        var got = 0
        invoke() {
            goto target
            got ++
            label 5:
            got += 10
        }
        yield got
        return false
    }
}

[test(description = "a computed goto in a block literal inside a generator reaches the labels of that literal, and panics for a label of the generator around it")]
def test_generator_computed_goto_in_a_block_literal(t : T?) {
    t |> equal([1, 10], values_until_panic(computed_goto_in_a_block_literal(5)))
    t |> equal([1, PANICKED], values_until_panic(computed_goto_in_a_block_literal(4)))
}

[test(description = "the target of a computed goto that ends a generator's body is evaluated once a jump")]
def test_generator_computed_goto_evaluates_its_target_once(t : T?) {
    g_bump_count = 0
    t |> equal([1, 2, 3], values_until_panic(computed_goto_back(5)))
    t |> equal(2, g_bump_count)
}

[test(description = "a computed goto in a generator finds its label with the built-in == when the program has its own for int")]
def test_generator_computed_goto_among_own_operators(t : T?) {
    g_own_operator_calls = 0
    t |> equal([for (x in computed_goto_among_own_operators(78)); x], [1, 3])
    t |> equal(g_own_operator_calls, 0)
}
