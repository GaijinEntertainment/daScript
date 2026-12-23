options gen2
options persistent_heap

require dastest/testing_boost public
require daslib/jobque_boost
require daslib/runtime_memory

let ROUNDS = 8
let LEFT_BEHIND_BYTES = 100000

[test(description = "A pooled fork starts its next job without counting the heap bytes the job before it left behind")]
def test_pooled_fork_forgets_the_last_jobs_bytes(t : T?) {
    var used_at_start : uint64[ROUNDS]
    set_jobque_threads(2)
    for (round in range(ROUNDS)) {
        var slot = unsafe(addr(used_at_start[round]))
        with_job_que() {
            set_jobque_fork_pool(true, true)
            parallel_for(0, 1, 1) $(_first, _last, done) {
                *slot = heap_bytes_allocated()
                var left_behind : array<uint8>
                left_behind |> resize(LEFT_BEHIND_BYTES)
                done |> notify_and_release
            }
        }
    }
    t |> equal(context_idle_forks().count, 1ul, "one pooled fork served every round")
    set_jobque_fork_pool(false, false)
    set_jobque_threads(0)
    for (round, used in count(), used_at_start) {
        t |> success(used < uint64(LEFT_BEHIND_BYTES), "round {round} starts at {used:d} bytes")
    }
}
