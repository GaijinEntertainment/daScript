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

[test(description = "a replayed think block returns as given when nothing repeats, loses a repeated paragraph, ends ahead of a loop's first cycle, and drops the short lines an earlier block replayed")]
def test_trim_replayed_thinking(t : T?) {
    let stem = "I need to fix the lexer, which drops the last token of every line it reads from the file."
    t |> run("a block with no repetition returns as given and counts nothing") @(t : T?) {
        var inscope trim : ThinkReplayTrim
        let thought = "The user wants a parser.\n\n\n{stem}\n\nLet me read it."
        t |> equal(trim_replayed_thinking(trim, thought), thought)
        t |> equal(trim.blocks, 1)
        t |> equal(trim.trimmed, 0)
        t |> equal(trim.dropped_bytes, 0l)
    }
    t |> run("a one-line paragraph the block already holds is dropped, whatever its case") @(t : T?) {
        var inscope trim : ThinkReplayTrim
        t |> equal(trim_replayed_thinking(trim, "Check the header.\n\n{stem}\n\nCHECK THE HEADER.\n\nNow the reader."),
                   "Check the header.\n\n{stem}\n\nNow the reader.")
        t |> equal(trim.trimmed, 1)
    }
    t |> run("at the second repeat the block ends at the loop's first cycle, less the short lines ahead of it") @(t : T?) {
        var inscope trim : ThinkReplayTrim
        let cycle = "Let me fix it.\n\nI will do it now."
        let thought = "{stem}\n\n{cycle}\n\n{cycle}\n\n{cycle}"
        t |> equal(trim_replayed_thinking(trim, thought), stem)
        t |> equal(trim.dropped_bytes, long_length(thought) - long_length(stem))
    }
    t |> run("a short line an earlier block replayed is dropped from a later one, a longer line is not") @(t : T?) {
        var inscope trim : ThinkReplayTrim
        t |> equal(trim_replayed_thinking(trim, "{stem}\n\nLet me do it."), "{stem}\n\nLet me do it.")
        t |> equal(trim_replayed_thinking(trim, "{stem}\n\nLet me do it."), stem)
        t |> equal(trim.blocks, 2)
        t |> equal(trim.trimmed, 1)
    }
    t |> run("a short line of the part a loop's cut took out is not held against a later block") @(t : T?) {
        var inscope trim : ThinkReplayTrim
        let cycle = "Let me fix it.\n\nI will do it now."
        t |> equal(trim_replayed_thinking(trim, "{stem}\n\n{cycle}\n\n{cycle}\n\n{cycle}"), stem)
        t |> equal(trim_replayed_thinking(trim, "{stem}\n\nLet me fix it."), "{stem}\n\nLet me fix it.", "the prompt never showed that line")
    }
    t |> run("a paragraph of several lines and a line with no letter never count as repeats") @(t : T?) {
        var inscope trim : ThinkReplayTrim
        let thought = "one\ntwo\n\none\ntwo\n\none\ntwo\n\n---\n\n---\n\n---"
        t |> equal(trim_replayed_thinking(trim, thought), thought)
        t |> equal(trim.trimmed, 0)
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
