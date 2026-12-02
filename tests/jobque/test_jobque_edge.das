options gen2
options no_unused_function_arguments = false
options no_unused_block_arguments = false
require dastest/testing_boost public
require daslib/jobque_boost
require daslib/fio
require daslib/rtti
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

[test(description = "A job's panic recorded while a with_job_que block runs is dropped when the block itself panics: one panic reaches the recover around the block, the queue is released, and the next with_job_que block ends clean")]
def test_block_panic_drops_a_recorded_job_panic(t : T?) {
    var recovered = false
    try {
        with_job_que() {
            var status = job_status_create()
            status |> append(1)
            new_job() @() {
                //! the worker records the panic, then notifies the
                //! captured status for the job
                if (status != null) {
                    panic("the job's panic")
                }
                status |> notify_and_release
            }
            status |> join
            unsafe(job_status_remove(status))
            panic("the block's own panic")
        }
    } recover {
        recovered = true
    }
    t |> success(recovered, "the block's panic reaches the recover around it")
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

//! runs `open` - a with_* block that dispatches a job holding its
//! primitive, then panics - under a try/recover, and checks the job
//! finished before the primitive died, the tracking list is back
//! where it was, and a lock box and a channel opened after it work
def check_block_panic_outlives_its_job(t : T?; open : block<(var finished : int?) : void>) {
    with_job_que() {
        let before = count_jobque_leaks()
        var finished : array<int>
        finished |> resize(1)
        var caught = false
        try {
            invoke(open, unsafe(addr(finished[0])))
        } recover {
            caught = true
        }
        t |> success(caught, "the block's panic reaches the recover around it")
        t |> equal(finished[0], 1,
            "the job the block dispatched finished before its primitive died")
        t |> equal(count_jobque_leaks(), before,
            "the panicked primitive is gone from the tracking list")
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

[test(description = "A panic of a with_channel block, recovered outside it, waits for the job holding the channel before the channel dies and leaves no channel in the jobque tracking list, so later primitives work")]
def test_with_channel_block_panic(t : T?) {
    check_block_panic_outlives_its_job(t) $(var finished : int?) {
        with_channel() $(ch) {
            new_job() @() {
                sleep(100u)
                *finished = 1
                ch |> release
            }
            panic("the channel block's own panic")
        }
    }
}

[test(description = "A panic of a with_stream block, recovered outside it, waits for the job holding the stream before the stream dies and leaves no stream in the jobque tracking list, so later primitives work")]
def test_with_stream_block_panic(t : T?) {
    check_block_panic_outlives_its_job(t) $(var finished : int?) {
        with_stream() $(st) {
            new_job() @() {
                sleep(100u)
                *finished = 1
                st |> release
            }
            panic("the stream block's own panic")
        }
    }
}

[test(description = "A panic of a with_seq_box block, recovered outside it, waits for the job holding the box before the box dies and leaves no seq box in the jobque tracking list, so later primitives work")]
def test_with_seq_box_block_panic(t : T?) {
    check_block_panic_outlives_its_job(t) $(var finished : int?) {
        with_seq_box() $(box) {
            new_job() @() {
                sleep(100u)
                *finished = 1
                box |> seq_box_release
            }
            panic("the seq box block's own panic")
        }
    }
}

[test(description = "A panic of a with_lock_box block, recovered outside it, waits for the job holding the box before the box dies and leaves no lock box in the jobque tracking list, so later primitives work")]
def test_with_lock_box_block_panic(t : T?) {
    check_block_panic_outlives_its_job(t) $(var finished : int?) {
        with_lock_box() $(box) {
            new_job() @() {
                sleep(100u)
                *finished = 1
                box |> release
            }
            panic("the lock box block's own panic")
        }
    }
}

[test(description = "A with_channel or with_wait_group block that ends while a job still holds its primitive raises the deleted-while-being-used panic only after the job released it, and leaves the jobque tracking list as it found it")]
def test_with_block_ending_while_referenced(t : T?) {
    t |> run("with_channel") @(t : T?) {
        check_ended_while_referenced(t) $(var finished : int?) {
            with_channel() $(ch) {
                new_job() @() {
                    sleep(100u)
                    *finished = 1
                    ch |> release
                }
            }
        }
    }
    t |> run("with_wait_group") @(t : T?) {
        check_ended_while_referenced(t) $(var finished : int?) {
            with_wait_group() $(wg) {
                new_job() @() {
                    sleep(100u)
                    *finished = 1
                    wg |> release
                }
            }
        }
    }
}

//! runs `open` - a with_* block that dispatches a job holding its
//! primitive and ends without waiting for it - under a try/recover
def check_ended_while_referenced(t : T?; open : block<(var finished : int?) : void>) {
    with_job_que() {
        let before = count_jobque_leaks()
        var finished : array<int>
        finished |> resize(1)
        var message = ""
        try {
            invoke(open, unsafe(addr(finished[0])))
        } recover {
            message = clone_string(this_context().last_exception)
        }
        let expected = "synch primitive deleted while being used (ref=1)"
        t |> success(find(message, expected) >= 0, message)
        t |> equal(finished[0], 1, "the job released the primitive before the block's panic")
        t |> equal(count_jobque_leaks(), before, "the primitive is gone from the tracking list")
        delete finished
    }
}

[test(description = "A panic in a channel gather or gather_ex callback, recovered, frees the items the gather drained, and gather_and_forward still forwards them, so the jobque tracking list holds no drained item")]
def test_channel_gather_panic(t : T?) {
    t |> run("gather") @(t : T?) {
        with_channel() $(ch) {
            ch |> push_clone(IntVal(v = 1))
            ch |> push_clone(IntVal(v = 2))
            let before = count_jobque_leaks()
            try {
                ch |> gather() $(_v : IntVal#) {
                    panic("gather")
                }
            } recover {}
            t |> equal(count_jobque_leaks(), before - 2ul, "the drained items are freed")
            t |> equal(ch.total, 0)
        }
    }
    t |> run("gather_ex") @(t : T?) {
        with_channel() $(ch) {
            ch |> push_clone(IntVal(v = 1))
            ch |> push_clone(IntVal(v = 2))
            let before = count_jobque_leaks()
            try {
                ch |> gather_ex() $(_v : IntVal#; _info : TypeInfo const?; var _ctx : Context) {
                    panic("gather_ex")
                }
            } recover {}
            t |> equal(count_jobque_leaks(), before - 2ul, "the drained items are freed")
            t |> equal(ch.total, 0)
        }
    }
    t |> run("gather_and_forward") @(t : T?) {
        with_channel() $(src) {
            with_channel() $(dst) {
                src |> push_clone(IntVal(v = 1))
                src |> push_clone(IntVal(v = 2))
                try {
                    src |> gather_and_forward(dst) $(_v : IntVal#) {
                        panic("gather_and_forward")
                    }
                } recover {}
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
        var caught = 0
        try {
            st |> pop() $(_view : array<uint8># -const) {
                panic("pop")
            }
        } recover {
            caught++
        }
        try {
            st |> try_pop() $(_view : array<uint8># -const) {
                panic("try_pop")
            }
        } recover {
            caught++
        }
        try {
            st |> pop_with_timeout(100) $(_view : array<uint8># -const) {
                panic("pop_with_timeout")
            }
        } recover {
            caught++
        }
        t |> equal(st.total, 1)
        try {
            st |> gather() $(_view : array<uint8># -const) {
                panic("gather")
            }
        } recover {
            caught++
        }
        t |> equal(caught, 4)
        t |> equal(st.total, 0)
        st |> push(bytes)
        t |> equal(st.total, 1, "the stream still takes pushes")
    }
}
