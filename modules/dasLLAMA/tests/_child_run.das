options gen2
options _dasllama_internal = true

module _child_run shared public

require daslib/fio
require dastest/testing_support   // with_env_variables: the log floor a child is spawned under, put back
require daslib/strings_boost
require strings
require dasllama/dasllama_env   // tune_policy_keeps_crowns
require ../performance/box_ident.das   // probe_cpu_brand: the exe is built for this box's CPU
require _daslang_argv public   // child_disable_flags: the modules a child leaves out

// a test's child process: this binary on a root fixture of this folder, under named environment
// settings, its stdout and stderr read whole - the instrument of every once-per-process contract

//! the running daslang binary, as the command line names it
def das_exe() : string {
    let args <- get_command_line_arguments()
    return empty(args) ? "" : args[0]
}

//! `blk` with DAS_LOG_LEVEL and DAS_LOGGER_LEVEL (which wins where both are set) both info for the children it spawns,
//! each put back after: the lines a child logs at LOG_INFO reach its captured output whatever level the test runs under
def with_child_log_info(blk : block<() : void>) {
    with_env_variables([(name = "DAS_LOG_LEVEL", value = "info"), (name = "DAS_LOGGER_LEVEL", value = "info")], blk)
}

//! run `cmd` to its end (five minutes at most); `output` is everything it printed, the result its exit code
def run_child(cmd : string; var output : string&) : int => run_child_within(cmd, 300.0, output)

//! a verb of the test child's wall in seconds: under the wall of the test that spawns it
let CHILD_VERB_SECONDS = 25.0

//! the threads a child compiles its test program on (dastest's --compile-threads): the program is the engine whole, minutes on
//! one thread wherever an engine module changed; the children run one at a time, so the threads are the run's own
let CHILD_COMPILE_THREADS = 4

//! `run_child` for a verb of the test child (`child_verb_cmd`): killed, with everything it spawned, past `CHILD_VERB_SECONDS`
def run_verb_child(cmd : string; var output : string&) : int => run_child_within(cmd, CHILD_VERB_SECONDS, output)

//! `run_verb_child` for a verb whose own work outlasts `CHILD_VERB_SECONDS`: killed past `seconds`
def run_verb_child(cmd : string; seconds : float; var output : string&) : int => run_child_within(cmd, seconds, output)

def private run_child_within(cmd : string; seconds : float; var output : string&) : int {
    return unsafe(popen_timeout(cmd, seconds, $(f) {
        if (f != null) {
            output = fread(f)
        }
    }))
}

//! the command that runs `root` (a file of this folder) under `envs` on this platform's shell, stderr folded into stdout;
//! an empty value unsets the variable on both shells; `args` follow the root after `--`, and `jit` runs it under -jit
def child_cmd(root : string; envs : array<tuple<name : string; value : string>>; args : string = ""; jit : bool = false) : string => child_cmd_at("modules/dasLLAMA/tests/{root}", envs, args, jit)

//! `child_cmd` for a root at `path`, relative to the das root - dastest's own, to run a test file of this folder whole
def child_cmd_at(path : string; envs : array<tuple<name : string; value : string>>; args : string = ""; jit : bool = false) : string
    => child_cmd_root("{get_das_root()}/{path}", envs, args, jit ? "-jit" : "")

//! `child_cmd` for a root at the full path `root`, `host` the host flags ahead of it (`-jit`, `-module-cache <path>`); the
//! modules `DASLLAMA_DISABLE_MODULES` names are left out, as the runner leaves them out of its children
def child_cmd_root(root : string; envs : array<tuple<name : string; value : string>>; args : string = ""; host : string = "") : string
    => child_cmd_root_leaving(root, envs, args, host, child_disabled_modules())

//! `child_cmd_root` leaving out the modules of the comma list `disabled`, each `--disable-module` right after the binary.
//! Non-private: the runner's tests read it
def child_cmd_root_leaving(root : string; envs : array<tuple<name : string; value : string>>;
                           args, host, disabled : string) : string {
    let host_flags = empty(host) ? "" : " {host}"
    let tail = empty(args) ? "" : " -- {args}"
    let exe = "\"{das_exe()}\"{disable_module_flags(disabled)}"
    return shell_line(envs, "{exe}{host_flags} -dasroot \"{get_das_root()}\" \"{root}\"{tail}")
}

//! the shell line that runs `core` under `envs`, stderr folded into stdout
def private shell_line(envs : array<tuple<name : string; value : string>>; core : string) : string {
    let win = get_platform_name() == "windows"
    let prefix = build_string() $(w) {
        for (e in envs) {
            w |> write(win ? "set \"{e.name}={e.value}\"&& " : "{e.name}={e.value} ")
        }
    }
    return shell_command("{prefix}{core} 2>&1")
}

// ===== the test child: one program, a verb a contract =====

let private CHILD_ROOT = "modules/dasLLAMA/tests/_child_root.das"
let private CHILD_EXE_DIR = ".cache/daslang/dasllama_child"
let private CHILD_BUILD_SECONDS = 1800l   //! the two builds' cap: an engine compile on the slowest box, several times over
//! the source folders the test child's build reads, by their `.das` files: an edit under one re-keys the exe
let private CHILD_SOURCE_DIRS = fixed_array("daslib", "dastest", "modules/dasLLAMA/dasllama", "modules/dasLLAMA/tests",
    "modules/dasLLVM/daslib", "modules/dasMetal/metal", "modules/dasVulkan/daslib", "modules/dasSpirv/spirv", "modules/dasCUDA/cuda")

//! the folders the exe's key reads. Non-private: the runner's tests read it
def child_source_dirs() : array<string> => [for (rel in CHILD_SOURCE_DIRS); rel]
//! the environment a build bakes into the exe: the tune and JIT settings macros read at compile time
let private CHILD_BUILD_ENVS = fixed_array("DAS_TUNE_MANIFEST", "DAS_TUNE_FORCE", "DAS_TUNE_POLICY", "DAS_TUNE_MODE", "DAS_JIT_BASELINE",
    "DASLLAMA_DISABLE_MODULES")

//! the compiler and runtime libraries under the das root's `lib/`, sorted - the binary by what it is built of, whatever
//! launcher names it. The folder's own `.` and `..` are no library: their times move with every file made in the tree's
//! root, and a key that took them is a new key a session. Non-private: the runner's tests read it
def child_lib_names() : array<string> {
    var libs : array<string>
    dir("{get_das_root()}/lib") $(name) {
        if (name != "." && name != "..") {
            libs |> push(clone_string(name))
        }
    }
    sort(libs)
    return <- libs
}

var private g_child_cpu = ""

//! this box's CPU brand, probed once a process
def child_cpu() : string {
    if (empty(g_child_cpu)) {
        g_child_cpu = probe_cpu_brand()
    }
    return g_child_cpu
}

//! the size and time of the file at `path` as one word, `sep` between them, zeros for a missing one: what a key that
//! goes stale with the file folds in
def file_stamp(path : string; sep : string = ":") : string {
    let st = stat(path)
    return "{int64(st.size)}{sep}{int64(st.mtime)}"
}

//! The key of the test child's exe for this tree, binary, box and build environment (`child_exe_key_for` on this box's CPU)
def child_exe_key() : string => child_exe_key_for(child_cpu())

//! The key of the test child's exe built on the CPU `cpu`: the size and time of the libraries the binary is built of (the
//! binary's own where the tree has no `lib/`) and of every `.das` the build can read - a tests-folder file counts where
//! it is the child's own (`_child_*.das`) - the values of the compile-time variables, and the CPU, which the exe's
//! kernels are built for: an exe another CPU built is a stale one. A changed key is a stale exe. Non-private: the
//! runner's tests read it
def child_exe_key_for(cpu : string) : string {
    let root = get_das_root()
    var h = fnv1a("cpu={cpu}", FNV1A_SEED)
    var libs <- child_lib_names()
    for (name in libs) {
        let stamp = file_stamp("{root}/lib/{name}")
        h = fnv1a("lib/{name}:{stamp}", h)
    }
    if (empty(libs)) {
        h = fnv1a(file_stamp(das_exe()), h)
    }
    for (name in CHILD_BUILD_ENVS) {
        h = fnv1a("{name}={get_env_variable(name)}", h)
    }
    for (rel in CHILD_SOURCE_DIRS) {
        let own = rel == "modules/dasLLAMA/tests"
        var inscope names : array<string>
        dir("{root}/{rel}") $(name) {
            if (name |> ends_with(".das") && (!own || name |> starts_with("_child_"))) {
                names |> push(clone_string(name))
            }
        }
        sort(names)
        for (name in names) {
            let stamp = file_stamp("{root}/{rel}/{name}")
            h = fnv1a("{rel}/{name}:{stamp}", h)
        }
    }
    return "{h}"
}

//! the engine's public entry modules: what a program with no escape line may require
let ENTRY_REQUIRES = fixed_array("require dasllama/dasllama", "require dasllama/dasllama_llm_adapter",
    "require dasllama/dasllama_exchange_schema", "require dasllama/dasllama_bench")

//! a one-function program requiring `requires` (one a line), no escape line
def fixture_source(requires : array<string>) : string =>
    join(requires, "\n") + "\n\n[export]\ndef main() " + "\{\n    print(\"ok\\n\")\n\}\n"

//! The module-cache record of the entry program's compile (`fixture_source` of `ENTRY_REQUIRES`) where the one for this
//! tree is built, else "": the record is one program's, read and rewritten by every compile handed it, so the entry
//! program's compile alone takes it - an engine parse the runner already paid
def child_compile_cache() : string {
    let path = child_cache_path(child_exe_key())
    return stat(path).is_valid ? path : ""
}

//! the entry program's file beside its record (`child_compile_cache`): a record serves the root it was written from, by
//! path, and a copy of the same text elsewhere reparses the engine
def child_entry_program() : string => "{dir_name(child_cache_path(child_exe_key()))}/entries.das"

def private child_cache_path(key : string) : string => "{get_das_root()}/{CHILD_EXE_DIR}/{key}/engine.dascache"

//! where the test child's exe for `key` sits under the das root
def child_exe_path(key : string) : string
    => "{get_das_root()}/{CHILD_EXE_DIR}/{key}/dasllama_test_child{get_platform_name() == "windows" ? ".exe" : ""}"

//! one build of the pair `child_exe_ensure` runs: its process, what it printed so far, and its exit code once it ended
struct private ChildBuild {
    proc : process
    out : array<string>
    rc : int = process_running
}

//! takes the lines `b` has ready and its exit code where it ended; true while it runs
def private build_step(var b : ChildBuild) : bool {
    return false if (b.rc != process_running)
    unsafe {
        while (process_drain(b.proc) $(line) { b.out |> push(clone_string(line)) }) {
        }
        b.rc = process_poll(b.proc)
    }
    return b.rc == process_running
}

//! Builds the test child's exe and the entry program's compile record for this tree where either is not current, those
//! of earlier keys removed first - the two builds side by side, each an engine compile. Returns a failed build's output,
//! "" on success or where both were current. The runner calls it before its first child of a run: no test's wall admits
//! an engine compile
[arch(at = "../ARCHITECTURE_ENGINE_SUPPORT.md#test-child")]
def child_exe_ensure() : string {
    let key = child_exe_key()
    let path = child_exe_path(key)
    let cache = child_cache_path(key)
    return "" if (stat(path).is_valid && stat(cache).is_valid)
    let root = get_das_root()
    rmdir_rec("{root}/{CHILD_EXE_DIR}")
    mkdir_rec(dir_name(path))
    let entries = child_entry_program()
    return "the entry program was not written: {entries}" if (!fwrite(entries, fixture_source([for (line in ENTRY_REQUIRES); line])))
    var exe = ChildBuild()
    var parse = ChildBuild()
    let noenv : array<string>
    let threads = "{CHILD_COMPILE_THREADS}"
    var inscope exe_argv <- daslang_argv(das_exe(), ["-dasroot", root, "-compile-threads", threads, "-exe",
        "-output", path, "{root}/{CHILD_ROOT}", "--", "--jit-split-modules=-1"])
    var inscope parse_argv <- daslang_argv(das_exe(), ["-dasroot", root, "-compile-threads", threads,
        "-module-cache", cache, "-compile-only", entries])
    unsafe {
        exe.proc = spawn_process(exe_argv, "", noenv)
        parse.proc = spawn_process(parse_argv, "", noenv)
    }
    let t0 = ref_time_ticks()
    var late = false
    while (!late) {
        let building = build_step(exe)
        let parsing = build_step(parse)
        break if (!building && !parsing)
        sleep(50u)
        late = get_time_nsec(t0) / 1000000000l > CHILD_BUILD_SECONDS
    }
    unsafe {
        close_process(exe.proc)
        close_process(parse.proc)
    }
    return "the test child's builds did not end in {CHILD_BUILD_SECONDS} s" if (late)
    return "the test child did not build (exit {exe.rc}):\n{join(exe.out, "\n")}" if (exe.rc != 0 || !stat(path).is_valid)
    return "the entry program did not compile (exit {parse.rc}):\n{join(parse.out, "\n")}" if (parse.rc != 0 || !stat(cache).is_valid)
    //! a new exe's first start is slow on some hosts: paid here, not inside a test's wall
    var out : string
    let warm = run_and_capture([path, "ping"], out, 300.0)
    return warm == 0 ? "" : "the test child built and its first start failed (exit {warm}):\n{out}"
}

//! the opening of the skip a verb's cell records where no test child's exe stands; run.das counts its skips by it
let CHILD_EXE_SKIP = "the test child's exe is not built for this tree, binary and environment"

//! the standing areas a runner command names to reach any test file; test_run_suites.das holds it to run.das's
let CHILD_RUN_AREAS = "audio,vision,tts,translate,llm,infra"

//! the base names of the test files this dastest process was handed (`--test`, `--together`), comma-joined; "" where a
//! value is a folder, which no `--only` token names
def child_test_files() : string => child_test_files(get_command_line_arguments())

//! `child_test_files` over the command line `args`
def child_test_files(args : array<string>) : string {
    var names : array<string>
    for (i in range(1, length(args))) {
        continue if (args[i - 1] != "--test" && args[i - 1] != "--together")
        return "" if (!(args[i] |> ends_with(".das")))
        names |> push(base_name(args[i]))
    }
    return join(names, ",")
}

//! the skip text of a verb cell with no exe for `key`: the reason, and the runner command that builds the exe and runs
//! `files` (`child_test_files`)
def child_exe_skip_text(key, files : string) : string {
    let only = empty(files) ? "" : " --only {files}"
    return ("{CHILD_EXE_SKIP} (key {key}): plain dastest builds none, and the root compiled inside the cell would answer "
        + "otherwise - run it through the suite runner, which builds the exe first: cd {get_das_root()} && {das_exe()}{child_disable_flags()} -jit "
        + "modules/dasLLAMA/tests/run.das -- --area {CHILD_RUN_AREAS}{only}")
}

//! The command that runs the test child's `verb` under `envs`, stderr folded into stdout, on the standalone exe the runner
//! built for this tree. With none built the cell skips here, its reason and the runner command on a warning line - only
//! a dastest run outside the runner reaches it, and has no summary to carry it: dastest records a panic whose text opens
//! with `test skipped` as the cell's skip
def child_verb_cmd(verb : string; envs : array<tuple<name : string; value : string>>; args : string = "") : string {
    let key = child_exe_key()
    let path = child_exe_path(key)
    if (!stat(path).is_valid) {
        to_log(LOG_WARNING, "\tskipped: {child_exe_skip_text(key, child_test_files())}\n")
        panic("test skipped")
    }
    let tail = empty(args) ? verb : "{verb} {args}"
    return shell_line(envs, "\"{path}\" {tail}")
}

//! the rest of the line after `key` in a child's output `out` ("" where no line carries it)
def line_after(out, key : string) : string {
    let at = find(out, key)
    return "" if (at < 0)
    let from = at + length(key)
    let eol = find(out, "\n", from)
    return strip(slice(out, from, eol < 0 ? length(out) : eol))
}

let MODULE_CACHE = ".cache/daslang/module_cache/dastest.dascache"
//! the children's per-test AST records (dastest's --module-cache-dir), one folder per daslang binary: a record is
//! keyed by the binary, so a rebuild opens a new folder and the run removes the folders of the binaries before it
let CHILD_CACHE_ROOT = ".cache/daslang/module_cache/dastest_tests"

//! the "N tests, P passed, F failed, E errors, S skipped" summary's skipped count, 0 when absent
def skipped_cells(summary : string) : int {
    for (part in split(summary, ",")) {
        let s = strip(part)
        if (s |> ends_with(" skipped")) {
            return to_int(slice(s, 0, length(s) - length(" skipped")))
        }
    }
    return 0
}

//! What a child's pass on record rests on and its compile record does not see: the box's `cpu`, the environment the child runs
//! under (`env`: a pass on one GPU home is none on another), and the model files it opens, each a line of `models` that names
//! its size and time
def pass_stamp_of(models : array<string>; cpu, env : string) : string {
    let text = build_string() $(var w) {
        w |> write(cpu)
        w |> write("\n")
        w |> write(env)
        for (line in models) {
            w |> write("\n")
            w |> write(line)
        }
    }
    return "{hash(text)}"
}

//! the per-test cache folder of the run's binary, and the folders of earlier binaries removed when the run is
//! on its own binary (a --das dry run keeps them); "" when the binary cannot be stat'd, and the children get
//! no cache. A record serves a child's unchanged module prefix: the engine's compile (~90 s a file) becomes a
//! read of a few seconds, so a re-run pays the test, not the parse. Non-private: test_run_suites.das gates it
def child_cache_dir(das_exe : string; own_binary : bool) : string {
    return "" if (!fexist(das_exe))
    let id = file_stamp(das_exe, "-")
    let dir = "{CHILD_CACHE_ROOT}/{id}"
    mkdir_rec(dir)
    if (own_binary) {
        var dead : array<string>
        fio::dir(CHILD_CACHE_ROOT) $(name) {
            if (name != id && name != "." && name != "..") {
                dead |> push(name)
            }
        }
        for (name in dead) {
            var why : string
            rmdir_rec("{CHILD_CACHE_ROOT}/{name}", why)
            let note = empty(why) ? "" : " - {why}"
            to_log(LOG_INFO, "CACHE removed {CHILD_CACHE_ROOT}/{name} (an earlier binary's records){note}\n")
        }
    }
    return dir
}

//! the per-box runtime file's program (`dasllama_box_runtime_file`): it races the Metal crowns where the file is not
//! valid for this tree's kernels, and says where the file is
let BOX_RUNTIME_ROOT = "modules/dasLLAMA/tests/_box_runtime_root.das"
//! that program's compile record
let BOX_RUNTIME_CACHE = ".cache/daslang/module_cache/box_runtime.dascache"

//! Whether a run's children may race the Metal crowns at their first Metal load, inside a test's wall: a build with the
//! Metal module, children reading no tune manifest (`manifest`, the caller's or the box's), a kernel policy that keeps
//! the crowns (not `--no-tune`'s reference, nor `fallback`). Non-private: test_run_suites.das pins each answer
def box_race_possible(metal_build, no_tune : bool; manifest, policy : string) : bool
    => metal_build && !no_tune && empty(manifest) && tune_policy_keeps_crowns(policy)

//! the BOXRACE line the per-box runtime program's exit `rc` and output `out` make, `secs` its
//! seconds: `warn` where it failed - a nonzero exit, or no file named - the race's line where it
//! raced, no line where a valid file held. Non-private: test_run_suites.das pins each line
def box_race_line(rc : int; out : string; secs : double) : tuple<warn : bool; text : string> {
    if (rc != 0 || find(out, "BOX_FILE=[]") >= 0) {
        return (warn = true,
            text = "BOXRACE failed (exit {rc}): the children race themselves\n{out}\n")
    } elif (find(out, "metal crowns raced") >= 0) {
        return (warn = false,
            text = "BOXRACE Metal crowns raced for the box file, no wall ({secs}s)\n")
    }
    return (warn = false, text = "")
}
