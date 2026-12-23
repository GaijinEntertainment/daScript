options gen2
options indenting = 4
options no_aot = true   // asserts only what a child printed; AOT would test nothing

require dastest/testing_boost public
require daslib/defer
require daslib/fio
require strings

def private das_exe() : string {
    let args <- get_command_line_arguments()
    return empty(args) ? "" : args[0]
}

def private emitter(t : T?) : string {
    var error : string
    let tmp = create_temp_directory("das log level ", error)
    if (empty(tmp)) {
        t |> failure("create_temp_directory: {error}")
        return ""
    }
    let path = path_join(tmp, "emit.das")
    fwrite(path, "options gen2\n[export]\ndef main \{\n    print(\"P\\n\")\n    to_log(LOG_DEBUG, \"D\\n\")\n    to_log(LOG_INFO, \"I\\n\")\n    to_log(LOG_WARNING, \"W\\n\")\n    to_log(LOG_ERROR, \"E\\n\")\n\}\n")
    return path
}

//! an empty `level` is the default floor: it clears the caller's own
//! (preflight runs its gates at info)
def private run_at(level, script : string) : string {
    var out : string
    run_and_capture([das_exe(), "-no-module-cache", script], "", ["DAS_LOG_LEVEL={level}"], out,
        120.0)
    return out
}

[test(description = "with no DAS_LOG_LEVEL a child script drops LOG_DEBUG and LOG_INFO and keeps LOG_WARNING and LOG_ERROR, while print always survives", timeout = 1200)]
def test_debug_is_dropped_by_default(t : T?) {
    let script = emitter(t)
    if (empty(script)) return
    defer() {
        rmdir_rec(dir_name(script))
    }
    let out = run_at("", script)
    t |> success(find(out, "P") >= 0, "print always survives - a script's output is not a log record:\n{out}")
    t |> success(find(out, "D") < 0, "LOG_DEBUG is below the default floor")
    t |> success(find(out, "I") < 0, "LOG_INFO is below the default floor too")
    t |> success(find(out, "E") >= 0, "LOG_ERROR is above it")
    t |> success(find(out, "W") >= 0, "and LOG_WARNING is the floor itself")
}

[test(description = "DAS_LOG_LEVEL=debug lets debug records through and DAS_LOG_LEVEL=error drops warnings while keeping errors and print", timeout = 1200)]
def test_the_floor_moves_both_ways(t : T?) {
    let script = emitter(t)
    if (empty(script)) return
    defer() {
        rmdir_rec(dir_name(script))
    }
    let low = run_at("debug", script)
    t |> success(find(low, "D") >= 0, "DAS_LOG_LEVEL=debug lets the debug record through:\n{low}")
    let high = run_at("error", script)
    t |> success(find(high, "W") < 0, "DAS_LOG_LEVEL=error drops warning")
    t |> success(find(high, "E") >= 0, "and keeps error")
    t |> success(find(high, "P") >= 0, "print is never filtered")
}

[test(description = "DAS_LOG_LEVEL reads ERROR and Info the same as their lowercase names", timeout = 1200)]
def test_the_level_name_is_case_insensitive(t : T?) {
    let script = emitter(t)
    if (empty(script)) return
    defer() {
        rmdir_rec(dir_name(script))
    }
    let high = run_at("ERROR", script)
    t |> success(find(high, "W") < 0, "DAS_LOG_LEVEL=ERROR reads as error, not as a level of 0:\n{high}")
    t |> success(find(high, "E") >= 0, "and keeps error")
    let mixed = run_at("Info", script)
    t |> success(find(mixed, "I") >= 0, "DAS_LOG_LEVEL=Info lets info through")
    t |> success(find(mixed, "D") < 0, "and still drops debug")
}
