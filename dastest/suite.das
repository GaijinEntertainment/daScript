options gen2
options indenting = 4
options relaxed_pointer_const

module suite shared

require daslib/ast
require strings
require daslib/debugger
require daslib/fio
require fs
require daslib/strings_boost
require daslib/json_boost
require daslib/defer
require math

require dastest_clargs
require kill_switch
require log
require result_cache
require uriparser
require testing
require testing_support
require suite_result public

//! a standalone exe reports jit_enabled() but carries no llvm/dasbind
//! to JIT with, so only a -jit host JITs the tests
def public tests_jit_enabled() : bool => jit_enabled() && !is_standalone_exe()

//! the JIT driver this host runs under, for the tests it compiles and
//! the workers it starts: the `jit_driver` policy as the host got it
def public tests_jit_driver() : string =>
    tests_jit_enabled() ? string(this_program().policies.jit_driver) : ""

//! sets on `cop` the JIT policies a test compiles under: whether it
//! compiles under a JIT, the driver, and the driver's two opt-ins, as
//! the host got them
def public tests_jit_policies(var cop : CodeOfPolicies) {
    let jit = tests_jit_enabled()
    cop.jit_enabled = jit
    cop.jit_driver := tests_jit_driver()
    cop.jit_self = jit && this_program().policies.jit_self
    cop.jit_macro_modules = jit && this_program().policies.jit_macro_modules
}

//! the flags that start a worker under the host's JIT and its driver,
//! empty for a host that runs no JIT. A driver the build picked is on
//! no command line, so the worker is told; the host's own flags reach
//! a worker with the rest of its command line
def public tests_jit_flags() : string {
    return "" if (!tests_jit_enabled())
    let driver = tests_jit_driver()
    return "-jit" if (empty(driver))
    let quoted = driver |> contains(" ") ? "\"{driver}\"" : driver
    return "-jit -jit-driver {quoted}"
}

var test_results : array<SuiteTestResult>
//! a `[test]` function's wall in seconds (`--test-wall`, 0 = none)
//! and the file its tests are named beside
var test_wall_seconds : float
var test_wall_file : string
//! what the `--timeout` guard prints while the sequential sweep is
//! on a file; each test and subtest adds its own name to it
var suite_timeout_says : string
var private suite_timeout_test : string
var bench_messages : array<string>
var test_inputs : array<string>

def clear_test_results() {
    delete test_results
}

struct SuiteCtx {
    // Shared options.
    dastestRoot : string
    projectPath : string
    moduleCacheDir : string
    runEnv : array<string>   //! `--run-env` pairs: the environment of a compiled program's run
    policies : array<string>   //! `--policy` pairs, set on every test compile
    //! `--skip-fully-cached`: a pass mark of an unchanged program
    //! is trusted
    skipFullyCached : bool = false
    //! the arguments a pass mark is kept under, the report-only
    //! ones left out
    passKey : string
    uriPaths : bool = false
    verbose : bool = false
    compile_only : bool = false
    compile_threads : int = 1
    use_aot : bool = false
    aot_macros : bool = false
    cov_path : string = ""
    debugger : bool = false
    keep_alive : bool = false
    stackOnException : bool = false
    disable_cse : bool = false
    persistent_heap : bool = false
    disable_dse : bool = false
    disable_temp_string_reclaim : bool = false
    disable_inline : bool = false
    disable_auto_inline : bool = false

    // Testing-related options.
    testNames : array<string>

    // Benchmarking-related options.
    bench_count : int = 1
    bench_format : BenchmarkOutputFormat = BenchmarkOutputFormat.native
    bench_enabled : bool = false // whether to run benchmarks or not
    bench_names : array<string> // filters the top-level benchmarks
    queued_benchmarks : array<Benchmark> // filled with file-local benchmarks
}

enum BenchmarkOutputFormat {
    native,
    go_export, // https://golang.org/design/14313-benchmark-format
    json,
}

// Benchmark holds everything we need to execute the
// user benchmark later, after all the tests are passed.
struct Benchmark {
    name : string
    fn : function<(b : B?) : void>
}


def get_str_arg(args : array<string>; name : string; def_val : string) : string {
    let idx = find_index(args, name)
    return idx >= 0 && idx + 1 < length(args) ? args[idx + 1] : def_val
}


def SuiteCtx(args : DastestArgs) : SuiteCtx {
    var ctx <- SuiteCtx()
    let at = get_line_info()

    // TODO: maybe just store DastestArgs inside the context?
    // That would involve more diff, so maybe after the initial safer
    // replacement?

    // TODO: fix this somehow?
    // Maybe include the das_root into command info?
    let raw_args := get_command_line_arguments()
    ctx.dastestRoot = dir_name(at.fileInfo != null ? string(at.fileInfo.name) : raw_args[1])

    ctx.verbose = args.verbose
    ctx.uriPaths = args.uri_paths
    ctx.projectPath = args.test_project
    ctx.moduleCacheDir = args.module_cache_dir
    ctx.runEnv := args.run_env
    ctx.policies := args.policy
    ctx.skipFullyCached = args.skip_fully_cached && !args.bench && empty(args.cov_path)
    ctx.passKey = cache_key_args(raw_args)
    ctx.compile_only = args.compile_only
    ctx.compile_threads = args.compile_threads
    ctx.use_aot = args.use_aot || is_in_aot()
    ctx.aot_macros = args.aot_macros
    ctx.cov_path = args.cov_path
    ctx.testNames := args.test_names
    ctx.bench_names := args.bench_names
    ctx.bench_enabled = args.bench
    ctx.keep_alive = args.keep_alive
    ctx.debugger = args.debugger
    ctx.stackOnException = args.stack_on_exception
    ctx.disable_cse = args.disable_cse
    ctx.persistent_heap = args.persistent_heap
    ctx.disable_dse = args.disable_dse
    ctx.disable_temp_string_reclaim = args.disable_temp_string_reclaim
    ctx.disable_inline = args.disable_inline
    ctx.disable_auto_inline = args.disable_auto_inline
    let bench_format = args.bench_format
    if (bench_format == "go") {
        ctx.bench_format = BenchmarkOutputFormat.go_export
    } elif (bench_format == "json") {
        ctx.bench_format = BenchmarkOutputFormat.json
    }
    ctx.bench_count = args.count

    return <- ctx
}

struct FileCtx {
    @do_not_delete context : rtti::Context?
    uriPaths : bool = false
    indenting : string = ""
    verbose : bool = false
    stackOnException : bool = false
    expectFailure : bool = false
}

//! what a `[test(description = "...", timeout = seconds)]` declares:
//! the claim printed under a failure, and the wall-clock timeout past
//! which a finished test is reported failed (0 = none)
struct TestMeta {
    description : string
    timeoutSec : float
}


def FileCtx(ctx : SuiteCtx) : FileCtx {
    var res <- internalFileCtx(ctx)
    res.context = unsafe(addr(this_context()))
    return <- res
}


def private internalFileCtx(ctx : SuiteCtx) : FileCtx =>
    <- FileCtx(uriPaths = ctx.uriPaths, verbose = ctx.verbose,
               stackOnException = ctx.stackOnException)


// match_func_name may reject a test if explicit test list
// was specified via --test-names parameter.
// If it's empty, the test is always accepted and therefore executed.
def private match_func_name(name : string; allowed : array<string>&) {
    if (empty(allowed)) return true
    for (match in allowed) {
        if (name |> starts_with(match)) return true
    }
    return false
}


def private test_policies(ctx : SuiteCtx; var cop : CodeOfPolicies; var access : FileAccessPtr) {
    cop.aot_module = true
    cop.aot = ctx.use_aot
    cop.fail_on_no_aot = ctx.use_aot
    cop.aot_macros = ctx.aot_macros
    cop.threadlock_context = true
    cop.compile_threads = ctx.compile_threads
    tests_jit_policies(cop)
    cop.debugger = ctx.debugger
    cop.keep_alive = ctx.keep_alive
    cop.disable_cse = ctx.disable_cse
    if (ctx.persistent_heap) {
        cop.persistent_heap = true
    }
    cop.disable_dse = ctx.disable_dse
    cop.disable_temp_string_reclaim = ctx.disable_temp_string_reclaim
    cop.disable_inline = ctx.disable_inline
    cop.disable_auto_inline = ctx.disable_auto_inline
    if (!ctx.cov_path |> empty()) {
        cop.export_all = true
        cop.rtti = true
        access |> add_extra_module("coverage", "{get_das_root()}/daslib/coverage.das")
    }
    let project_refused = set_project_policies(access, cop)
    if (!empty(project_refused)) {
        panic("project_policies: {project_refused}")
    }
    let refused = set_policies(cop, ctx.policies)
    if (!empty(refused)) {
        panic("--policy: {refused}")
    }
}

//! the AST record a test program compiles against: none under a
//! project file or with no cache folder
def private test_module_cache_path(ctx : SuiteCtx; file_name : string;
                                   cop : CodeOfPolicies) : string {
    return "" if (empty(ctx.moduleCacheDir) || !empty(ctx.projectPath))
    let record = module_cache_path(get_full_file_name(file_name), cop)
    return path_join(ctx.moduleCacheDir, base_name(record))
}

//! the folder of the pass marks kept beside the AST record `cache`
def private pass_marks(cache : string) : string => "{cache}.passed"

//! the pass mark of `file` in the program of the AST record
//! `cache`: "" with no record
def private pass_mark(ctx : SuiteCtx; cache : string; file : string) : string =>
    empty(cache) ? "" : cache_entry(pass_marks(cache), file, ctx.passKey)

//! Before the compile of the record `cache`: its marks go out of
//! reach, so a compile that dies after it rewrote the record
//! leaves no mark for a later run
def private hold_pass_marks(cache : string) {
    return if (empty(cache))
    let held = "{pass_marks(cache)}.held"
    rmdir_rec(held)
    rename(pass_marks(cache), held)
}

//! Inside the compile's block: the held marks come back when the
//! program compiled (`compiled`) and every module of it matched
//! its record (`clean`, or `partial` - an unchanged module
//! compiled again in place; the record's name carries the
//! policies), and are removed otherwise
def private settle_pass_marks(cache : string; mg : ModuleGroup; compiled : bool) {
    return if (empty(cache))
    let verdict = module_cache_verdict(mg)
    let held = "{pass_marks(cache)}.held"
    if (compiled && (verdict == "clean" || verdict == "partial")) {
        rename(held, pass_marks(cache))
    } else {
        rmdir_rec(held)
    }
}

//! the counts of the last pass of a file when
//! `--skip-fully-cached` may skip it: the pass is on record under
//! `mark`, which `settle_pass_marks` left there
def private cached_pass(ctx : SuiteCtx; mark : string) : Option<SuiteResult> {
    return none(type<SuiteResult>) if (!ctx.skipFullyCached || empty(mark))
    return cache_lookup(mark)
}

//! the line of a file reported from its last pass
def log_cached(ctx : SuiteCtx; file : string) {
    log::green("CACHED {ctx.uriPaths ? file_name_to_uri(file) : file}")
}

//! Before a file runs: its last pass goes off the record, so a
//! run that fails or dies leaves none
def private drop_pass(mark : string) {
    remove(mark) if (!empty(mark))
}

//! keeps the pass `status` of a file under `mark`
def private keep_pass(mark : string; status : SuiteResult) {
    return if (empty(mark))
    let no_inputs : array<string>
    cache_store(mark, status, no_inputs)
}

def test_file(file_name : string; var ctx : SuiteCtx) : SuiteResult {
    var inscope fileCtx <- internalFileCtx(ctx)
    let res = test_file(file_name, ctx, fileCtx)
    return res
}

//! what follows a module's tests in its own context, for a file of
//! its own or one of a together list: the coverage report appended
//! while the context is alive, the queued benchmarks run where the
//! module was green, the result folded
def private after_module(var ctx : SuiteCtx; var file_ctx : FileCtx; var context : Context;
                         module_result : SuiteResult; var res : SuiteResult&) {
    if (module_result.total > 0 && !ctx.cov_path |> empty()) {
        var report = ""
        unsafe(invoke_in_context(context, "fill_coverage_report", unsafe(addr(report)), ""))
        // := copies the pointer without multiple_contexts: clone instead
        report = clone_string(report)
        fopen(ctx.cov_path, "ab") $(fw) {
            if (fw != null) {
                to_log(LOG_INFO, "Coverage to {ctx.cov_path}\n")
                fwrite(fw, report)
            } else {
                to_log(LOG_ERROR, "Couldn't create output file {ctx.cov_path}\n")
            }
        }
    }
    if (module_result.failed + module_result.errors == 0) {
        file_ctx.context = unsafe(addr(context))
        run_queued_benchmarks(ctx, file_ctx, res)
    }
    res += module_result
}

//! merges the leading `options` lines of `file` into `opts`
//! (key -> line); returns why it refused (a conflict, an unread
//! file), else ""
def private merge_options(file : string; var opts : table<string; string>) : string {
    var why = ""
    fopen(file, "rb") $(fr) {
        if (fr == null) {
            why = "{file}: cannot be read"
            return
        }
        fmap(fr) $(data) {
            for (raw in string(data) |> split("\n")) {
                var line = raw |> strip()
                let cmt = find(line, "//")
                if (cmt >= 0) {
                    line = strip(slice(line, 0, cmt))
                }
                continue if (empty(line))
                break if (!(line |> starts_with("options ")))
                let eq = find(line, "=")
                let key = strip(eq >= 0 ? slice(line, 0, eq) : line)
                let prev = opts?[key] ?? ""
                if (empty(prev)) {
                    opts[key] = clone_string(line)
                } elif (prev != line && empty(why)) {
                    why = "{file}: `{line}` against `{prev}`"
                }
            }
        }
    }
    return why
}

typedef TogetherReport = block<(file : string; status : SuiteResult; dt_usec : int64) : void>

def private fail_together(files : array<string>; var res : SuiteResult&; blk : TogetherReport) {
    for (f in files) {
        var status : SuiteResult
        status.total++
        status.errors++
        res += status
        invoke(blk, f, status, 0l)
    }
}

typedef TogetherRoot = tuple<path : string; dirs : array<string>; why : string>

//! the generated root: the files' merged `options` lines, then a
//! require of each file through its directory's access root
//! (`dirs[k]`); written under the module-cache folder at a name
//! keyed by the list, so the AST record serves it run to run.
//! `why` names what refused it, else ""
def private together_root(files : array<string>; ctx : SuiteCtx) : TogetherRoot {
    var dirs : array<string>
    var dir_of : table<string; int>
    var requires : array<string>
    requires |> reserve(length(files))
    var opts : table<string; string>
    var why = ""
    for (f in files) {
        if (is_expected_failure_test(f)) {
            if (empty(why)) {
                why = "{f} is an expected-failure compile test - it cannot share a program"
            }
            continue
        }
        let d = dir_name(get_full_file_name(f))
        var k = dir_of?[d] ?? -1
        if (k < 0) {
            k = length(dirs)
            dir_of[d] = k
            dirs |> push(d)
        }
        requires |> push("require together{k}/{stem(f)}")
        if (empty(why)) {
            why = merge_options(f, opts)
        }
    }
    if (!empty(why)) {
        return <- (path = "", dirs <- dirs, why = "the files' options disagree - {why}")
    }
    var option_keys <- [for (k in keys(opts)); clone_string(k)]
    sort(option_keys)
    var tmp_err : string
    let root_dir = empty(ctx.moduleCacheDir) ? temp_directory(tmp_err) : ctx.moduleCacheDir
    let root_path = path_join(root_dir, "dastest_together_{hash(join(files, "\n"))}.das")
    let root_text = build_string() $(var w) {
        for (k in option_keys) {
            w |> write("{opts[k]}\n")
        }
        w |> write("\n")
        for (r in requires) {
            w |> write("{r}\n")
        }
    }
    var written = false
    mkdir_rec(root_dir)
    fopen(root_path, "wb") $(fw) {
        if (fw != null) {
            fwrite(fw, root_text)
            written = true
        }
    }
    let write_why = written ? "" : "cannot write the root {root_path}"
    return <- (path = root_path, dirs <- dirs, why = write_why)
}

//! `body` under the run's environment (`--run-env`): each NAME=VALUE
//! pair set for the block and the environment put back after it. A
//! compile reads the environment into its record's name, so the pairs
//! go in only once a program has compiled; `dastest.das` refuses a
//! pair with no NAME before any run
def private with_run_env(ctx : SuiteCtx; body : block<void>) {
    let pairs <- [for (pair in ctx.runEnv); run_env_pair(pair)]
    with_env_variables(pairs, body)
}

//! `pair` split at its first `=`: the variable's name and its value
def private run_env_pair(pair : string) : tuple<name : string; value : string> {
    let eq = find(pair, "=")
    return (name = slice(pair, 0, eq), value = slice(pair, eq + 1))
}

//! the files of `files` `--skip-fully-cached` may skip, each with
//! the counts of its last pass
def private cached_passes(ctx : SuiteCtx; cache : string;
                          files : array<string>) : table<string; SuiteResult> {
    var cached : table<string; SuiteResult>
    for (f in files) {
        let hit = cached_pass(ctx, pass_mark(ctx, cache, f))
        if (is_some(hit)) {
            cached |> insert(f, unwrap(hit))
        }
    }
    return <- cached
}

//! the module of `file` in the together `program`, run in a clone
//! of its simulated context `base`
def private together_file(file : string; program : ProgramPtr; var base : rtti::Context;
                          var ctx : SuiteCtx; var fileCtx : FileCtx) : SuiteResult {
    let want = stem(file)
    var status : SuiteResult
    ctx.queued_benchmarks |> clear
    clone_context(base) $(cok; context; cerrors) {
        if (!cok) {
            log::error("Failed to start a context for {file}: {cerrors}")
            status.total++
            status.errors++
            return
        }
        var found = false
        program_for_each_module(program) $(m) {
            if (m.name == want) {
                found = true
                let module_result = test_module(*m, *context, ctx, fileCtx)
                after_module(ctx, fileCtx, *context, module_result, status)
            }
        }
        if (!found) {
            log::error("no module `{want}` for {file} in the root's program")
            status.total++
            status.errors++
        }
    }
    return status
}

//! reports `file` from `cached`, the counts of its last pass,
//! without running it
def private report_cached(ctx : SuiteCtx; file : string; cached : table<string; SuiteResult>;
                          var res : SuiteResult&; blk : TogetherReport) {
    let status = cached?[file] ?? SuiteResult()
    log_cached(ctx, file)
    res += status
    invoke(blk, file, status, 0l)
}

//! runs `files` as one program simulated once, each file's module
//! in a clone of its context - globals and heaps of its own, its
//! init run, the code and its JIT link shared; `blk` gets every
//! file's status and wall time, in order
def test_together(files : array<string>; var ctx : SuiteCtx; blk : TogetherReport) : SuiteResult {
    var res : SuiteResult
    var inscope fileCtx <- internalFileCtx(ctx)
    var inscope access <- make_file_access(ctx.projectPath)
    access |> add_file_access_root("dastest", ctx.dastestRoot)
    let root <- together_root(files, ctx)
    if (!empty(root.why)) {
        log::error("together: {root.why}")
        fail_together(files, res, blk)
        return res
    }
    let root_path = root.path
    for (d, k in root.dirs, count()) {
        access |> add_file_access_root("together{k}", d)
    }
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            test_policies(ctx, cop, access)
            // a non-JIT simulate frees the symbol tables, which every
            // file's walk of the program's modules reads
            cop.keep_symbol_tables = true
            let cache = test_module_cache_path(ctx, root_path, cop)
            hold_pass_marks(cache)
            compile_file(root_path, access, unsafe(addr(mg)), cop, cache) $(ok, program, output) {
                settle_pass_marks(cache, mg, ok)
                if (!ok) {
                    log::error("Failed to compile the together root {root_path}\n{output}")
                    fail_together(files, res, blk)
                    return
                }
                if (!empty(output) && !log::failuresOnly) {
                    log::info("{output}")
                }
                let cached <- cached_passes(ctx, cache, files)
                if (length(cached) == length(files)) {
                    for (f in files) {
                        report_cached(ctx, f, cached, res, blk)
                    }
                    return
                }
                // one simulate: the JIT links the program's code
                // once, and every file's context is a clone of it
                with_run_env(ctx) {
                    simulate(program) $(sok; base; serrors) {
                        if (!sok) {
                            log::error("Failed to simulate the together root {root_path}\n{serrors}")
                            rmdir_rec(pass_marks(cache)) if (!empty(cache))
                            fail_together(files, res, blk)
                            return
                        }
                        for (f in files) {
                            if (cached |> key_exists(f)) {
                                report_cached(ctx, f, cached, res, blk)
                                continue
                            }
                            let t0 = ref_time_ticks()
                            test_wall_file = f
                            let mark = pass_mark(ctx, cache, f)
                            drop_pass(mark)
                            let status = together_file(f, program, *base, ctx, fileCtx)
                            res += status
                            keep_pass(mark, status)
                            invoke(blk, f, status, get_time_nsec(t0) / 1000l)
                        }
                    }
                }
            }
        }
    }
    return res
}


//! whether an `expect` of `expected` is still owed an error
def private expects_unmet(expected : table<CompilationError; int>) : bool {
    for (owed in values(expected)) {
        return true if (owed > 0)
    }
    return false
}

def test_file(file_name : string; var ctx : SuiteCtx; var file_ctx : FileCtx) : SuiteResult {  // nolint:STYLE038 - the compile-simulate-run pipeline for one file; the phases share policies and context state
    var res : SuiteResult
    var inscope access <- make_file_access(ctx.projectPath)
    access |> add_file_access_root("dastest", ctx.dastestRoot)
    let gc_before = gc_thread_root_count()
    test_inputs |> clear()
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            ctx.queued_benchmarks |> clear
            test_policies(ctx, cop, access)
            let cache = test_module_cache_path(ctx, file_name, cop)
            let mark = pass_mark(ctx, cache, file_name)
            hold_pass_marks(cache)
            let verdict = compile_file(file_name, access, unsafe(addr(mg)),
                cop, cache) $(ok, program, output) {
                settle_pass_marks(cache, mg, ok)
                var expectedErrors : table<CompilationError; int>
                if (program != null) {
                    program_for_each_module(program) $(m) {
                        test_inputs |> push(string(m.fileName)) if (!empty(m.fileName))
                    }
                    program |> for_each_expected_error() $(err, count) {
                        expectedErrors |> insert(err, count)
                    }
                }
                var failed = !ok
                if (ok) {
                    if (!empty(output) && !log::failuresOnly) {
                        log::info("{output}")
                    }
                } elif (program != null) {
                    failed = false
                    for (err in program.errors) {
                        let count = --unsafe(expectedErrors[err.cerr])
                        if (count < 0) {
                            failed = true
                        }
                    }
                }

                failed = failed || expects_unmet(expectedErrors)
                if (!ok || failed) {
                    if (failed) {
                        log::error("Failed to compile {file_name}\n{output}")
                    } else {
                        log::blue("Failed to compile {file_name}\n{output}")
                    }
                    if (program != null) {
                        for (err in program.errors) {
                            if (expectedErrors |> get_value(err.cerr) < 0) {
                                log::error("{describe(err.at)}: {int(err.cerr)}: {err.what}")
                                if (!empty(err.extra)) {
                                    log::info("{err.extra}")
                                }
                                if (!empty(err.fixme)) {
                                    log::info("{err.fixme}")
                                }
                            }
                        }
                    }
                    for (errC, errN in keys(expectedErrors), values(expectedErrors)) {
                        if (errN > 0) {
                            log::error("expect {int(errC)}:{errN} // {errC}")
                            log::info("Expect declaration count is greater than the actual errors reported")
                        }
                    }

                    res.total ++
                    if (failed) {
                        res.errors ++
                    } else {
                        res.passed ++
                    }
                    return
                }
                let hit = cached_pass(ctx, mark)
                if (is_some(hit)) {
                    res += unwrap(hit)
                    log_cached(ctx, file_name)
                    return
                }
                drop_pass(mark)
                with_run_env(ctx) {
                    simulate(program) $(sok; context; serrors) {
                        if (!sok) {
                            res.total ++
                            res.errors ++
                            log::error("Failed to simulate {file_name}\n{serrors}")
                            return
                        }
                        var mod = program |> get_this_module()
                        if (mod != null && context != null) {
                            let module_result = test_module(*mod, *context, ctx, file_ctx)
                            after_module(ctx, file_ctx, *context, module_result, res)
                        } else {
                            res.errors ++
                            res.total ++
                            var msg = "Failed to execute {file_name}"
                            if (mod == null) {
                                msg = "{msg}. Current module is null."
                            }
                            if (context == null) {
                                msg = "{msg}. Current context is null."
                            }
                            log::error(msg)
                        }
                    }
                }
            }
            keep_pass(mark, res)
            if (ctx.verbose && !empty(cache)) {
                log::info("module cache {verdict}: {cache}")
            }
        }
    }
    let gc_after = gc_thread_root_count()
    // Small bounded leaks (< 10) are expected from RTTI type walks in
    // test_module. Report only significant leaks that suggest a real
    // gc_collect gap.
    if (gc_after > gc_before + 10ul) {
        let delta = int64(gc_after) - int64(gc_before)
        to_log(LOG_WARNING, "GC LEAK: {file_name} — {delta} new TypeDecl nodes on thread root\n")
        gc_thread_root_report_detailed(uint64(delta))
    }
    return res
}


def test_module(var mod : rtti::Module; var context : rtti::Context;
                var suite_ctx : SuiteCtx) : SuiteResult {
    var inscope fileCtx <- internalFileCtx(suite_ctx)
    let res = test_module(mod, context, suite_ctx, fileCtx)
    return res
}


def test_module(var mod : rtti::Module; var context : rtti::Context; var suite_ctx : SuiteCtx;
                file_ctx : FileCtx) : SuiteResult {
    if (suite_ctx.compile_only) return default<SuiteResult>
    var res : SuiteResult
    var inscope fileCtx := file_ctx
    var modPtr : Module?
    unsafe {
        fileCtx.context = addr(context)
        modPtr = addr(mod)
    }
    // Walk the call stack at throw time (stack intact → real frames)
    // rather than after the panic unwinds (the old post-unwind walk
    // reported sp=0 with no frames).
    if (fileCtx.stackOnException) {
        context.alwaysStackWalkOnException = true
    }
    modPtr |> module_for_each_function() $(f) {
        if (f.hash == 0ul || (f.flags & FUNCINFO_BUILTIN) != 0u) return
        let func = context |> get_function_by_mnh(f.hash)
        // a required module's unused function has no sim function; a
        // `[test]` exports itself, so none is skipped
        if (func == null) return
        let fn = modPtr |> find_module_function_via_rtti(func)
        if (fn == null) return
        var test_name = ""
        var test_kind = ""
        var meta : TestMeta
        for (ann in fn.annotations) {
            let tag = "{ann.annotation.name}"
            if (tag != "test" && tag != "benchmark") continue
            test_kind = tag
            var name = "{fn.name}"
            // Both [test] and [benchmark] allow a form like [test(name=foo)]
            // to override the default test name.
            for (arg in ann.arguments) {
                if (arg.name == "name") {
                    name = "{arg.sValue}"
                } elif (arg.name == "description") {
                    meta.description = "{arg.sValue}"
                } elif (arg.name == "timeout") {
                    meta.timeoutSec = arg.basicType == Type.tFloat ? arg.fValue : float(arg.iValue)
                }
            }
            test_name = name
            break
        }
        // Not a test nor benchmark.
        if (test_kind == "") return
        let allowed_list & = test_kind == "benchmark" ? suite_ctx.bench_names : suite_ctx.testNames
        if (!match_func_name(test_name, allowed_list)) return
        if (test_kind == "test") {
            test_any(test_name, func, length(fn.arguments), fileCtx, res, meta)
        } elif (test_kind == "benchmark" && suite_ctx.bench_enabled) {
            let bench_func = unsafe(reinterpret<function<(b : B?) : void>>(func))
            let queued_bench = Benchmark(name = test_name, fn = bench_func)
            suite_ctx.queued_benchmarks |> push(queued_bench)
        }
    }
    return res
}


def test_func(name : string; var context : FileCtx;
              func : function<(t : T?) : void>) : SuiteResult {
    var res : SuiteResult
    test_any(name, func, 1, context, res)
    return res
}


def test_func(name : string; var context : FileCtx; func : function<() : void>) : SuiteResult {
    var res : SuiteResult
    test_any(name, func, 0, context, res)
    return res
}


def test_func(name : string; var context : FileCtx; func : lambda<(t : T?) : void>) : SuiteResult {
    var res : SuiteResult
    test_any(name, func, 1, context, res)
    return res
}


def test_func(name : string; var context : FileCtx; func : lambda<() : void>) : SuiteResult {
    var res : SuiteResult
    test_any(name, func, 0, context, res)
    return res
}


[export]
def private test_any_func(name : string; func : function; args_num : int; var context : FileCtx;
                          var res : SuiteResult&) {
    test_any(name, func, args_num, context, res)
}


[export]
def private test_any_lambda(name : string; func : lambda; args_num : int; var context : FileCtx;
                            var res : SuiteResult&) {
    test_any(name, func, args_num, context, res)
}


[export]
def private sub_test_any_func(name : string; func : function; args_num : int; var context : FileCtx;
                              var res : SuiteResult&) {
    var inscope subContext := context
    subContext.indenting = "\t" + subContext.indenting
    test_any(name, func, args_num, subContext, res)
}


[export]
def private sub_test_any_lambda(name : string; func : lambda; args_num : int; var context : FileCtx;
                                var res : SuiteResult&) {
    var inscope subContext := context
    subContext.indenting = "\t" + subContext.indenting
    test_any(name, func, args_num, subContext, res)
}


//! Run in runner context so diagnostics belong to its heap.
[export]
def private record_test_log(context : FileCtx; var messages : array<string>;
                            var location : string&; msg : string; at : LineInfo) {
    let loc = file_info_hr(at, context.uriPaths)
    log::info("{context.indenting}{loc}: {msg}")
    messages |> push("{loc}: {msg}")
    if (empty(location)) {
        location = "{at.fileInfo != null ? string(at.fileInfo.name) : ""}:{int(at.line)}"
    }
}

//! the wall a walled run holds one test to: the run's
//! `--test-wall`, or the budget the test declares
//! (`[test(timeout = N)]`, 0 for none) where that is longer
def test_wall_of(run_wall, declared : float) : float => max(run_wall, declared)

//! the `--timeout` guard now names this test or subtest; returns
//! what it named before
def private suite_timeout_enters(name : string; top_level : bool) : string {
    let outer_test = suite_timeout_test
    return outer_test if (empty(suite_timeout_says))
    suite_timeout_test = top_level ? "test '{name}'" : "{outer_test}, subtest '{name}'"
    kill_switch_say(KILL_SWITCH_SUITE, "{suite_timeout_says}, in {suite_timeout_test}")
    return outer_test
}

def private suite_timeout_leaves(outer_test : string) {
    return if (empty(suite_timeout_says))
    suite_timeout_test = outer_test
    let back_in = empty(outer_test) ? "" : ", in {outer_test}"
    kill_switch_say(KILL_SWITCH_SUITE, "{suite_timeout_says}{back_in}")
}

def private test_any(name : string; func; args_num : int;  // nolint:STYLE038 - one arm per shape
                     var context : FileCtx; var res : SuiteResult&;
                     meta : TestMeta = default<TestMeta>) {
    if (!log::failuresOnly) {
        log::info("{context.indenting}=== RUN '{name}'")
    }
    //! a `[test]` function, not a subtest of one
    let walled = test_wall_seconds > 0.0 && empty(context.indenting)
    if (walled) {
        let wall = test_wall_of(test_wall_seconds, meta.timeoutSec)
        let beside = empty(test_wall_file) ? "" : " of {test_wall_file}"
        let said = "kill switch: test '{name}'{beside} (--test-wall) ran past {wall}s"
        kill_switch_arm(KILL_SWITCH_TEST, wall, said)
    }
    let outer_test = suite_timeout_enters(name, empty(context.indenting))
    defer() {
        if (walled) {
            kill_switch_disarm(KILL_SWITCH_TEST)
        }
        suite_timeout_leaves(outer_test)
    }
    let beforeFailed = res.failed
    let beforeErrors = res.errors
    res.total ++
    var dt = 0
    var deliberateRecover = false
    var failed = false
    var skipped = false
    var testMessages : array<string>
    var testLocation : string
    let t0 = ref_time_ticks()
    var testing : T?
    defer() {
        unsafe {
            delete testing
        }
    }
    try {
        if (args_num == 0) {
            unsafe { // nolint:STYLE025 — both deref + invoke_in_context need unsafe; expression form can't wrap a pipe
                *context.context |> invoke_in_context(func)
            }
            dt = get_time_usec(t0)
        } else {
            testing = new T(name, t0, context.verbose)
            unsafe {
                var selfCtx & = this_context()
                testing.onFail <- @ capture(& testing, & failed, & deliberateRecover)(now : bool) {
                    testing.failed = true
                    failed = true
                    deliberateRecover = now
                }

                testing.onSkipNow <- @ capture(& testing, & skipped, & deliberateRecover)() {
                    testing.skipped = true
                    skipped = true
                    deliberateRecover = true
                }

                testing.onRun <- @ capture(& selfCtx, & context, & res)(test_name : string; f : RunT) {
                    if (f is func1) {
                        unsafe {
                            selfCtx |> invoke_in_context("sub_test_any_func", test_name, f as func1,
                                                         1, context, res)
                        }
                    } elif (f is lmd1) {
                        unsafe {
                            selfCtx |> invoke_in_context("sub_test_any_lambda", test_name,
                                                         f as lmd1, 1, context, res)
                        }
                    }
                }

                testing.onLog <- @ capture(& selfCtx, & context, & testMessages,
                    & testLocation)(msg : string; at : LineInfo) {
                    unsafe {
                        selfCtx |> invoke_in_context("record_test_log", context,
                            testMessages, addr(testLocation), msg, at)
                    }
                }

                *context.context |> invoke_in_context(func, testing)
            }
            dt = get_time_usec(t0)
        }
    } recover {
        if (!deliberateRecover && context.context != null
            && context.context.exception |> starts_with("test skipped")) {
            // a DIRECT T.skipNow unwound through this level (its panic tears down
            // every test-context frame, outer [test] body included; the exception
            // text carries a trailing newline — hence prefix match). The
            // pipe-form `t |> skip(...)` does not unwind and never lands here.
            // Propagate as a skip, not an error.
            deliberateRecover = true
            skipped = true
            dt = get_time_usec(t0)
        }
        if (!deliberateRecover) {
            dt = get_time_usec(t0)
            failed = true
            res.errors ++
            errorOrBlue(context.expectFailure,
                        "{context.indenting}--- FAIL '{name}' {time_dt_hr(dt)}")
            if (!empty(context.context.exception)) {
                let loc = file_info_hr(context.context.exceptionAt, context.uriPaths)
                errorOrBlue(context.expectFailure,
                            "{loc}: {context.indenting}{context.context.exception}")
                testMessages |> push("{loc}: {context.context.exception}")
                if (empty(testLocation)) {
                    testLocation = "{loc}"
                }
            }
            //! a recovered panic's text may be freed
            if (empty(context.context.exception) && !empty(context.context.last_exception)) {
                let loc = file_info_hr(context.context.exceptionAt, context.uriPaths)
                errorOrBlue(context.expectFailure,
                            "{loc}: {context.indenting}{context.context.last_exception}")
                testMessages |> push("{loc}: {context.context.last_exception}")
                if (empty(testLocation)) {
                    testLocation = "{loc}"
                }
            }
        }
    }

    var expectFailure = context.expectFailure
    if (expectFailure && !failed) {
        expectFailure = false
        failed = true
        log::error("{context.indenting}--- expect test failure, but it's success '{name}' {time_dt_hr(dt)}")
    }

    if (meta.timeoutSec > 0.0 && double(dt) > double(meta.timeoutSec) * 1000000.0lf) {
        failed = true
        let timeoutText = fmt(":.3f", meta.timeoutSec)
        let overrun = "took {time_dt_hr(dt)}, exceeding its timeout={timeoutText}s"
        log::error("{context.indenting}--- '{name}' {overrun}")
        testMessages |> push(overrun)
    }

    if (failed) {
        if (beforeErrors == res.errors) {
            res.failed ++
        }
    } elif (skipped) {
        res.skipped ++
        log::info("{context.indenting}--- SKIPPED '{name}' {time_dt_hr(dt)}")
    } else {
        res.passed ++
    }

    if (beforeFailed < res.failed || beforeErrors < res.errors) {
        errorOrBlue(expectFailure, "{context.indenting}--- FAIL '{name}' {time_dt_hr(dt)}")
        if (!empty(meta.description)) {
            errorOrBlue(expectFailure, "{context.indenting}    {meta.description}")
        }
    } else {
        log::green("{context.indenting}--- PASS '{name}' {time_dt_hr(dt)}")
    }

    test_results |> emplace(SuiteTestResult(
        name = clone_string(name),
        passed = !failed && !skipped,
        skipped = skipped,
        time_usec = dt,
        messages <- testMessages,
        location = testLocation
    ))
}

def private run_queued_benchmarks(var suite_ctx : SuiteCtx; var file_ctx : FileCtx,
                                  var res : SuiteResult&) {
    for (q in suite_ctx.queued_benchmarks) {
        let failed = res.failed
        for (_i in range(suite_ctx.bench_count)) {
            run_benchmark(suite_ctx, file_ctx, res, q.name, q.fn)
            if (res.failed > failed) break
        }
    }
}

[export]
def private bench_on_start_impl(suite_ctx : SuiteCtx; var benchmarking : B?; file_ctx : FileCtx;
                                func_type, name, sub_name : string) {
    let is_first_bench = !benchmarking.started
    benchmarking.started = true
    benchmarking.current_sub_name = sub_name

    if (suite_ctx.bench_format == BenchmarkOutputFormat.native) {
        if (is_first_bench) {
            log::info("{file_ctx.indenting}=== RUN BENCHMARK '{benchmarking.name}' [{blue_str(func_type)}]")
        }
        let full_name = "\t{sub_name}"
        let padded_name = pad_right(full_name, 22, ' ')
        info_raw("{file_ctx.indenting}{padded_name} ")
        return
    }

    if (suite_ctx.bench_format == BenchmarkOutputFormat.go_export) {
        var go_name = name
        if (starts_with(name, "benchmark_")) {
            go_name = slice(name, length("benchmark_"))
        }
        info_raw("BenchmarkDas_{go_name}/sub={sub_name}-1\t\t")
        return
    }
}

[export]
def private bench_on_finished_impl(suite_ctx : SuiteCtx; var benchmarking : B?;
                                   stats : BenchmarkRunStats) {
    let n = stats.n
    let time_ns = stats.time_ns
    let allocs = stats.allocs
    let heap_bytes = stats.heap_bytes

    benchmarking.finished = true

    let avg_time = double(time_ns) / double(n)
    let avg_heap_bytes = double(ceil(float(heap_bytes) / float(n)))
    let avg_num_allocs = double(ceil(float(allocs) / float(n)))
    let avg_string_heap_bytes = double(ceil(float(stats.string_heap_bytes) / float(n)))
    let avg_string_num_allocs = double(ceil(float(stats.string_allocs) / float(n)))

    // Collect plain-text stats for JSON report messages (always,
    // regardless of format)
    bench_messages |> push("{stats.sub_name}: {avg_time:.1f} ns/op, {avg_heap_bytes:.0f} B/op, {avg_num_allocs:.0f} allocs/op [{stats.func_type}]")

    if (suite_ctx.bench_format == BenchmarkOutputFormat.native) {
        let entries = [
            ("{avg_time:.1f}", "ns/op", 18, false),
            ("{int64(avg_heap_bytes)}", "B/op", 14, true),
            ("{int64(avg_num_allocs)}", "allocs/op", 16, true),
            ("{int64(avg_string_heap_bytes)}", "SB/op", 14, true),
            ("{int64(avg_string_num_allocs)}", "strings/op", 16, true),
        ]
        let msg = build_string() $(var w) {
            for (i, (val_s, measure, width, is_alloc) in range(length(entries)), entries) {
                let printed_width = length(val_s + " " + measure)
                let sep = repeat(" ", max(width - printed_width, 1))
                let is_last = i == length(entries) - 1
                var colored_val = yellow_str(val_s)
                if (is_alloc && val_s == "0") {
                    colored_val = green_str(val_s)
                }
                w |> write(colored_val + " " + measure)
                if (!is_last) {
                    w |> write(sep)
                }
            }
        }
        info_raw("{msg}\n")
        return
    }

    if (suite_ctx.bench_format == BenchmarkOutputFormat.go_export) {
        info_raw("{n}\t\t{avg_time:.1f} ns/op\t{avg_heap_bytes} B/op\t{avg_num_allocs} allocs/op\t{avg_string_heap_bytes} SB/op\t{avg_string_num_allocs} strings/op\n")
        return
    }

    if (suite_ctx.bench_format == BenchmarkOutputFormat.json) {
        let s = sprint_json(stats, false)
        info_raw("{s}\n")
        return
    }

}

def private run_benchmark(var suite_ctx : SuiteCtx;  // nolint:STYLE038 - one pass
                          var file_ctx : FileCtx; var res : SuiteResult&; name : string;
                          func : function<(b : B?) : void>) {
    var benchmarking = new B(name = name)

    let t0 = ref_time_ticks()
    var deliberateRecover = false
    delete bench_messages

    var func_type = "INTERP"
    if (is_in_aot()) {
        func_type = "AOT"
    } elif (is_jit_function(func)) {
        func_type = "JIT"
    }

    try {
        unsafe {
            var selfCtx & = this_context()

            benchmarking.on_log <- @ capture(& context, & file_ctx, & suite_ctx) (msg : string; at : LineInfo) {
                log::info("{file_ctx.indenting}{file_info_hr(at, suite_ctx.uriPaths)}: {msg}")
            }

            benchmarking.on_fail <- @ capture(& benchmarking, & deliberateRecover) (now : bool) {
                deliberateRecover = now
                benchmarking.failed = true
            }

            benchmarking.on_start <- @capture(& selfCtx, & suite_ctx, & benchmarking,
                                              & file_ctx) (sub_name : string) {
                unsafe(selfCtx |> invoke_in_context("bench_on_start_impl", suite_ctx, benchmarking,
                    file_ctx, func_type, name, sub_name))
            }

            benchmarking.on_finished <- @capture(& selfCtx, & suite_ctx,
                                                 & benchmarking) (stats : BenchmarkRunStats) {
                var with_func_type = stats
                with_func_type.func_type = func_type
                unsafe(selfCtx |> invoke_in_context("bench_on_finished_impl", suite_ctx,
                    benchmarking, with_func_type))
            }
        }

        unsafe(*file_ctx.context |> invoke_in_context(func, benchmarking))
    } recover {
        benchmarking.failed = true
    }

    let dt = get_time_usec(t0)

    // A failed bench increases the failure count and may
    // print an exception if it wasn't a controlled panic via fail or
    // failNow.
    if (benchmarking.failed) {
        res.failed++
        if (benchmarking.started && !benchmarking.finished) {
            if (suite_ctx.bench_format != BenchmarkOutputFormat.json) {
                print("\n")
            }
        }
        log::error("{file_ctx.indenting}--- FAIL '{name}' in '{benchmarking.current_sub_name}' {time_dt_hr(dt)}")
        if (!deliberateRecover) {
            unsafe {
                let context & = this_context()
                if (!empty(context.exception)) {
                    log::error("{file_info_hr(context.exceptionAt, file_ctx.uriPaths)}: {file_ctx.indenting}{context.exception}")
                }
                if (empty(context.exception) && !empty(context.last_exception)) {
                    log::error("{file_info_hr(context.exceptionAt, file_ctx.uriPaths)}: {file_ctx.indenting}{context.last_exception}")
                }
            }
        }
    }

    test_results |> emplace(SuiteTestResult(
        name = clone_string(name),
        passed = !benchmarking.failed,
        skipped = false,
        time_usec = dt,
        messages <- bench_messages
    ))
}

def private errorOrBlue(expectFailure : bool; msg : string) {
    if (expectFailure) {
        log::blue(msg)
    } else {
        log::error(msg)
    }
}
