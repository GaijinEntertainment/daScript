options gen2

require dastest/testing_boost public
require daslib/fio
require daslib/json_boost
require daslib/strings_boost
require math

def private das_exe() : string {
    let args <- get_command_line_arguments()
    return empty(args) ? "bin/daslang" : get_full_file_name(args[0])
}

let BIN = das_exe()
let VICTIM = "utils/internal/scale-fuzz/selftest/victim.das"
let QUADRATIC = "utils/internal/scale-fuzz/selftest/_quadratic_init.das"
let FAILING_INIT = "utils/internal/scale-fuzz/selftest/_failing_init.das"
let HANGING_INIT = "utils/internal/scale-fuzz/selftest/_hanging_init.das"

def private compile_scaled(factor : int; var log : string&; kinds : string = "";
                           dump : bool = false; victim : string = VICTIM) : JsonValue? {
    let result = "utils/internal/scale-fuzz/__selftest.json"
    remove(result)
    let env <- ["DAS_SCALE_FUZZ={factor}", "DAS_SCALE_FUZZ_FILE={victim}", "DAS_LOG_LEVEL=info",
        "DAS_SCALE_FUZZ_KINDS={kinds}", "DAS_SCALE_FUZZ_DUMP={dump ? "1" : ""}"]
    run_and_capture([BIN, "utils/internal/scale-fuzz/main.das", "--", "--compile", victim,
        "--result", result], "", env, log, 120.0)
    var err = ""
    var js = read_json(fread(result), err)
    remove(result)
    return js
}

[test(description = "the scale macro repeats the statements of every function of the named file, and the repeated program still compiles", timeout = 600)]
def test_scaled_victim_compiles(t : T?) {
    var log = ""
    var plain = compile_scaled(1, log)
    t |> equal(plain?.status ?? "", "ok", "unscaled compile: {log}")
    t |> success(find(log, "SCALE-FUZZ:") < 0, "factor 1 copies nothing: {log}")
    var scaled = compile_scaled(5, log)
    t |> equal(scaled?.status ?? "", "ok", "scaled compile: {log}")
    t |> success(find(log, "SCALE-FUZZ: x5") >= 0, "the macro reports its copies: {log}")
}

[test(description = "statements and expressions together grow only the original statement's expression, so a lane copy keeps the plain one and the code stays linear", timeout = 600)]
def test_lanes_copy_ungrown_expressions(t : T?) {
    var log = ""
    var scaled = compile_scaled(3, log, "stmts,exprs", true)
    t |> equal(scaled?.status ?? "", "ok", "scaled compile: {log}")
    t |> success(find(log, "let a_scale1:int const = (c + 1);") >= 0, "a lane is not grown: {log}")
    t |> success(find(log, "let a:int const = (((c + 1) + (c + 1)) + (c + 1));") >= 0,
        "the original is grown: {log}")
}

[test(description = "on Linux the child reports the peak memory its compile took above the memory it started with", timeout = 600)]
def test_child_reports_compile_memory(t : T?) {
    return if (get_platform_name() != "linux")
    var log = ""
    var scaled = compile_scaled(1000, log)
    let scaled_mb = scaled?.mem_mb ?? 0.0lf
    t |> success(scaled_mb > 30.0lf,
        "a compile 1000 times the victim grows the heap: {scaled_mb} MB")
}

[test(description = "every kind together - functions, structures, fields, globals, expressions, statements, depth and chains - still compiles the victim", timeout = 600)]
def test_all_kinds_compile(t : T?) {
    var log = ""
    var scaled = compile_scaled(4, log, "all")
    t |> equal(scaled?.status ?? "", "ok", "scaled compile: {log}")
    let decls = "(6 functions, 3 structures, 3 globals, 6 fields, "
    let copied = "{decls}3 chained structures, 9 chained functions)"
    t |> success(find(log, copied) >= 0,
        "every kind copies its declarations: {log}")
}

[test(description = "the chain kind links structure copies by value and forwards every function and generic through renamed wrappers, and the chained program still compiles and simulates", timeout = 600)]
def test_chain_links_declarations(t : T?) {
    var log = ""
    var scaled = compile_scaled(4, log, "chain")
    t |> equal(scaled?.status ?? "", "ok", "chained compile: {log}")
    t |> success(find(log, "3 chained structures, 9 chained functions") >= 0,
        "Point gets 3 links; f, main and the generic twice get 3 wrappers each: {log}")
}

[test(description = "the driver compiles a folder at each factor and reports no finding for a program that scales linearly", timeout = 600)]
def test_driver_reports_a_clean_folder(t : T?) {
    var out = ""
    let out_file = "utils/internal/scale-fuzz/__selftest.jsonl"
    let ec = run_and_capture([BIN, "utils/internal/scale-fuzz/main.das", "--",
        "--dir", "utils/internal/scale-fuzz/selftest", "--factors", "1,4", "--out", out_file],
        out, 600.0)
    t |> equal(ec, 0, "driver exit: {out}")
    t |> success(find(out, "1 file(s), 0 skipped (fail unscaled), 0 flagged") >= 0,
        "summary: {out}")
    remove(out_file)
}

[test(description = "the depth kind nests each typed expression inside a copy of itself, and the nested program still compiles and simulates", timeout = 600)]
def test_depth_nests_expressions(t : T?) {
    var log = ""
    var scaled = compile_scaled(4, log, "depth")
    t |> equal(scaled?.status ?? "", "ok", "nested compile: {log}")
    t |> success(find(log, "3 function(s) grown") >= 0, "f, main and the lambda nest: {log}")
}

[test(description = "the child simulates the compiled program and reports the time it took on its own", timeout = 600)]
def test_child_reports_simulate_time(t : T?) {
    var log = ""
    var scaled = compile_scaled(100, log, "", false, QUADRATIC)
    t |> equal(scaled?.status ?? "", "ok", "scaled compile: {log}")
    let sim = scaled?.sim_seconds ?? 0.0lf
    t |> success(sim > 0.05lf, "the init script runs in simulate: {sim} s")
}

[test(description = "a program whose simulate time grows quadratically with the factor is flagged SUPERLINEAR-SIM", timeout = 600)]
def test_driver_flags_superlinear_simulate(t : T?) {
    var out = ""
    let out_file = "utils/internal/scale-fuzz/__selftest_sim.jsonl"
    let ec = run_and_capture([BIN, "utils/internal/scale-fuzz/main.das", "--", "--file", QUADRATIC,
        "--factors", "1,100,200", "--out", out_file], out, 600.0)
    t |> equal(ec, 1, "the driver exits 1 on a finding: {out}")
    var err = ""
    var js = read_json(fread(out_file), err)
    remove(out_file)
    var samples = js?.samples
    t |> success((samples?[2]?.status ?? "") == "ok", "every factor compiles: {out}")
    let compile_ratio = ((samples?[2]?.seconds ?? 0.0lf)
        / max(samples?[1]?.seconds ?? 1.0lf, 0.001lf))
    let sim_ratio = ((samples?[2]?.sim_seconds ?? 0.0lf)
        / max(samples?[1]?.sim_seconds ?? 1.0lf, 0.001lf))
    t |> success(sim_ratio > 3.0lf, "simulate grows faster than the factor: x{sim_ratio}")
    t |> success(compile_ratio < 3.0lf, "the compile itself stays linear: x{compile_ratio}")
}

[test(description = "a program whose init script fails keeps its compile results on every factor, and only its simulate is marked failed", timeout = 600)]
def test_failing_simulate_keeps_compile_results(t : T?) {
    var out = ""
    let out_file = "utils/internal/scale-fuzz/__selftest_simfail.jsonl"
    run_and_capture([BIN, "utils/internal/scale-fuzz/main.das", "--", "--file", FAILING_INIT,
        "--factors", "1,2,4", "--out", out_file], out, 600.0)
    var err = ""
    var js = read_json(fread(out_file), err)
    remove(out_file)
    var samples = js?.samples
    for (i in range(3)) {
        t |> equal(samples?[i]?.status ?? "", "ok", "factor {i} compiles: {out}")
        t |> equal(samples?[i]?.sim_status ?? "", "fail", "factor {i} fails to simulate: {out}")
    }
}

[test(description = "a program whose init script never ends keeps its compile results, and only its simulate is marked timed out", timeout = 600)]
def test_hanging_simulate_keeps_compile_results(t : T?) {
    var out = ""
    let out_file = "utils/internal/scale-fuzz/__selftest_simhang.jsonl"
    run_and_capture([BIN, "utils/internal/scale-fuzz/main.das", "--", "--file", HANGING_INIT,
        "--factors", "1", "--timeout", "10", "--out", out_file], out, 600.0)
    var err = ""
    var js = read_json(fread(out_file), err)
    remove(out_file)
    var samples = js?.samples
    t |> equal(samples?[0]?.status ?? "", "ok", "the compile finishes: {out}")
    t |> success((samples?[0]?.seconds ?? 0.0lf) > 0.0lf, "the compile time is kept: {out}")
    t |> equal(samples?[0]?.sim_status ?? "", "timeout", "the simulate times out: {out}")
}
