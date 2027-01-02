options gen2
options _dasllama_internal = true

module _server_rig shared

require dastest/testing_boost public
require daslib/fio
require daslib/clargs   // get_host_binary: the daslang a child runs under
require openai/openai_vision   // file_base64, image_file_data_uri: the one file reader and data: URI builder; post_json
require math
require daslib/jobque_boost   // hold_engine: the holding request and its control on threads of their own
require strings
require dashv/dashv_boost   // GET / POST: serve_clients polls and shuts the server down
require dasllama/dasllama_env
require daslib/json_boost   // stream_tally: the SSE chunks' deltas
require daslib/strings_boost   // sse_datas: split / trim_prefix
require daslib/module_path   // get_this_module_dir: with_spawned_server finds main.das beside the rig
require dasllama/dasllama_gguf   // model_tier_skip_reason: the model gate the dasLLAMA tests share
require ?das_metal metal/das_metal_boost   // metal_live_object_count: what a boot left on the Metal device

//! The server suites' model roots: ONE resolution - `DASLLAMA_MODELS_DIR`, else the rig default -
//! so a test file never spells a second one.
def models_dir() : string => models_dir_resolved()

//! The suites' model gate: skips when the run is not under the JIT, when the file or a shard of it is
//! missing, and when the model is above the tier's ceiling unless DASLLAMA_PARITY_FULL=1 is set.
def model_missing(t : T?; path : string) : bool {
    if (!jit_enabled()) {
        t |> skip("interpreted (dasLLAMA server test is JIT-only)")
        return true
    }
    let why = model_tier_skip_reason(path, g_env_test.parity_full)
    return false if (empty(why))
    t |> skip("{why} (models are read from DASLLAMA_MODELS_DIR)")
    return true
}

//! The same gate over every file a cell needs: the first one missing skips by name.
def model_missing(t : T?; paths : array<string>) : bool {
    for (path in paths) {
        return true if (model_missing(t, path))
    }
    return false
}

//! A file's bytes as base64; "" when unreadable.
def file_base64(path : string) : string => openai_vision::file_base64(path)

//! An image file as the data: URI a browser's FileReader would produce; "" when unreadable.
def image_data_uri(path : string) : string => image_file_data_uri(path)

//! The last `n` bytes of a child's output, for a failure message.
def tail_of(s : string; n : int = 800) : string => slice(s, max(0, length(s) - n))

//! A child daslang's argv: the daslang this test runs under, -jit, this run's root as -dasroot (the
//! child starts in another folder, see `child_in_temp_dir`), `script`, then `args` verbatim.
def child_daslang_argv(script : string; args : array<string>) : array<string> {
    var out <- [get_host_binary(), "-jit", "-dasroot", get_full_file_name(get_das_root()), get_full_file_name(script)]
    out |> push_from(args)
    return <- out
}

let NO_IMAGE_ENV <- ["DASLLAMA_IMAGE=0"]   //! a child that loads a stocked model leaves no `.dlim` beside it

//! What `run_child` needs to start a child from any thread: the argv, the folder the child starts in
//! and its `KEY=VALUE` environment overrides.
struct ChildRun {
    argv : array<string>
    cwd : string
    env : array<string>
}

//! A child over `argv` that starts in this test's own temp folder, so its module cache and its JIT cache
//! land there and not in the tree two runs share.
def child_in_temp_dir(var argv : array<string>; env : array<string>) : ChildRun {
    var run = ChildRun(cwd = test_temp_dir())
    run.argv <- argv
    run.env := env
    return <- run
}

//! `run` to its end, its output in `out`; a [tune] bootstrap exit (the child adopted this box's kernels and
//! left with the restart code) relaunches once.
def run_child(run : ChildRun; var out : string&; timeout_sec : float) : int {
    var rc = run_and_capture(run.argv, run.cwd, run.env, out, timeout_sec)
    if (rc == 3 && find(out, "restart to apply") >= 0) {
        out = ""
        rc = run_and_capture(run.argv, run.cwd, run.env, out, timeout_sec)
    }
    return rc
}

def private retry_until_true(attempts : int; req : block<() : bool>) : bool {
    for (_attempt in range(max(attempts, 1))) {
        return true if (invoke(req))
        sleep(100u)
    }
    return false
}

//! The client half of a server test. The caller's server thread boots on `port`; this polls `ready_path` there until it
//! answers 200 (`attempts` tries, 100 ms apart), runs `blk` against the server, then POSTs /shutdown so the thread
//! returns. False when the server never answered - `blk` did not run; the caller joins its thread either way, so the
//! shutdown is posted until the server takes it or as many tries again pass: a server still loading when the poll gave
//! up listens later, and a shutdown posted once to a closed port would leave the caller's join waiting on it forever.
def serve_clients(port, attempts : int; ready_path : string; blk : block<(base_url : string) : void>) : bool {
    let base_url = "http://127.0.0.1:{port}"
    let ready = retry_until_true(attempts) $() : bool {
        var ok = false
        GET("{base_url}{ready_path}") $(resp) {
            ok = resp != null && resp.status_code == http_status.OK
        }
        return ok
    }
    if (ready) {
        invoke(blk, base_url)
    }
    retry_until_true(ready ? 1 : attempts) $() : bool {   // a server still loading when the poll gave up listens later: the join needs this to land

        var taken = false
        POST("{base_url}/shutdown", "") $(resp) {
            taken = resp != null && resp.status_code == http_status.OK
        }
        return taken
    }
    return ready
}

//! POSTs /cache/drop until the answer is not 409 (`attempts` tries, 100 ms apart): a finished stream stays in the
//! scheduler for one engine tick after its reply, and the server is busy until that tick
def drop_cache_when_idle(base_url : string; attempts : int = 100) : HttpOutcome {
    var drop : HttpOutcome
    retry_until_true(attempts) $() : bool {
        drop = openai_client(base_url) |> post_json("/cache/drop", "")
        return drop.status != int(http_status.CONFLICT)
    }
    return drop
}

//! what `hold_engine` read: how long the forward held the engine, how long a route the engine answers itself waited
//! inside that hold, and the slowest probe
struct EngineHold {
    hold_ms : int
    engine_ms : int
    worst_ms : int
}

//! Hold the server's engine with an embeddings forward over a long input and run `probe` again and again until the
//! forward returns, `pause_ms` apart. Inside the hold one GET /config - a route the engine answers itself - is timed:
//! it waits the hold out, which is the control a probe's wall is read against.
def hold_engine(base_url : string; pause_ms : int; probe : block<() : void>) : EngineHold {
    var read = EngineHold()
    let long_input = build_string() $(var w) {
        for (i in range(900)) {
            w |> write("word{i} ")
        }
    }
    let body = "\{\"input\":\"{long_input}\"}"
    with_atomic32() $(held_ms) {
        new_thread() <| @capture(= base_url, = body, = held_ms) {
            let t0 = ref_time_ticks()
            POST("{base_url}/v1/embeddings", body) $(_resp) {}
            held_ms |> set(max(1, get_time_usec(t0) / 1000))
        }
        sleep(40u)   // the forward is under way
        with_atomic32() $(waited_ms) {
            with_job_status(1) $(asked) {
                new_thread() <| @capture(= base_url, = waited_ms, = asked) {
                    let t0 = ref_time_ticks()
                    GET("{base_url}/config") $(_resp) {}
                    waited_ms |> set(max(1, get_time_usec(t0) / 1000))
                    asked |> notify_and_release
                }
                while (held_ms |> get == 0) {
                    let t0 = ref_time_ticks()
                    invoke(probe)
                    read.worst_ms = max(read.worst_ms, get_time_usec(t0) / 1000)
                    if (pause_ms > 0) {
                        sleep(uint(pause_ms))
                    }
                }
                asked |> join
            }
            read.engine_ms = waited_ms |> get
        }
        read.hold_ms = held_ms |> get
    }
    return read
}

//! The bars of a held-engine cell over what `hold_engine` read: skipped on a box that ran the forward too fast to tell
//! a waiting route from a served one, else the control (the engine's own route waited the hold out) and every probe in
//! under a quarter of that wait. False when the cell was skipped.
def held_engine_bars(t : T?; read : EngineHold) : bool {
    if (read.hold_ms <= 400) {
        t |> skip("the box ran the forward in {read.hold_ms} ms: too short a hold to tell a waiting route from a served one")
        return false
    }
    t |> success(read.engine_ms * 2 >= read.hold_ms, "the control: a route the engine answers waited out the hold ({read.engine_ms} of {read.hold_ms} ms)")
    t |> success(read.worst_ms * 4 < read.engine_ms, "every probe in under a quarter of what the engine's own route waited (the slowest {read.worst_ms} ms against {read.engine_ms} ms)")
    return true
}

//! Every `data: <payload>` line of an SSE body, in order ("[DONE]" included).
def sse_datas(body : string) : array<string> {
    var lines <- split(body, "\n")
    var out <- [for (ln in lines); trim_prefix(ln, "data: "); where starts_with(ln, "data: ")]
    delete lines
    return <- out
}

//! what a streaming chat request put on the wire: the content deltas counted and joined, the first one's text, the reasoning deltas counted,
//! the tool_calls chunks that carried a call counted, the finish reason, and the events whose JSON did not parse counted
struct StreamTally {
    n_content : int
    n_reasoning : int
    n_calls : int
    n_unparsed : int
    content : string
    first_content : string
    finish : string
}

def stream_tally(base_url, body : string) : StreamTally {
    var tally = StreamTally()
    var parts : array<string>
    POST("{base_url}/v1/chat/completions", body) $(resp) {
        var datas <- sse_datas(string(resp.body))
        for (d in datas) {
            continue if (d == "[DONE]")
            var err : string
            var js = read_json(d, err)
            if (js == null) {
                tally.n_unparsed ++
                continue
            }
            let delta = js?["choices"]?[0]?["delta"]
            let cnt = delta?["content"] ?? ""
            if (!empty(cnt)) {
                tally.n_content ++
                parts |> push(cnt)
            }
            if (!empty(delta?["reasoning_content"] ?? "")) {
                tally.n_reasoning ++
            }
            let tc = delta?["tool_calls"]
            if (tc != null && tc.value is _array && !empty(tc.value as _array)) {
                tally.n_calls ++
            }
            let fin = js?["choices"]?[0]?["finish_reason"] ?? ""
            if (!empty(fin)) {
                tally.finish = fin
            }
            delete_json(js)
        }
        delete datas
    }
    tally.content = join(parts, "")
    tally.first_content = empty(parts) ? "" : parts[0]
    delete parts
    return tally
}

let CHILD_TIMEOUT_SEC = 420.0   //! a spawned boot parses, JITs and loads before it listens
let BOOT_POLL_ATTEMPTS = 720    //! x 500 ms - inside the child's own timeout, so a hung boot still joins

struct private BootOutcome {
    rc : int
    tail : string
}

//! `main.das` (beside this rig) spawned as a child on `port` with `flags` after `--`, pinned by `--config` to a file in
//! the test's temp folder holding `config_text` - main.das otherwise auto-discovers a dasllama-server.toml in the cwd or
//! beside itself, and a developer's own would decide what the child serves. The child runs the daslang this test runs
//! under with its -dasroot, so a worktree run never compiles main.das against another tree, and with DASLLAMA_IMAGE=0,
//! so it never leaves a `.dlim` beside the stocked model. `blk` runs once /v1/stats answers; the child is shut down after.
def with_spawned_server(t : T?; what : string; port : int; flags : array<string>; config_text : string; blk : block<(base_url : string) : void>) {
    with_spawned_server(t, what, port, flags, config_text, NO_IMAGE_ENV, blk)
}

//! `with_spawned_server` with the child's environment overrides `env` (`KEY=VALUE`) in place of `NO_IMAGE_ENV`
def with_spawned_server(t : T?; what : string; port : int; flags : array<string>; config_text : string; env : array<string>;
                        blk : block<(base_url : string) : void>) {
    let server_das = path_join(get_this_module_dir(), "main.das")
    if (!stat(server_das).is_valid) {
        t |> skip("main.das is not beside this test")
        return
    }
    let config = path_join(test_temp_dir(), "dasllama_boot_{port}_{ref_time_ticks()}.toml")
    if (!fwrite(config, config_text)) {
        t |> skip("could not write the child's config at {config}")
        return
    }
    let base_url = "http://127.0.0.1:{port}"
    var ready = false
    var why = ""
    with_channel(1) $(ch) {
        with_job_status(1) $(done) {
            var inscope tail_args <- ["--"]
            tail_args |> push_from(flags, ["--port", "{port}", "--config", config])
            var inscope run <- child_in_temp_dir(child_daslang_argv(server_das, tail_args), env)
            new_thread <| @capture(<- run) {
                var out = ""
                let rc = run_child(run, out, CHILD_TIMEOUT_SEC)
                ch |> push_clone(BootOutcome(rc = rc, tail = slice(out, max(0, length(out) - 600))))
                ch |> notify()
                ch |> release()
                done |> notify_and_release()
            }
            var died = false
            for (_attempt in range(BOOT_POLL_ATTEMPTS)) {
                GET("{base_url}/v1/stats") $(resp) {
                    if (resp != null && resp.status_code == http_status.OK) {
                        ready = true
                    }
                }
                break if (ready)
                died = ch |> try_pop_clone() $(o : BootOutcome#) {
                    why = "the boot exited rc={o.rc} before it listened - tail: {clone_string(o.tail)}"
                }
                break if (died)
                sleep(500u)
            }
            if (ready) {
                invoke(blk, base_url)
            }
            POST("{base_url}/shutdown", "") $(_resp) {}
            done |> join()
        }
    }
    remove(config)
    t |> success(ready, "{what} listened. {why}")
}

//! a buffered chat reply's content and `usage` counts: prompt tokens, completion tokens, the prefix-cache hit
struct ChatUsage {
    reply : string
    prompt : int = -1
    completion : int = -1
    cached : int = -1
}

def chat_usage(base_url : string; body : string) : ChatUsage {
    var u = ChatUsage()
    POST("{base_url}/v1/chat/completions", body) $(resp) {
        return if (resp == null)   //! the server went away mid-request: the counts stay -1
        var err : string
        var js = read_json(string(resp.body), err)
        if (js != null) {
            u.reply = js?["choices"]?[0]?["message"]?["content"] ?? ""
            u.prompt = int(js?["usage"]?["prompt_tokens"] ?? -1l)
            u.completion = int(js?["usage"]?["completion_tokens"] ?? -1l)
            u.cached = int(js?["usage"]?["prompt_tokens_details"]?["cached_tokens"] ?? -1l)
            unsafe {
                delete js
            }
        }
    }
    return u
}

//! the exit code and output of `main.das` spawned with `flags` after `--` and a config file holding `config_text`, run to
//! its end - a start that refuses before it listens; -1 with `out` saying why when the config could not be written
def spawned_boot_exit(flags : array<string>; config_text : string; var out : string&) : int {
    let config = path_join(test_temp_dir(), "dasllama_refusal_{ref_time_ticks()}.toml")
    if (!fwrite(config, config_text)) {
        out = "could not write the child's config at {config}"
        return -1
    }
    var inscope tail_args <- ["--"]
    tail_args |> push_from(flags, ["--config", config])
    var inscope run <- child_in_temp_dir(child_daslang_argv(path_join(get_this_module_dir(), "main.das"), tail_args), NO_IMAGE_ENV)
    let rc = run_child(run, out, CHILD_TIMEOUT_SEC)
    remove(config)
    return rc
}

//! `blk` over the server's `GET /v1/stats` answer, parsed (null when it did not answer JSON)
def with_stats(base_url : string; blk : block<(js : JsonValue?) : void>) {
    GET("{base_url}/v1/stats") $(resp) {
        var err = ""
        var js = read_json(resp != null ? string(resp.body) : "", err)
        invoke(blk, js)
        unsafe {
            delete js
        }
    }
}

//! the Metal objects live in this process (`metal_live_object_count`): a boot on the CPU home adds none; -1 on a build
//! with no Metal driver
def metal_objects_live() : int64 {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        return metal_live_object_count()
    } else {
        return -1l
    }
}
