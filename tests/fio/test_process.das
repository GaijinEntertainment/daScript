options gen2
options no_aot   //! every test here starts children and waits on them

require dastest/testing_boost public
require daslib/fio
require daslib/strings_boost
require daslib/jobque_boost

// argv[0] is the running interpreter (dastest is launched as `daslang dastest/dastest.das ...`),
// so it spawns the daslang we want the child to run. Same trick as popen_argv.das.
def das_exe() : string {
    let args <- get_command_line_arguments()
    return empty(args) ? "" : args[0]
}

def private resolved_das_root() : string => path_join(getcwd(), get_das_root())

def has_line(lines : array<string>; s : string) : bool {
    for (l in lines) {
        if (l == s) return true
    }
    return false
}

def child_argv(fixture, ready, release : string) : array<string> => <- [
    das_exe(), "-dasroot", resolved_das_root(), fixture, "--", ready, release
]

def make_temp_root(t : T?; prefix : string) : string {
    let tmp = create_temp_directory_result(prefix)
    if (!(tmp is value)) {
        t |> failure("could not create temp directory: {tmp as error}")
        return ""
    }
    return tmp as value
}

//! the child compiles its fixture before it signals ready, which a sanitizer build on a loaded
//! runner stretches far past a quick startup
let private READY_SECONDS = 60.0

// drain until the child's ready file appears; the file event drives it, the clock only guards
def wait_for_ready(t : T?; var p : process; ready : string) {
    let started = ref_time_ticks()
    while (!fexist(ready)) {
        unsafe(process_drain(p) $(_line) {})
        if (float(get_time_usec(started)) > child_deadline(READY_SECONDS) * 1000000.0) {
            t |> failure("child never signaled ready")
            return
        }
        sleep(5u)
    }
}

// src/builtin/ARCHITECTURE.md#child-cannot-start: a binary that cannot start is an exited child
// on every platform, never a throw - POSIX gives that through the child's own _exit(127), Windows
// builds the same handle at CreateProcess
[test(description = "Spawning an unrunnable binary yields an exited child with code 127, no output and no throw", timeout = 1200)]
def test_process_cannot_start(t : T?) {
    t |> run("an unrunnable binary hands back an exited child: exit 127, no output, no throw") @(t : T?) {
        let noenv : array<string>
        var p = unsafe(spawn_process(["/nonexistent/daslang-that-is-not-there"], "", noenv))
        t |> success(p != null, "the spawn returns a handle rather than throwing")
        return if (p == null)
        var lines = 0
        unsafe(process_drain(p) $(_line) { lines++ })
        t |> equal(lines, 0, "a child that never ran printed nothing")
        t |> equal(unsafe(process_wait(p, child_deadline(5.0))), 127,
                   "wait reads the exec failure as exit 127")
        t |> equal(unsafe(process_poll(p)), 127, "and poll re-reads it from the reaped child")
        if (get_running_platform_name() == "windows") {
            t |> equal(unsafe(process_pid(p)), 0, "no process ever existed on Windows, so the pid is 0")
        } else {
            t |> success(unsafe(process_pid(p)) > 0, "POSIX forked a real child that then failed to exec")
        }
        unsafe(close_process(p))
    }
}

[test(description = "A spawned process streams its lines, reports running, returns its exit code and honors env and cwd", timeout = 1200)]
def test_process_lifecycle(t : T?) {
    t |> run("spawn, drain lines, poll running, wait exit code, apply env + cwd") @(t : T?) {
        let tmp = create_temp_directory_result("das process test ")
        if (!(tmp is value)) {
            t |> failure("could not create temp directory: {tmp as error}")
            return
        }
        let root_dir = tmp as value
        let ready = path_join(root_dir, "ready")
        let release = path_join(root_dir, "release")
        let fixture = path_join(resolved_das_root(), "tests/fio/_fixture_process_child.das")
        var p = unsafe(spawn_process(child_argv(fixture, ready, release), root_dir, ["DAS_PROC_TEST=marker42"]))
        t |> success(p != null, "spawn_process returned a handle")
        // Drain the child's stdout until it signals ready; the file event drives completion,
        // the elapsed check is only a guard.
        var lines : array<string>
        let started = ref_time_ticks()
        while (!fexist(ready)) {
            unsafe(process_drain(p) $(line) {
                lines |> push(clone_string(line))
            })
            if (float(get_time_usec(started)) > child_deadline(READY_SECONDS) * 1000000.0) {
                t |> failure("child never signaled ready")
                break
            }
            sleep(5u)
        }
        unsafe(process_drain(p) $(line) {
            lines |> push(clone_string(line))
        })
        t |> success(has_line(lines, "env=marker42"), "env override reached the child: {lines}")
        t |> success(has_line(lines, "cwd={base_name(root_dir)}"), "cwd applied to the child: {lines}")
        t |> success(has_line(lines, "hello one") && has_line(lines, "hello two"),
            "both stdout lines drained one per line: {lines}")
        t |> equal(unsafe(process_poll(p)), process_running, "child is still running while parked on release")
        let pid = unsafe(process_pid(p))
        t |> success(pid > 0, "pid is positive: {pid}")
        t |> success(unsafe(process_alive(pid)), "process_alive is true while running")
        t |> success(fwrite(release, "go"), "wrote the release event")
        t |> equal(unsafe(process_wait(p, child_deadline(5.0))), 7,
                   "child exited with its own code")
        t |> success(!unsafe(process_alive(pid)), "process_alive is false after exit")
        unsafe(close_process(p))
        let cleanup = rmdir_rec_result(root_dir)
        t |> success(cleanup is value && cleanup as value, "temp dir removed")
    }
}

[test(description = "Closing a process handle, explicitly or by leaving with_process, kills a child still running", timeout = 1200)]
def test_close_kills_a_running_child(t : T?) {
    t |> run("closing the handle - explicitly, or leaving a with_process block - kills a child still running") @(t : T?) {
        let root_dir = make_temp_root(t, "das process close ")
        if (empty(root_dir)) return
        let fixture = path_join(resolved_das_root(), "tests/fio/_fixture_process_child.das")
        let noenv : array<string>
        var explicit_pid = 0
        var p = unsafe(spawn_process(child_argv(fixture, path_join(root_dir, "ready1"), path_join(root_dir, "never1")), "", noenv))
        wait_for_ready(t, p, path_join(root_dir, "ready1"))
        explicit_pid = unsafe(process_pid(p))
        t |> success(unsafe(process_alive(explicit_pid)), "the child is alive before close")
        unsafe(close_process(p))
        t |> success(!unsafe(process_alive(explicit_pid)), "close_process killed the running child")
        var scoped_pid = 0
        with_process(child_argv(fixture, path_join(root_dir, "ready2"), path_join(root_dir, "never2"))) $(var q) {
            wait_for_ready(t, q, path_join(root_dir, "ready2"))
            scoped_pid = unsafe(process_pid(q))
            t |> success(unsafe(process_alive(scoped_pid)), "the child is alive inside the block")
        }
        t |> success(!unsafe(process_alive(scoped_pid)), "leaving the with_process block killed the running child")
        var removed = false
        for (_attempt in range(40)) {
            let cleanup = rmdir_rec_result(root_dir)
            removed = cleanup is value && cleanup as value
            if (removed || !fexist(root_dir)) {
                removed = true
                break
            }
            sleep(50u)
        }
        t |> success(removed, "temp dir removed once the killed children released their handles")
    }
}

[test(description = "terminate stops a child parked on a release that never comes", timeout = 1200)]
def test_process_terminate(t : T?) {
    t |> run("terminate stops a child parked on a release that never comes") @(t : T?) {
        let tmp = create_temp_directory_result("das process kill ")
        if (!(tmp is value)) {
            t |> failure("could not create temp directory: {tmp as error}")
            return
        }
        let root_dir = tmp as value
        let ready = path_join(root_dir, "ready")
        let release = path_join(root_dir, "release")   // deliberately never written
        let fixture = path_join(resolved_das_root(), "tests/fio/_fixture_process_child.das")
        let noenv : array<string>
        var p = unsafe(spawn_process(child_argv(fixture, ready, release), "", noenv))
        t |> success(p != null, "spawn_process returned a handle")
        wait_for_ready(t, p, ready)
        let pid = unsafe(process_pid(p))
        t |> equal(unsafe(process_wait(p, 0.2)), process_running, "wait answers process_running when the timeout passes first")
        unsafe(process_terminate(p))
        let rc = unsafe(process_wait(p, child_deadline(5.0)))
        t |> success(rc != process_running, "child stopped after terminate (rc={rc})")
        t |> success(!unsafe(process_alive(pid)), "process_alive is false after terminate")
        unsafe(close_process(p))
        let cleanup = rmdir_rec_result(root_dir)
        t |> success(cleanup is value && cleanup as value, "temp dir removed")
    }
}

[test(description = "run_and_capture applies cwd and env, kills a child at the timeout, keeps a partial last line and honors a zero timeout", timeout = 1200)]
def test_run_and_capture_with_cwd_and_env(t : T?) {
    let fixture = path_join(get_das_root(), "tests/fio/_fixture_process_child.das")
    t |> run("the child runs in cwd with the env overrides, and its code and every line come back") @(t : T?) {
        let root_dir = make_temp_root(t, "das capture cwd ")
        return if (empty(root_dir))
        let release = path_join(root_dir, "release")
        t |> success(fwrite(release, "go"), "released before the start, so the child runs straight through")
        var output : string
        let argv <- child_argv(fixture, path_join(root_dir, "ready"), release)
        let rc = run_and_capture(argv, root_dir, ["DAS_PROC_TEST=marker42"], output,
                                 child_deadline(30.0))
        t |> equal(rc, 7, output)
        t |> equal(output, "env=marker42\ncwd={base_name(root_dir)}\nhello one\nhello two\n")
        rmdir_rec(root_dir)
    }
    t |> run("a child still running when the timeout passes is killed and reads as popen_timed_out") @(t : T?) {
        let root_dir = make_temp_root(t, "das capture timeout ")
        return if (empty(root_dir))
        let ready = path_join(root_dir, "ready")
        let noenv : array<string>
        var output : string
        let rc = run_and_capture(child_argv(fixture, ready, path_join(root_dir, "never")), "", noenv, output, 1.0)
        t |> equal(rc, popen_timed_out, output)
        rmdir_rec(root_dir)
    }
    t |> run("a binary that cannot start answers -1 on Windows (no process) and 127 on POSIX (the child's exec), with no output") @(t : T?) {
        let noenv : array<string>
        var output = "stale"
        let expected = get_running_platform_name() == "windows" ? -1 : 127
        t |> equal(run_and_capture(["/nonexistent/daslang-that-is-not-there"], "", noenv, output), expected)
        t |> equal(output, "")
    }
    t |> run("a partial last line the child wrote before the timeout still comes back") @(t : T?) {
        let noenv : array<string>
        var output : string
        let partial = path_join(get_das_root(), "tests/fio/_fixture_partial_line_child.das")
        let rc = run_and_capture([das_exe(), "-dasroot", get_das_root(), partial], "", noenv,
                                 output, child_deadline(5.0))
        t |> equal(rc, popen_timed_out, output)
        t |> success(output |> contains("partial"), "got: {output}")
    }
    t |> run("a timeout of 0 sets no limit") @(t : T?) {
        let root_dir = make_temp_root(t, "das capture no limit ")
        return if (empty(root_dir))
        let release = path_join(root_dir, "release")
        t |> success(fwrite(release, "go"), "released before the start")
        let noenv : array<string>
        var output : string
        let rc = run_and_capture(child_argv(fixture, path_join(root_dir, "ready"), release), "", noenv, output, 0.0)
        t |> equal(rc, 7, output)
        rmdir_rec(root_dir)
    }
    t |> run("output past what a pipe holds is read while the child runs, so the child finishes") @(t : T?) {
        let noenv : array<string>
        var output : string
        let big = path_join(get_das_root(), "tests/fio/_fixture_big_output_child.das")
        let rc = run_and_capture([das_exe(), "-dasroot", get_das_root(), big, "--", "5000"], "",
                                 noenv, output, child_deadline(60.0))
        t |> equal(rc, 0, "rc={rc}")
        t |> equal(length(output), 500000)
    }
}

[test(description = "exit_now ends a child with the code it was given and the line printed before it still arrives", timeout = 1200)]
def test_exit_now_carries_its_code(t : T?) {
    t |> run("exit_now ends a child with the code it was given, and the line printed before it arrives") @(t : T?) {
        let fixture = path_join(get_das_root(), "tests/fio/_fixture_exit_now_child.das")
        var output : string
        let rc = run_and_capture([das_exe(), "-dasroot", get_das_root(), fixture], output,
                                 child_deadline(15.0))
        t |> equal(rc, 7, "the child's exit code, got:\n{output}")
        t |> success(output |> contains("before exit_now"), "the flushed line reached the parent, got:\n{output}")
        t |> success(!(output |> contains("[daslang atexit]")), "the runtime's atexit audit must stay quiet on a deliberate exit, got:\n{output}")
    }
}

[test(description = "exit ends a child with the code it was given", timeout = 1200)]
def test_exit_carries_its_code(t : T?) {
    let fixture = path_join(get_das_root(), "tests/fio/_fixture_exit_child.das")
    for (code in [42, 0]) {
        t |> run("exit({code}) ends a child with {code}") @(t : T?) {
            var output : string
            let argv <- [das_exe(), "-dasroot", get_das_root(), fixture, "--", "{code}"]
            let rc = run_and_capture(argv, output, child_deadline(15.0))
            t |> equal(rc, code, "the child's exit code, got:\n{output}")
            t |> success(!(output |> contains("[daslang atexit]")), "the runtime's atexit audit must stay quiet on a deliberate exit, got:\n{output}")
        }
    }
}

//! the round's folder, crossing to a child's thread
struct SpawnWindowRound {
    root : string
}

//! the piped spawns, each with a span the spawn lock covers
let SPAWN_KINDS = fixed_array("popen_argv", "popen", "popen_timeout", "popen_argv_pipe",
    "spawn_process")

//! Starts the round's short or long child through spawn kind `kind`
//! and reads it to end of file; `<name>_done` appears after that.
def spawn_window_child(root : string; kind : int; long_child : bool) {
    let name = long_child ? "long" : "short"
    let fixture = path_join(resolved_das_root(), "tests/fio/_fixture_process_child.das")
    let ready = path_join(root, "{name}_ready")
    let release = path_join(root, long_child ? "release" : "go")
    let noenv : array<string>
    let argv <- [das_exe(), "-dasroot", resolved_das_root(), "-no-module-cache", fixture, "--",
        ready, release]
    let windows = get_platform_name() == "windows"
    let exe = path_join(getcwd(), argv[0])
    var quoted <- [for (arg in argv); "\"{arg}\""]
    quoted[0] = "\"{windows ? replace(exe, "/", "\\") : exe}\""
    let command = join(quoted, " ")
    let line = windows ? "\"{command}\"" : command    // cmd.exe drops the outer quotes
    if (kind == 0) {
        unsafe(popen_argv(argv, root, noenv, 120.0, $(f) {
            while (f != null && !feof(f)) {
                fgets(f)
            }
        }))
    } elif (kind == 1) {
        unsafe(popen(line, $(f) {
            while (f != null && !feof(f)) {
                fgets(f)
            }
        }))
    } elif (kind == 2) {
        unsafe(popen_timeout(line, 120.0, $(f) {
            while (f != null && !feof(f)) {
                fgets(f)
            }
        }))
    } elif (kind == 3) {
        unsafe(popen_argv_pipe(argv) $(_w, r) {
            while (r != null && !feof(r)) {
                fgets(r)
            }
        })
    } else {
        var p = unsafe(spawn_process(argv, root, noenv))
        while (unsafe(process_drain(p) $(_line) {})) {
            sleep(5u)
        }
        unsafe(close_process(p))
    }
    fwrite(path_join(root, "{name}_done"), "done")
}

//! one round: both children through one spawn kind, from two threads
def spawn_window_round(t : T?; kind : int) {
    let root = make_temp_root(t, "das spawn window ")
    return if (empty(root))
    t |> success(fwrite(path_join(root, "go"), "go"), "the short child's release")
    with_stream() $(var roots : Stream?) {
        for (_k in range(2)) {
            roots |> push_archive(SpawnWindowRound(root = root))
        }
        with_job_status(2) $(completion) {
            for (k in range(2)) {
                new_thread <| @capture(= k, = kind) {
                    var mine : string
                    roots |> try_pop_archive() $(var r : SpawnWindowRound&) {
                        mine = clone_string(r.root)
                    }
                    spawn_window_child(mine, kind, k == 1)
                    roots |> release
                    completion |> notify_and_release()
                }
            }
            let shortDone = path_join(root, "short_done")
            let started = ref_time_ticks()
            // under the long child's own 30 s guard, which ends it
            while (!fexist(shortDone) && get_time_usec(started) < 20000000) {
                sleep(5u)
            }
            t |> success(fexist(shortDone),
                "the short child's pipe closed with its own exit")
            t |> success(!fexist(path_join(root, "long_done")),
                "the long child still parked")
            fwrite(path_join(root, "release"), "go")
            completion |> join()
        }
    }
    rmdir_rec(root)
}

// src/builtin/ARCHITECTURE_FIO.md#spawn-window
[test(description = "Two threads start a child each at once through each piped spawn, and the reader of the child that exits first reaches end of file while the other child still runs", timeout = 1200)]
def test_spawn_window(t : T?) {
    for (kind in range(length(SPAWN_KINDS))) {
        for (round in range(3)) {
            let what = "{SPAWN_KINDS[kind]}, round {round}"
            t |> run("{what}: the short reader returns, the long child parked") @(t : T?) {
                spawn_window_round(t, kind)
            }
        }
    }
}
