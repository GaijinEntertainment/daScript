options gen2
options indenting = 4
options rtti

require daslib/fio
require strings
require uriparser
require daslib/debugger
require daslib/ast
require daslib/ast_boost
require daslib/json_boost
require daslib/jobque_boost
require daslib/rtti
require daslib/strings_boost

require fs
require suite
require kill_switch
require result_cache
require file_census
require folder_filter
require daslib/base64
require log
require math
require dastest_clargs
require worker_policy
require daslib/cmp

options multiple_contexts
// suite.das's sub_test_any_func / sub_test_any_lambda invoke back
// into this context from a test file's context
options threadlock_context = true

// BBATKIN:
// temporary: disables persistent heap, because this crashes
// /tests/dastest it needs investigation but disabling for now to
// unblock other work
options persistent_heap = false

let private jsonResultPrefix = "##dastest##\n"

// the exit code of a suite that ran past --timeout, GNU timeout's
// convention
let TIMEOUT_EXIT_CODE = 124

struct FileTiming {
    uri : string
    dt : int64     // microseconds
    declaredSec : float  // the file's `[test(timeout = N)]` budgets, summed
}

struct JsonTestReport {
    file : string
    total : int
    passed : int
    failed : int
    errors : int
    skipped : int
    success : bool
    time_usec : int64
    tests : array<SuiteTestResult>
    inputs : array<string>
}

struct FailedFile {
    uri : string
    reason : string
}

var private fileTimings : array<FileTiming>
var private failedFiles : array<FailedFile>
var private timingOutliers : int = 0
var private maxFileTime : float = 0.0

//! a file's PASS / FAIL line, its failure record and its timing - the
//! in-process and together paths share it
def private report_file(uri : string; status : SuiteResult; fileDt : int64) {
    if (status.errors + status.failed == 0) {
        if (status.total > 0) {
            log::green("PASS {uri} {time_dt_hr(fileDt)}")
        }
    } else {
        log::red("FAIL {uri} {time_dt_hr(fileDt)}")
        let reason = "{status.failed} failed, {status.errors} errors"
        failedFiles |> push(FailedFile(uri = clone_string(uri), reason = clone_string(reason)))
    }
    if (timingOutliers > 0 || maxFileTime > 0.0) {
        fileTimings |> push(FileTiming(uri = clone_string(uri), dt = fileDt,
                                       declaredSec = declared_timeouts(uri)))
    }
}
// ! with the spawn tick, names each isolated child's stderr file
var private g_stderr_seq : int = 0

//! what the --timeout guard of the kill switch prints: the timeout,
//! and `at_file` - the file the sequential sweep is on, "" in the
//! modes that run files in parallel
def private timeout_says(timeout : float; at_file : string) : string
    => "dastest: the suite ran past its --timeout of {timeout}s{at_file}"

var private jsonFilePath : string
var private jsonTestFile : string


def private collect_files(input_paths : array<string>; var files : array<string>) : bool {
    var inscope cache : table<string; void?>
    for (raw in input_paths) {
        let path = replace(raw, "_dasroot_", get_das_root())
        if (path |> ends_with(".das")) {
            if (!cache |> key_exists(path)) {
                cache |> insert(path, null)
                files |> push <| path
            }
        } else {
            let scanned = with_folder_filter(path) $(can_visit) {
                let scannedOk = fs::scan_dir(path, cache, files, ".das") $(n) {
                    return can_visit |> invoke(n)
                }
                return true if (scannedOk)
                log::error("Unable to scan given path '{path}'")
                return false
            }
            return false if (!scanned)
        }
    }
    return true
}


def private get_float_arg(args : array<string>; name : string; def_val : float) : float {
    let idx = find_index(args, name)
    return idx >= 0 && idx + 1 < length(args) ? float(args[idx + 1]) : def_val
}

def private get_int_arg(args : array<string>; name : string; def_val : int) : int {
    let idx = find_index(args, name)
    return idx >= 0 && idx + 1 < length(args) ? int(args[idx + 1]) : def_val
}

// One unit of work pulled by a worker thread: a batch of test files
// run by a single subprocess. uris/singleCmds are parallel arrays
// (one per file, in run order); batchCmd runs all files at once. The
// worker appends --worker-index.
struct IsoInput {
    uris : array<string>         // display names, one per file, in batch order
    batchCmd : string            // runs every file in the batch (one subprocess)
    singleCmds : array<string>   // singleCmds[i] runs only file i (crash re-dispatch)
    // deadlines[i] is file i's subprocess deadline in seconds (<= 0:
    // none)
    deadlines : array<float>
}

//! the sum of the `[test(timeout = N)]` budgets a file declares
def private declared_timeouts(file : string implicit) : float {
    let c <- census_text(file, fread(file))
    var total = 0.0
    for (e in c.tests) {
        total += e.timeoutSec
    }
    return total
}

def private sum(values : array<float> implicit) : float {
    var total = 0.0
    for (v in values) {
        total += v
    }
    return total
}

struct IsolatedResult {
    uri : string
    file : string
    cmd : string
    exitCode : int
    parsedResult : bool
    status : SuiteResult
    tests : array<SuiteTestResult>
    inputs : array<string>
    fileDt : int64
    err : array<string>
    log : array<string>
}

// Result of running ONE subprocess (a batch or a single file). The
// subprocess streams one ##dastest## JSON report per file as it
// finishes, so results[] holds one IsolatedResult per REPORTED file
// in run order (a prefix of the batch). If the process dies
// mid-batch, results is short and pendingLog holds the log of the
// file that was running when it died.
struct BatchRun {
    results : array<IsolatedResult>
    exitCode : int
    pendingLog : array<string>
    err : array<string>
}

// prefix = "<launch> -jit -- " ; suffix = " --bench --color
// --headless". Worker-index is appended by the caller, not here.
def private build_iso_cmd(filesList : array<string>; prefix, suffix : string) : string {
    return build_string() $(var w) {
        w |> write(prefix)
        for (f in filesList) {
            // Always quote the path: popen runs this through cmd.exe / /bin/sh,
            // so a test path with a space (or other shell-significant char) would
            // otherwise split into multiple argv entries. The shell strips the
            // quotes, so the child sees the clean path. Mirrors the launchPrefix
            // quoting in the dispatch loop.
            w |> write(" --run \"{f}\"")
        }
        w |> write(suffix)
    }
}

// Run one subprocess and parse its streamed per-file JSON reports.
def private run_iso_subprocess(cmd : string; timeoutSec : float; var br : BatchRun) {  // nolint:STYLE038 - one linear spawn/poll/reap pass
    var pending : array<string>
    // popen_timeout's stderr handling is timeout-dependent: with
    // timeout<=0 it falls back to plain _popen (stdout only — stderr
    // DROPPED), which is the path isolated mode hits since per-test
    // test_timeout defaults to 0; with timeout>0 it routes stderr into
    // the captured pipe, interleaved with the ##dastest## JSON markers.
    // Either way a hard crash (AV / abort / __fastfail) writes its
    // diagnostic — the crash-handler C++ stack + the daslang call stack —
    // to stderr. Redirect stderr to a temp file (overrides both paths,
    // and avoids the timeout>0 interleave) and, on abnormal exit, fold it
    // into the crashed file's log so the stack is surfaced under the
    // failing test.
    //! the path is minted, never pre-created: a file created and closed
    //! here draws a scanner's open on Windows, and the shell's `2>` then
    //! fails with a sharing violation - the child reads as crashed. cmd
    //! carries the file and --worker-index, so its hash keeps two workers
    //! spawned in one tick apart
    let tdRes = temp_directory_result()
    g_stderr_seq++
    let errPath = (tdRes is value) ? path_join(tdRes as value, "dastest_stderr_{hash(cmd)}_{ref_time_ticks()}_{g_stderr_seq}.txt") : ""
    if (empty(errPath)) {
        // The point of this is to NOT silently lose crash diagnostics, so
        // make the temp-dir failure visible rather than quietly dropping
        // stderr.
        br.err |> push("dastest: no temp directory for subprocess stderr capture ({tdRes as error}); stderr (crash stacks, etc.) will not be surfaced")
    }
    let runCmd = empty(errPath) ? cmd : "{cmd} 2>\"{errPath}\""
    unsafe {
        br.exitCode = popen_timeout(runCmd, timeoutSec) $(f) {
            if (f == null) {
                br.err |> push("Internal error: Failed to execute cmd > {cmd}")
                return
            }
            var readJson = false
            var jsonAccum = ""
            while (!feof(f)) {
                let st = fgets(f)
                if (st == jsonResultPrefix) {
                    if (readJson) {
                        // Closing marker: this file completed (the --run handler
                        // writes its report after running), so emit EXACTLY one
                        // result whether or not the JSON parses. Dropping it on a
                        // parse error would shorten the batch prefix and make the
                        // parent misattribute a later crash and re-dispatch
                        // already-run files; `pending` is moved out either way.
                        var jsErr : string
                        var js = jsonAccum |> read_json(jsErr)
                        jsonAccum = ""
                        if (empty(jsErr) && js != null) {
                            let obj & = unsafe(js as _object)
                            var r = IsolatedResult(
                                parsedResult = true,
                                file = from_JV(obj?["file"] ?? JV(""), type<string>), // nolint:STYLE020 — `?? defV` doesn't typecheck on _object indexing; suite_result.das pattern
                                status = SuiteResult(js),
                                fileDt = from_JV(obj?["time_usec"] ?? JV(0), type<int64>), // nolint:STYLE020 — `?? defV` doesn't typecheck on _object indexing; suite_result.das pattern
                                inputs <- from_JV(obj?["inputs"] ?? JV(""), type<array<string>>),
                                log <- pending
                            )
                            parse_test_results(js, r.tests)
                            br.results |> emplace(r)
                        } else {
                            var perr : array<string>
                            perr |> push("Internal error: failed to parse json result {jsErr}")
                            var r = IsolatedResult(parsedResult = false, log <- pending,
                                                   err <- perr)
                            br.results |> emplace(r)
                        }
                    }
                    readJson = !readJson
                    continue
                }
                if (readJson) {
                    jsonAccum += st
                } else {
                    pending |> push(st)
                }
            }
        }
    }
    if (!empty(errPath)) {
        // Folded in on ANY abnormal exit (crash, panic, compile error,
        // timeout), not just hard crashes — so the header stays neutral and
        // carries the exit code rather than asserting "crash". A clean run's
        // stderr (e.g. libhv logs) is noise we don't attribute to the test.
        if (br.exitCode != 0) {
            var folded : array<string>
            fopen(errPath, "rb") $(ef) {
                if (ef != null) {
                    while (!feof(ef)) {
                        let ln = fgets(ef)
                        continue if (empty(ln))
                        folded |> push(ln)
                    }
                }
            }
            if (!empty(folded)) {
                let header = "----- worker subprocess stderr (abnormal exit {br.exitCode}; batch>1 may include other files in the worker) -----\n"
                // A caught panic emits a JSON result, so `pending` was already moved
                // into that result's log above — fold the captured stderr into the
                // last result's log so the at-throw stack (--stack-on-exception)
                // surfaces under the failing test. A hard crash emits no result, so
                // fall back to `pending` (the trailing log attributed to the dead
                // file).
                if (empty(br.results)) {
                    pending |> push(header)
                    pending |> push_from(folded)
                } else {
                    let li = length(br.results) - 1
                    br.results[li].log |> push(header)
                    br.results[li].log |> push_from(folded)
                }
            }
        }
        remove_result(errPath)
    }
    br.pendingLog <- pending
}

// Worker entry: run one batch, attribute results, and on a mid-batch
// crash re-run the remainder one-process-per-file. Pushes exactly one
// result per file in the batch to outputChannel.
def private run_iso_batch(input : IsoInput#; t : int; perFileTimeout : float;
                          outputChannel : Channel?) {
    let nFiles = length(input.uris)
    // 1-based: clients deriving a port from the worker index (e.g.
    // imgui_playwright maps worker-index N to live-API port 9090+N) start
    // at 9091, leaving 9090 free for a dev/attached host.
    let widx = " --worker-index {t + 1}"
    let batchTimeout = perFileTimeout <= 0.0 ? perFileTimeout : sum(input.deadlines)
    var br : BatchRun
    log::started("worker {t + 1} starts: {join(input.uris, " ")}")
    run_iso_subprocess("{input.batchCmd}{widx}", batchTimeout, br)
    let k = min(length(br.results), nFiles)
    // Reported files (a prefix of the batch). The per-file JSON is
    // authoritative, so exitCode is 0 even if the batch returned non-zero
    // for other failures.
    for (j in range(k)) {
        br.results[j].uri = clone_string(input.uris[j])
        br.results[j].cmd = clone_string("{input.singleCmds[j]}{widx}")
        br.results[j].exitCode = 0
        outputChannel |> push_clone(br.results[j])
        outputChannel |> notify()
    }
    if (k < nFiles) {
        // The process died (crash or timeout) on file k: the batch's trailing
        // log belongs to it. Mark it failed, then re-run the rest as singles
        // so a second crash can only sink itself.
        if (br.exitCode == popen_timed_out && nFiles > 1) {
            br.err |> push("batch of {nFiles} files timed out after {batchTimeout}s " +
                "(per-file budget {perFileTimeout}s plus each file's declared test " +
                    "timeouts); re-running the remainder individually")
        }
        let cr = IsolatedResult(
            uri = clone_string(input.uris[k]),
            cmd = clone_string("{input.singleCmds[k]}{widx}"),
            exitCode = br.exitCode,
            parsedResult = false,
            log <- br.pendingLog,
            err <- br.err
        )
        outputChannel |> push_clone(cr)
        outputChannel |> notify()
        for (i in range(k + 1, nFiles)) {
            var brs : BatchRun
            run_iso_subprocess("{input.singleCmds[i]}{widx}", input.deadlines[i], brs)
            if (!empty(brs.results)) {
                brs.results[0].uri = clone_string(input.uris[i])
                brs.results[0].cmd = clone_string("{input.singleCmds[i]}{widx}")
                brs.results[0].exitCode = 0
                outputChannel |> push_clone(brs.results[0])
                outputChannel |> notify()
            } else {
                let r2 = IsolatedResult(
                    uri = clone_string(input.uris[i]),
                    cmd = clone_string("{input.singleCmds[i]}{widx}"),
                    exitCode = brs.exitCode,
                    parsedResult = false,
                    log <- brs.pendingLog,
                    err <- brs.err
                )
                outputChannel |> push_clone(r2)
                outputChannel |> notify()
            }
        }
    }
}

def serialize_path(ctx : SuiteCtx, files : array<string>, out_file : string) {
    var res : SuiteResult
    fopen(out_file, "wb") $(f) {
        if (f == null) {
            log::error("Failed to open {out_file} for writing")
            res.errors++
            return
        }
        var ser = create_ast_serializer()
        var inscope access <- make_file_access(ctx.projectPath)
        access |> add_file_access_root("dastest", ctx.dastestRoot)
        for (file in files) {
            continue if (is_expected_failure_test(file))   // nothing to serialize
            using() $(var mg : ModuleGroup) {
                using() $(var cop : CodeOfPolicies) {
                    cop.aot_module = true
                    // a serialized AST is a cross-box artifact — no per-box [tune] stamps
                    cop.tune_frozen = true
                    cop.aot = ctx.use_aot
                    cop.fail_on_no_aot = ctx.use_aot
                    cop.threadlock_context = true
                    cop.jit_enabled = tests_jit_enabled()
                    // test_policies sets the same driver for the run of this record
                    cop.jit_driver := tests_jit_driver()
                    compile_file(file, access, unsafe(addr(mg)), cop) $(ok, program, output) {
                        if (!ok) {
                            log::error("Failed to compile {file}\n{output}")
                            res.errors++
                            return
                        }
                        if (serialize_program(ser, program)) {
                            res.total++
                        } else {
                            log::error("Failed to serialize {file}")
                            res.errors++
                        }
                    }
                }
            }
        }
        fwrite(f, res.total)
        ast_serializer_get_data(ser) $(data) {
            let sz = long_length(data)
            fwrite(f, sz)
            fwrite(f, data)
        }
        delete_ast_serializer(ser)
    }
    log::info("Serialized {res.total:d} programs to {out_file}")
    if (res.errors > 0) {
        log::error("{res.errors} error(s)")
    }
    return res
}

def deserialize_path(var ctx : SuiteCtx, _files : array<string>, in_file : string) : SuiteResult {
    var res : SuiteResult
    fopen(in_file, "rb") $(f) {
        if (f == null) {
            log::error("Failed to open {in_file}")
            res.errors++
            res.total++
            return
        }
        var count = 0
        _builtin_read(f, unsafe(addr(count)), typeinfo sizeof(count))
        var sz = 0l
        _builtin_read(f, unsafe(addr(sz)), typeinfo sizeof(sz))
        var data : array<uint8>
        data |> reserve(sz)   // the blob size is known: exact reserve, and the resize never grows
        data |> resize(sz)
        fread(f, data)
        log::info("Deserializing {count:d} programs from {in_file}")
        var ser = create_ast_deserializer(data)
        // the reader's access: a stream carries none, and a program's late
        // require takes its program's
        var inscope access <- make_file_access(ctx.projectPath)
        access |> add_file_access_root("dastest", ctx.dastestRoot)
        using() $(var mg : ModuleGroup) {
            for (i in range(count)) {
                deserialize_program(ser, access, unsafe(addr(mg))) $(ok, program, error) {
                    if (!ok) {
                        log::error("Deserialization failed at program {i}: {error}")
                        res.errors++
                        res.total++
                        return
                    }
                    return if (program._options |> find_arg("rtti") ?as tBool ?? false)
                    let program_module = program |> get_this_module()
                    let program_file = program_module != null ? string(program_module.fileName) : "<no module>"
                    to_log(LOG_INFO, "deser {i + 1:d}/{count:d}: {program_file}\n")
                    simulate(program) $(sok, context, serrors) {
                        if (!sok) {
                            log::error("Failed to simulate program {i}\n{serrors}")
                            res.errors++
                            res.total++
                            return
                        }
                        var mod = program |> get_this_module()
                        if (mod != null && context != null) {
                            res += suite::test_module(*mod, *context, ctx)
                        }
                    }
                }
            }
        }
        delete_ast_serializer(ser)
        log::info("Deserialized run finished: {count:d} programs, {res.total:d} tests, {res.errors:d} error(s)")
    }
    return res
}

struct ResultCache {
    dir : string
    keyArgs : string
    runnerInputs : array<string>
}

def private open_result_cache(test_args : DastestArgs; dastest_root : string;
                              raw_args : array<string>) : ResultCache {
    return ResultCache() if (empty(test_args.cache_dir) || test_args.bench
                             || !empty(test_args.cov_path) || !empty(test_args.ser)
        || !empty(test_args.deser))
    return ResultCache(dir = test_args.cache_dir, keyArgs = cache_key_args(raw_args),
                       runnerInputs <- runner_inputs(dastest_root))
}

def private record_pass(cache : ResultCache; file : string implicit; status : SuiteResult implicit;
                        inputs : array<string> implicit) {
    return if (empty(cache.dir) || empty(inputs))
    var all := inputs
    all |> push_from(cache.runnerInputs)
    cache_store(cache_entry(cache.dir, file, cache.keyArgs), status, all)
}


//! the text a parent dastest base64-encoded for its worker; `ok` is
//! false when `encoded` is not exactly that encoding
def private worker_decoded(encoded : string) : tuple<ok : bool; text : string> {
    let decoded = base64_decode(encoded)
    return (ok = decoded.size >= 0 && base64_encode(decoded.text) == encoded, text = decoded.text)
}

//! appends each base64 worker pair of `encoded`, decoded, to `pairs`;
//! false at the first one that does not decode
def private push_worker_pairs(var pairs : array<string>; encoded : array<string>) : bool {
    pairs |> reserve(length(pairs) + length(encoded))
    for (item in encoded) {
        let decoded = worker_decoded(item)
        return false if (!decoded.ok)
        pairs |> push(decoded.text)
    }
    return true
}

[export]
def main() : int {  // nolint:STYLE037,STYLE038 - CLI dispatch, one arm per mode
    // ansi-colors detection scans full argv for --color / --no-color so
    // the user can place either flag before or after the "--" separator.
    log::init_log()

    // Captured for isolated-mode subprocess invocation; raw_args[0] is
    // the daslang interpreter path and raw_args[1] is dastest.das.
    // Everything else for this main() comes from the parsed test_args
    // below.
    let raw_args <- get_command_line_arguments()

    var parse_result <- parse_args(type<DastestArgs>)
    if (parse_result |> is_err) {
        log::red("command-line args: {parse_result |> unwrap_err}")
        return 1
    }
    var test_args <- parse_result |> move_unwrap
    if (!empty(test_args.worker_module_cache_dir)) {
        let decoded = worker_decoded(test_args.worker_module_cache_dir)
        if (!decoded.ok) {
            log::error("dastest: invalid worker module-cache path")
            return 1
        }
        test_args.module_cache_dir = decoded.text
    }
    if (!push_worker_pairs(test_args.run_env, test_args.worker_run_env)) {
        log::error("dastest: invalid worker run-env pair")
        return 1
    }
    if (!push_worker_pairs(test_args.policy, test_args.worker_policy)) {
        log::error("dastest: invalid worker policy pair")
        return 1
    }
    var badPolicy = ""
    using() $(var cop : CodeOfPolicies) {
        badPolicy = set_policies(cop, test_args.policy)
    }
    if (!empty(badPolicy)) {
        log::red("command-line args: --policy: {badPolicy}")
        return 2
    }
    if (test_args.skip_fully_cached && empty(test_args.module_cache_dir)) {
        log::red("command-line args: --skip-fully-cached needs --module-cache-dir, "
            + "the folder of the records it reads")
        return 2
    }
    let badRunEnv = find_index_if(test_args.run_env) $(pair) => find(pair, "=") <= 0
    if (badRunEnv >= 0) {
        log::red("command-line args: --run-env '{test_args.run_env[badRunEnv]}' is not NAME=VALUE")
        return 2
    }

    // Set BEFORE the --run worker early-return below: workers must honor
    // --failures-only too, or every PASS line of every test flows through
    // the captured pipe (parent-side display filtering already handles
    // the rest).
    log::failuresOnly = test_args.failures_only

    if (!empty(test_args.run)) {
        // Isolated/semi-isolated worker subprocess: run each --run file in
        // this one process, emitting a ##dastest## JSON report PER FILE as it
        // finishes (streamed) so the parent can attribute results and detect
        // exactly which file was running if the process dies mid-batch.
        var rctx <- SuiteCtx(test_args)
        var rc = 0
        for (rf in test_args.run) {
            suite::clear_test_results()
            let t0 = ref_time_ticks()
            let res = suite::test_file(rf, rctx)
            let dt = get_time_nsec(t0) / 1000
            let report = JsonTestReport(
                file = rf,
                total = res.total,
                passed = res.passed,
                failed = res.failed,
                errors = res.errors,
                skipped = res.skipped,
                success = res.failed + res.errors == 0,
                time_usec = dt,
                tests <- suite::test_results,
                inputs := suite::test_inputs
            )
            log::info_raw("\n{jsonResultPrefix}{sprint_json(report, false)}\n{jsonResultPrefix}")
            rc += res.failed + res.errors
        }
        return rc
    }


    var res : SuiteResult
    let startTime = ref_time_ticks()

    let together = !empty(test_args.together)
    var inputPaths := together ? test_args.together : test_args.test_files
    var files : array<string>
    return 1 if (!collect_files(inputPaths, files))
    if (!empty(test_args.test_list)) {
        var keep : table<string>
        fopen(test_args.test_list, "rb") $(fr) {
            return if (fr == null)
            fmap(fr) $(data) {
                for (line in string(data) |> split("\n")) {
                    let one = line |> strip() |> replace("\\", "/")
                    keep |> insert(one) if (!empty(one))
                }
            }
        }
        if (keep |> empty()) {
            log::error("dastest: --test-list {test_args.test_list} is empty or unreadable")
            return 1
        }
        files |> erase_if() $(f) => !(keep |> key_exists(f |> replace("\\", "/")))
    }
    if (!empty(test_args.test_only)) {
        files |> erase_if() $(f) {
            let one = f |> replace("\\", "/")
            return (find_index_if(test_args.test_only) $(p) => p |> replace("\\", "/") == one) < 0
        }
    }
    if (!empty(test_args.exclude_files)) {
        files |> erase_if() $(f) {
            let base = base_name(f)
            let path = f |> replace("\\", "/")
            return (find_index_if(test_args.exclude_files) $(pat) {
                return (pat |> contains("/") ? path : base) |> contains(pat)
            }) >= 0
        }
    }

    let timeout = test_args.timeout
    if (timeout > 0.) {
        kill_switch_arm(KILL_SWITCH_SUITE, timeout, timeout_says(timeout, ""), TIMEOUT_EXIT_CODE)
    }

    suite::test_wall_seconds = test_args.test_wall
    if (test_args.force_tune) {
        let manifest = get_env_variable("DAS_TUNE_MANIFEST")
        let manifest_stat = stat(manifest)
        if (empty(manifest) || !manifest_stat.is_valid || manifest_stat.is_dir) {
            to_log(LOG_ERROR, "--force-tune: DAS_TUNE_MANIFEST names no file ('{manifest}')\n")
            return 2
        }
        set_env_variable("DAS_TUNE_FORCE", manifest)
    }
    timingOutliers = test_args.timing_outliers
    maxFileTime = test_args.max_file_time
    jsonFilePath = test_args.json_file
    if (!empty(jsonFilePath)) {
        suite::clear_test_results()
        if (length(files) == 1) {
            jsonTestFile = files[0]
        } else {
            jsonTestFile = build_string() $(var w) {
                for (p, pi in inputPaths, range(length(inputPaths))) {
                    if (pi > 0) {
                        write(w, ",")
                    }
                    write(w, p)
                }
            }
        }
    }

    let isolatedMode = test_args.isolated_mode
    var ctx <- SuiteCtx(test_args)
    if (!ctx.cov_path |> empty()) {
        remove(ctx.cov_path)
    }

    let cache <- open_result_cache(test_args, ctx.dastestRoot, raw_args)
    if (!empty(cache.dir)) {
        let collected = length(files)
        files |> erase_if() $(f) {
            let hit = cache_lookup(cache_entry(cache.dir, f, cache.keyArgs))
            return false if (is_none(hit))
            res += unwrap(hit)
            suite::log_cached(ctx, f)
            return true
        }
        let served = collected - length(files)
        log::info("{served} of {collected} files served from the result cache in {cache.dir}") if (served > 0)
    }

    let ser_file = test_args.ser
    let deser_file = test_args.deser
    if (!empty(ser_file)) {
        res = serialize_path(ctx, files, ser_file)
    } elif (!empty(deser_file)) {
        res = deserialize_path(ctx, files, deser_file)
    } elif (together) {
        log::started("together: {length(files)} files as one program")
        res += suite::test_together(files, ctx) $(file, status, fileDt) {
            record_pass(cache, file, status, suite::test_inputs)
            report_file(ctx.uriPaths ? file_name_to_uri(file) : file, status, fileDt)
        }
    } elif (!isolatedMode) {
        var fileIndex = 0
        for (file in files) {
            let uri = ctx.uriPaths ? file_name_to_uri(file) : file
            let fileTime = ref_time_ticks()
            fileIndex ++
            let running = "; running {file} (file {fileIndex} of {length(files)})"
            suite::suite_timeout_says = timeout_says(timeout, running)
            kill_switch_say(KILL_SWITCH_SUITE, suite::suite_timeout_says)
            suite::test_wall_file = uri
            log::started("run {fileIndex}/{length(files)}: {uri}")
            let status = suite::test_file(file, ctx)
            let fileDt = get_time_nsec(fileTime) / 1000
            record_pass(cache, file, status, suite::test_inputs)
            report_file(uri, status, fileDt)
            res += status
        }
    } else {
        let totalFiles = length(files)
        var totalThreads = test_args.isolated_mode_threads
        if (totalThreads == 0) {
            totalThreads = (tests_jit_enabled()
                ? default_isolated_threads(get_total_hw_threads())
                : max(1, get_total_hw_threads() * 2))
        }
        let testTimeout = test_args.test_timeout
        // --headless is a pass-through flag (not parsed by DastestArgs);
        // detect once here so each spawned --run subprocess re-receives it
        // via singleTest cmd. Without this, the post-`--` slice in the child
        // loses --headless and any playwright/harness that depends on it
        // reverts to windowed mode.
        let headlessFlag = find_index(raw_args, "--headless") >= 0 ? " --headless" : ""
        // Preserve EVERY pre-`--` arg (daslang flags + script path), not just
        // raw_args[0..1]. With raw_args = [daslang, -load_module, <path>,
        // dastest.das, --, ...], the old "raw_args[0] raw_args[1]"
        // reconstruction produced "daslang -load_module" — losing the flag
        // value, breaking local runs that point dastest at an external module
        // via -load_module. Find index of `--` ≥ 0 always (dastest was
        // invoked with `--` to receive its own args); fall back to all
        // raw_args if not, matching the old 2-arg implicit assumption. Quote
        // any arg containing a space so paths like `C:/Program Files/...`
        // survive popen's shell-split on the other side; both cmd.exe and
        // /bin/sh honor double-quote-wrapped args.
        let dashdash = find_index(raw_args, "--")
        let launchPrefix = build_string() $(var w) {
            let n = dashdash > 0 ? dashdash : length(raw_args)
            for (i in range(n)) {
                if (i > 0) w |> write(" ")
                let needs_quote = raw_args[i] |> contains(" ")
                if (needs_quote) w |> write("\"")
                w |> write(raw_args[i])
                if (needs_quote) w |> write("\"")
            }
        }
        let jitDriver = tests_jit_driver()
        let quotedDriver = jitDriver |> contains(" ") ? "\"{jitDriver}\"" : jitDriver
        let jitDriverStr = empty(jitDriver) ? "" : " -jit-driver {quotedDriver}"
        let jitstr = tests_jit_enabled() ? "-jit{jitDriverStr}" : ""
        let aotstr = is_in_aot() ? "-use-aot" : ""
        let benchstr = ctx.bench_enabled ? "--bench" : ""
        // Forward --stack-on-exception to each worker: the flag sets the test
        // context's at-throw stack walk, and the tests run in the worker, not
        // here.
        let stackExcFlag = test_args.stack_on_exception ? " --stack-on-exception" : ""
        // Forward --failures-only so workers suppress per-test PASS lines at
        // the source instead of streaming them all through the captured pipe.
        let failuresOnlyFlag = test_args.failures_only ? " --failures-only" : ""
        let useAotFlag = test_args.use_aot ? " --use-aot" : ""
        let compileOnlyFlag = test_args.compile_only ? " --compile-only" : ""
        let compileThreadsFlag = " --compile-threads {test_args.compile_threads}"
        let persistentHeapFlag = test_args.persistent_heap ? " --persistent-heap" : ""
        //! the JIT reads its --jit-* flags off the worker's own command line,
        //! so each one crosses to the worker
        let jitFlags = build_string() $(var w) {
            for (i in range(dashdash + 1, length(raw_args))) {
                if (dashdash >= 0 && raw_args[i] |> starts_with("--jit-")) {
                    w |> write(" ")
                    w |> write(raw_args[i])
                }
            }
        }
        let cmdPrefix = "{launchPrefix} {jitstr} {aotstr} --{persistentHeapFlag}"
        let moduleCacheFlag = (empty(test_args.module_cache_dir) ? ""
            : (" --worker-module-cache-dir "
                + base64_encode(test_args.module_cache_dir)
                + (test_args.verbose ? " --verbose" : "")
                + (test_args.skip_fully_cached ? " --skip-fully-cached" : "")))
        //! a worker keys its passes by its own arguments: the caller's
        //! stamp crosses as one shell-safe word
        let passStampFlag = (empty(test_args.pass_stamp) ? ""
            : " --pass-stamp {base64_encode(test_args.pass_stamp)}")
        let runEnvFlags = join([for (pair in test_args.run_env);
            " --worker-run-env {base64_encode(pair)}"], "")
        let policyFlags = join([for (pair in test_args.policy);
            " --worker-policy {base64_encode(pair)}"], "")
        let cmdSuffix = (" {benchstr}{log::useTtyColors ? " --color" : ""}"
            + "{headlessFlag}{stackExcFlag}{failuresOnlyFlag}"
            + "{useAotFlag}{compileOnlyFlag}{compileThreadsFlag}{jitFlags}{moduleCacheFlag}"
            + "{passStampFlag}{runEnvFlags}{policyFlags}")
        let batchSize = max(1, test_args.batch)
        // Each batch is run by one worker subprocess (batchCmd); per-file
        // singleCmds are kept so a crash can be re-dispatched
        // one-process-per-file.
        let budgets <- [for (f in files); declared_timeouts(f)]
        let plan <- isolated_batches(budgets, batchSize)
        var batches : array<IsoInput>
        batches |> reserve(length(plan))
        for (members in plan) {
            let bn = length(members)
            var bUris, bFiles, bSingles : array<string>
            var bDeadlines : array<float>
            bUris |> reserve(bn)
            bFiles |> reserve(bn)
            bSingles |> reserve(bn)
            bDeadlines |> reserve(bn)
            for (j in members) {
                let file = files[j]
                let uri = ctx.uriPaths ? file_name_to_uri(file) : file
                bUris |> push(clone_string(uri))
                bFiles |> push(clone_string(file))
                bSingles |> push(build_iso_cmd([clone_string(file)], cmdPrefix, cmdSuffix))
                bDeadlines |> push(testTimeout <= 0.0 ? testTimeout : testTimeout + budgets[j])
            }
            let bCmd = build_iso_cmd(bFiles, cmdPrefix, cmdSuffix)
            delete bFiles
            batches |> emplace(
                               IsoInput(uris <- bUris, batchCmd = clone_string(bCmd),
                                        singleCmds <- bSingles, deadlines <- bDeadlines))
        }
        let numBatches = length(batches)
        let workerLimit = max(1, numBatches)
        totalThreads = min(totalThreads, workerLimit)
        log::info("Running {totalFiles} tests in isolated mode: {totalThreads} threads, batch {batchSize} ({numBatches} worker subprocess(es))\n")
        with_channel(numBatches) $(inputChannel) {
            with_channel(totalFiles) $(outputChannel) {
                with_job_status(totalThreads) $(completion) {

                    for (t in range(totalThreads)) {
                        new_thread <| @capture(= t) {
                            for_each_clone(inputChannel) $(input : IsoInput#) {
                                run_iso_batch(input, t, testTimeout, outputChannel)
                            }

                            inputChannel |> release()
                            outputChannel |> release()
                            completion |> notify_and_release()
                        }
                    }

                    for (b in batches) {
                        inputChannel |> push_clone(b)
                        inputChannel |> notify()
                    }

                    for (isoRes in each_clone(outputChannel, type<IsolatedResult>)) {
                        res += isoRes.status
                        for (tr in isoRes.tests) {
                            var msgs <- [for (m in tr.messages); clone_string(m)]
                            suite::test_results |> emplace(SuiteTestResult(
                                name = clone_string(tr.name),
                                passed = tr.passed,
                                skipped = tr.skipped,
                                time_usec = tr.time_usec,
                                messages <- msgs,
                                location = clone_string(tr.location)
                            ))
                        }
                        for (err in isoRes.err) {
                            log::error(err)
                        }
                        if (timingOutliers > 0 || maxFileTime > 0.0) {
                            let declared = declared_timeouts(isoRes.uri)
                            fileTimings |> push(
                                                FileTiming(uri = clone_string(isoRes.uri),
                                                           dt = isoRes.fileDt,
                                                           declaredSec = declared))
                        }
                        let isoPassed = isoRes.exitCode == 0 && isoRes.parsedResult && isoRes.status.failed + isoRes.status.errors == 0
                        if (!log::failuresOnly || !isoPassed) {
                            for (l in isoRes.log) {
                                log::info_raw(l)
                            }
                        }
                        if (isoPassed) {
                            record_pass(cache, isoRes.file, isoRes.status, isoRes.inputs)
                            log::green("PASS {isoRes.uri} {time_dt_hr(isoRes.fileDt)}")
                        } else {
                            log::red("FAIL {isoRes.uri} {time_dt_hr(isoRes.fileDt)}")
                            var reason = ""
                            if (isoRes.exitCode != 0 || !isoRes.parsedResult) {
                                res.total++
                                res.errors++
                            }
                            if (isoRes.exitCode == popen_timed_out) {
                                reason = "timed out after {testTimeout}s"
                                log::red("`{isoRes.uri}` {reason}")
                                log::info("to get more information, run the test manually\n> {isoRes.cmd}")
                            } elif (!isoRes.parsedResult) {
                                reason = "crashed (exit status {isoRes.exitCode})"
                                log::red("`{isoRes.uri}` ended without a result: the child exited with status {isoRes.exitCode} before printing its summary - a crash, an abort, or a panic outside any test")
                                log::info("to get more information, run the test manually\n> {isoRes.cmd}")
                            } else {
                                reason = "{isoRes.status.failed} failed, {isoRes.status.errors} errors"
                            }
                            if (isoRes.exitCode != 0 && isoRes.exitCode != popen_timed_out) {
                                log::red("exit status {isoRes.exitCode}")
                            }
                            failedFiles |> push(
                                                FailedFile(uri = clone_string(isoRes.uri),
                                                           reason = clone_string(reason)))
                        }
                    }

                    completion |> join()
                }
            }
        }
    }
    return finish_tests(res, startTime)
}


def private print_timing_outliers() {
    let n = length(fileTimings)
    // compute mean
    var sum = 0.0lf
    for (ft in fileTimings) {
        sum += double(ft.dt)
    }
    let mean = sum / double(n)
    // compute stddev
    var variance = 0.0lf
    for (ft in fileTimings) {
        let diff = double(ft.dt) - mean
        variance += diff * diff
    }
    let stddev = sqrt(variance / double(n))
    // sort descending by time
    sort(fileTimings) <| cmp_by(-_.dt)
    let count = min(timingOutliers, n)
    let threshold = mean + 2.0lf * stddev
    // only print if there are actual outliers (top entry above threshold)
    // or if few files
    let meanStr = fmt(":.3f", mean / 1000000.0lf)
    let stddevStr = fmt(":.3f", stddev / 1000000.0lf)
    let thresholdStr = fmt(":.3f", threshold / 1000000.0lf)
    log::info("Timing: mean {meanStr}s, stddev {stddevStr}s, threshold {thresholdStr}s")
    log::info("Top {count} slowest files:")
    for (i in range(count)) {
        let dtSec = double(fileTimings[i].dt) / 1000000.0lf
        let marker = double(fileTimings[i].dt) > threshold ? " [outlier]" : ""
        let dtStr = fmt(":.3f", dtSec)
        let line = "  {dtStr}s  {fileTimings[i].uri}{marker}"
        log::info(line)
    }
}


def private enforce_max_file_time(var res : SuiteResult) {
    if (maxFileTime <= 0.0) return
    for (ft in fileTimings) {
        let limitSec = maxFileTime + ft.declaredSec
        if (double(ft.dt) <= double(limitSec) * 1000000.0lf) continue
        let limitStr = fmt(":.3f", limitSec)
        let dtStr = fmt(":.3f", double(ft.dt) / 1000000.0lf)
        let declaredStr = fmt(":.3f", ft.declaredSec)
        let declaredNote = ft.declaredSec > 0.0 ? " with {declaredStr}s declared" : ""
        let timingReason = "took {dtStr}s, exceeding --max-file-time {limitStr}s{declaredNote}"
        let failedIndex = find_index_if(failedFiles) $(ff) => ff.uri == ft.uri
        if (failedIndex >= 0) {
            failedFiles[failedIndex].reason = "{failedFiles[failedIndex].reason}; {timingReason}"
        } else {
            failedFiles |> push(
                                FailedFile(uri = clone_string(ft.uri),
                                           reason = clone_string(timingReason)))
            // Treat the file-time contract as one synthetic test failure so
            // text and JSON summaries remain internally consistent.
            res.total++
            res.failed++
        }
    }
}


def finish_tests(var res : SuiteResult; start_time : int64) : int {
    enforce_max_file_time(res)
    let resCode = res.failed + res.errors
    let totalDt = get_time_nsec(start_time) / 1000
    log::info("\n{to_string(res)}")
    if (resCode == 0 && timingOutliers > 0 && length(fileTimings) > 1) {
        print_timing_outliers()
    }
    if (resCode == 0) {
        log::green("SUCCESS! {time_dt_hr(totalDt)}")
    } else {
        if (!empty(failedFiles)) {
            log::red("\nFAILURES:")
            for (ff in failedFiles) {
                log::red("  {ff.uri} — {ff.reason}")
            }
            log::info("")
        }
        log::red("FAILED! {time_dt_hr(totalDt)}")
    }
    if (!empty(jsonFilePath)) {
        let report = JsonTestReport(
            file = jsonTestFile,
            total = res.total,
            passed = res.passed,
            failed = res.failed,
            errors = res.errors,
            skipped = res.skipped,
            success = resCode == 0,
            time_usec = totalDt,
            tests <- suite::test_results
        )
        fopen(jsonFilePath, "wb") $(f) {
            if (f != null) {
                fwrite(f, sprint_json(report, false))
            }
        }
    }
    return resCode
}


// options debugger
// require daslib/debug
