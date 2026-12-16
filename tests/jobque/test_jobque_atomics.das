options gen2
options no_unused_function_arguments = false
options no_unused_block_arguments = false

require dastest/testing_boost public
require jobque
require daslib/jobque_boost
require daslib/fio
require strings

[test(description = "with_atomic32 scopes an atomic through set, get, inc and dec, starting at 0 and holding negative and large values")]
def test_atomic32_with(t : T?) {
    t |> run("with_atomic32 set/get") @(t : T?) {
        with_atomic32() $(ch) {
            ch |> set(13)
            t |> equal(13, ch |> get)
        }
    }
    t |> run("with_atomic32 inc/dec") @(t : T?) {
        with_atomic32() $(ch) {
            ch |> set(0)
            t |> equal(1, ch |> inc)
            t |> equal(2, ch |> inc)
            t |> equal(3, ch |> inc)
            t |> equal(2, ch |> dec)
            t |> equal(1, ch |> dec)
            t |> equal(0, ch |> dec)
        }
    }
    t |> run("with_atomic32 initial value is 0") @(t : T?) {
        with_atomic32() $(ch) {
            t |> equal(0, ch |> get)
        }
    }
    t |> run("with_atomic32 negative values") @(t : T?) {
        with_atomic32() $(ch) {
            ch |> set(-5)
            t |> equal(-5, ch |> get)
            t |> equal(-4, ch |> inc)
            t |> equal(-5, ch |> dec)
        }
    }
    t |> run("with_atomic32 large values") @(t : T?) {
        with_atomic32() $(ch) {
            ch |> set(int(0x7FFFFFFF))
            t |> equal(int(0x7FFFFFFF), ch |> get)
        }
    }
    t |> run("with_atomic32 overwrite") @(t : T?) {
        with_atomic32() $(ch) {
            ch |> set(10)
            t |> equal(10, ch |> get)
            ch |> set(20)
            t |> equal(20, ch |> get)
            ch |> set(30)
            t |> equal(30, ch |> get)
        }
    }
}

[test(description = "A manually created atomic64 starts at 0, round-trips set/get and holds large values until removed")]
def test_atomic64_manual(t : T?) {
    t |> run("atomic64 create/set/get/remove") @(t : T?) {
        var ch = atomic64_create()
        ch |> set(13l)
        t |> equal(13l, ch |> get)
        t |> equal(14l, ch |> inc)
        t |> equal(13l, ch |> dec)
        unsafe(atomic64_remove(ch))
    }
    t |> run("atomic64 initial value is 0") @(t : T?) {
        var ch = atomic64_create()
        t |> equal(0l, ch |> get)
        unsafe(atomic64_remove(ch))
    }
    t |> run("atomic64 large values") @(t : T?) {
        var ch = atomic64_create()
        ch |> set(1000000000000l)
        t |> equal(1000000000000l, ch |> get)
        unsafe(atomic64_remove(ch))
    }
}

[test(description = "with_atomic64 scopes an atomic64 through set, get, inc and dec and keeps negative values")]
def test_atomic64_with(t : T?) {
    t |> run("with_atomic64 set/get/inc/dec") @(t : T?) {
        with_atomic64() $(ch) {
            ch |> set(100l)
            t |> equal(100l, ch |> get)
            t |> equal(101l, ch |> inc)
            t |> equal(102l, ch |> inc)
            t |> equal(101l, ch |> dec)
        }
    }
    t |> run("with_atomic64 negative values") @(t : T?) {
        with_atomic64() $(ch) {
            ch |> set(-100l)
            t |> equal(-100l, ch |> get)
            t |> equal(-99l, ch |> inc)
        }
    }
}

[test(description = "A manually created atomic32 round-trips set and get and is removed cleanly")]
def test_atomic32_manual(t : T?) {
    t |> run("atomic32 create/set/get/remove") @(t : T?) {
        var ch = atomic32_create()
        ch |> set(42)
        t |> equal(42, ch |> get)
        t |> equal(43, ch |> inc)
        t |> equal(42, ch |> dec)
        unsafe(atomic32_remove(ch))
    }
}

[test(description = "atomic32 and atomic64 survive a create, set, get and remove cycle")]
def test_lpipe(t : T?) {
    t |> run("atomic32") @(t : T?) {
        with_atomic32() $(ch) {
            ch |> set(13)
            t |> equal(13, ch |> get)
            t |> equal(14, ch |> inc)
            t |> equal(13, ch |> dec)
        }
    }
    t |> run("atomic64") @(t : T?) {
        var ch = atomic64_create()
        ch |> set(13l)
        t |> equal(13l, ch |> get)
        t |> equal(14l, ch |> inc)
        t |> equal(13l, ch |> dec)
        unsafe(atomic64_remove(ch))
    }
}

[test(description = "spin_wait_word answers true once the word differs from the value it had - at once, or when another thread stores it - and false at its limit while the word holds", timeout = 1200)]
def test_spin_wait_word(t : T?) {
    t |> run("a word that already differs") @(t : T?) {
        var word = 7u
        var pword = unsafe(addr(word))
        t |> success(unsafe(spin_wait_word(pword, 0u, 0)))
    }
    t |> run("a word that holds ends the wait at the limit") @(t : T?) {
        var word = 7u
        var pword = unsafe(addr(word))
        t |> success(!unsafe(spin_wait_word(pword, 7u, 0)),
            "no limit: the wait ends after its first spin")
        let t0 = ref_time_ticks()
        t |> success(!unsafe(spin_wait_word(pword, 7u, 20000)))
        t |> success(get_time_usec(t0) >= 20000, "the limit is waited out")
    }
    t |> run("a word another thread stores") @(t : T?) {
        var word = 0u
        var pword = unsafe(addr(word))
        with_job_que() {
            with_job_status(1) $(done) {
                new_thread() <| @capture(= pword, = done) {
                    sleep(20u)
                    unsafe(store_word(pword, 1u))
                    done |> notify_and_release()
                }
                t |> success(unsafe(spin_wait_word(pword, 0u, 10_000_000)))
                done |> join()
            }
        }
        t |> equal(1u, word)
    }
}

[test(description = "A process word a thread's context stores is the value this context reads, and a slot outside 0..15 panics naming the slot")]
def test_process_word(t : T?) {
    t |> run("a word a thread's context stores reaches this context") @(t : T?) {
        process_word_set(15, 0)
        with_job_que() {
            with_job_status(1) $(done) {
                new_thread() <| @capture(= done) {
                    process_word_set(15, 42)
                    done |> notify_and_release()
                }
                done |> join()
            }
        }
        t |> equal(42, process_word(15))
        process_word_set(15, 0)
    }
    t |> run("a slot outside the table panics") @(t : T?) {
        let high = panic_text() {
            let _w = process_word(16)
        }
        t |> success(find(high, "slot 16") >= 0, "a read past the table names the slot: {high}")
        let low = panic_text() {
            let _w = process_word(-1)
        }
        t |> success(find(low, "slot -1") >= 0, "a negative slot names the slot: {low}")
        let store = panic_text() {
            process_word_set(16, 0)
        }
        t |> success(find(store, "slot 16") >= 0, "a store past the table names the slot: {store}")
    }
}
