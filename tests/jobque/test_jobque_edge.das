options gen2
options no_unused_function_arguments = false
options no_unused_block_arguments = false
require dastest/testing_boost public
require daslib/jobque_boost
require daslib/fio
require daslib/clargs
require daslib/rtti
require daslib/runtime_memory
require daslib/strings_boost
require strings

struct IntVal {
    v : int
}

// ---- Single-item edge case ----

[test(description = "A single pushed item is visited by for_each_clone")]
def test_channel_single_item(t : T?) {
    t |> run("single push then for_each_clone") @(t : T?) {
        with_channel() $(ch) {
            ch |> push_clone(IntVal(v = 777))
            var results : array<int>
            ch |> for_each_clone() $(val : IntVal#) {
                results |> push(val.v)
            }
            t |> equal(1, length(results))
            t |> equal(777, results[0])
        }
    }
}

// ---- Large batch ----

[test(description = "100 pushed items all pop back")]
def test_channel_large_batch(t : T?) {
    t |> run("push and pop 100 items") @(t : T?) {
        let N = 100
        with_channel() $(ch) {
            for (i in range(N)) {
                ch |> push_clone(IntVal(v = i))
            }
            t |> equal(N, ch.total)
            var results : array<int>
            ch |> for_each_clone() $(val : IntVal#) {
                results |> push(val.v)
            }
            t |> equal(N, length(results))
            for (i in range(N)) {
                t |> equal(i, results[i])
            }
        }
    }
}

// ---- Empty channel pop ----

[test(description = "Popping an empty channel returns false")]
def test_channel_empty_pop(t : T?) {
    t |> run("pop from empty channel returns false") @(t : T?) {
        with_channel() $(ch) {
            var found = false
            ch |> pop_and_clone_one() $(val : IntVal#) {
                found = true
            }
            t |> equal(false, found)
        }
    }
}

// ---- Lockbox create/destroy ----

[test(description = "with_lock_box creates and destroys a lock box whose handle is valid inside the block")]
def test_lockbox_basics(t : T?) {
    t |> run("with_lock_box creates and destroys") @(t : T?) {
        var entered = false
        with_lock_box() $(box) {
            entered = true
            t |> equal(true, box.isValid)
        }
        t |> equal(true, entered)
    }
}

// ---- Channel properties tracking ----

[test(description = "isEmpty and total track pushes and pops")]
def test_channel_properties(t : T?) {
    t |> run("isEmpty and total track correctly") @(t : T?) {
        with_channel() $(ch) {
            t |> equal(true, ch.isEmpty)
            t |> equal(0, ch.total)
            ch |> push_clone(IntVal(v = 1))
            t |> equal(false, ch.isEmpty)
            t |> equal(1, ch.total)
            ch |> push_clone(IntVal(v = 2))
            t |> equal(2, ch.total)
            ch |> push_clone(IntVal(v = 3))
            t |> equal(3, ch.total)
        }
    }
}

// ---- gather_and_forward ----

[test(description = "gather_and_forward copies data from one channel to another")]
def test_gather_and_forward(t : T?) {
    t |> run("gather_and_forward copies data between channels") @(t : T?) {
        with_channel() $(src) {
            with_channel() $(dst) {
                src |> push_clone(IntVal(v = 10))
                src |> push_clone(IntVal(v = 20))
                src |> push_clone(IntVal(v = 30))
                var gathered : array<int>
                src |> gather_and_forward(dst) $(val : IntVal#) {
                    gathered |> push(val.v)
                }
                t |> equal(3, length(gathered))
                // dst should now have the data
                t |> equal(3, dst.total)
                var forwarded : array<int>
                dst |> for_each_clone() $(val : IntVal#) {
                    forwarded |> push(val.v)
                }
                t |> equal(3, length(forwarded))
            }
        }
    }
}

// ---- Concurrent jobs pushing to same channel ----

[test(description = "Multiple jobs can push to the same channel concurrently")]
def test_concurrent_jobs(t : T?) {
    t |> run("multiple jobs pushing to same channel") @(t : T?) {
        with_job_que() {
            let NUM_JOBS = 8
            with_channel(NUM_JOBS) $(ch) {
                for (i in range(NUM_JOBS)) {
                    new_job() @() {
                        ch |> push_clone(IntVal(v = i))
                        ch |> notify_and_release
                    }
                }
                var results : array<int>
                ch |> for_each_clone() $(val : IntVal#) {
                    results |> push(val.v)
                }
                t |> equal(NUM_JOBS, length(results))
                sort(results)
                for (i in range(NUM_JOBS)) {
                    t |> equal(i, results[i])
                }
            }
        }
    }
}


[test(description = "A panic of the with_job_que block's own body, recovered outside the block, leaves no job queue in the process, and a later with_job_que opens one and releases it")]
def test_block_panic_releases_the_queue(t : T?) {
    t |> success(!is_job_que_available(), "no queue stands before the block")
    var caught = false
    try {
        with_job_que() {
            panic("the block's own panic")
        }
    } recover {
        caught = true
    }
    t |> success(caught, "the block's panic reaches the recover around it")
    t |> success(!is_job_que_available(), "the queue the block opened is released")
    with_job_que() {
        t |> success(is_job_que_available(), "a later block opens a queue")
    }
    t |> success(!is_job_que_available(), "and releases it")
}

[test(description = "A panic of a job that holds no wait group, recorded while a with_job_que block runs, is dropped when the block itself panics: the block's own panic reaches the recover around the block, the queue is released, and the next with_job_que block ends clean")]
def test_block_panic_drops_a_recorded_job_panic(t : T?) {
    let message = panic_text() {
        with_job_que() {
            new_job() @() {
                panic("the job's panic")
            }
            panic("the block's own panic")
        }
    }
    t |> success(find(message, "the block's own panic") >= 0, message)
    t |> success(!is_job_que_available(), "the queue the block opened is released")
    var later = true
    try {
        with_job_que() {
            later = true
        }
    } recover {
        later = false
    }
    t |> success(later, "a later block does not end on the earlier job's panic")
}

[test(description = "A panic of a with_wait_group block, recovered outside it, waits for the job the block dispatched before the group dies and leaves no wait group in the jobque tracking list, so a later group leaves the list as it found it")]
def test_wait_group_block_panic(t : T?) {
    with_job_que() {
        let before = count_jobque_leaks()
        var finished : array<int>
        finished |> resize(1)
        var pf = unsafe(addr(finished[0]))
        var caught = false
        try {
            with_wait_group() $(wg) {
                wg |> append(1)
                new_job() @() {
                    sleep(100u)
                    unsafe(pf[0]) = 1
                    wg |> notify_and_release
                }
                panic("the wait group block's own panic")
            }
        } recover {
            caught = true
        }
        t |> success(caught, "the block's panic reaches the recover around it")
        t |> equal(finished[0], 1,
            "the job the block dispatched finished before its wait group died")
        t |> equal(count_jobque_leaks(), before,
            "the panicked group is gone from the tracking list")
        with_wait_group() $(_wg) {
            t |> equal(count_jobque_leaks(), before + 1ul, "a later group is the one live entry")
        }
        t |> equal(count_jobque_leaks(), before, "and leaves the list as it found it")
        delete finished
    }
}

[test(description = "A job's panic recorded while a with_wait_group block runs is dropped when the block itself panics: one panic reaches the recover around the group, and a later group ends clean")]
def test_wait_group_block_panic_drops_a_recorded_job_panic(t : T?) {
    with_job_que() {
        var recovered = false
        try {
            with_wait_group() $(wg) {
                wg |> append(1)
                new_job() @() {
                    if (wg != null) {
                        panic("the job's panic")
                    }
                    wg |> notify_and_release
                }
                panic("the block's own panic")
            }
        } recover {
            recovered = true
        }
        t |> success(recovered, "the block's panic reaches the recover around the group")
        var later = true
        try {
            with_wait_group() $(_wg) {
                later = true
            }
        } recover {
            later = false
        }
        t |> success(later, "a later group does not end on the earlier job's panic")
    }
}

[test(description = "A job panic already pending when a with_wait_group block starts survives that block's own recovered panic: the outer group still raises it when it ends")]
def test_wait_group_block_panic_keeps_an_earlier_job_panic(t : T?) {
    with_job_que() {
        var outer_raised = false
        var inner_recovered = false
        try {
            with_wait_group() $(outer) {
                outer |> append(1)
                new_job() @() {
                    if (outer != null) {
                        panic("the outer job's panic")
                    }
                    outer |> notify_and_release
                }
                outer |> join
                try {
                    with_wait_group() $(_inner) {
                        panic("the inner block's own panic")
                    }
                } recover {
                    inner_recovered = true
                }
            }
        } recover {
            outer_raised = true
        }
        t |> success(inner_recovered, "the inner block's panic reaches the recover around it")
        t |> success(outer_raised, "the outer group still raises its job's earlier panic")
    }
}

//! the body of a job that holds primitive `p`: it outlives the end of
//! the block that dispatched it, marks `finished`, then lets `p` go
def hold_then_finish(var p : auto(TT)?&; var finished : int?) {
    sleep(100u)
    *finished = 1
    let_go(p)
}

def let_go(var p : SeqBox?&) {
    p |> seq_box_release
}

def let_go(var p : auto(TT)?&) {
    p |> release
}

//! runs `open` - a with_* block that dispatches a job holding its
//! primitive and then panics or ends - and checks it raised a panic
//! holding `expected` ("" for any), the job finished first, the
//! tracking list is back where it was, and later primitives work
def check_block_outlives_its_job(t : T?; expected : string;
                                 open : block<(var finished : int?) : void>) {
    with_job_que() {
        let before = count_jobque_leaks()
        var finished : array<int>
        finished |> resize(1)
        let message = panic_text() {
            invoke(open, unsafe(addr(finished[0])))
        }
        t |> success(message != "" && find(message, expected) >= 0, message)
        t |> equal(finished[0], 1,
            "the job the block dispatched finished before its primitive died")
        t |> equal(count_jobque_leaks(), before,
            "the primitive is gone from the tracking list")
        var got = 0
        with_lock_box() $(box) {
            box |> set(IntVal(v = 5))
            box |> get() $(v : IntVal#) {
                got = v.v
            }
        }
        t |> equal(got, 5, "a later lock box stores and reads")
        var popped = 0
        with_channel() $(ch) {
            ch |> push_clone(IntVal(v = 6))
            ch |> try_pop() $(v : IntVal#) {
                popped = v.v
            }
        }
        t |> equal(popped, 6, "a later channel pushes and pops")
        t |> equal(count_jobque_leaks(), before, "and both leave the list as they found it")
        delete finished
    }
}

[test(description = "A panic of a with_channel, with_stream, with_seq_box or with_lock_box block, recovered outside it, waits for the job holding the primitive before the primitive dies and leaves it out of the jobque tracking list, so later primitives work")]
def test_with_block_panic(t : T?) {
    t |> run("with_channel") @(t : T?) {
        check_block_outlives_its_job(t, "the block's own panic") $(var finished : int?) {
            with_channel() $(ch) {
                new_job() @() {
                    hold_then_finish(ch, finished)
                }
                panic("the block's own panic")
            }
        }
    }
    t |> run("with_stream") @(t : T?) {
        check_block_outlives_its_job(t, "the block's own panic") $(var finished : int?) {
            with_stream() $(st) {
                new_job() @() {
                    hold_then_finish(st, finished)
                }
                panic("the block's own panic")
            }
        }
    }
    t |> run("with_seq_box") @(t : T?) {
        check_block_outlives_its_job(t, "the block's own panic") $(var finished : int?) {
            with_seq_box() $(box) {
                new_job() @() {
                    hold_then_finish(box, finished)
                }
                panic("the block's own panic")
            }
        }
    }
    t |> run("with_lock_box") @(t : T?) {
        check_block_outlives_its_job(t, "the block's own panic") $(var finished : int?) {
            with_lock_box() $(box) {
                new_job() @() {
                    hold_then_finish(box, finished)
                }
                panic("the block's own panic")
            }
        }
    }
}

[test(description = "A with_channel or with_wait_group block that ends while a job still holds its primitive raises the deleted-while-being-used panic only after the job released it, and leaves the jobque tracking list as it found it")]
def test_with_block_ending_while_referenced(t : T?) {
    let expected = "synch primitive deleted while being used (ref=1)"
    t |> run("with_channel") @(t : T?) {
        check_block_outlives_its_job(t, expected) $(var finished : int?) {
            with_channel() $(ch) {
                new_job() @() {
                    hold_then_finish(ch, finished)
                }
            }
        }
    }
    t |> run("with_wait_group") @(t : T?) {
        check_block_outlives_its_job(t, expected) $(var finished : int?) {
            with_wait_group() $(wg) {
                new_job() @() {
                    hold_then_finish(wg, finished)
                }
            }
        }
    }
}

//! pushes two items into a fresh channel, runs `drain` on it with a
//! panicking callback, and checks the drained items are freed
def check_drain_panic_frees(t : T?; drain : block<(var ch : Channel?) : void>) {
    with_channel() $(ch) {
        ch |> push_clone(IntVal(v = 1))
        ch |> push_clone(IntVal(v = 2))
        let before = count_jobque_leaks()
        let message = panic_text() {
            invoke(drain, ch)
        }
        t |> success(message != "", "the callback's panic reaches the recover")
        t |> equal(count_jobque_leaks(), before - 2ul, "the drained items are freed")
        t |> equal(ch.total, 0)
    }
}

[test(description = "A panic in a channel gather or gather_ex callback, recovered, frees the items the gather drained, and gather_and_forward still forwards them, so the jobque tracking list holds no drained item")]
def test_channel_gather_panic(t : T?) {
    t |> run("gather") @(t : T?) {
        check_drain_panic_frees(t) $(var ch : Channel?) {
            ch |> gather() $(_v : IntVal#) {
                panic("gather")
            }
        }
    }
    t |> run("gather_ex") @(t : T?) {
        check_drain_panic_frees(t) $(var ch : Channel?) {
            ch |> gather_ex() $(_v : IntVal#; _info : TypeInfo const?; var _ctx : Context) {
                panic("gather_ex")
            }
        }
    }
    t |> run("gather_and_forward") @(t : T?) {
        with_channel() $(src) {
            with_channel() $(dst) {
                src |> push_clone(IntVal(v = 1))
                src |> push_clone(IntVal(v = 2))
                let message = panic_text() {
                    src |> gather_and_forward(dst) $(_v : IntVal#) {
                        panic("gather_and_forward")
                    }
                }
                t |> success(message != "", "the callback's panic reaches the recover")
                t |> equal(src.total, 0)
                t |> equal(dst.total, 2, "the drained items are forwarded")
            }
        }
    }
}

[test(description = "A panic in a stream pop, try_pop, pop_with_timeout or gather block reaches the recover around the call and leaves the stream usable")]
def test_stream_pop_panic(t : T?) {
    with_stream() $(st) {
        let bytes = [1u8]
        for (_ in range(4)) {
            st |> push(bytes)
        }
        let pop_panic = panic_text() {
            st |> pop() $(_view : array<uint8># -const) {
                panic("pop")
            }
        }
        t |> equal(pop_panic, "pop")
        let try_pop_panic = panic_text() {
            st |> try_pop() $(_view : array<uint8># -const) {
                panic("try_pop")
            }
        }
        t |> equal(try_pop_panic, "try_pop")
        let pop_with_timeout_panic = panic_text() {
            st |> pop_with_timeout(100) $(_view : array<uint8># -const) {
                panic("pop_with_timeout")
            }
        }
        t |> equal(pop_with_timeout_panic, "pop_with_timeout")
        t |> equal(st.total, 1)
        let gather_panic = panic_text() {
            st |> gather() $(_view : array<uint8># -const) {
                panic("gather")
            }
        }
        t |> equal(gather_panic, "gather")
        t |> equal(st.total, 0)
        st |> push(bytes)
        t |> equal(st.total, 1, "the stream still takes pushes")
    }
}

//! dispatches a job holding `wg` that panics with "job <tag> panics",
//! and joins it: the panic is in `wg`'s record when this returns
def panic_job_into(var wg : JobStatus?; tag : int) {
    wg |> append(1)
    new_job() @() {
        if (wg != null) {
            panic("job {tag} panics")
        }
        wg |> notify_and_release
    }
    wg |> join
}

[test(description = "Of two nested wait groups, the one whose job panicked raises that job's panic at its own end and the other ends clean, whichever group ends first")]
def test_nested_groups_raise_their_own_job_panic(t : T?) {
    with_job_que() {
        t |> run("the inner group's job panics") @(t : T?) {
            var inner = ""
            let outer = panic_text() {
                with_wait_group() $(_outer) {
                    inner = panic_text() {
                        with_wait_group() $(wg) {
                            panic_job_into(wg, 1)
                        }
                    }
                }
            }
            t |> success(find(inner, "JOB EXCEPTION: job 1 panics") >= 0, inner)
            t |> equal(outer, "", "the outer group ends clean")
        }
        t |> run("the outer group's job panics") @(t : T?) {
            var inner = "unset"
            let outer = panic_text() {
                with_wait_group() $(wg) {
                    panic_job_into(wg, 2)
                    inner = panic_text() {
                        with_wait_group() $(_inner) {}
                    }
                }
            }
            t |> equal(inner, "", "the inner group ends clean")
            t |> success(find(outer, "JOB EXCEPTION: job 2 panics") >= 0, outer)
        }
    }
}

[test(description = "A wait group on a thread whose job has panicked raises that panic on its thread at its end, and a wait group the main thread ends after that panic and before that end ends clean")]
def test_groups_on_two_threads_raise_their_own_job_panic(t : T?) {
    with_job_que() {
        var thread = ""
        var main = "unset"
        with_channel(1) $(panicked) {
            with_channel(1) $(go) {
                with_channel(1) $(result) {
                    new_thread() @() {
                        let message = panic_text() {
                            with_wait_group() $(tg) {
                                panic_job_into(tg, 3)
                                panicked |> push_clone(IntVal(v = 1))
                                panicked |> notify_and_release
                                go |> for_each_clone() $(_v : IntVal#) {}
                                go |> release
                            }
                        }
                        result |> push_clone(IntVal(v = find(message, "job 3 panics") >= 0 ? 1 : 0))
                        result |> notify_and_release
                    }
                    panicked |> for_each_clone() $(_v : IntVal#) {}
                    main = panic_text() {
                        with_wait_group() $(_wg) {}
                    }
                    go |> push_clone(IntVal(v = 1))
                    go |> notify
                    result |> for_each_clone() $(v : IntVal#) {
                        thread = v.v == 1 ? "raised" : "clean"
                    }
                }
            }
        }
        t |> equal(main, "", "the main thread's group, ended after the panic, ends clean")
        t |> equal(thread, "raised", "the thread's group raised its job's panic")
    }
}

[test(description = "A wait group block's own panic drops only its own group's job panic: a job panic another group recorded is raised by that group")]
def test_block_panic_keeps_another_groups_job_panic(t : T?) {
    with_job_que() {
        var inner = ""
        let outer = panic_text() {
            with_wait_group() $(wg) {
                inner = panic_text() {
                    with_wait_group() $(_inner) {
                        panic_job_into(wg, 4)
                        panic("the inner block's own panic")
                    }
                }
            }
        }
        t |> success(find(inner, "the inner block's own panic") >= 0, inner)
        t |> success(find(outer, "JOB EXCEPTION: job 4 panics") >= 0, outer)
    }
}

//! the count of idle pooled fork contexts once the fork a job holds
//! returns - after the worker recorded that job's panic - with `idle`
//! read before the job was dispatched
def idle_after_return(idle : uint64) : uint64 => idle == 0ul ? 1ul : idle

[test(description = "A job that holds no wait group panics into the queue: a wait group that ends after the panic is recorded ends clean, and the with_job_que block raises the panic at its end")]
def test_groupless_job_panic_surfaces_at_the_queue_end(t : T?) {
    var group = "unset"
    var recorded = false
    let queue = panic_text() {
        with_job_que() {
            set_jobque_fork_pool(true, false)
            let idle = context_idle_forks().count
            new_job() @() {
                panic("the lone job's panic")
            }
            for (_ in range(5000)) {
                if (context_idle_forks().count == idle_after_return(idle)) {
                    recorded = true
                    break
                }
                sleep(1u)
            }
            group = panic_text() {
                with_wait_group() $(_wg) {}
            }
        }
    }
    set_jobque_fork_pool(false, false)
    t |> success(recorded, "the job's fork returned, so its panic was recorded first")
    t |> equal(group, "", "the wait group ends clean")
    t |> success(find(queue, "JOB EXCEPTION: the lone job's panic") >= 0, queue)
}

[test(description = "A job that captured two wait groups and panics records its panic in both: each raises it at its own end")]
def test_job_capturing_two_groups_panics_into_both(t : T?) {
    with_job_que() {
        var inner = ""
        let outer = panic_text() {
            with_wait_group() $(a) {
                inner = panic_text() {
                    with_wait_group() $(b) {
                        a |> append(1)
                        b |> append(1)
                        new_job() @() {
                            if (a != null && b != null) {
                                panic("the shared job's panic")
                            }
                            a |> notify_and_release
                            b |> notify_and_release
                        }
                        b |> join
                    }
                }
                a |> join
            }
        }
        t |> success(find(inner, "JOB EXCEPTION: the shared job's panic") >= 0, inner)
        t |> success(find(outer, "JOB EXCEPTION: the shared job's panic") >= 0, outer)
    }
}

[test(description = "A job panic recorded in a group made by job_status_create is raised by job_status_remove, after the group is gone")]
def test_created_group_raises_its_job_panic_at_removal(t : T?) {
    with_job_que() {
        let before = count_jobque_leaks()
        var status = job_status_create()
        panic_job_into(status, 5)
        let message = panic_text() {
            unsafe(job_status_remove(status))
        }
        t |> success(find(message, "JOB EXCEPTION: job 5 panics") >= 0, message)
        t |> equal(count_jobque_leaks(), before, "the group is gone from the tracking list")
    }
}

//! the panic fixture's exit code and output, in `mode`
def run_panic_fixture(mode : string; var output : string&) : int {
    var args <- [get_host_binary(), "-dasroot", get_das_root(), "-no-module-cache",
        "{get_das_root()}/tests/jobque/_fixture_panic_parked_job.das"]
    if (!empty(mode)) {
        args |> push("--")
        args |> push(mode)
    }
    return run_and_capture(args, output, 60.0)
}

[test(description = "A panic in main with a job or a detached thread still parked on a channel exits with the panic code -2 instead of hanging the teardown, and a panic with nothing running tears down as before with the same code, proven by child runs", timeout = 1200)]
def panic_with_a_parked_job_exits(t : T?) {
    let panicCode = get_running_platform_name() == "windows" ? -2 : 254
    for (mode in ["", "thread"]) {
        t |> run(empty(mode) ? "a parked que job" : "a parked detached thread") @(t : T?) {
            var output : string
            let result = run_panic_fixture(mode, output)
            t |> equal(result, panicCode, output)
            t |> success(contains(output, "EXCEPTION: boom"), output)
            t |> success(contains(output, "exiting without teardown"), output)
        }
    }
    t |> run("nothing running: the regular teardown, no early exit") @(t : T?) {
        var output : string
        let result = run_panic_fixture("clean", output)
        t |> equal(result, panicCode, output)
        t |> success(contains(output, "EXCEPTION: boom"), output)
        t |> success(!contains(output, "exiting without teardown"), output)
    }
}

[test(description = "A with_wait_group or with_channel block that panics, or a with_lock_box block that ends clean, while a reference it took is never released exits the process with the panic code -2 at the drain deadline, naming the held reference, instead of recovering or hanging, proven by child runs", timeout = 1200)]
def panic_with_a_held_wait_group_exits(t : T?) {
    let panicCode = get_running_platform_name() == "windows" ? -2 : 254
    let cases <- [
        ("held", "with_job_status: the block panicked (boom", "wait group"),
        ("held_channel", "with_channel: the block panicked (boom", "channel"),
        ("held_clean", "with_lock_box: the block ended and", "lock box")]
    for (c in cases) {
        t |> run(c._0) @(t : T?) {
            var output : string
            let result = run_panic_fixture(c._0, output)
            t |> equal(result, panicCode, output)
            t |> success(contains(output, c._1), output)
            t |> success(contains(output, "1 reference(s) to its {c._2} are still held"), output)
            t |> success(!contains(output, "recovered past a held {c._2}"), output)
        }
    }
}

[test(description = "A panic recovered out of each block the job queue runs under a lock box's, a channel's or a stream's lock, or under a jobserver token, leaves the lock and the token free: the next call on the same primitive returns, a panicked grab leaves the box full, a panicked update stores nothing, and no primitive stays tracked, proven by a child run that a held lock would hang past its timeout", timeout = 1200)]
def panic_in_a_locked_block_frees_the_lock(t : T?) {
    var output : string
    let result = run_panic_fixture("relock", output)
    t |> equal(result, 0, output)
    let expected = [
        "RELOCK get 2",
        "RELOCK grab true true 7",
        "RELOCK update 4",
        "RELOCK update_empty false",
        "RELOCK pop 1",
        "RELOCK try_pop 1",
        "RELOCK pop_with_timeout 1",
        "RELOCK channel_peek 1",
        "RELOCK stream_peek 1",
        "RELOCK token true",
        "RELOCK leaks 0"]
    for (line in expected) {
        t |> success(contains(output, line), "{line} in: {output}")
    }
}
