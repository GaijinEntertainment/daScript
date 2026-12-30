options gen2
options _dasllama_internal = true

module _batch shared public

require ../../dasLLAMA/tests/_child_run.das   // the runner's own: how a child starts, its caches, its pass on record
require dasllama/dasllama_env   // models_dir_resolved, env_set_knobs
require daslib/fio
require daslib/strings_boost
require strings

// A batch: the tests of one family on one home, each file a dastest of its own the way the platform's suite starts one - the engine and the
// tests out of a cache, compiled on several threads, machine code on - and a file that passed and has not changed since is not run again.
// The device modules a file has no use for are off in its process. A test that did not run is no pass: the batch is red, and says what is missing.

let private FILE_SECONDS = 1800
//! the device modules, each with the folder of the home it serves
let private DEVICES = [("cuda", "dasCUDA"), ("vulkan", "dasVulkan"), ("metal", "dasMetal")]

//! the modules `file` runs without: every home's but that of the folder it stands in, and those left out by the environment
def private left_out(file : string) : string {
    var inscope names <- [for ((home, name) in DEVICES); name; where !(file |> starts_with("{home}/"))]
    let asked = child_disabled_modules()
    if (!empty(asked)) {
        names |> push(asked)
    }
    return join(names, ",")
}

//! a batch's entry in its two halves: the settings it is run under, each `NAME=value` ahead of the path, and the path
def private entry_parts(entry : string) : tuple<envs : array<tuple<name : string; value : string>>; file : string> {
    let words <- split(entry, " ")
    let file = words[length(words) - 1]
    return <- (envs <- [for (w in words); (name = split(w, "=")[0], value = split(w, "=")[1]); where w != file], file = file)
}

//! `entry` in a process of its own: how many of its tests did not run, and whether that is off the record of an earlier pass
def private run_file(entry, flags : string) : tuple<code : int; skipped : int; recorded : bool> {
    var skipped = 0
    var recorded = false
    var inscope parts <- entry_parts(entry)
    let file = parts.file
    let cmd = child_cmd_root_leaving("{get_das_root()}/dastest/dastest.das", parts.envs, "--test \"modules/dasLLAMA_LLM/tests/{file}\" {flags}",
        "-jit -module-cache {MODULE_CACHE}", left_out(file))
    let code = unsafe(popen(cmd) $(f) {
        while (!feof(f)) {
            let line = fgets(f)
            print(line)
            recorded ||= find(line, "CACHED ") >= 0
            skipped += find(line, " tests, ") >= 0 ? skipped_cells(line) : 0
        }
    })
    return (code = code, skipped = skipped, recorded = recorded)
}

//! a setting ahead of an entry's path that the engine has not; "" = none
def private unknown_setting(entries : array<string>) : string {
    var inscope known <- registered_env_names()
    for (entry in entries) {
        var inscope parts <- entry_parts(entry)
        for (e in parts.envs) {
            return e.name if (!has_value(known, e.name))
        }
    }
    return ""
}

//! Runs `entries` one after another, each a file's path under this folder: 0, or 1 if any is red. A path may have settings ahead of it,
//! `NAME=value path`: the file is run under them, its pass on a record of its own. `models` are the files they open.
//! `--rerun` runs those that passed before too
def run_batch(name : string; entries, models : array<string>) : int {
    chdir(get_das_root())
    let folder = models_dir_resolved()
    var inscope missing <- [for (model in models); model; where !stat("{folder}{model}").is_valid]
    if (!empty(missing)) {
        print("{name}: RED, nothing run: {folder} has no {join(missing, ", ")}\n")
        return 1
    }
    let unknown = unknown_setting(entries)
    if (!empty(unknown)) {
        print("{name}: RED, nothing run: {unknown} is no setting of this engine\n")
        return 1
    }
    let again = has_value(get_command_line_arguments(), "--rerun")
    var inscope stamps <- [for (model in models); model + " " + file_stamp(folder + model, "-")]
    let stamp = pass_stamp_of(stamps, child_cpu(), "{env_set_knobs()}{child_disabled_modules()}")
    let flags = "--compile-threads {CHILD_COMPILE_THREADS} --timeout {FILE_SECONDS} --module-cache-dir {child_cache_dir(das_exe(), false)} --pass-stamp {stamp}"
    let begun = ref_time_ticks()
    var inscope red : array<string>
    for (entry in entries) {
        let t0 = ref_time_ticks()
        var ran = run_file(entry, again ? flags : "{flags} --skip-fully-cached")
        if (ran.recorded && ran.skipped != 0) {     // what was missing then may be here now
            ran = run_file(entry, flags)
        }
        if (ran.code != 0 || ran.skipped != 0) {
            red |> push(entry)
        }
        let verdict = ran.code != 0 ? "RED" : ran.skipped != 0 ? "RED, {ran.skipped} tests did not run" : "green"
        print("{entry}: {verdict}, {get_time_nsec(t0) / 1000000000l} s\n")
    }
    print("{name}: {length(entries) - length(red)} of {length(entries)} files green, {get_time_nsec(begun) / 1000000000l} s\n")
    if (!empty(red)) {
        print("red: {join(red, ", ")}\n")
    }
    return empty(red) ? 0 : 1
}
