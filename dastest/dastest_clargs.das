options gen2

module dastest_clargs shared

require daslib/clargs public

[CommandLineArgs]
struct DastestArgs {
    @clarg_doc = "Script file(s) to run tests for in a single subprocess (repeatable). Used internally by isolated/semi-isolated mode to dispatch a batch to one worker subprocess"
    run : array<string>

    @clarg_doc = "Files compiled as ONE program (repeatable), each run in a fresh context of it"
    together : array<string>

    @clarg_doc = "Only print output for failed tests, suppressing successful ones"
    failures_only : bool

    @clarg_doc = "Compile test files without executing them"
    compile_only : bool

    @clarg_name = "compile-threads"
    @clarg_doc = "Threads a test program's modules compile on, as jobs on their require graph. 0 is the job queue's thread count"
    compile_threads : int = 1

    @clarg_doc = "The whole suite's timeout in seconds: past it the process ends at once with exit code 124, no summary, and one line naming the file that was running. 0 disables it. The default is 20 minutes"
    timeout : float = 1200.0

    @clarg_doc = "One [test] function's wall in seconds: the test arms the process's kill switch, and a test still running past it ends the process at once with exit code 125 and one line naming the test and, in the sequential mode, its file - no summary, no later test. [test(timeout = N)] does not raise it. 0 (default) disables it"
    test_wall : float = 0.0

    @clarg_name = "force-tune"
    @clarg_doc = "Force the tune sidecar: DAS_TUNE_FORCE takes the DAS_TUNE_MANIFEST file before a test compiles, so the tests' [tune] kernels stamp from it whatever its age against the binary or the box that minted it. Exit code 2 where DAS_TUNE_MANIFEST names no file"
    force_tune : bool

    @clarg_doc = "Print the top N slowest test files and highlight statistical timing outliers (above mean + 2x stddev)"
    timing_outliers : int = 0

    @clarg_doc = "Fail the suite when any completed test file takes longer than this many seconds plus the [test(timeout = N)] budgets it declares. If 0, the limit is disabled"
    max_file_time : float = 0.0

    @clarg_doc = "Path to write the JSON test results report to"
    json_file : string

    @clarg_doc = "Run tests in isolated processes, useful to catch crashes"
    isolated_mode : bool

    @clarg_doc = "Path to write coverage report data to"
    cov_path : string

    @clarg_doc = "Project file. Will be used to compile given tests"
    test_project : string

    @clarg_doc = "Folder holding per-test AST caches by compile configuration"
    module_cache_dir : string

    @clarg_doc = "Number of threads to use in isolated mode; 0 uses a conservative hardware rule for JIT and 2x hardware threads otherwise"
    isolated_mode_threads : int

    @clarg_doc = "Files per worker subprocess in isolated mode (semi-isolated sharding). 1 (default) = one process per test (full isolation). >1 amortizes process/compile cold-start across a batch; a crash in a batch is auto-recovered by re-running the remainder one-per-process"
    batch : int = 1

    @clarg_doc = "Stable worker index passed by parent dastest in isolated mode; tests read it from get_user_args() to derive per-worker ports/paths"
    worker_index : int = 0

    @clarg_doc = "Base64 module-cache path passed to isolated workers"
    worker_module_cache_dir : string

    @clarg_doc = "Run all benchmarks this number of times (useful for sample collection)"
    count : int = 1

    @clarg_doc = "Isolated mode: each file's subprocess deadline in seconds, plus every `[test(timeout = N)]` the file declares - a test that raises its own budget raises the file's by N. 0 (default) disables it"
    test_timeout : float

    @clarg_doc = "Folder of the test result cache. A file whose last run passed is not run again while dastest's sources, every module source its compile read, and the arguments that are not report-only all stay the same. The cache does not see the daslang binaries: whoever rebuilds them empties the folder. Empty (default) disables the cache; benchmarks, coverage and --ser/--deser runs never use it"
    cache_dir : string

    @clarg_doc = "Skip a file whose program loaded whole from its AST record under --module-cache-dir and whose last run under the same arguments passed. The record proves the sources, the binaries, the host flags and the DAS* environment unchanged; it does not see a file a test reads at run time. Benchmarks and coverage runs never skip"
    skip_fully_cached : bool

    @clarg_doc = "Text of the caller's in the key of a pass on record (--skip-fully-cached, --cache-dir): what its tests read at run time that no compile record sees - the data files, the box"
    pass_stamp : string

    @clarg_doc = "Path to serialize compiled test programs to (for use with --deser)"
    ser : string

    @clarg_doc = "Path to a previously serialized program file to load and run tests from (see --ser)"
    deser : string

    @clarg_name = "test"
    @clarg_doc = "Path to the folder with scripts or single script to test"
    test_files : array<string>

    @clarg_name = "exclude"
    @clarg_doc = "Skip test files whose base name contains this substring; a substring with a '/' is matched against the whole path, so 'tests/lint/' skips a folder (repeatable)"
    exclude_files : array<string>

    @clarg_name = "test-list"
    @clarg_doc = "Path to a file listing one test path per line; restricts the collected set to those paths"
    test_list : string

    @clarg_name = "test-only"
    @clarg_doc = "Restrict the collected set to this test path (repeatable)"
    test_only : array<string>

    @clarg_doc = "Run top-level tests matching this name prefix"
    test_names : array<string>

    @clarg_name = "run-env"
    @clarg_doc = "NAME=VALUE set only while the compiled tests run, and put back after (repeatable); a new value does not recompile"
    run_env : array<string>

    @clarg_doc = "Base64 --run-env pair passed to isolated workers (repeatable)"
    worker_run_env : array<string>

    @clarg_doc = "NAME=VALUE: one CodeOfPolicies field every test file compiles under, named as in C++ and set after dastest's own policies (repeatable); a bare NAME sets a bool to true"
    policy : array<string>

    @clarg_doc = "Base64 --policy pair passed to isolated workers (repeatable)"
    worker_policy : array<string>

    @clarg_doc = "Run top-level benchmarks matching this name prefix"
    bench_names : array<string>

    @clarg_doc = "Print verbose output"
    verbose : bool

    @clarg_doc = "Print uri paths instead of file paths (vscode friendly)"
    uri_paths : bool

    @clarg_doc = "Compile and run tests using AOT (ahead-of-time) compilation, failing if AOT is unavailable"
    use_aot : bool

    @clarg_doc = "Compile test files with aot_macros on: macro code is compiled ahead of time with the rest"
    aot_macros : bool

    @clarg_doc = "Enable benchmark execution (all of them)"
    bench : bool

    @clarg_doc = "Set cop.debugger so context.debugger is truthy, exercising _Debug SimNode variants"
    debugger : bool = false

    @clarg_doc = "Set cop.keep_alive so _KeepAlive SimNode variants get dispatched"
    keep_alive : bool = false

    @clarg_doc = "Compile every test with the CSE (common-subexpression-elimination) pass disabled (cop.disable_cse)"
    disable_cse : bool = false

    @clarg_doc = "Run every test on the persistent heap (cop.persistent_heap), whose frees and sweeps an address-sanitizer build hands to its own allocator, so a stale pointer into them is reported; a test that pins the default heap's byte counts fails under it"
    persistent_heap : bool = false

    @clarg_doc = "Compile every test with the DSE (dead-store-elimination) pass disabled (cop.disable_dse)"
    disable_dse : bool = false

    @clarg_doc = "Compile every test with the temp-string reclaim pass disabled (cop.disable_temp_string_reclaim)"
    disable_temp_string_reclaim : bool = false

    @clarg_doc = "Compile every test with the [inline] function inliner disabled (cop.disable_inline)"
    disable_inline : bool = false

    @clarg_doc = "Compile every test with automatic block-inlining + invoke-of-literal devirt disabled (cop.disable_auto_inline)"
    disable_auto_inline : bool = false

    @clarg_doc = "On a test panic, walk the call stack at throw time (real frames + line info, args via context settings) instead of the post-unwind walk that reports sp=0 with no frames. Sets the test context's alwaysStackWalkOnException. Off by default: a test that swallows a panic via try/recover would also emit a walk — enable for debugging a failing/crashing test"
    stack_on_exception : bool = false

    // Could use an enum here, but the strings would
    // be different from the original ones, so may
    // not be worth it.
    @clarg_doc = "Specifies the benchmark output format (\"native\", \"go\" or \"json\")"
    bench_format : string
}
