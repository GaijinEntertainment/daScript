options gen2
options persistent_heap

require dastest/testing_boost
require daslib/jobque_boost
require math

// Fork/join dispatch tax in isolation — the empty parallel_for round trip — across the jobque
// dispatch knobs (worker spin-before-park, batched dispatch). This is the instrument for jobque
// dispatch work: end-to-end LLM decode folds in DRAM/thermal/model noise and cannot attribute a
// dispatch change. ns/op = ONE job's share of a round trip (chunk_size = job count).
// Pin the worker count with DAS_JOBQUE_THREADS when recording numbers.
//
//   bin/daslang -jit dastest/dastest.das -- --bench --test benchmarks/core/jobque/dispatch.das

let SPIN_US = 200

def fork_join_round(nj : int) {
    parallel_for(0, nj, nj) $(_rb, _re, wg) {
        wg |> notify_and_release
    }
}

def team_round(nj : int) {
    team_parallel_for(0, nj, nj) <| @(_rb : int; _re : int) {
    }
}

def bench_modes(b : B?; nj : int) {
    set_jobque_worker_spin(0)
    set_jobque_batch_dispatch(false)
    b |> run("fork_join/{nj}/base", nj) {
        fork_join_round(nj)
    }
    set_jobque_worker_spin(SPIN_US)
    b |> run("fork_join/{nj}/spin", nj) {
        fork_join_round(nj)
    }
    set_jobque_worker_spin(0)
    set_jobque_batch_dispatch(true)
    b |> run("fork_join/{nj}/batch", nj) {
        fork_join_round(nj)
    }
    set_jobque_worker_spin(SPIN_US)
    b |> run("fork_join/{nj}/spin_batch", nj) {
        fork_join_round(nj)
    }
    // team dispatch (#3368): one lambda clone per worker, chunks self-served off one atomic —
    // the candidate default for the model runners; measured here against the fifo fork/join
    set_jobque_batch_dispatch(false)
    set_jobque_worker_spin(0)
    b |> run("team/{nj}/base", nj) {
        team_round(nj)
    }
    set_jobque_worker_spin(SPIN_US)
    b |> run("team/{nj}/spin", nj) {
        team_round(nj)
    }
    set_jobque_worker_spin(0)
}

[benchmark]
def jobque_dispatch(b : B?) {
    with_job_que() {
        set_jobque_fork_pool(true, true)    // the pure fork/join compute configuration (dasLLAMA-style)
        bench_modes(b, min(8, get_total_hw_jobs()))
        if (get_total_hw_jobs() > 8) {
            bench_modes(b, get_total_hw_jobs())
        }
    }
}

def work_round(nj, iters : int) {
    parallel_for(0, nj, nj) $(_rb, _re, wg) {
        var acc = 0.
        for (i in range(iters)) {
            acc += sin(float(i) * 0.001)
        }
        if (acc != acc) {
            panic("nan")
        }
        wg |> notify_and_release
    }
}

// The wait group's own enter and exit with no job, and fork/join
// rounds whose jobs carry work (about 5 and 50 microseconds a job),
// under the model runners' queue configuration. The empty-job
// fork/join rows above and the 5 microsecond row here move by up to
// a tenth with the layout of the binary and of this very file; a
// change to the wait group's path is read off the group rows.
[benchmark]
def jobque_wait_group(b : B?) {
    with_job_que() {
        set_jobque_fork_pool(true, true)
        set_jobque_batch_dispatch(true)
        set_jobque_worker_spin(SPIN_US)
        set_jobque_join_spin(50)
        b |> run("group/empty", 1) {
            with_job_status(0) $(_st) {
            }
        }
        b |> run("group/joined", 1) {
            with_wait_group() $(_wg) {
            }
        }
        b |> run("work/8x2k", 8) {
            work_round(8, 2000)
        }
        b |> run("work/8x20k", 8) {
            work_round(8, 20000)
        }
        set_jobque_join_spin(0)
        set_jobque_worker_spin(0)
        set_jobque_batch_dispatch(false)
    }
}
