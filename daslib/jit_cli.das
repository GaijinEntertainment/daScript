options gen2
options indenting = 4

module jit_cli shared private

require daslib/clargs
require daslib/ast_boost
require daslib/fio

//! Shared JIT command-line option schema.
//!
//! Declared here so both the `jit_llvm` simulate-macro and the
//! repo's `jit` driver parse the exact same flags.

[CommandLineArgs]
struct public JitCliOptions {
    @clarg_name = "jit-opt-level"
    @clarg_doc = "JIT: LLVM optimization level (0..3); 0 disables all passes"
    opt_level : Option<int>

    @clarg_name = "jit-size-level"
    @clarg_doc = "JIT: LLVM size-optimization level (0..2)"
    size_level : Option<int>

    @clarg_name = "jit-split-modules"
    @clarg_doc = "JIT (dll mode, and a host-target -exe on request - an exe's default stays one unit): partition codegen per das-module - one .o per module, linked into the ONE cached DLL (an exe links them with its entry in a partition of its own). -1 = split + auto threads (JobQue count; the default); 1 = split with serial emit; N>1 = split + N optimize/emit threads; 0 = monolithic emission, one context with full cross-module inlining, which split partitions lose (thread count never changes the artifact - split DLLs cache under one distinct key). Script-level pin for the DLL path: options _jit_split_modules = N; an exe splits only when its build command asks"
    split_modules : Option<int>

    @clarg_name = "jit-obj-cache"
    @clarg_doc = "JIT (with --jit-split-modules, a DLL or an -exe without --jit-lto): reuse cached per-module partition objects, keyed by a chained module-prefix hash - a changed das-module re-emits itself and every module after it in program order; unchanged prefix modules link their cached .o. Require order is therefore the cache layout: place hot-edit modules as late in the require chain as their dependencies allow. 1 = on (default under split; off for a DLL under a pinned jit_output_path, where no GC runs); 0 = always re-emit with positional object names. Script-level pin: options _jit_obj_cache = false"
    obj_cache : Option<int>

    @clarg_name = "jit-lto"
    @clarg_doc = "JIT (host-target -exe): link with LTO. Such an exe builds split (one partition a das module) with bitcode partitions, and the link runs regular LTO at level 3 so code inlines across das modules and, with --jit-static over bitcode runtime archives, into the runtime: lld-link takes /opt:lldlto=3, a POSIX build links through clang++-<bundled LLVM major> (or a clang++ at least that new) with -flto -O3, and without such a driver the exe links without LTO. --jit-split-modules=0 builds one unit, which links without LTO"
    lto : Option<bool>

    @clarg_name = "jit-aot-lto"
    @clarg_doc = "AOT objects (jit_emit_object) hold LLVM IR instead of machine code, for a host whose link runs LTO; the host linker must read the IR of this LLVM version. Same as DAS_JIT_AOT_LTO"
    aot_lto : Option<bool>

    @clarg_short = "g"
    @clarg_name = "jit-debug"
    @clarg_doc = "JIT: emit debug info / symbols"
    debug_info : Option<bool>

    @clarg_name = "jit-stack"
    @clarg_doc = "JIT: retain a logical daslang stack frame for every generated function and block"
    stack_frames : Option<bool>

    @clarg_short = "d"
    @clarg_name = "jit-dump"
    @clarg_optional_value
    @clarg_doc = "JIT: print the generated LLVM IR, or with =PATH write it to that file"
    dump_ir : Option<string>

    @clarg_name = "jit-remarks"
    @clarg_doc = "JIT: print LLVM optimization remarks of passes matching the regex"
    remarks : Option<string>

    @clarg_name = "jit-remarks-missed"
    @clarg_doc = "JIT: as --jit-remarks, for the transformations a matching pass declined"
    remarks_missed : Option<string>

    @clarg_name = "jit-remarks-analysis"
    @clarg_doc = "JIT: as --jit-remarks, for the analysis behind a matching pass's decision"
    remarks_analysis : Option<string>

    @clarg_name = "jit-target"
    @clarg_doc = "JIT: cross-compile target triple (use with -exe; e.g. wasm32-unknown-emscripten)"
    target : Option<string>

    @clarg_name = "jit-target-arch"
    @clarg_doc = "JIT: the CPU class to build for (e.g. arm-neon), beside --jit-target; wins over DAS_JIT_BASELINE"
    target_arch : Option<string>

    @clarg_name = "jit-compile-only"
    @clarg_doc = "JIT: build + verify + optimize the module (print it with --jit-dump), then stop — no artifact written, no DLL loaded, no jitted function installed; the program runs interpreted. The cross-emission smoke rail (e.g. --jit-target=x86_64-unknown-linux-gnu with DAS_JIT_X64_FORCE_FEATURES)."
    compile_only : Option<bool>

    @clarg_name = "jit-runtime-lib"
    @clarg_doc = "JIT: explicit path to libDaScript_runtime.a (wasm cross-compile); overrides auto-locate under web/output/lib/"
    runtime_lib : Option<string>

    @clarg_name = "jit-emit-object"
    @clarg_doc = "JIT (-exe wasm cross-compile): emit the linkable object only and skip the emcc link, so the caller (e.g. daspkg release wasm) runs emcc with module archives + flags. Object is written to -output verbatim."
    emit_object : Option<bool>

    @clarg_name = "jit-threads"
    @clarg_doc = "JIT (-exe wasm cross-compile): emit a -pthread-compatible object (+atomics,+bulk-memory) for linking against the threaded runtime archives (web/output64mt). The emcc link must also pass -pthread."
    threads : Option<bool>

    @clarg_name = "jit-check-abi"
    @clarg_doc = "JIT (-exe): emit a startup check that compares every used handled-type's HOST-baked size + field offsets against the TARGET runtime annotation and warns on stderr — reporting ALL divergences — on any mismatch; a clean run prints nothing and the program runs either way. Diagnostic for the cross-compile C++ ABI layout class (wasm). Off by default."
    check_abi : Option<bool>

    @clarg_name = "jit-sanitize"
    @clarg_doc = "JIT: instrument the emitted IR - address runs LLVM's asan pass, undefined runs LLVM's bounds check on every access to an object of known size, which reports through the ubsan runtime; address,undefined combines them and none turns both off. With no list, a daslang built under a sanitizer instruments with its own. The code calls the sanitizer runtime, so the host daslang must be built with it (-DDAS_USE_SANITIZER); an -exe or -lib links with -fsanitize= for the host's sanitizers and the requested ones, through clang++ unless --jit-path-to-linker names another driver. Script-level pin: options _jit_sanitize = \"address\""
    sanitize : Option<string>

    @clarg_name = "jit-wrappers"
    @clarg_doc = "JIT: the wrapper the interpreter calls, for a JIT function nothing outside JIT code needs. wrapper keeps the real one; panic replaces it with one that fails naming the function, so LLVM sees every caller; auto does that unless an interpreted function or a global uses the function. Exported, init and finalize, macro, address-taken, lambda, generator and pinvoke functions and structure initializers always keep the real one. Default: wrapper for an AOT object or an AOT host, panic for -exe and -lib, auto for a JIT run"
    wrappers : Option<string>

    @clarg_name = "jit-linker-string"
    @clarg_doc = "JIT: extra args inserted verbatim into the host linker cmd. POSIX/mingw drive a compiler driver (e.g. -fsanitize=undefined works); Windows-MSVC drives lld-link, so pass link.exe-style flags."
    linker_string : Option<string>

    @clarg_name = "jit-path-to-linker"
    @clarg_doc = "JIT: explicit linker binary (overrides default c++/clang/lld-link). Windows-MSVC builds a link.exe-flavored cmd (/DLL /OUT:) — pass a link.exe-compatible linker; elsewhere match the compiler daslang was built with to avoid sanitizer runtime mismatch."
    path_to_linker : Option<string>

    @clarg_name = "jit-lib"
    @clarg_doc = "JIT: emit a C-ABI native library plus its C header instead of running the program. Script-level pin: options _jit_lib = true"
    lib : Option<bool>

    @clarg_name = "jit-lib-export-marked"
    @clarg_doc = "JIT (-lib): export every function the program already marks [export], not only the [export_c] ones. Selection only - unlike -lib-export-all it marks nothing itself, so a non-representable signature is still a hard error. Script-level pin: options _jit_lib_export_marked = true"
    lib_export_marked : Option<bool>

    @clarg_name = "jit-embed-module-cache"
    @clarg_doc = "JIT (AOT object): copy the program's own module record out of this module-cache stream into the object; its load ctor registers it, and a host compile serves that module from it while the module's source and the sources it uses match the ones the stream was written from"
    embed_module_cache : Option<string>

    @clarg_name = "jit-static"
    @clarg_doc = "JIT (-lib, -exe): -lib writes an archive, -exe links the runtime in"
    lib_static : Option<bool>

    @clarg_name = "jit-lib-bindings"
    @clarg_doc = "JIT (-lib): also write daslang `[extern]` bindings for the emitted library to this path, so a daslang host requires them instead of hand-writing the declarations or parsing the C header"
    lib_bindings : Option<string>

    @clarg_name = "jit-register-all-modules"
    @clarg_doc = "JIT (-exe only): register all builtin native modules (math, fio, dasbind, ...) at exe startup, so a standalone compiler-driver exe can recompile arbitrary daslang at runtime"
    register_all_modules : Option<bool>

    @clarg_name = "list-shared-modules"
    @clarg_doc = "JIT (-exe): write a JSON of the shared modules it needs to this path"
    list_shared_modules : Option<string>

    @clarg_name = "force-shared-module"
    @clarg_doc = "JIT (-exe): add a shared module to that JSON, by daslang or package name"
    force_shared_module : array<string>

    @clarg_name = "jit-help"
    @clarg_doc = "JIT: print this list of JIT flags and exit"
    jit_help : bool
}

//! `parse_args` for `typ` over the whole command line
def public parse_command_line(typ : auto(TT)) : Result<TT -const -&; string> {
    var inscope args <- get_program_args()
    return <- _::parse_args(type<TT -const -&>, args)
}

//! The JIT flags of this run, read from the whole command line: the
//! release flags come ahead of the script, the `--jit-*` flags after
//! `--`, and no driver flag shares a name with one.
def public jit_cli_options() : Result<JitCliOptions; string> =>
    <- parse_command_line(type<JitCliOptions>)

//! `jit_cli_options`, or the defaults when a flag fails to parse; the
//! JIT entry reports that error
def public jit_cli_options_or_default() : JitCliOptions {
    let r <- jit_cli_options()
    return <- r |> unwrap_or_default
}

//! where an -exe without -output goes: the script's name in the
//! current directory, `.exe` added on Windows
def public default_exe_path(script : string) : string =>
    "{stem(script)}{get_platform_name() == "windows" ? ".exe" : ""}"


//! The `--jit-help` text.
def public jit_cli_help() : string =>
    format_help(get_command_info(type<JitCliOptions>), "-jit|-exe|-lib <script>")

//! The JIT entry's gate on its own flags: `--jit-help` prints them
//! and ends the process, a flag that fails to parse is logged and
//! fails the run - every later read takes the defaults.
def public jit_cli_gate() : bool {
    let r <- jit_cli_options()
    if (r |> is_err) {
        to_log(LOG_ERROR, "LLVM JIT: {r |> unwrap_err}\n")
        return false
    }
    if ((r |> unwrap).jit_help) {
        print(jit_cli_help())
        unsafe(exit(0))
    }
    return true
}

//! `--jit-compile-only` over `options _jit_compile_only`
def public jit_compile_only(cli : JitCliOptions; prog : Program?) : bool =>
    cli.compile_only |> unwrap_or(
        (prog._options |> find_arg("_jit_compile_only")) ?as tBool ?? false)
