options gen2
options no_aot
options no_unused_block_arguments = false

require dastest/testing_boost public
require daslib/fio
require daslib/command_line
require daslib/strings_boost
require daslib/rtti
require _live_host_spawn
require strings

//! The audio system a program created survives a reload, a full reload and a reset under the
//! live host: the program's shutdown() leaves it up (audio_live_keeps_handles), audio_live
//! carries the handles over with the old context's reference, and the next init() pushes
//! through them; the real shutdown finalizes it once. None of it throws, and nothing is left
//! in the job-status census the host prints at exit.

def private lines_mention(lines : array<string>; needle : string) : bool {
    for (line in lines) {
        return true if (find(line, needle) >= 0)
    }
    return false
}

[test(description = "two reloads, a full reload and a reset keep the audio system up in a spawned daslang-live host, and /shutdown leaves nothing behind")]
def test_audio_survives_reloads(t : T?) {
    if (!has_module("audio")) {
        t |> skip("no audio module in this build")
        return
    }
    let exe = live_exe()
    if (empty(exe)) {
        t |> skip("no daslang-live beside {get_das_exe()}")
        return
    }
    if (free_port(PORT_BAND_AUDIO) < 0) {
        t |> skip("a host answers on every port from {PORT_BAND_AUDIO} to {PORT_BAND_AUDIO + PORT_SPAN - 1}")
        return
    }
    t |> run("two reloads, a full reload and a reset keep the audio system up, and /shutdown leaves nothing") @(t : T?) {
        let script = path_join(get_das_root(), "tests/live_host/_fixture_audio_reload.das")
        var lines : array<string>
        let spawned = with_ready_host(exe, script, PORT_BAND_AUDIO, ["--", "--null-audio"], lines) $(var host; port; ready) {
            t |> success(ready >= 0.0, "daslang-live did not serve /status within 30 s:\n{join(lines, "\n")}")
            if (ready >= 0.0) {
                var generation = 0
                for (path in ["/reload", "/reload", "/reload/full", "/reset"]) {
                    generation ++
                    let done = post_and_wait_generation(host, port, path, generation, 30.0, lines)
                    t |> success(done, "{path} did not complete within 30 s:\n{join(lines, "\n")}")
                }
                post_shutdown(port)
                let rc = wait_exit_draining(host, 20.0, lines)
                t |> equal(rc, 0, "the host exited with 0 after /shutdown:\n{join(lines, "\n")}")
                t |> success(!lines_mention(lines, "EXCEPTION"), "a lifecycle call threw:\n{join(lines, "\n")}")
                t |> success(!lines_mention(lines, "leaked JobStatus"), "the host left a stream or status behind:\n{join(lines, "\n")}")
            }
        }
        t |> success(spawned, "no port to spawn on:\n{join(lines, "\n")}")
    }
}

//! daslang-live serves its HTTP API on the port its argv names. The host reads the LiveHost
//! shared module's lifecycle exports before any require names that module, so a module scan
//! that defers it has to bring it in first - otherwise live mode never turns on, no server
//! starts, and every client waits out its ready budget.

[test(description = "a spawned daslang-live host answers /status within the ready budget and /shutdown ends it with exit code 0")]
def test_host_serves_status(t : T?) {
    let exe = live_exe()
    if (empty(exe)) {
        t |> skip("no daslang-live beside {get_das_exe()}")
        return
    }
    if (free_port(PORT_BAND_READY) < 0) {
        t |> skip("a host answers on every port from {PORT_BAND_READY} to {PORT_BAND_READY + PORT_SPAN - 1}")
        return
    }
    t |> run("/status answers within the ready budget, and /shutdown ends the host with 0") @(t : T?) {
        let script = path_join(get_das_root(), "tests/live_host/_fixture_host_ready.das")
        let no_args : array<string>
        var lines : array<string>
        let spawned = with_ready_host(exe, script, PORT_BAND_READY, no_args, lines) $(var host; port; ready) {
            t |> success(ready >= 0.0, "daslang-live did not serve /status within 30 s:\n{join(lines, "\n")}")
            if (ready >= 0.0) {
                post_shutdown(port)
                let rc = wait_exit_draining(host, 20.0, lines)
                t |> equal(rc, 0, "the host exited with 0 after /shutdown:\n{join(lines, "\n")}")
            }
        }
        t |> success(spawned, "no port to spawn on:\n{join(lines, "\n")}")
    }
}

def private live_fixture(marker_path : string; broken : bool) : string {
    let marker = replace(marker_path, "\\", "/")
    return build_string() $(var w) {
        w |> write("options gen2\nrequire live/live_api\nrequire live_host\nrequire daslib/fio\n\n")
        w |> write("[export]\ndef init() \{\n    if (is_reload()) \{\n")
        w |> write("        fopen(\"{marker}\", \"wb\") $(f) \{\n")
        w |> write("            fwrite(f, \"init\")\n        \}\n    \}\n\}\n\n")
        w |> write("[export]\ndef update() \{\n\}\n\n[export]\ndef shutdown() \{\n\}\n")
        if (broken) {
            w |> write("\ndef broken( \{\n")
        }
    }
}

[test(description = "a reload of a spawned daslang-live host that fails to compile drops the old context without running its init() again, and /shutdown still ends the host with 0")]
def test_failed_reload_drops_old_context(t : T?) {
    let exe = live_exe()
    if (empty(exe)) {
        t |> skip("no daslang-live beside {get_das_exe()}")
        return
    }
    if (free_port(PORT_BAND_FAILED_RELOAD) < 0) {
        let last = PORT_BAND_FAILED_RELOAD + PORT_SPAN - 1
        t |> skip("a host answers on every port from {PORT_BAND_FAILED_RELOAD} to {last}")
        return
    }
    t |> run("the failed reload runs no init(), and /shutdown ends the host with 0") @(t : T?) {
        let script = path_join(test_temp_dir(), "failed_reload.das")
        let marker = path_join(test_temp_dir(), "failed_reload_init")
        fopen(script, "wb") $(f) {
            fwrite(f, live_fixture(marker, false))
        }
        let no_args : array<string>
        var lines : array<string>
        let band = PORT_BAND_FAILED_RELOAD
        let spawned = with_ready_host(exe, script, band, no_args, lines) $(var host; port; ready) {
            let log = join(lines, "\n")
            t |> success(ready >= 0.0, "daslang-live did not serve /status within 30 s:\n{log}")
            if (ready >= 0.0) {
                fopen(script, "wb") $(f) {
                    fwrite(f, live_fixture(marker, true))
                }
                let done = post_and_wait_generation(host, port, "/reload", 1, 30.0, lines)
                t |> success(done, "/reload did not complete within 30 s:\n{join(lines, "\n")}")
                t |> success(!fexist(marker), "the old context ran init() after the failed reload")
                post_shutdown(port)
                let rc = wait_exit_draining(host, 20.0, lines)
                t |> equal(rc, 0, "the host exited with 0 after /shutdown:\n{join(lines, "\n")}")
            }
        }
        t |> success(spawned, "no port to spawn on:\n{join(lines, "\n")}")
    }
}
