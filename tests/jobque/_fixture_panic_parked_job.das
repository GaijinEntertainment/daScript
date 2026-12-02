options gen2
require daslib/jobque_boost
require daslib/fio
require daslib/clargs
require daslib/rtti

// The child for the panic-teardown tests in test_jobque_edge.das,
// and the root modules/dasLLVM/tests/llvm_exe.das builds as an
// exe. The first argument picks what main leaves running when it
// panics - the shutdown that would have stopped it never runs:
//   (none)   a persistent que whose one job never returns, like a
//            serving slot's worker loop waiting for work
//   thread   a detached new_thread that never returns
//   clean    nothing - the panic finds no job and no thread
//   held     no que: a with_wait_group block takes a reference it
//            never releases, then panics inside a try/recover - the
//            group cannot be outlived, so the process exits at the
//            deadline instead of recovering
//   held_channel  the same with a with_channel block
//   held_clean    a with_lock_box block that ends without a panic
//            while a reference it took is still held
// The process exits with -2 in each of these. One more mode exits 0:
//   relock   a panic in every block the job queue runs under a
//            primitive's lock or a jobserver token, each recovered,
//            then the next call on that primitive; prints a RELOCK
//            line per call, and hangs if a lock is left held
// The parked worker waits on a sleep, not a channel: a `with_channel`
// scope a panic unwinds out of waits for every reference first.
struct IntVal {
    v : int
}

def relock_lock_box() {
    with_lock_box() $(box) {
        box |> set(IntVal(v = 1))
        try {
            box |> get() $(_v : IntVal#) {
                panic("get")
            }
        } recover {}
        box |> set(IntVal(v = 2))
        var got = 0
        box |> get() $(v : IntVal#) {
            got = v.v
        }
        print("RELOCK get {got}\n")
    }
    with_lock_box() $(box) {
        var stored = IntVal(v = 7)
        box |> fill(stored)
        try {
            box |> grab() $(var _v : IntVal) {
                panic("grab")
            }
        } recover {}
        let full = !box.isReady
        var got = 0
        let grabbed = box |> grab() $(var v : IntVal) {
            got = v.v
        }
        print("RELOCK grab {full} {grabbed} {got}\n")
    }
    with_lock_box() $(box) {
        box |> set(IntVal(v = 3))
        try {
            box |> update() $(var v : IntVal#) {
                v.v = 4
                panic("update")
            }
        } recover {}
        var got = 0
        box |> get() $(v : IntVal#) {
            got = v.v
        }
        print("RELOCK update {got}\n")
    }
    with_lock_box() $(box) {
        try {
            box |> update() $(var _v : IntVal#) {
                panic("update")
            }
        } recover {}
        let found = box |> get() $(_v : IntVal#) {}
        print("RELOCK update_empty {found}\n")
    }
}

//! pushes `pushes` items into a fresh channel, recovers the panic of
//! `op` on it, and prints how many items the channel then holds
def relock_channel_case(name : string; pushes : int; op : block<(var ch : Channel?) : void>) {
    with_channel() $(ch) {
        for (i in range(pushes)) {
            ch |> push_clone(IntVal(v = i))
        }
        try {
            invoke(op, ch)
        } recover {}
        print("RELOCK {name} {ch.total}\n")
    }
}

def relock_channel() {
    relock_channel_case("pop", 2) $(var ch : Channel?) {
        _builtin_channel_pop(ch) $(_vd) {
            panic("pop")
        }
    }
    relock_channel_case("try_pop", 2) $(var ch : Channel?) {
        ch |> try_pop() $(_v : IntVal#) {
            panic("try_pop")
        }
    }
    relock_channel_case("pop_with_timeout", 2) $(var ch : Channel?) {
        ch |> pop_with_timeout(100) $(_v : IntVal#) {
            panic("pop_with_timeout")
        }
    }
    relock_channel_case("channel_peek", 1) $(var ch : Channel?) {
        ch |> peek() $(_v : IntVal#) {
            panic("peek")
        }
    }
}

def relock_stream_and_token() {
    with_stream() $(st) {
        let bytes = [10u8]
        st |> push(bytes)
        try {
            st |> peek() $(_view : array<uint8># -const) {
                panic("peek")
            }
        } recover {}
        print("RELOCK stream_peek {st.total}\n")
    }
    with_jobserver(1) $(js) {
        try {
            with_jobserver_token(js) {
                panic("token")
            }
        } recover {}
        var again = false
        with_jobserver_token(js) {
            again = true
        }
        print("RELOCK token {again}\n")
    }
}

//! a panic recovered out of each block run under a lock or a token,
//! then the next call on the same primitive
def relock_after_panics() {
    let before = count_jobque_leaks()
    relock_lock_box()
    relock_channel()
    relock_stream_and_token()
    print("RELOCK leaks {int64(count_jobque_leaks()) - int64(before)}\n")
}

//! runs `blk` - a with_* block that takes a reference it never
//! releases - and says so if the process recovers past it
def held(noun : string; blk : block<() : void>) : int {
    try {
        invoke(blk)
    } recover {
        print("recovered past a held {noun}\n")
    }
    return 0
}

def park_forever() {
    while (true) {
        sleep(10u)
    }
}

[export]
def main : int {
    let args <- get_cli_arguments()
    let mode = empty(args) ? "job" : args[0]
    if (mode == "clean") {
        panic("boom")
    }
    if (mode == "held") {
        return held("wait group") {
            with_wait_group() $(wg) {
                wg |> add_ref
                panic("boom")
            }
        }
    }
    if (mode == "held_channel") {
        return held("channel") {
            with_channel() $(ch) {
                ch |> add_ref
                panic("boom")
            }
        }
    }
    if (mode == "held_clean") {
        return held("lock box") {
            with_lock_box() $(box) {
                box |> add_ref
            }
        }
    }
    if (mode == "relock") {
        relock_after_panics()
        return 0
    }
    create_job_que()
    if (mode == "thread") {
        new_thread() <| @ {
            park_forever()
        }
    } else {
        new_job() @() {
            park_forever()
        }
    }
    sleep(100u)
    panic("boom")
}
