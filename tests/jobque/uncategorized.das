options gen2

require dastest/testing_boost public
require jobque
require daslib/jobque_boost
require math
require daslib/fio
require daslib/clargs
require daslib/strings_boost
require daslib/runtime_memory

struct PinResult {
    here : int
    target : int
    seen : int
    here_pinned : bool
    negative_pinned : bool
    past_top_pinned : bool
    absent_pinned : bool
    target_pinned : bool
    hinted : bool
}

[test(description = "The current processor index is -1 or valid; on a dedicated thread a hard pin to the current processor is taken, an index outside the range and a processor the box does not have are refused, only Windows takes a hint, and a hard pin to another processor that the OS takes moves the thread; with no processor index every request is taken on macOS only")]
def test_current_thread_affinity(t : T?) {
    t |> run("processor index is -1 or a valid index") @@(t : T?) {
        let cpu = get_current_processor()
        t |> success(cpu >= -1, "index {cpu}")
    }
    t |> run("pin requests on a dedicated thread") @@(t : T?) {
        with_job_que() {
            let processors = clamp(get_total_hw_threads(), 1, 64)
            with_channel(1) $(ch) {
                new_thread() @() {
                    let here = get_current_processor()
                    let target = (here + 1) % processors
                    var r = PinResult(here = here, target = target)
                    r.here_pinned = set_current_thread_affinity(here, true)
                    r.negative_pinned = set_current_thread_affinity(-1, true)
                    r.past_top_pinned = set_current_thread_affinity(1000000, true)
                    r.absent_pinned = set_current_thread_affinity(1023, true)
                    r.target_pinned = set_current_thread_affinity(target, true)
                    var acc = 0
                    for (i in range(100000)) {
                        acc += i & 7
                    }
                    feint("{acc}")
                    r.seen = get_current_processor()
                    r.hinted = set_current_thread_affinity(target, false)
                    ch |> push_clone(r)
                    ch |> notify_and_release
                }
                var got : PinResult
                ch |> for_each_clone() $(r : PinResult#) {
                    got := r
                }
                let platform = get_running_platform_name()
                if (got.here < 0) {
                    let qos = platform == "darwin"
                    t |> equal(got.here_pinned, qos, "{platform}: a hard request")
                    t |> equal(got.hinted, qos, "{platform}: a hint")
                    return
                }
                t |> success(got.here_pinned, "a hard pin to the current processor is taken")
                t |> success(!got.negative_pinned, "a negative index is refused")
                t |> success(!got.past_top_pinned, "an index past the top is refused")
                t |> success(!got.absent_pinned, "a pin to an absent processor is refused")
                t |> equal(got.hinted, platform == "windows", "only Windows takes a hint")
                if (got.target == got.here) {
                    t |> skip("one processor: nowhere to move")
                    return
                }
                if (!got.target_pinned) {
                    t |> skip("the OS refused a pin to processor {got.target}")
                    return
                }
                t |> equal(got.seen, got.target, "on {got.target} after a pinned loop")
            }
        }
    }
}

[test(description = "A thread loop collects its garbage at a native boundary, proven by a child run printing THREAD_LOOP_COLLECT_OK", timeout = 1200)]
def thread_steps_collect_at_a_native_boundary(t : T?) {
    var output : string
    let result = run_and_capture([get_host_binary(), "-dasroot", get_das_root(),
            "{get_das_root()}/tests/jobque/_fixture_thread_loop_collect.das"], output, 30.0)
    t |> equal(result, 0, output)
    t |> success(contains(output, "THREAD_LOOP_COLLECT_OK"), output)
}

[test(description = "context_memory counts an owned 1 MB allocation while it lives and releases it after delete")]
def test_context_memory_tracks_owned_allocations(t : T?) {
    let before = context_memory()
    var data : array<uint8>; resize(data, 1048576)
    let during = context_memory()
    t |> success(during.heap_used >= before.heap_used + 1048576ul)
    t |> success(during.heap_reserved >= during.heap_used)
    t |> success(during.strings_reserved >= during.strings_used)
    t |> success(during.stack > 0ul)
    delete data
    t |> success(context_memory().heap_used < during.heap_used)
    if (get_running_platform_name() == "emscripten") {
        let allocator = native_allocator_stats(); let extent = native_allocator_extent()
        t |> success(allocator.x > 0ul && extent.y > extent.x)
        t |> success(allocator.x + allocator.y <= extent.y - extent.x)
        t |> success(during.native_stack > 0ul)
    } else {
        t |> equal(native_allocator_stats(), urange64(0ul, 0ul))
    }
}

var owned_global_memory : int[128]
[test(description = "An idle fork context accounts its memory apart from its owner")]
def test_idle_fork_memory_is_separate_from_owner(t : T?) {
    owned_global_memory[0] = 42
    t |> equal(context_idle_forks().count, 0ul)
    set_jobque_threads(2)
    var results : array<int>; resize(results, 8)
    var destination = unsafe(addr(results[0]))
    with_job_que() {
        set_jobque_fork_pool(true, true)
        parallel_for(0, 8, 2) $(first, last, done) {
            var payload : array<uint8>; resize(payload, 4096)
            for (i in range(first, last)){unsafe(destination[i]) = i + length(payload)}
            delete payload
            done |> notify_and_release
        }
    }
    let idle = context_idle_forks()
    t |> success(idle.count > 0ul)
    t |> success(idle.memory.stack >= idle.count * 16384ul)
    t |> equal(idle.memory.globals, idle.count * context_memory().globals)
    t |> success(idle.memory.globals > 0ul)
    t |> equal(owned_global_memory[0], 42)
    t |> success(idle.memory.heap_reserved >= idle.memory.heap_used)
    t |> success(idle.memory.strings_reserved >= idle.memory.strings_used)
    t |> equal(idle.memory.native_stack, 0ul, "fork contexts are not native threads")
    for (v, i in results, count()){t |> equal(v, i + 4096)}
    delete results; set_jobque_threads(0)
}

struct ArgCount {
    count : int
}

def argument_count() : int => length(get_command_line_arguments())

[test(description = "with_argv replaces the command line for the calling thread only: a job started inside the block still reads the process arguments, and nested blocks restore the outer one")]
def test_with_argv_is_per_thread(t : T?) {
    let process_count = argument_count()
    let outer <- [for (i in range(process_count + 2)); "outer{i}"]
    let inner <- [for (i in range(process_count + 5)); "inner{i}"]
    var seen_by_job = -1
    with_argv(outer) {
        t |> equal(process_count + 2, argument_count(), "the block's thread reads its own")
        with_argv(inner) {
            t |> equal(process_count + 5, argument_count(), "a nested block reads the inner ones")
        }
        t |> equal(process_count + 2, argument_count(), "the nested block restored the outer")
        with_job_que() {
            with_channel(1) $(ch) {
                with_wait_group(1) $(wg) {
                    new_job() @() {
                        ch |> push_clone(ArgCount(count = argument_count()))
                        ch |> notify_and_release
                        wg |> done
                    }
                }
                ch |> for_each_clone() $(val : ArgCount#) {
                    seen_by_job = val.count
                }
            }
        }
    }
    t |> equal(process_count, seen_by_job, "a job started inside the block reads the process ones")
    t |> equal(process_count, argument_count(), "leaving the block restores the process arguments")
}
