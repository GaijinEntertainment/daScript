// Test: async runner functions
// Tests async_run, async_run_all, async_timeout, async_race.

options gen2
options no_unused_function_arguments = false
options no_unused_block_arguments = false

require dastest/testing_boost public
require daslib/async_boost
require strings

// ---- helpers ----

var g_log : array<string>

[async]
def logging_task(name : string; steps : int) : void {
    for (i in range(steps)) {
        g_log |> push("{name}:{i}")
        await_next_frame()
    }
}

[async]
def quick_task() : void {
    await_next_frame()
}

[async]
def slow_task() : void {
    for (i in range(10)) {
        await_next_frame()
    }
}

// ---- async_run ----

[test(description = "async_run drives a single task to completion")]
def test_async_run(t : T?) {
    t |> run("async_run drives single task to completion") @(t : T?) {
        g_log |> clear()
        var it <- logging_task("a", 3)
        async_run(it)
        t |> equal(length(g_log), 3)
        t |> equal(g_log[0], "a:0")
        t |> equal(g_log[1], "a:1")
        t |> equal(g_log[2], "a:2")
    }
}

// ---- async_run_all ----

[test(description = "async_run_all drives several tasks of different lengths to completion")]
def test_async_run_all(t : T?) {
    t |> run("async_run_all drives multiple tasks") @(t : T?) {
        g_log |> clear()
        var tasks <- [ <- logging_task("x", 2), <- logging_task("y", 3)]
        async_run_all(tasks)
        // Both tasks should have run to completion
        var x_count = 0
        var y_count = 0
        for (entry in g_log) {
            if (starts_with(entry, "x:")) {
                x_count ++
            }
            if (starts_with(entry, "y:")) {
                y_count ++
            }
        }
        t |> equal(x_count, 2)
        t |> equal(y_count, 3)
    }
}

// ---- async_timeout: completes ----

[test(description = "async_timeout returns true when the task finishes within the frame limit")]
def test_async_timeout_completes(t : T?) {
    t |> run("async_timeout returns true when task completes in time") @(t : T?) {
        var it <- quick_task()
        let completed = async_timeout(it, 100)
        t |> success(completed)
    }
}

// ---- async_timeout: expires ----

[test(description = "async_timeout returns false when the task outlasts the frame limit")]
def test_async_timeout_expires(t : T?) {
    t |> run("async_timeout returns false when task exceeds limit") @(t : T?) {
        var it <- slow_task()
        let completed = async_timeout(it, 3)
        t |> success(!completed)
    }
}

// ---- async_timeout: zero frames ----

[test(description = "async_timeout with a zero-frame limit always times out")]
def test_async_timeout_zero(t : T?) {
    t |> run("async_timeout with 0 frames always times out") @(t : T?) {
        var it <- quick_task()
        let completed = async_timeout(it, 0)
        t |> success(!completed)
    }
}

// ---- async_race: first finishes first ----

[test(description = "async_race returns 0 when the first task finishes first")]
def test_async_race_first_wins(t : T?) {
    t |> run("async_race returns 0 when first task is faster") @(t : T?) {
        var a <- quick_task()
        var b <- slow_task()
        let winner = async_race(a, b)
        t |> equal(winner, 0)
    }
}

// ---- async_race: second finishes first ----

[test(description = "async_race returns 1 when the second task finishes first")]
def test_async_race_second_wins(t : T?) {
    t |> run("async_race returns 1 when second task is faster") @(t : T?) {
        var a <- slow_task()
        var b <- quick_task()
        let winner = async_race(a, b)
        t |> equal(winner, 1)
    }
}

// ---- async_race: both same length ----

[async]
def two_frame_task() : void {
    await_next_frame()
    await_next_frame()
}

[test(description = "async_race returns 0 when both tasks finish on the same frame")]
def test_async_race_tie(t : T?) {
    t |> run("async_race with equal tasks returns 0 (first checked)") @(t : T?) {
        var a <- two_frame_task()
        var b <- two_frame_task()
        let winner = async_race(a, b)
        // Both finish at same time, but 'a' is checked first
        t |> equal(winner, 0)
    }
}

[async]
def private delayed_value(value : int) : int {
    await_next_frame()
    yield value
}

[test(description = "async_run_all and async_race take tasks that return a value")]
def test_run_all_and_race_of_value_tasks(t : T?) {
    var tasks <- [delayed_value(1), delayed_value(2)]
    async_run_all(tasks)
    for (task in tasks) {
        t |> success(empty(task))
    }
    var first <- delayed_value(1)
    var second <- delayed_value(2)
    t |> equal(async_race(first, second), 0)
}

[async]
def private numbers_after(frames : int) : array<int> {
    for (_ in range(frames)) {
        await_next_frame()
    }
    var numbers <- [frames]
    yield numbers
}

struct private Counter {
    count : int = 1
}

[async]
def private count_after(frames : int) : Counter {
    for (_ in range(frames)) {
        await_next_frame()
    }
    yield Counter(count = frames)
}

[test(description = "async_race and async_run_all take iterators over arrays, which yield places and not values")]
def test_iterators_over_arrays(t : T?) {
    unsafe {
        var longer <- [1, 2, 3]
        var shorter <- [7]
        var slow <- each(longer)
        var fast <- each(shorter)
        t |> equal(async_race(slow, fast), 1)
        var tasks <- [each(longer), each(shorter)]
        async_run_all(tasks)
        t |> equal(length(tasks), 0)
        t |> equal(longer[2], 3)
        var one <- [Counter()]
        var two <- [Counter(), Counter()]
        var first <- each(one)
        var second <- each(two)
        t |> equal(async_race(first, second), 0)
    }
}

[test(description = "async_race and async_run_all take tasks whose result has field initializers")]
def test_result_with_field_initializers(t : T?) {
    var slow <- count_after(5)
    var fast <- count_after(1)
    t |> equal(async_race(slow, fast), 1)
    var tasks <- [count_after(2), count_after(3)]
    async_run_all(tasks)
    t |> equal(length(tasks), 0)
}

[test(description = "async_race and async_run_all take tasks whose result can not be copied")]
def test_result_that_can_not_be_copied(t : T?) {
    var slow <- numbers_after(5)
    var fast <- numbers_after(1)
    t |> equal(async_race(slow, fast), 1)
    var tasks <- [numbers_after(2), numbers_after(3)]
    async_run_all(tasks)
    t |> equal(length(tasks), 0)
}

[async]
def private sum_of_generated(count : int) : int {
    var numbers <- generator<int> {
        for (i in range(count)) {
            yield i
        }
        return false
    }
    var sum = 0
    for (x in numbers) {
        sum += x
    }
    await_next_frame()
    yield sum
}

var private g_sum = 0

[async]
def private store_sum() : void {
    g_sum = await <| sum_of_generated(4)
}

[test(description = "yield of a generator inside an async function stays the generator's")]
def test_generator_inside_async(t : T?) {
    var task <- store_sum()
    async_run(task)
    t |> equal(g_sum, 6)
}
