options gen2
options stack = 524288
options _dasllama_internal = true

require dastest/testing_boost public
require openai_server
require dasllama/dasllama_core
require dasllama/dasllama_par
require daslib/jobque_boost
require daslib/json_boost

struct WorkerCheck {
    passed : bool
}

[test(description = "the media worker enables its fork pool, dispatches parallel work and preserves the shared queue policy", timeout = 1200)]
def test_media_worker_dispatch(t : T?) {
    with_job_que() {
        setup_dasllama_jobque()
        set_jobque_team_mode(false)
        with_channel(1) $(var channel) {
            new_thread() <| @capture(= channel) {
                var passed = false
                try {
                    configure_media_worker_dispatch(false)
                    let before = get_disp_count()
                    maybe_parallel_for(0, 4096, 4) $(rb, re) {
                        if (rb > re) { panic("Invalid dispatch bounds") }
                    }
                    passed = get_jobque_fork_pool() && get_disp_count() > before && !get_jobque_team_mode()
                } recover {
                    passed = false
                }
                channel |> push_clone(WorkerCheck(passed = passed))
                channel |> notify_and_release()
            }
            channel |> for_each_clone() $(result : WorkerCheck#) {
                t |> success(result.passed, "worker enables its fork pool, dispatches, and preserves the shared queue policy")
            }
        }
    }
}

[test(description = "a request that names a seed keeps it, and requests that name none each draw a non-zero seed of their own")]
def test_request_seed(t : T?) {
    var asked = JV((seed = 7))
    t |> equal(request_seed(asked), 7)
    var plain = JV((temperature = 1.0))
    let first = request_seed(plain)
    let second = request_seed(plain)
    t |> success(first != 0 && second != 0, "a drawn seed is never the 0 that means unset")
    t |> success(first != second, "two requests with no seed draw differently: {first} and {second}")
    unsafe {
        delete asked
        delete plain
    }
}
