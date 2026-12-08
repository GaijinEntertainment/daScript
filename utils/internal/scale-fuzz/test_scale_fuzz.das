options gen2

require dastest/testing_boost public
require daslib/fio
require daslib/json_boost
require daslib/strings_boost

def private das_exe() : string {
    let args <- get_command_line_arguments()
    return empty(args) ? "bin/daslang" : get_full_file_name(args[0])
}

let BIN = das_exe()
let VICTIM = "utils/internal/scale-fuzz/selftest/victim.das"

def private compile_scaled(factor : int; var log : string&; kinds : string = "";
                           dump : bool = false) : JsonValue? {
    let result = "utils/internal/scale-fuzz/__selftest.json"
    remove(result)
    let env <- ["DAS_SCALE_FUZZ={factor}", "DAS_SCALE_FUZZ_FILE={VICTIM}", "DAS_LOG_LEVEL=info",
        "DAS_SCALE_FUZZ_KINDS={kinds}", "DAS_SCALE_FUZZ_DUMP={dump ? "1" : ""}"]
    run_and_capture([BIN, "utils/internal/scale-fuzz/main.das", "--", "--compile", VICTIM,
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

[test(description = "every kind together - functions, structures, fields, globals, expressions and statements - still compiles the victim", timeout = 600)]
def test_all_kinds_compile(t : T?) {
    var log = ""
    var scaled = compile_scaled(4, log, "all")
    t |> equal(scaled?.status ?? "", "ok", "scaled compile: {log}")
    t |> success(find(log, "(6 functions, 3 structures, 3 globals, 6 fields)") >= 0,
        "every kind copies its declarations: {log}")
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
