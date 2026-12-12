options gen2
options no_unused_function_arguments = false
options no_unused_block_arguments = false

require dastest/testing_boost public
require dastest/file_census
require dastest/folder_filter
require dastest/fs
require daslib/fio
require daslib/rtti
require daslib/strings_boost
require strings

let BUDGET_NS_LESS_TIMER_SLACK = 900_000_000l

let SUITE_TEXT = ("options gen2\noptions indenting = 4\noptions persistent_heap, " +
    "no_aot\n//! the header line\nrequire dastest/testing_boost public\n\n// a comment " +
        "holding [test] does not count\n[test(description = \"first claim\", timeout = " +
            "2.5)]\ndef test_first(t : T?) \{\n    t |> run(\"arm one\") <| @(t : T?) \{\n" +
            "        t |> equal(1, 1)\n    \}\n    t |> run(\"arm two\") <| @(t : T?) \{\n" +
            "        t |> equal(2, 2)\n    \}\n\}\n\n" +
                "[test, no_jit]\ndef test_second(t : T?) \{\n\}\n")

var g_stats = BenchmarkRunStats()
var g_starts = 0
var g_sink = 0

def dastest_root() : string => "{get_das_root()}/dastest"

def fixture_dir() : string => "{dastest_root()}/tests/_isolated_fixture"

def fixture_dir_pre_dashdash() : string => "{dastest_root()}/tests/_isolated_fixture_pre_dashdash"

def fixture_dir_crash() : string => "{dastest_root()}/tests/_isolated_fixture_crash"

def fixture_dir_panic() : string => "{dastest_root()}/tests/_isolated_fixture_panic"

def run_dastest(cmd : string; var output : string&; var exit_code : int&) {
    output = ""
    unsafe {    // nolint:STYLE025 - popen takes a trailing block
        exit_code = popen(cmd) $(f) {
            if (f != null) {
                while (!feof(f)) {
                    output += fgets(f)
                }
            }
        }
    }
}

def make_bench(name : string) : B? {
    var b = new B(name = name)
    b.on_start <- @(sub_name : string) {
        g_starts++
    }
    b.on_finished <- @(stats : BenchmarkRunStats) {
        g_stats = stats
    }
    b.on_fail <- @(now : bool) {}
    b.on_log <- @(msg : string; at : LineInfo) {}
    return b
}

[test(description = "the census reads a file's tests, arms, descriptions, timeouts, header and fence signature from its text, and classes suites, fixtures and scripts apart")]
def test_file_census(tt : T?) {  // nolint:STYLE038 - one arm per census fact
    tt |> run("a suite: two tests, two arms, one description, one timeout, a header, a " +
        "fence signature") <| @(t : T?) {
        let c <- census_text("fio/test_x.das", SUITE_TEXT)
        t |> equal(c.cls, TestFileClass.suite)
        t |> equal(c.folder, "fio")
        t |> equal(c.stem, "test_x")
        t |> equal(length(c.tests), 2)
        t |> equal(c.tests[0].funcName, "test_first")
        t |> equal(c.tests[0].description, "first claim")
        t |> equal(c.tests[0].timeoutSec, 2.5)
        t |> equal(c.tests[0].line, 8)
        t |> equal(c.tests[1].funcName, "test_second")
        t |> equal(c.tests[1].description, "")
        t |> equal(c.tests[0].standalone, "")
        let alone <- census_text("x.das", "[test(description = \"d\", standalone = " +
            "\"fills a registry\")]\ndef test_a(t : T?) \{\}\n")
        t |> equal(alone.tests[0].standalone, "fills a registry")
        t |> equal(c.arms, 2)
        t |> equal(c.header, "the header line")
        t |> equal(fence_signature(c), "no_aot,persistent_heap")
        t |> success(c.noAot)
        let moduleOption <- census_text("x.das",
            "options _flatten_expand_lerp\noptions _nolint\noptions _function_length = 0\n" +
            "[test]\ndef test_a(t : T?) \{\}\n")
        t |> equal(fence_signature(moduleOption), "_flatten_expand_lerp")
        let valued <- census_text("x.das", "options auto_inline_functions = " +
            "false\noptions stack = 65536\noptions rtti = true\n[test]\ndef test_a(t : T?) \{\}\n")
        t |> equal(fence_signature(valued), "auto_inline_functions=false,rtti,stack=65536")
        let gen1 <- census_text("x.das",
                                "options gen2 = false\n[test]\ndef test_a(t : T?)\n    pass\n")
        t |> equal(fence_signature(gen1), "gen2=false")
        t |> equal(length(c.unparsedAnnotationLines), 0)
    }

    tt |> run("an expect directive or a failed_ name makes a fixture; no test and no " +
        "expect makes a script") <| @(t : T?) {
        let byExpect <- census_text("language/x.das", "expect 30101\ndef main() \{\}\n")
        t |> equal(byExpect.cls, TestFileClass.fixture)
        let byName <- census_text("language/failed_x.das", "def main() \{\}\n")
        t |> equal(byName.cls, TestFileClass.fixture)
        let script <- census_text("language/plain.das", "options gen2\n[export]\ndef main() \{\}\n")
        t |> equal(script.cls, TestFileClass.script)
    }

    tt |> run("comments are stripped, spellings and escapes are read, options are " +
        "deduplicated, bare run calls count") <| @(t : T?) {
        let c <- census_text("x.das", "options rtti // why\noptions " +
            "rtti\n[test(description = \"says \\\"quoted\\\" words\")] // trailing " +
                "note\ndef test_a(t : T?) \{\n    run(t, \"bare arm\")\n\}\n[no_jit, " +
                    "test]\ndef test_b(t : T?) \{\n\}\n" +
                    "[test(description = \"a // marker and a url http://x/y stay text\")]\n" +
                    "def test_c(t : T?) \{\n\}\n")
        t |> equal(fence_signature(c), "rtti")
        t |> equal(length(c.tests), 3)
        t |> equal(c.tests[0].description, "says \\\"quoted\\\" words")
        t |> equal(length(c.unparsedAnnotationLines), 0)
        t |> equal(c.tests[1].funcName, "test_b")
        t |> equal(c.tests[2].description, "a // marker and a url http://x/y stay text")
        t |> equal(c.arms, 1)
        let cant <- census_text("language/cant_x.das", "def main() \{\}\n")
        t |> equal(cant.cls, TestFileClass.fixture)
        let invalid <- census_text("language/invalid_x.das", "def main() \{\}\n")
        t |> equal(invalid.cls, TestFileClass.fixture)
    }

    tt |> run("a [test( annotation that does not close on its line is recorded as " +
        "unparsed") <| @(t : T?) {
        let c <- census_text("x.das", "[test(description = \"spills\",\n    timeout = " +
            "3)]\ndef test_a(t : T?) \{\}\n")
        t |> equal(length(c.unparsedAnnotationLines), 1)
        t |> equal(c.unparsedAnnotationLines[0], 1)
        t |> equal(c.folder, ".")
    }

    tt |> run("dastest's run rule: an underscore or dot on any path component excludes " +
        "the file, and so does the gate's name") <| @(t : T?) {
        t |> success(is_run_file("fio/test_x.das"))
        t |> success(!is_run_file("fio/_fixture.das"))
        t |> success(!is_run_file("_fixtures/x.das"))
        t |> success(!is_run_file("fio/.hidden.das"))
        t |> success(!is_run_file("fio/notes.md"))
        t |> success(!is_run_file("REVIEW.das"))
    }

    tt |> run("the header is the first //! line of the leading block; a //! after the " +
        "first declaration is not a header") <| @(t : T?) {
        let late <- census_text("x.das", "options gen2\n[test]\ndef test_a(t : T?) \{\n   " +
            " //! a doc inside the body\n\}\n")
        t |> equal(late.header, "")
        let early <- census_text("x.das", "options gen2\nrequire strings\n//! the " +
            "claim\nexpect 30101\ndef main() \{\}\n")
        t |> equal(early.header, "the claim")
        let wrapped <- census_text("x.das", "//! a claim that\n//! wraps\n\n//! a second " +
            "block is not the header\ndef main() \{\}\n")
        t |> equal(wrapped.header, "a claim that wraps")
    }
}

[test(description = "def_decl_name reads the function name of a def header past its visibility and other modifiers, answers nothing for a line that is no def header, and the census names a private test by its function")]
def test_def_decl_name(t : T?) {
    t |> equal(def_decl_name("def test_x(t : T?) \{"), "test_x")
    t |> equal(def_decl_name("def private test_x(t : T?) \{"), "test_x")
    t |> equal(def_decl_name("def public test_x(t : T?) \{"), "test_x")
    t |> equal(def_decl_name("def public static make : Foo \{"), "make")
    t |> equal(def_decl_name("def abstract const size : int"), "size")
    t |> equal(def_decl_name("def override sealed tick \{"), "tick")
    t |> equal(def_decl_name("def   private   spaced \{"), "spaced")
    t |> equal(def_decl_name("def\tprivate\ttabbed \{"), "tabbed")
    t |> equal(def_decl_name("def private_thing \{"), "private_thing")
    t |> equal(def_decl_name("def operator +(a, b : Foo)"), "operator")
    t |> equal(def_decl_name("def private "), "", "modifiers with no name after them")
    t |> equal(def_decl_name("// def test_x \{"), "", "a comment is no def header")
    t |> equal(def_decl_name("    def test_x \{"), "", "the header starts the line")
    t |> equal(def_decl_name("define test_x"), "")
    t |> equal(def_decl_name("def"), "")
    let c <- census_text("x.das", "options gen2\n[test]\ndef private test_hidden(t : T?) \{\n\}\n")
    t |> equal(length(c.tests), 1)
    t |> equal(c.tests[0].funcName, "test_hidden")
}

[test(description = "with_folder_filter answers the root's .das_test per folder name, admits every folder where there is none, and refuses a .das_test that does not compile")]
def test_with_folder_filter(t : T?) {
    let tmp = create_temp_directory_result("folder_filter")
    if (!(tmp is value)) {
        t |> failure("could not create temp directory: {tmp as error}")
        return
    }
    let root = tmp as value
    let gated = path_join(root, "gated")
    let broken = path_join(root, "broken")
    mkdir_rec(gated)
    mkdir_rec(broken)
    t |> success(fwrite(path_join(gated, ".das_test"), "options gen2\n[export, pinvoke]\n" +
        "def can_visit_folder(folder_name : string; var result : bool?) \{\n" +
            "    *result = folder_name != \"skipped\"\n\}\n"), "the gating .das_test is written")
    t |> success(fwrite(path_join(broken, ".das_test"), "this is not a daslang program\n"),
        "the broken .das_test is written")
    t |> run("a .das_test at the root decides per folder name") @(t : T?) {
        let answered = with_folder_filter(gated) $(can_visit) {
            t |> success(can_visit |> invoke("kept"), "a folder the filter admits")
            t |> success(!(can_visit |> invoke("skipped")), "a folder the filter declines")
            return true
        }
        t |> success(answered, "the block's answer comes back")
    }
    t |> run("no .das_test admits every folder") @(t : T?) {
        let answered = with_folder_filter(root) $(can_visit) {
            return can_visit |> invoke("skipped")
        }
        t |> success(answered, "every folder is visitable")
    }
    t |> run("the block's own false comes back through a gated root") @(t : T?) {
        let answered = with_folder_filter(gated) $(_can_visit) {
            return false
        }
        t |> success(!answered, "a scan the block reports as failed fails the walk")
    }
    t |> run("a .das_test that does not compile answers false and runs no block") @(t : T?) {
        var ran = false
        let answered = with_folder_filter(broken) $(_can_visit) {
            ran = true
            return true
        }
        t |> success(!answered && !ran, "the walk is refused, not run unfiltered")
    }
    t |> success(remove(path_join(gated, ".das_test")) && remove(path_join(broken, ".das_test")),
        "the two .das_test files are removed")
    t |> success(rmdir(gated) && rmdir(broken) && rmdir(root), "the temp tree is removed")
}

[test(description = "a benchmark reports the batch that met the time budget, for both a fast op and a slow one")]
def test_reported_batch_meets_the_budget(t : T?) {
    t |> run("a fast op grows to a batch spanning the budget less timer slack") @@(t : T?) {
        var b = make_bench("budget")
        g_starts = 0
        b |> run("fast") {
            g_sink++
        }
        t |> equal(g_starts, 1, "the name is announced once")
        t |> success(g_stats.n > 1, "grew past the calibration call: n = {g_stats.n}")
        t |> success(g_stats.n < 1000 || g_stats.n % 10 == 0, "n = {g_stats.n} is a whole number of unrolled groups")
        t |> success(g_stats.time_ns >= BUDGET_NS_LESS_TIMER_SLACK, "reported batch spans {g_stats.time_ns} ns, needs >= {BUDGET_NS_LESS_TIMER_SLACK}")
        unsafe {
            delete b
        }
    }
    t |> run("a slow op is reported from the batch that met the budget") @@(t : T?) {
        var b = make_bench("budget")
        b |> run("slow") {
            var acc = 0
            for (i in range(20_000_000)) {
                acc += i & 7
            }
            g_sink += acc
        }
        t |> success(g_stats.time_ns >= BUDGET_NS_LESS_TIMER_SLACK, "reported batch spans {g_stats.time_ns} ns over n = {g_stats.n}, needs >= {BUDGET_NS_LESS_TIMER_SLACK}")
        unsafe {
            delete b
        }
    }
    feint("{g_sink}")
}

[test(description = "isolated mode runs a suite in workers, keeps pre-`--` flags, folds crash and panic diagnostics into the failing test's log, and honors --failures-only and --compile-only", timeout = 1200)]
def test_isolated_mode(tt : T?) {  // nolint:STYLE038 - one isolated sweep checked arm by arm
    tt |> run("isolated mode spawns 4 workers, fixture suite all passes, --worker-index round-trips") <| @(t : T?) {
        let exe = get_command_line_arguments()[0]
        let cmd = "{exe} {dastest_root()}/dastest.das -- --test {fixture_dir()} --isolated-mode --isolated-mode-threads 4"
        var output : string
        var exit_code : int
        run_dastest(cmd, output, exit_code)
        t |> equal(exit_code, 0)
        t |> success(output |> contains("SUCCESS"),
                     "expected SUCCESS in dastest output, got:\n{output}")
        t |> success(!(output |> contains("subprocess stderr")),
            "a passing isolated run must not emit the crashed-stderr header")
    }

    tt |> run("isolated mode preserves pre-`--` daslang flags (-dasroot) in singleTest cmd") <| @(t : T?) {
        // Pass `-dasroot {existing-dasroot}` — a no-op pre-`--` flag — to the
        // outer dastest. Pre-fix, dastest's singleTest reconstruction used
        // `raw_args[0] raw_args[1]` which dropped everything between exe and
        // dastest.das. The fixture test under fixture_dir_pre_dashdash()
        // asserts -dasroot survives into the spawned subprocess's argv.
        let exe = get_command_line_arguments()[0]
        let cmd = "{exe} -dasroot {get_das_root()} {dastest_root()}/dastest.das -- --test {fixture_dir_pre_dashdash()} --isolated-mode --isolated-mode-threads 1"
        var output : string
        var exit_code : int
        run_dastest(cmd, output, exit_code)
        t |> equal(exit_code, 0)
        t |> success(output |> contains("SUCCESS"),
                     "expected SUCCESS in dastest output, got:\n{output}")
    }

    tt |> run("isolated mode folds a crashed worker's stderr (crash-handler stack) into the failing test's log") <| @(t : T?) {
        // The fixture hard-crashes, so the spawned dastest reports a failure
        // (non-zero exit) — the point is that the crash diagnostic is
        // surfaced under the failing test rather than dropped with the
        // worker's stderr.
        let exe = get_command_line_arguments()[0]
        let cmd = "{exe} {dastest_root()}/dastest.das -- --test {fixture_dir_crash()} --isolated-mode --isolated-mode-threads 1"
        var output : string
        var exit_code : int
        run_dastest(cmd, output, exit_code)
        t |> success(output |> contains("subprocess stderr"),
            "expected the captured-stderr header in output, got:\n{output}")
        t |> success(output |> contains("CRASH"),
            "expected the crash-handler 'CRASH' line folded into the log, got:\n{output}")
    }

    tt |> run("--stack-on-exception folds an at-throw call stack into a panicking worker's log") <| @(t : T?) {
        // WITH the flag: the worker sets the test context's
        // alwaysStackWalkOnException, so the panic walks the stack at throw
        // (frames intact) to the worker's stderr, which the isolated runner
        // folds into the failing test's log. The recursive fixture means the
        // deep_panic call chain shows up in the walk.
        let exe = get_command_line_arguments()[0]
        let cmd = "{exe} {dastest_root()}/dastest.das -- --test {fixture_dir_panic()} --isolated-mode --isolated-mode-threads 1 --stack-on-exception"
        var output : string
        var exit_code : int
        run_dastest(cmd, output, exit_code)
        // Positive proof the fixture actually ran and panicked (so an absent
        // CALL STACK below is meaningful, not a subprocess that never ran).
        t |> success(exit_code != 0,
                     "expected non-zero exit from the panicking fixture, got {exit_code}\n{output}")
        t |> success(output |> contains("intentional panic"),
            "expected the fixture's panic message in output, got:\n{output}")
        t |> success(output |> contains("CALL STACK"),
            "expected the at-throw CALL STACK in output, got:\n{output}")
        t |> success(output |> contains("deep_panic"),
            "expected the panicking call chain (deep_panic) in the walk, got:\n{output}")

        // WITHOUT the flag: the fixture still panics (non-zero exit +
        // message), but no stack walk is emitted.
        let cmd2 = "{exe} {dastest_root()}/dastest.das -- --test {fixture_dir_panic()} --isolated-mode --isolated-mode-threads 1"
        var output2 : string
        var exit_code2 : int
        run_dastest(cmd2, output2, exit_code2)
        t |> success(exit_code2 != 0, "expected non-zero exit from the panicking fixture, got {exit_code2}\n{output2}")
        t |> success(output2 |> contains("intentional panic"),
            "expected the fixture's panic message in output, got:\n{output2}")
        t |> success(!(output2 |> contains("CALL STACK")),
            "without --stack-on-exception there must be no stack walk, got:\n{output2}")
    }

    tt |> run("isolated mode forwards --compile-only to its workers") <| @(t : T?) {
        let exe = get_command_line_arguments()[0]
        let flags = "--isolated-mode --isolated-mode-threads 1 --compile-only"
        let cmd = "{exe} {dastest_root()}/dastest.das -- --test {fixture_dir_crash()} {flags}"
        var output : string
        var exit_code : int
        run_dastest(cmd, output, exit_code)
        t |> equal(exit_code, 0, "the crashing fixture is compiled, never run, got:\n{output}")
    }

    tt |> run("--debugger with no agent installed runs a recovered exception") <| @(t : T?) {
        let exe = get_command_line_arguments()[0]
        let file = "{dastest_root()}/tests/_fixture_caught_exception.das"
        var output : string
        var exit_code : int
        run_dastest("{exe} {dastest_root()}/dastest.das -- --test {file} --debugger", output,
                    exit_code)
        t |> equal(exit_code, 0, "the recovered exception is not a trap, got:\n{output}")
        t |> success(output |> contains("1 passed"), "the test ran, got:\n{output}")
    }

    tt |> run("--run worker path honors --failures-only (PASS lines suppressed at the source)") <| @(t : T?) {
        // The worker (--run) path used to return before log::failuresOnly was
        // set, AND the parent never forwarded the flag — so every per-test
        // RUN/PASS line of every passing file streamed through the captured
        // pipe. The JSON report must keep streaming regardless (it is the
        // parent's IPC, emitted raw).
        let exe = get_command_line_arguments()[0]
        let file = "{fixture_dir()}/test_one.das"
        var output : string
        var exit_code : int
        run_dastest("{exe} {dastest_root()}/dastest.das -- --run {file} --failures-only", output,
                    exit_code)
        t |> equal(exit_code, 0)
        t |> success(output |> contains("##dastest##"),
            "JSON report must stream regardless of --failures-only, got:\n{output}")
        t |> success(!(output |> contains("--- PASS")),
            "worker must suppress per-test PASS lines under --failures-only, got:\n{output}")

        // Control: the same invocation WITHOUT the flag does print them
        // (proves the assertion above is meaningful, not a fixture that never
        // logs).
        run_dastest("{exe} {dastest_root()}/dastest.das -- --run {file}", output, exit_code)
        t |> equal(exit_code, 0)
        t |> success(output |> contains("--- PASS"),
            "control run without --failures-only should print PASS lines, got:\n{output}")
    }
}

[test(description = "with_env_variables sets its pairs for the block only, giving a present variable its value back, removing an absent one again, and leaving a name listed twice as it began")]
def test_with_env_variables(t : T?) {
    t |> run("the pairs are set while the block runs") @(t : T?) {
        unset_env_variable("DAS_T_WITH_ENV_IN")
        var inside = ""
        with_env_variables([(name = "DAS_T_WITH_ENV_IN", value = "in the block")]) {
            inside = get_env_variable("DAS_T_WITH_ENV_IN")
        }
        t |> equal(inside, "in the block")
    }
    t |> run("a variable present before gets its value back") @(t : T?) {
        set_env_variable("DAS_T_WITH_ENV_PRESENT", "before")
        with_env_variables([(name = "DAS_T_WITH_ENV_PRESENT", value = "during")]) {
            t |> equal(get_env_variable("DAS_T_WITH_ENV_PRESENT"), "during")
        }
        t |> equal(get_env_variable("DAS_T_WITH_ENV_PRESENT"), "before")
        unset_env_variable("DAS_T_WITH_ENV_PRESENT")
    }
    t |> run("a variable absent before is absent again") @(t : T?) {
        unset_env_variable("DAS_T_WITH_ENV_ABSENT")
        with_env_variables([(name = "DAS_T_WITH_ENV_ABSENT", value = "during")]) {
            t |> success(has_env_variable("DAS_T_WITH_ENV_ABSENT"), "set inside the block")
        }
        t |> success(!has_env_variable("DAS_T_WITH_ENV_ABSENT"), "removed, not left empty")
    }
    t |> run("a name listed twice ends as it began") @(t : T?) {
        set_env_variable("DAS_T_WITH_ENV_TWICE", "original")
        with_env_variables([(name = "DAS_T_WITH_ENV_TWICE", value = "first"),
                            (name = "DAS_T_WITH_ENV_TWICE", value = "second")]) {
            t |> equal(get_env_variable("DAS_T_WITH_ENV_TWICE"), "second")
        }
        t |> equal(get_env_variable("DAS_T_WITH_ENV_TWICE"), "original")
        unset_env_variable("DAS_T_WITH_ENV_TWICE")
    }
}

[test(description = "a folder scan lists each folder's entries sorted by name, so a sweep visits its files in one order on every filesystem")]
def test_scan_dir_is_sorted(t : T?) {
    var terr : string
    let root = create_temp_directory("scan_order", terr)
    if (empty(root)) {
        t |> failure("create_temp_directory: {terr}")
        return
    }
    mkdir(path_join(root, "0"))
    mkdir(path_join(root, "m"))
    for (name in ["b.das", "Z.das", "m/d.das", "a.das", "0/y.das", "m/c.das"]) {
        t |> success(fwrite(path_join(root, name), "options gen2\n"), "wrote {name}")
    }
    var cache : table<string; void?>
    var found : array<string>
    t |> success(fs::scan_dir(root, cache, found), "the folder scans")
    t |> equal(join([for (f in found); base_name(f)], " "), "y.das Z.das a.das b.das c.das d.das")
    rmdir_rec(root)
}

[test(description = "--force-tune forces the run's tune manifest on the tests it compiles, and refuses a run whose DAS_TUNE_MANIFEST names no file with exit code 2", timeout = 1200)]
def test_force_tune(t : T?) {
    let exe = get_command_line_arguments()[0]
    let root = get_das_root()
    let manifest = path_join(test_temp_dir(), "force_tune_{get_time_usec(0l)}.tune.json")
    t |> success(fwrite(manifest, "\{}"), "a manifest is written")
    var argv <- [exe, "-dasroot", root,
        "-module-cache", path_join(test_temp_dir(), "force_tune.dascache"),
        "{root}/dastest/dastest.das", "--", "--failures-only",
        "--test", "{root}/dastest/tests/_fixture_force_tune.das"]
    var output : string
    let plain <- ["DAS_TUNE_MANIFEST={manifest}", "DAS_TUNE_FORCE="]
    let unforced = run_and_capture(argv, "", plain, output, 300.0)
    t |> success(unforced != 0,
        "control: without the flag the forced file is not the manifest: {output}")
    argv |> push("--force-tune")
    let forced = run_and_capture(argv, "", plain, output, 300.0)
    t |> equal(forced, 0, "with the flag the forced file is the manifest: {output}")
    let absent <- ["DAS_TUNE_MANIFEST={manifest}.absent", "DAS_TUNE_FORCE="]
    let refused = run_and_capture(argv, "", absent, output, 300.0)
    t |> equal(refused, 2, "a manifest that is not there refuses the run: {output}")
    t |> success(find(output, "--force-tune: DAS_TUNE_MANIFEST names no file") >= 0,
        "... and the line says why: {output}")
    let folder <- ["DAS_TUNE_MANIFEST={test_temp_dir()}", "DAS_TUNE_FORCE="]
    let not_a_file = run_and_capture(argv, "", folder, output, 300.0)
    t |> equal(not_a_file, 2, "a manifest that is a folder refuses the run: {output}")
    remove(manifest)
}

[test(description = "a file whose `expect` no error of its compile meets fails, the line naming the error code still owed", timeout = 1200)]
def test_unmet_expect(t : T?) {
    let file = path_join(test_temp_dir(), "unmet_expect.das")
    fwrite(file, "options gen2\nexpect 30101\nrequire dastest/testing_boost public\n"
        + "[test]\ndef test_compiles(t : T?) \{\n    t |> success(true)\n\}\n")
    let argv <- [get_command_line_arguments()[0], "-dasroot", get_das_root(),
        "-module-cache", path_join(test_temp_dir(), "unmet_expect_host.bin"),
        "{dastest_root()}/dastest.das", "--", "--test", file]
    var output : string
    let code = run_and_capture(argv, output, 300.0)
    t |> success(code != 0, "an expect still owed an error fails the file: {output}")
    t |> success(find(output, "expect 30101:1") >= 0,
        "the line names the code and the count owed: {output}")
    remove(file)
}

//! runs `fixture` under --test without `flag`, which must fail and
//! say `control_says`, then with it under --test, --together (spelled
//! `together_flag`) and an isolated worker; returns the unflagged
//! --test command line
def flag_reaches_each_compile(t : T?; fixture : string; flag, together_flag : array<string>;
                              control_says : string) : array<string> {
    let head <- [get_command_line_arguments()[0], "-dasroot", get_das_root(), "-no-module-cache",
        "{dastest_root()}/dastest.das", "--", "--failures-only"]
    var output : string
    var plain := head
    plain |> push_from(["--test", fixture])
    let plain_rc = run_and_capture(plain, output, 300.0)
    t |> success(plain_rc != 0 && find(output, control_says) >= 0,
        "control: without the flag the fixture fails its compile or its test: {output}")
    var flagged := plain
    flagged |> push_from(flag)
    let flagged_rc = run_and_capture(flagged, output, 300.0)
    t |> equal(flagged_rc, 0, "the flag reaches a --test compile: {output}")
    let scratch = test_temp_dir()
    let scratch_env <- ["TMP={scratch}", "TEMP={scratch}", "TMPDIR={scratch}"]
    var together := head
    together |> push_from(["--together", fixture], together_flag)
    let together_rc = run_and_capture(together, "", scratch_env, output, 300.0)
    t |> equal(together_rc, 0, "the flag reaches a --together compile: {output}")
    var isolated := flagged
    isolated |> push_from(["--isolated-mode", "--isolated-mode-threads", "1"])
    let isolated_rc = run_and_capture(isolated, "", scratch_env, output, 300.0)
    t |> equal(isolated_rc, 0, "the flag reaches an isolated worker: {output}")
    return <- plain
}

[test(description = "--compile-threads sets the compile_threads policy of every test file's compile under --test, --together and an isolated worker; without it a file compiles on one thread", timeout = 1200)]
def test_compile_threads(t : T?) {
    flag_reaches_each_compile(t, "{dastest_root()}/tests/_fixture_compile_threads.das",
        ["--compile-threads", "3"], ["--compile-threads", "3"], "compile_threads is 1, not 3")
}

[test(description = "--policy sets a compile policy for every test file under --test, --together and isolated workers, after the policies a --test-project file names, a project item that is no policy fails the run naming it, and a --policy name that is no policy stops dastest with exit code 2 naming it", timeout = 1200)]
def test_policy(t : T?) {
    let plain <- flag_reaches_each_compile(t, "{dastest_root()}/tests/_fixture_policy.das",
        ["--policy", "force_inscope_pod"], ["--policy", "force_inscope_pod=true"],
        "force_inscope_pod is on for this compile")
    var output : string
    var by_project := plain
    by_project |> push_from(["--test-project",
        "{dastest_root()}/tests/_fixtures/policy_project.das_project"])
    let by_project_rc = run_and_capture(by_project, output, 300.0)
    t |> equal(by_project_rc, 0, "a project's project_policies reach the compile: {output}")
    var overridden := by_project
    overridden |> push_from(["--policy", "force_inscope_pod=false"])
    let overridden_rc = run_and_capture(overridden, output, 300.0)
    t |> success(overridden_rc != 0, "--policy is set after the project's policies: {output}")
    var bad_project := plain
    bad_project |> push_from(["--test-project",
        "{dastest_root()}/tests/_fixtures/policy_project_bad.das_project"])
    let bad_project_rc = run_and_capture(bad_project, output, 300.0)
    t |> success(bad_project_rc != 0, "a project item that is no policy fails the run: {output}")
    t |> success(find(output, "project_policies: unknown policy 'no_such_policy'") >= 0,
        "... and the line names it: {output}")
    var refused := plain
    refused |> push_from(["--policy", "no_such_policy"])
    let refused_rc = run_and_capture(refused, output, 300.0)
    t |> equal(refused_rc, 2, "a name that is no policy refuses the run: {output}")
    t |> success(find(output, "--policy: unknown policy 'no_such_policy'") >= 0,
        "... and the line names it: {output}")
}

[test(description = "a host started under -jit -jit-driver hands that driver to every test file's compile under --test and --together and to an isolated worker, a driver path with a space included; a host started without -jit compiles the file under no driver, and one started under -jit alone under the build's driver", timeout = 1200)]
def test_jit_driver_reaches_each_compile(t : T?) {
    let fixture = "{dastest_root()}/tests/_fixture_jit_driver.das"
    let twin = "{dastest_root()}/tests/_fixture_jit_driver_twin.das"
    let host <- [get_command_line_arguments()[0], "-dasroot", get_das_root(), "-no-module-cache"]
    let tail <- ["{dastest_root()}/dastest.das", "--", "--failures-only"]
    var output : string
    var control := host
    control |> push_from(tail, ["--test", fixture])
    let control_rc = run_and_capture(control, output, 300.0)
    t |> success(control_rc != 0 && find(output, "the driver of this compile") >= 0,
        "control: without the driver the fixture fails its test: {output}")
    var driven := host
    driven |> push_from(["-jit", "-jit-driver", twin], tail)
    var tested := driven
    tested |> push_from(["--test", fixture])
    let tested_rc = run_and_capture(tested, output, 300.0)
    t |> equal(tested_rc, 0, "the driver reaches a --test compile: {output}")
    let scratch = test_temp_dir()
    let scratch_env <- ["TMP={scratch}", "TEMP={scratch}", "TMPDIR={scratch}"]
    var together := driven
    together |> push_from(["--together", fixture])
    let together_rc = run_and_capture(together, "", scratch_env, output, 300.0)
    t |> equal(together_rc, 0, "the driver reaches a --together compile: {output}")
    let spaced_dir = path_join(scratch, "jit driver")
    mkdir_rec(spaced_dir)
    let spaced_twin = path_join(spaced_dir, "_fixture_jit_driver_twin.das")
    t |> success(fwrite(spaced_twin, "options gen2\n\nmodule _fixture_jit_driver_twin\n"),
        "wrote the driver")
    var isolated := host
    isolated |> push_from(["-jit", "-jit-driver", spaced_twin], tail)
    isolated |> push_from(["--test", fixture, "--isolated-mode", "--isolated-mode-threads", "1"])
    let isolated_rc = run_and_capture(isolated, "", scratch_env, output, 300.0)
    t |> equal(isolated_rc, 0,
        "the driver, its path holding a space, reaches an isolated worker: {output}")
    var picked := host
    picked |> push_from(["-jit"], tail)
    picked |> push_from(["--test", "{dastest_root()}/tests/_fixture_jit_driver_picked.das"])
    let picked_rc = run_and_capture(picked, output, 300.0)
    t |> success(picked_rc == 0 || find(output, "this build has no JIT") >= 0,
        "-jit alone compiles under the build's driver, or says the build has none: {output}")
}

[test(description = "a host started under -jit-self and -jit-macro-modules hands both policies to every test file's compile under --test and --together and to an isolated worker; without them a driver that asks for both fails the run", timeout = 1200)]
def test_jit_opt_ins_reach_each_compile(t : T?) {
    let fixture = "{dastest_root()}/tests/_fixture_passing.das"
    let driver = "{dastest_root()}/tests/_fixture_jit_opt_ins_driver.das"
    let host <- [get_command_line_arguments()[0], "-dasroot", get_das_root(), "-no-module-cache",
        "-jit", "-jit-driver", driver]
    let tail <- ["{dastest_root()}/dastest.das", "--", "--failures-only"]
    let scratch = test_temp_dir()
    let scratch_env <- ["TMP={scratch}", "TEMP={scratch}", "TMPDIR={scratch}"]
    var output : string
    var control := host
    control |> push_from(tail, ["--test", fixture])
    let control_rc = run_and_capture(control, "", scratch_env, output, 300.0)
    t |> success(control_rc != 0 && find(output, "failed to simulate") >= 0,
        "control: without the opt-ins the driver fails the run: {output}")
    var driven := host
    driven |> push_from(["-jit-self", "-jit-macro-modules"], tail)
    let modes <- [["--test", fixture], ["--together", fixture],
        ["--test", fixture, "--isolated-mode", "--isolated-mode-threads", "1"]]
    for (mode in modes) {
        var inscope run := driven
        run |> push_from(mode)
        let rc = run_and_capture(run, "", scratch_env, output, 300.0)
        t |> equal(rc, 0, "both opt-ins reach the compile of {join(mode, " ")}: {output}")
    }
}

[test(timeout = 1200, description = "compile_issues reports a file that compiles as ok, and one that does not as not ok with the compiler's error in the text")]
def test_compile_issues(t : T?) {
    let good = compile_issues("{dastest_root()}/tests/_fixture_passing.das")
    t |> success(good.ok, "a passing fixture compiles: {good.issues}")
    let bad = compile_issues("{dastest_root()}/tests/_fixture_bad_annotation_kind.das")
    t |> success(!bad.ok, "a description that is not a string does not compile")
    t |> success(find(bad.issues, "error[") >= 0, "the text carries the error: {bad.issues}")
}
