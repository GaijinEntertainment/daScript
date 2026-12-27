# daslang testing framework

## Introduction

Inspired by [Golang testing framework](https://pkg.go.dev/testing), this framework provides a simple way to write unit tests for your scripts.

## Usage

In the examples below, `$target` refers to "folderWithScriptsOrSingleScript".

Running all tests:

- `daslang dastest.das -- --test $target [--test anotherPath]`

Running all tests **and** benchmarks:

- `daslang dastest.das -- --bench --test $target`

Running benchmarks **only**:

- `daslang dastest.das -- --bench --test $target --test-names none`

Running only **some** selected benchmarks (uses `vector_alloc` as a filtering prefix):

- `daslang dastest.das -- --bench --bench-names vector_alloc --test $target --test-names none`

### The `[test]` annotation

`[test]` marks a `def f()` or `def f(t : T?)` as a test and exports it. Its arguments, each optional:

- `name = "..."`: the name the run prints and `--test-names` matches, in place of the function's name
- `description = "..."`: one sentence stating what the test proves. It prints under the test's `--- FAIL` line and nowhere else; the file census reads it without compiling the file
- `timeout = seconds` (an int or a float): this one test's budget. A test that finishes past it is reported failed, naming the budget; the file's `--max-file-time` limit and, in isolated mode, its `--test-timeout` deadline grow by the same amount, so one slow test raises its own limit without loosening any other file's

- `standalone = "..."`: why this test's file cannot share a program with any other - a program-wide registry it fills, a deliberate duplicate that breaks other tests. dastest ignores it; a test-tree gate reads it to accept a small file

Any other argument, or a wrong type, is a compile error from the macro.

### dastest.das arguments

- `--test`: Path to the folder with scripts or single script to test
- `--test-names <namePrefix>`: Run top-level tests matching "namePrefix", such as "namePrefix1"
- `--test-list <path>`: Path to a file listing one test path per line; restricts the collected set to those paths
- `--test-only <path>`: Restrict the collected set to this test path (repeatable)
- `--exclude <substring>`: Skip test files whose base name contains this substring; a substring with a `/` is matched against the whole path, so `tests/lint/` skips a folder (repeatable)
- `--test-project <path.das_project>`: Project file. Will be used to compile given tests
- `--module-cache-dir <dir>`: Keep AST caches per test file and compile
  configuration, including isolated workers. `--verbose` prints each verdict.
  Custom test projects compile from source because their callbacks are
  outside the cache identity. Apart from it, dastest sets `DAS_MODULE_CACHE_DIR`,
  when unset or empty, to `daslang_module_cache` in the system temp folder: the default
  module cache of its workers and of every child a test starts lives there, so a
  child started inside a fresh temp folder is still warm.
- `--uri-paths`: Print uri paths instead of file paths (vscode friendly)
- `--color`: Print colored output
- `--headless`: Passed to every test run, including each `--run` worker, so a harness that reads it opens no window
- `--verbose`: Print verbose output
- `--failures-only`: Only print output for failed tests, suppressing successful ones
- `--compile-only`: Compile test files without executing them
- `--compile-threads <n>`: Threads a test program's modules compile on, as jobs on their require graph (the `compile_threads` policy). `1` (default) compiles them one after another; `0` is the job queue's thread count. It reaches `--together` runs and isolated workers. With `--together` the whole list is one require graph, so one compile of the shared modules spreads over the threads
- `--json-file <path>`: Path to write the JSON test results report to
- `--cov-path <path>`: Path to write coverage report data to
- `--timing-outliers <n>`: Print the top N slowest test files and highlight statistical timing outliers (above mean + 2x stddev). `0` (default) prints none
- `--timeout <seconds>`: The whole suite's timeout. Past it the process ends at once with exit code 124 and no summary, after one line naming the timeout and, in the sequential mode, the file, the test and the subtest that were running (`--failures-only` hides the `run N/M` lines, so this line is the one record). `0` disables it. The default is 20 minutes
- `--test-wall <seconds>`: One `[test]` function's wall. Each test arms the process's kill switch (`kill_switch.das`), and a test still running past the wall ends the process at once with exit code 125 and no summary, after one line naming the test and, in the sequential mode, its file; no later test runs. A test that declares a longer budget, `[test(timeout = N)]`, is held to that budget instead; a shorter one changes nothing. `0` (default) disables it.
- `--run-env NAME=VALUE` (repeatable): A variable set only while the compiled tests run - once a test program has compiled, put back exactly when its run ends (a variable that was absent is removed again) - so a value only the running tests read names no compile record of its own: a run under another value reads the same cached program. It reaches `--together` runs and isolated workers byte for byte. A pair with no `=` or an empty name stops dastest with exit code 2 and a line naming the pair. A variable a macro reads while compiling stays in the environment.
- `--policy NAME=VALUE` (repeatable): One `CodeOfPolicies` field every test file compiles under, named as in C++ (`force_inscope_pod`, `stack`) and set after dastest's own policies and after the ones a `--test-project` file returns from its `project_policies`; a bare `NAME` sets a bool to true. An `options` line in a test file still wins for that file. It reaches `--together` runs and isolated workers. A name that is no policy, or a value the field does not take, stops dastest with exit code 2 and a line naming it.
- `--force-tune`: Force the tune sidecar. `DAS_TUNE_FORCE` takes the `DAS_TUNE_MANIFEST` file before a test compiles, so the tests' `[tune]` kernels stamp from it whatever its age against the binary or the box that minted it - a rebuild does not drop a test run to the fallback kernels. Exit code 2 where `DAS_TUNE_MANIFEST` names no file
- `--max-file-time <seconds>`: Fail after the suite finishes if any completed test file exceeded this wall-clock duration plus the `[test(timeout = N)]` budgets it declares. `0` (default) disables the limit; this is independent of the global `--timeout` deadlock guard.
- `--isolated-mode`: Run tests in isolated processes, useful to catch crashes
- `--isolated-mode-threads <n>`: Number of worker threads in isolated mode. `0` uses a conservative JIT rule (`min(16, max(4, logical_threads / 2))`) and 2x hardware threads otherwise. Preflight can override the JIT width per machine through its user config.
- `--batch <n>`: Files per worker subprocess in isolated mode (semi-isolated sharding). `1` (default) is one process per test (full isolation). `>1` amortizes process/compile cold-start across a batch - much faster, especially on Windows. A crash in a batch is auto-recovered: the file that died is reported as crashed and the rest of the batch is re-run one-process-per-file, so isolation is preserved exactly where it is needed. A file that declares a `[test(timeout = N)]` budget is expected to run long: each such file is a batch of its own and starts before the rest, the largest declared budget first, so no worker is left finishing a long file after the others have run out of work. The remaining files fill the batches in collection order.
- `--together <path>` (repeatable): The listed files compiled as ONE program. A generated root (under `--module-cache-dir`, else the temp folder) carries the files' merged `options` lines and requires every file, so the module graph is parsed and JIT'd once for the list; the program is simulated once, and each file's module then runs in a CLONE of that context (`clone_context`) - globals and heaps of its own, its `[init]`s run anew, the previous file's `[finalize]`s run at its context's drop, the code and its JIT link shared, so a file costs a clone and no relink - and reports as its own file (`PASS` / `FAIL` line, result counts). The files' `options` must agree key for key, and none may be an expected-failure compile test (`cant_` / `failed_` / `invalid_`). What a file still shares with the files before it is the program: a module one file requires is in every file's context, so a test that reads the state before some module's `[init]` ran holds only alone. Unlike `--batch`, which runs each file as its own program in one worker, this shares the parse and the JIT
- `--test-timeout <seconds>`: Isolated mode: each file's subprocess deadline, plus every `[test(timeout = N)]` the file declares - a test that raises its own budget raises the file's by N. `0` (default) disables it
- `--use-aot`: Compile and run tests using AOT (ahead-of-time) compilation, failing if AOT is unavailable
- `--aot-macros`: Compile test files with aot_macros on: macro code is compiled ahead of time with the rest
- `--ser <path>`: Path to serialize compiled test programs to (for use with `--deser`)
- `--deser <path>`: Path to a previously serialized program file to load and run tests from (see `--ser`)
- `--debugger`: Set `cop.debugger` so `context.debugger` is truthy, exercising `_Debug` SimNode variants
- `--keep-alive`: Set `cop.keep_alive` so `_KeepAlive` SimNode variants get dispatched
- `--persistent-heap`: Run every test on the persistent heap (`cop.persistent_heap`), whose frees and sweeps an address-sanitizer build hands to its own allocator, so a stale pointer into them is reported; a test that pins the default heap's byte counts fails under it
- `--disable-cse`: Compile every test with the CSE (common-subexpression-elimination) pass disabled (`cop.disable_cse`)
- `--disable-dse`: Compile every test with the DSE (dead-store-elimination) pass disabled (`cop.disable_dse`)
- `--disable-temp-string-reclaim`: Compile every test with the temp-string reclaim pass disabled (`cop.disable_temp_string_reclaim`)
- `--disable-inline`: Compile every test with the `[inline]` function inliner disabled (`cop.disable_inline`)
- `--disable-auto-inline`: Compile every test with automatic block-inlining and invoke-of-literal devirtualization disabled (`cop.disable_auto_inline`)
- `--cache-dir <dir>`: Keep a test result cache in `<dir>`. A file whose last run passed is reported as cached instead of run again, as long as dastest's own sources, every module source its compile read, and every argument except the report-only ones (`--test`, `--failures-only`, `--isolated-mode`, `--color`, the timeouts, ...) are unchanged. The cache does not hash the daslang binaries or the files a test reads at run time; whoever rebuilds the binaries empties `<dir>` (in this repo the `dastest_cache_guard` CMake target does it before every test lane, and `dastest_aot_cache_guard` for the AOT subset's own folder inside it). Off by default; `--bench`, `--cov-path`, `--ser` and `--deser` runs never use it.
- `--skip-fully-cached`: Report a file from its last pass instead of running it when its program loaded whole from its AST record (needs `--module-cache-dir`; without it dastest stops with exit code 2). The record is the proof that nothing changed: its name carries the binaries, the host flags, the compile policies and every `DAS*` variable, and its read checks each module's source, includes, requires and macro-pinned inputs by content, so the verdict `clean` or `partial` (an unchanged module compiled again in place) says every input of the compile is what it was. A pass is kept as a mark in `<record>.passed/`, one a file and argument set (the report-only arguments left out, as under `--cache-dir`), by every run under `--module-cache-dir`, flagged or not, and taken off just before its file runs, so a run that fails or dies leaves none; only a flagged run trusts one. Before a program compiles its marks are renamed to `<record>.passed.held`, and they come back only when the program compiled and the read ended `clean` or `partial` - so a compile that rewrote the record, failed, or died on the way leaves no mark. Under `--together` the marks are per file: the files that passed are skipped, the others run, and a program whose every file is skipped is not simulated at all. A skipped file prints `CACHED <file>` and counts the tests of its last pass. The record does not see a file a test reads at run time, and one edited file re-compiles the whole of its `--together` program, so every file of that program runs again. Two runs over one record at the same time are not kept apart: a pass the first wrote can outlive an edit the second compiled. `--bench` and `--cov-path` runs never skip.
- `--pass-stamp <text>`: The caller's own text in the key of a pass on record (`--skip-fully-cached`, `--cache-dir`): what its tests read at run time that no compile record sees - the data files, the box.
- `--stack-on-exception`: On a test panic, walk the call stack *at throw time* (frames intact) and print a real `CALL STACK` trace, instead of the default that reports only the panic message and location. Off by default (a test that swallows a panic via `try`/`recover` would also emit a walk); enable for one-iteration debugging of a failing/crashing test. Works in isolated mode too - the trace is folded under the failing test's log.
- `--bench`: Enable benchmark execution (all of them)
- `--bench-names <namePrefix>`: Run top-level benchmark matching "namePrefix"
- `--bench-format <format>`: Specifies the benchmark output format ("native", "go" or "json")
- `--count <n>`: Run all benchmarks this number of times (useful for sample collection)

Note that benchmarks will be executed only if all module tests have already passed. If you want to run benchmarks only, skipping the tests, consider using something like `--test-names none`.

#### Internal arguments

- `--run`: Script file(s) to run in a single subprocess (repeatable). Used by isolated/semi-isolated mode to dispatch a batch to one worker; each file streams its own JSON report so the parent can attribute results and recover from a mid-batch crash
- `--worker-index <n>`: Stable worker index the parent dastest passes to each worker in isolated mode; tests read it from `get_user_args()` to derive per-worker ports and paths. Default `0`
- `--worker-module-cache-dir <base64>`: Internal encoding of
  `--module-cache-dir` for workers, preserving literal path bytes through
  the process shell.
- `--worker-run-env <base64>` (repeatable): Internal encoding of one
  `--run-env` pair for workers, preserving its bytes through the process shell.
- `--worker-policy <base64>` (repeatable): Internal encoding of one
  `--policy` pair for workers, preserving its bytes through the process shell.

### Benchmark measurement {#benchmark-measurement}

`run` measures the way Go's `testing.B` does. The first batch is one call - the warm-up and the calibration. Every batch that finishes under the 1 s budget grows the count from what that batch measured (1.2x the projection, at most 100x per round), so a JIT that was cold on the first call is measured warm, and the batch that meets the budget is the one reported: `ns/op` is its wall time over its count. Batches of 1000 calls or more run ten-fold unrolled under a single timer, which divides the loop's own cost by ten; growth rounds such counts down to a multiple of ten, so the reported count is exactly the number of calls timed. A shorter batch times each call instead, because there the call dominates the loop. The benchmark's name is announced after the first batch, so a benchmark that fails fast never prints it. `--count` repeats the whole pass for sample collection; the `go` output format is what `benchstat` reads.

## Examples

### Benchmarking

```das
options gen2
require dastest/testing_boost public

[benchmark]
def dyn_array(b : B?) {
    let size = 100

    b |> run("fill_vec") <| $() {
        var vec : array<int>
        for (i in range(size)) {
            vec |> push(i)
        }
    }

    b |> run("fill_vec_reserve") <| $() {
        var vec : array<int>
        vec |> reserve(size)
        for (i in range(size)) {
            vec |> push(i)
        }
    }
}
```

## Files a test writes

`test_temp_dir()` (`testing_boost`) returns a directory private to the current run of a test
file: created on the first call, removed with everything in it when the run ends. Two runs of the
same file never see each other's files there. The directory belongs to the context that asked for
it, so a `new_thread` body or a job - each runs in its own context - gets a different one.

```das
let out = path_join(test_temp_dir(), "out.png")
```

## A file a test compiles

`compile_issues(file_path)` (`testing_boost`) compiles a file and runs none of it. It returns
`(ok, issues)`: whether the compile succeeded, and the text it left - the errors, and the log
lines when the file sets a logging option. A test of an error message, or of what the compiler
logs, compiles its fixture through it:

```das
let compiled = compile_issues("{get_das_root()}/tests/typer_errors/_alias_arg_mismatch.das")
t |> success(!compiled.ok && find(compiled.issues, "error[30341]") >= 0, compiled.issues)
```

`simulate_issues(file_path)` compiles the file and simulates it, which runs its init code: the way
to test an error of the simulate or a simulate macro.

## External checks a test asks for

A test that hands generated output to an external validator (`glslangValidator`, `spirv-val`)
starts a child per check, and the interpreter, JIT and AOT sweeps ask for the same checks.
`dastest/check_cache` remembers the passes: `check_passed(kind, key)` answers whether the check
already passed for `key` in this tree, and `record_check_passed(kind, key)` records a pass as
one empty file under `.cache/daslang/checks`. The key is the caller's hash of everything that
decides the verdict - the input bytes, the arguments, and the tool's stamp, so a new tool
checks again. A failure is never recorded, so it runs, and prints, every time.
`vulkan_sdk_tool(name)` finds a tool once a program and returns its path and stamp: where
`VULKAN_SDK` holds the file, the stamp is its path, size and modification time and no child
starts; a name `PATH` resolves is stamped by what its `--version` prints.
`set_check_cache_dir(dir)` points the cache at another folder, for the cache's own test.
Deleting the folder makes every check run again.

## A test's environment

`with_env_variables(pairs, blk)` (`testing_boost`) runs `blk` with each `(name, value)` of
`pairs` set in the process environment, in order, then puts the environment back exactly: the
pairs are undone in reverse, so a name listed twice ends as it began, a variable that was absent
is removed again, and one that was present gets its earlier value. `--run-env` runs a compiled
test through it.

## review_gate.das

Not part of the test runner: `dastest/review_gate.das` is the support library for
`REVIEW.das` gates - the executable half of a folder's `REVIEW.md` review checklist (the
contract lives in `REVIEW_COMMON.md` at the repo root, vendored by repos that adopt it). It
provides finding accumulation and the exit verdict (`gate_finding`, `gate_findings`,
`gate_reset`, `gate_verdict`), the descriptor census (`gate_descriptor_census`, two
overloads), the cookie-and-host gate for a served web tree (`gate_web_third_party`, and
`gate_web_third_party_files` over a file list the caller chose, both built
on `html_resource_urls`, `script_urls`, `css_urls` and `url_host`), the tracked-file listing
(`tracked_files`, and `tracked_files_in` for a repository elsewhere), the directory test for a
path (`path_under_dirs`), the first error line of a compiler's output (`first_error_line`), the
home-directory gate
for a published record (`gate_home_paths`), the prefix census (`gate_prefixed_names_defined`,
built on `prefixed_tokens`, `css_selector_tokens` and `html_ids`), the page-source extractors
(`html_code_blocks`, `markdown_fences`), the Markdown line walk (`md_fenced_line`, `md_block_start`,
`md_run_end`), plus tree-analysis
helpers: `das_requires`, `strip_line_comments`, `cmake_command_blocks`,
`cmake_command_targets`, `cmake_words`, `cmake_args`, `cmake_list_entries`,
`cmake_test_labels`, `cmake_test_commands`, `cmake_copy_sources`, `shell_cp_sources`,
`prefixed_tokens`, `markdown_table_rows`, `is_cmake_keyword`, `is_kebab_case`, `find_line`,
`is_ident_byte`, `contains_word`, `quoted_segments` and `runner_arm`; a gate's content stamp hashes with
`fnv1a` from `daslib/strings_boost`. The CMake helpers match command names case-insensitively, as CMake itself
does. It lives under
`dastest/` so an installed SDK carries it the same way it carries the test framework -
dastest itself ships in the SDK as `bin/dastest.exe`, a copy of daslang that runs `dastest.das` by
its name, the `DAS_UTILS_SHIPPED_EXES` entry in `utils/CMakeLists.txt` (repo root).

### The web gate's scanned set {#web-gate-scanned-set}

`gate_web_third_party` reads one JSON shape and no other: an asset manifest (a
`.assets.json` sidecar) lists what the playground fetches, so every entry in it is a load.
Any other JSON can spell an address as a `link` - a click, not a load - so scanning it would
report hosts no page ever reaches.

`gate_web_third_party` walks the disk under its roots. `site/REVIEW.das` (repo root) hands
`gate_web_third_party_files` the output of `tracked_files` instead: a local preview stages
generated blog pages and a vendored playground runtime under `site/`, git ignores all of it, and
none of it is a page the tree authors.
