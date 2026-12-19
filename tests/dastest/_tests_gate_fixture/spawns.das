options gen2
require dastest/testing_boost public
require daslib/fio

def run_child(cmd : string) : int => unsafe(popen(cmd) $(_f) {})

def run_child_twice(cmd : string) : int {
    run_child(cmd)
    return run_child(cmd)
}

[test(description = "a process started in the test's own body")]
def test_spawns_directly(t : T?) {
    t |> equal(unsafe(popen("echo") $(_f) {}), 0)
}

[test(description = "a process started two helpers down")]
def test_spawns_through_helpers(t : T?) {
    t |> equal(run_child_twice("echo"), 0)
}

[test(description = "a process started under a timeout", timeout = 1200)]
def test_spawns_with_a_timeout(t : T?) {
    t |> equal(run_child("echo"), 0)
}

[test(description = "a comment naming the call starts nothing")]
def test_starts_nothing(t : T?) {
    // popen("echo") is only named here
    t |> success(true)
}

[test(description = "popen(cmd) named in a description starts nothing")]
def test_names_the_call_in_a_string(t : T?) {
    t |> equal("popen(cmd)", "popen(cmd)")
}

def run(cmd : string) : int => run_child(cmd)

[test(description = "a subtest is not the file's own run helper")]
def test_runs_a_subtest(t : T?) {
    t |> run("subtest") <| @(t : T?) {
        t |> success(true)
    }
}

[test(description = "a process started inside an interpolation")]
def test_spawns_in_an_interpolation(t : T?) {
    t |> equal("rc {run_child("echo")}", "rc 0")
}

[test(description = "a process started by a helper declared further down")]
def test_spawns_through_a_later_helper(t : T?) {
    t |> equal(run_later("echo"), 0)
}

def run_later(cmd : string) : int => run_even_later(cmd)

def run_even_later(cmd : string) : int => unsafe(popen(cmd) $(_f) {})

[test(description = "a process started with popen_binary")]
def test_calls_popen_binary(t : T?) {
    let _started = unsafe(popen_binary("echo") $(_f) {})
    t |> success(true)
}

[test(description = "a process started with popen_timeout")]
def test_calls_popen_timeout(t : T?) {
    let _started = unsafe(popen_timeout("echo", 1.0) $(_f) {})
    t |> success(true)
}

[test(description = "a process started with popen_argv")]
def test_calls_popen_argv(t : T?) {
    let _started = unsafe(popen_argv(["echo"], 1.0) $(_f) {})
    t |> success(true)
}

[test(description = "a process started with popen_argv_pipe")]
def test_calls_popen_argv_pipe(t : T?) {
    let _started = unsafe(popen_argv_pipe(["echo"]) $(_in, _out) {})
    t |> success(true)
}

[test(description = "a process started with spawn_argv")]
def test_calls_spawn_argv(t : T?) {
    let _started = unsafe(spawn_argv(["echo"]))
    t |> success(true)
}

[test(description = "a process started with system")]
def test_calls_system(t : T?) {
    let _started = unsafe(system("echo"))
    t |> success(true)
}

[test(description = "a process started with spawn_process")]
def test_calls_spawn_process(t : T?) {
    let no_env : array<string>
    var _child = unsafe(spawn_process(["echo"], "", no_env))
    t |> success(true)
}

[test(description = "a process started with with_process")]
def test_calls_with_process(t : T?) {
    with_process(["echo"]) $(var _child) {
        t |> success(true)
    }
}

[test(description = "a process started with run_and_capture")]
def test_calls_run_and_capture(t : T?) {
    var output : string
    t |> equal(run_and_capture(["echo"], output), 0)
}
