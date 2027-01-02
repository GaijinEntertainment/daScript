options gen2
options _dasllama_internal = true

module _batch shared public

require ../../dasLLAMA/tests/_child_run.das   // the runner's own: how a child starts, its caches, its pass on record
require dasllama/dasllama_env   // env_set_knobs
require daslib/fio
require daslib/tune   // tune_manifest_explicit, tune_policy_env: what the children tune by
require daslib/strings_boost
require strings
require math

// A batch: the tests of one family on one home, each file a dastest of its own the way the platform's suite starts one - the engine and the
// tests out of a cache, compiled on several threads, machine code on - and a file that passed and has not changed since is not run again.
// The device modules a file has no use for are off in its process. A test that did not run is no pass: the batch is red, and says what is missing.
// No file of a batch opens a model: a model is tested by its card.

let private BATCH_SECONDS = 120         //! all of a batch's files together, their compile too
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

//! The races of Metal's kernels on this box, run where its tune file has none valid for the kernels as they are: the platform
//! suite's program (`BOX_RUNTIME_ROOT`), its output read as that suite reads it (`box_race_line`). Nothing is run where the
//! children race nothing (`box_race_possible`): a manifest the caller named, or a kernel policy with no crowns. False where it failed
def private metal_races_done() : bool {
    let metal = typeinfo builtin_module_exists(das_metal)
    if (!box_race_possible(metal, false, tune_manifest_explicit() ? "named" : "", tune_policy_env())) {
        print("the box's races: none owed under these tune settings\n")
        return true
    }
    let no_settings : array<tuple<name : string; value : string>>
    let cmd = child_cmd_root_leaving("{get_das_root()}/{BOX_RUNTIME_ROOT}", no_settings, "", "-jit -module-cache {BOX_RUNTIME_CACHE}", left_out("metal/"))
    let t0 = ref_time_ticks()
    var out = ""
    let rc = unsafe(popen(cmd) $(f) {
        out = fread(f)
    })
    let line = box_race_line(rc, out, double(get_time_nsec(t0)) / 1000000000.0lf)
    print(line.text)
    print("the box's races: {get_time_nsec(t0) / 1000000000l} s, none of the batch's {BATCH_SECONDS} s\n")
    return !line.warn
}

//! what is left of a batch begun at `begun`, in whole seconds, and a second at the least: the time a test of its next file has
def private seconds_left(begun : int64) : int64 => max(int64(BATCH_SECONDS) - get_time_nsec(begun) / 1000000000l, 1l)

//! Runs `entries` one after another, each a file's path under this folder: 0, or 1 if any is red or the batch took more than
//! `BATCH_SECONDS`. A path may have settings ahead of it, `NAME=value path`: the file is run under them, its pass on a record of its own.
//! A batch of `metal_races` first races what the box's tune file lacks (`metal_races_done`): that time is said, and is none of the batch's.
//! `--rerun` runs those that passed before too
def run_batch(name : string; entries : array<string>; metal_races : bool = false) : int {
    chdir(get_das_root())
    let unknown = unknown_setting(entries)
    if (!empty(unknown)) {
        print("{name}: RED, nothing run: {unknown} is no setting of this engine\n")
        return 1
    }
    if (metal_races && !metal_races_done()) {
        print("{name}: RED, nothing run: the box's races failed\n")
        return 1
    }
    let again = has_value(get_command_line_arguments(), "--rerun")
    let stamp = pass_stamp_of(array<string>(), child_cpu(), "{env_set_knobs()}{child_disabled_modules()}")
    let common = "--compile-threads {CHILD_COMPILE_THREADS} --module-cache-dir {child_cache_dir(das_exe(), false)} --pass-stamp {stamp}"
    let begun = ref_time_ticks()
    var inscope red : array<string>
    for (entry in entries) {
        let t0 = ref_time_ticks()
        var ran = run_file(entry, "{common} --timeout {seconds_left(begun)}{again ? "" : " --skip-fully-cached"}")
        if (ran.recorded && ran.skipped != 0) {     // what was missing then may be here now
            ran = run_file(entry, "{common} --timeout {seconds_left(begun)}")
        }
        if (ran.code != 0 || ran.skipped != 0) {
            red |> push(entry)
        }
        let verdict = ran.code != 0 ? "RED" : ran.skipped != 0 ? "RED, {ran.skipped} tests did not run" : "green"
        print("{entry}: {verdict}, {get_time_nsec(t0) / 1000000000l} s\n")
    }
    let took = get_time_nsec(begun) / 1000000000l
    print("{name}: {length(entries) - length(red)} of {length(entries)} files green, {took} s\n")
    if (!empty(red)) {
        print("red: {join(red, ", ")}\n")
    }
    if (get_time_nsec(begun) > int64(BATCH_SECONDS) * 1000000000l) {
        print("{name}: RED, {took} s is past the {BATCH_SECONDS} s a batch has: what takes longer is a kernel's test in modules/dasLLAMA/tests or a row of the model's card (REVIEW.md)\n")
        return 1
    }
    return empty(red) ? 0 : 1
}
