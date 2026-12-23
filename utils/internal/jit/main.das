options gen2

require daslib/ast_boost
require daslib/clargs
require daslib/fio
require daslib/jobque_boost
require daslib/strings_boost
require dastest/folder_filter
require dastest/fs

require daslib/jit_env
require daslib/jit_cli
require llvm/daslib/llvm_jit_sweep
require llvm/daslib/llvm_jit_run // nolint:STYLE030 registration side effect: bakes the native llvm module into a standalone -exe build (see simulate() comment below)

[CommandLineArgs]
struct JitToolArgs {
    @clarg_positional
    @clarg_doc = "Input .das file(s) to JIT-compile"
    inputs : array<string>

    @clarg_name = "exe"
    @clarg_doc = "Emit a standalone executable instead of a shared library"
    exe : bool

    @clarg_name = "aot-object"
    @clarg_doc = "Emit a native .o (whole used function set) with a load ctor registering its functions into the AOT library, for static linking into a host binary"
    aot_object : bool

    @clarg_short = "o"
    @clarg_name = "output"
    @clarg_doc = "Output path, as given; empty: the hashed cache (dll), the script name (exe)"
    output : string

    @clarg_name = "lib-output-dir"
    @clarg_doc = "Batch --jit-lib: each input's library lands as <dir>/<name>, so one process emits many libraries - which is what amortizes the ~52-file dasLLVM compile-time load. --jit-lib itself is read by the backend, from the same command line"
    lib_output_dir : string

    @clarg_name = "lib-export-all"
    @clarg_doc = "Batch --jit-lib: export every public function whose signature C can spell, instead of only the [export_c] ones"
    lib_export_all : bool

    @clarg_name = "aot-macros"
    @clarg_doc = "Compile the inputs with aot_macros and rtti on, as a macro context compiles them: the macro code of a module is emitted too, for a compiler binary that runs with aot_macros"
    aot_macros : bool

    @clarg_name = "aot-object-prefix"
    @clarg_doc = "Batch --aot-object: derive each input's object as <dir>/_llvm_aot_generated/<prefix>_<name>.o, so one process emits many objects (amortizes the ~52-file dasLLVM compile-time load). Per-input; overrides --output."
    aot_object_prefix : string

    @clarg_name = "exclude"
    @clarg_doc = "Directory name(s) to skip during a recursive walk (matched on the folder's own name, at any depth). Repeatable."
    exclude : array<string>

    @clarg_short = "j"
    @clarg_name = "parallel"
    @clarg_doc = "Spawn worker subprocesses to compile in parallel. `--parallel 0` (or pass with no value) auto-picks get_total_hw_threads(); positive N uses N workers. Omit the flag entirely for in-process sequential compile. daslang's compile pipeline isn't thread-safe inside one process, so workers are full subprocesses like dastest's isolated mode."
    parallel : Option<int>

    @clarg_name = "sweep"
    @clarg_doc = "Delete the cached JIT artifacts the DAS_JIT_MANIFEST directory does not name, then exit; no input is compiled. The cache is .cache/daslang under the working directory."
    sweep : bool

    @clarg_name = "sweep-dry-run"
    @clarg_doc = "With --sweep: report what it would delete and delete nothing"
    sweep_dry_run : bool

    @clarg_short = "?"
    @clarg_name = "show-help"
    @clarg_doc = "Show help"
    help : bool
}

// Expand a positional input into concrete .das files. A named file is
// taken as-is; a directory is walked through dastest's scan (no
// "_"-prefixed entries, no expected-failure tests), skipping any
// directory named in `exclude` or declined by the root's .das_test.
def collect_das_files(path : string; exclude : array<string>; var cache : table<string; void?>;
                      var out : array<string>) : bool {
    let st = stat(path)
    if (!st.is_valid) {
        to_log(LOG_ERROR, "jit: no such input {path}\n")
        return false
    }
    if (st.is_reg) {
        if (path |> ends_with(".das")) {
            out |> push(path)
        }
        return true
    }
    if (!st.is_dir || find_index(exclude, base_name(path)) >= 0) {
        return true
    }
    return with_folder_filter(path) $(can_visit) {
        var found : array<string>
        let scanned = fs::scan_dir(path, cache, found, ".das") $(name) {
            return find_index(exclude, name) < 0 && can_visit |> invoke(name)
        }
        for (f in found) {
            if (!fs::is_expected_failure_test(f)) {
                out |> push(f)
            }
        }
        return scanned
    }
}

def print_usage() {
    print_help(get_command_info(type<JitToolArgs>), "jit")
    print("\nJIT tuning flags (also accepted):\n")
    print_help(get_command_info(type<JitCliOptions>), "jit")
}

// Files-per-child-invocation upper bound. Each chunk of up to this many files
// is dispatched to one worker subprocess that processes them sequentially. The
// cap exists because OSes limit total argv bytes (Linux MAX_ARG_STRLEN ~128k,
// total ARG_MAX ~2MB; Windows CreateProcess command-line ~32k). 1000 paths fits
// comfortably under all of them and still amortizes fork/exec across many compiles.
let WORKER_CHUNK_SIZE = 1000

// Reconstruct the child invocation for --parallel workers. The dispatcher pushes
// one chunk per task; the child re-execs this exe with the chunk's files as
// positional inputs plus the JIT tuning flags the user originally passed.
// Intentionally omits --parallel (child must stay sequential), --exclude (no
// walk on explicit files), and tool.output (would collide across files).
def build_worker_argv(exe_path : string; chunk : array<string>; tool : JitToolArgs; jit : JitCliOptions) : array<string> {
    var w : array<string>
    w |> reserve(2 + length(chunk) + 10)
    w |> push(exe_path)
    w |> push_from(chunk)
    if (tool.exe) {
        w |> push("--exe")
    }
    if (jit.opt_level |> is_some) {
        w |> push("--jit-opt-level")
        w |> push("{jit.opt_level |> unwrap}")
    }
    if (jit.size_level |> is_some) {
        w |> push("--jit-size-level")
        w |> push("{jit.size_level |> unwrap}")
    }
    if (jit.debug_info |> is_some) {
        w |> push("--jit-debug")
        w |> push(jit.debug_info |> unwrap ? "true" : "false")
    }
    if (jit.stack_frames |> is_some) {
        w |> push("--jit-stack")
        w |> push(jit.stack_frames |> unwrap ? "true" : "false")
    }
    if (jit.path_to_linker |> is_some) {
        w |> push("--jit-path-to-linker")
        w |> push(jit.path_to_linker |> unwrap)
    }
    return <- w
}

// Channel payload types — workhorse scalars (string, int) can't ride
// push_clone / for_each_clone directly because their finalizer (delete temp)
// doesn't apply, so wrap in structs like dastest's IsoInput/IsolatedResult.
// JitWorkItem ships a fully-built argv so the worker doesn't need to capture
// tool / jit (non-copyable structs across thread contexts).
struct JitWorkItem {
    chunk_id : int
    file_count : int
    argv : array<string>
}

struct JitWorkResult {
    chunk_id : int
    file_count : int
    exit_code : int
    captured : string
}

// One JitWorkItem per chunk, argv pre-composed here (main thread) so workers do no
// per-task setup. Chunk size comes from the worker count first — ceil(files/workers)
// gives each worker roughly equal work — capped at WORKER_CHUNK_SIZE so a huge file
// set doesn't blow OS argv limits; extra chunks just queue up.
def build_chunks(files : array<string>; worker_count : int; exe_path : string;
                 tool : JitToolArgs; jit : JitCliOptions) : array<JitWorkItem> {
    var chunk_size = (length(files) + worker_count - 1) / worker_count
    if (chunk_size > WORKER_CHUNK_SIZE) {
        chunk_size = WORKER_CHUNK_SIZE
    }
    if (chunk_size < 1) {
        chunk_size = 1
    }
    var chunks : array<JitWorkItem>
    var idx = 0
    while (idx < length(files)) {
        var item : JitWorkItem
        item.chunk_id = length(chunks)
        var inscope chunk_files : array<string>
        var stop = idx + chunk_size
        if (stop > length(files)) {
            stop = length(files)
        }
        chunk_files |> reserve(stop - idx)
        for (i in range(idx, stop)) {
            chunk_files |> push(clone_string(files[i]))
        }
        item.file_count = length(chunk_files)
        item.argv <- build_worker_argv(exe_path, chunk_files, tool, jit)
        chunks |> emplace(item)
        idx = stop
    }
    return <- chunks
}

def run_parallel(files : array<string>; tool : JitToolArgs; jit : JitCliOptions) : int {
    let argv0 <- get_command_line_arguments()
    if (empty(argv0)) {
        to_log(LOG_ERROR, "jit: --parallel: cannot determine own exe path (argv empty)\n")
        return 1
    }
    let exe_path = argv0[0]
    // --parallel 0 (or bare flag) → auto-pick hw threads, matching dastest's
    // isolated-mode policy.
    var totalThreads = tool.parallel |> unwrap_or(0)
    if (totalThreads <= 0) {
        totalThreads = get_total_hw_threads()
        if (totalThreads <= 0) {
            totalThreads = 1
        }
    }
    if (totalThreads > length(files)) {
        totalThreads = length(files)
    }
    var chunks <- build_chunks(files, totalThreads, exe_path, tool, jit)
    let totalChunks = length(chunks)
    if (totalThreads > totalChunks) {
        totalThreads = totalChunks
    }
    var rc = 0
    to_log(LOG_INFO, "jit: dispatching {length(files)} files in {totalChunks} chunks across {totalThreads} workers\n")
    with_channel(totalChunks) $(inputChannel) {
        with_channel(totalChunks) $(outputChannel) {
            with_job_status(totalThreads) $(completion) {
                for (_t in range(totalThreads)) {
                    new_thread <| @capture(= _t) { // `_t` placates the new_thread macro (capture frame must be non-empty); body never references it
                        for_each_clone(inputChannel) $(input : JitWorkItem#) {
                            var local_argv : array<string>
                            local_argv |> reserve(length(input.argv))
                            for (a in input.argv) {
                                local_argv |> push(clone_string(a))
                            }
                            var captured : string
                            let code = run_and_capture(local_argv, captured)
                            let res = JitWorkResult(chunk_id = input.chunk_id,
                                                    file_count = input.file_count,
                                                    exit_code = code,
                                                    captured = captured)
                            outputChannel |> push_clone(res)
                            outputChannel |> notify()
                        }
                        inputChannel |> release()
                        outputChannel |> release()
                        completion |> notify_and_release()
                    }
                }
                for (chunk in chunks) {
                    inputChannel |> push_clone(chunk)
                    inputChannel |> notify()
                }
                for (r in each_clone(outputChannel, type<JitWorkResult>)) {
                    print(r.captured)
                    if (r.exit_code != 0) {
                        to_log(LOG_ERROR, "jit: chunk {r.chunk_id} ({r.file_count} files) exited {r.exit_code}\n")
                        rc = 1
                    }
                }
                // the drain loop only proves all results were pushed; without this join
                // a straggler worker races the guard ("deleted while being used (ref=1)")
                completion |> join()
            }
        }
    }
    return rc
}

def private jit_setup_cop(var cop : CodeOfPolicies; input : string; tool : JitToolArgs; jit : JitCliOptions) : string {
        cop.jit_enabled = true
        cop.version_2_syntax = true
        cop.aot_module = true
        cop.threadlock_context = true
        cop.rtti = tool.aot_macros
        cop.aot_macros = tool.aot_macros
        if (jit.lib |> unwrap_or(false)) {
            cop.jit_dll_mode = false
            cop.export_public_functions = tool.lib_export_all
        } elif (tool.aot_object) {
            cop.jit_emit_object = true
            cop.jit_dll_mode = false
            cop.tune_frozen = true
        } elif (tool.exe) {
            cop.jit_exe_mode = true
            cop.jit_dll_mode = false
        } else {
            cop.jit_dll_mode = true
        }
        let object_name = "{tool.aot_object_prefix}_{replace(input, "/", "_")}"
        var out_path = ((tool.aot_object && !empty(tool.aot_object_prefix))
            ? to_generic_path(path_join(dir_name(input), "_llvm_aot_generated/{object_name}"))
            : tool.output)
        if (!empty(tool.lib_output_dir)) {
            let stem = (base_name(input) |> split("."))[0]
            out_path = "{tool.lib_output_dir}/{stem}"
        }
        if (!empty(out_path)) {
            cop.jit_output_path := out_path
        }
        cop.jit_opt_level = jit.opt_level |> unwrap_or(cop.jit_opt_level)
        cop.jit_size_level = jit.size_level |> unwrap_or(cop.jit_size_level)
        cop.jit_debug_info = jit.debug_info |> unwrap_or(cop.jit_debug_info)
        cop.emit_prologue = jit.stack_frames |> unwrap_or(cop.emit_prologue)
        return out_path
}


def jit_compile_one(input : string; tool : JitToolArgs; jit : JitCliOptions) : bool {
    var success = true
    ast_gc_guard() {
        var inscope access <- make_file_access("")
        access |> add_extra_module("just_in_time", "{get_das_root()}/daslib/just_in_time.das")
        using() $(var mg : ModuleGroup) {
            using() $(var cop : CodeOfPolicies) {
                let out_path = jit_setup_cop(cop, input, tool, jit)
                let ptl = jit.path_to_linker |> unwrap_or("")
                if (!empty(ptl)) {
                    cop.jit_path_to_linker := ptl
                }
                var ns : string
                compile_file(input, access, unsafe(addr(mg)), cop) $(ok, program, errors) {
                    if (!ok || program == null) {
                        to_log(LOG_ERROR, "jit: failed to compile {input}\n{errors}\n")
                        success = false
                        return
                    }
                    ns = string(program.thisNamespace)
                    // The jit_llvm simulate-macro — pulled into the target's module
                    // graph via the just_in_time extra module above — runs during
                    // simulate() and emits the .dll / .exe as a side effect. The
                    // target is compiled jit-aware (unsupported constructs lowered /
                    // marked no-jit correctly), which a post-simulate run_jit call
                    // would miss. `require llvm_jit_run` above bakes the native llvm
                    // module into a standalone -exe build of this tool.
                    simulate(program) $(sok, _context, serrors) {
                        if (!sok) {
                            to_log(LOG_ERROR, "jit: failed to simulate {input}\n{serrors}\n")
                            success = false
                        }
                    }
                }
                if (success) {
                    let target = tool.aot_object ? "AOT object" : (tool.exe ? "executable" : "shared library")
                    if (!empty(out_path)) {
                        let plat = get_platform_name()
                        let shared_ext = plat == "windows" ? ".dll" : (plat == "darwin" ? ".dylib" : ".so")
                        let suffix = tool.aot_object ? ".o" : (tool.exe ? "" : shared_ext)
                        to_log(LOG_INFO, "jit: wrote {target} for {input} -> {out_path}{suffix}\n")
                    } elif (tool.exe) {
                        let exe = default_exe_path(input)
                        to_log(LOG_INFO, "jit: wrote {target} for {input} -> {exe}\n")
                    } else {
                        to_log(LOG_INFO, "jit: wrote {target} for {input} under .cache/daslang/{ns}/\n")
                    }
                }
            }
        }
    }
    return success
}

[export]
def main() : int {
    var tool_r <- parse_args(type<JitToolArgs>)
    if (tool_r |> is_err) {
        to_log(LOG_ERROR, "jit: {tool_r |> unwrap_err}\n\n")
        print_usage()
        return 1
    }
    let tool <- tool_r |> move_unwrap
    if (tool.sweep) return jit_sweep_cli(".cache/daslang", g_env_jit.jit_manifest,
        tool.sweep_dry_run)
    if (tool.help || empty(tool.inputs)) {
        print_usage()
        return tool.help ? 0 : 1
    }
    var jit_r <- parse_args(type<JitCliOptions>)
    if (jit_r |> is_err) {
        to_log(LOG_ERROR, "jit: {jit_r |> unwrap_err}\n\n")
        print_usage()
        return 1
    }
    let jit <- jit_r |> move_unwrap

    var files : array<string>
    var inscope cache : table<string; void?>
    for (input in tool.inputs) {
        if (!collect_das_files(input, tool.exclude, cache, files)) {
            to_log(LOG_ERROR, "jit: cannot walk {input} - its .das_test did not compile, " +
                "or the scan failed\n")
            return 1
        }
    }
    if (empty(files)) {
        to_log(LOG_ERROR, "jit: no .das files found in inputs\n")
        return 1
    }

    if (tool.parallel |> is_some) {
        if (!empty(tool.output)) {
            to_log(LOG_ERROR, "jit: --parallel is incompatible with --output (multiple files would collide on one path)\n")
            return 1
        }
        return run_parallel(files, tool, jit)
    }

    var rc = 0
    for (f in files) {
        if (!jit_compile_one(f, tool, jit)) {
            rc = 1
        }
    }
    return rc
}
