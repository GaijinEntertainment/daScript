options gen2
options indenting = 4

require daslib/clargs
require daslib/fio
require daslib/rtti
require daslib/ast
require daslib/strings_boost
require daslib/json_boost
require math

let FUZZ_DIR = "utils/internal/scale-fuzz"
let MACRO_PATH = "utils/internal/scale-fuzz/scale_fuzz_macro.das"

[CommandLineArgs]
struct Config {
    @clarg_short = "b"
    @clarg_doc = "Path to the daslang binary under test (default: bin/daslang)"
    bin : string

    @clarg_doc = "Folder whose .das files are scaled, recursively (default: tests)"
    dir : string

    @clarg_doc = "Scale this one file instead of a folder"
    file : string

    @clarg_doc = "Comma-separated repeat factors, smallest first (default: 1,10,100)"
    factors : string

    @clarg_doc = "Per-compile timeout in seconds (default 120)"
    timeout : float

    @clarg_doc = "Per-compile virtual memory cap in MB (default 8192)"
    memcap : int

    @clarg_doc = "Parallel workers (default 1)"
    threads : int

    @clarg_doc = "Flag a file whose compile time grows faster than factor^slope between the two largest factors (default 1.15)"
    slope : float

    @clarg_name = "min-time"
    @clarg_doc = "Ignore a file whose largest compile takes less than this many seconds (default 0.2)"
    min_time : float

    @clarg_name = "mem-slope"
    @clarg_doc = "Flag a file whose compile memory above the first factor grows faster than this slope (default 1.15)"
    mem_slope : float

    @clarg_name = "min-mem"
    @clarg_doc = "Ignore memory growth under this many MB above the first factor (default 32)"
    min_mem : float

    @clarg_doc = "Write one JSON line per file here (default: <scale-fuzz>/__results.jsonl)"
    out : string

    @clarg_doc = "Worker mode: the shard index this process runs (set by --threads)"
    worker : int

    @clarg_doc = "Worker mode: the number of shards"
    workers : int

    @clarg_name = "no-inline"
    @clarg_doc = "Compile with the [inline] and auto inliners off, to tell inliner growth from the rest"
    no_inline : bool

    @clarg_doc = "What to repeat, comma-separated: stmts, funcs, structs, fields, globals, exprs, or all (default stmts)"
    kinds : string

    @clarg_name = "log-optimization"
    @clarg_doc = "Child mode: print the optimizer log (inline splices, forwards, rounds) of the compile"
    log_optimization : bool

    @clarg_doc = "Child mode: compile this file once with the scale macro and write the result to --result"
    compile : string

    @clarg_doc = "Child mode: where the result line goes"
    result : string

    @clarg_short = "?"
    @clarg_name = "show-help"
    @clarg_doc = "Show this help and exit"
    help : bool
}

struct Sample {
    factor : int
    status : string
    seconds : float
    mem_mb : float
    error : string
}

struct FileReport {
    file : string
    samples : array<Sample>
}

def proc_status_kb(key : string) : int64 {
    for (ln in split(fread("/proc/self/status"), "\n")) {
        if (starts_with(ln, key)) {
            return to_int64(strip(slice(ln, length(key), length(ln) - 3)), false)
        }
    }
    return 0l
}

def reset_peak_memory : int64 {
    fwrite("/proc/self/clear_refs", "5")
    return proc_status_kb("VmRSS:")
}

def compile_child(path, result : string; no_inline, log_optimization : bool) : int {
    var status = "fail"
    var error = ""
    var seconds = 0.0
    var mem_mb = 0.0
    using() $(var cop : CodeOfPolicies) {
        using() $(var mg : ModuleGroup) {
            var inscope access <- make_file_access("")
            cop.threadlock_context = true
            cop.disable_inline = no_inline
            cop.disable_auto_inline = no_inline
            cop.log_optimization = log_optimization
            access |> add_extra_module("scale_fuzz_macro", "{get_das_root()}/{MACRO_PATH}")
            let rss0 = reset_peak_memory()
            let t0 = ref_time_ticks()
            compile_file(path, access, unsafe(addr(mg)), cop) $(ok; _program; issues) {
                seconds = float(get_time_usec(t0)) / 1000000.0
                let peak = proc_status_kb("VmHWM:")
                mem_mb = peak > rss0 ? float(peak - rss0) / 1024.0 : 0.0
                if (log_optimization) {
                    to_log(LOG_WARNING, "{issues}\n")
                }
                if (ok) {
                    status = "ok"
                } else {
                    to_log(LOG_INFO, "{issues}\n")
                    for (ln in split(string(issues), "\n")) {
                        if (find(ln, "error") >= 0) {
                            error = ln
                            break
                        }
                    }
                    if (empty(error)) {
                        error = slice(string(issues), 0, min(200, length(issues)))
                    }
                }
            }
        }
    }
    fopen(result, "wb") $(f) {
        if (f != null) {
            let res = JV((status = status, seconds = seconds, mem_mb = mem_mb, error = error))
            fwrite(f, write_json_compact(res))
        }
    }
    return status == "ok" ? 0 : 1
}

def parse_factors(text : string) : array<int> {
    var res : array<int>
    for (part in split(empty(text) ? "1,10,100" : text, ",")) {
        let f = to_int(strip(part))
        if (f >= 1) {
            res |> push(f)
        }
    }
    return <- res
}

def collect_files(cfg : Config) : array<string> {
    var files : array<string>
    if (!empty(cfg.file)) {
        files |> push(cfg.file)
        return <- files
    }
    let root = empty(cfg.dir) ? "tests" : cfg.dir
    dir_rec(root) $(name; is_dir) {
        if (!is_dir && ends_with(name, ".das") && !starts_with(base_name(name), "_")) {
            files |> push(path_join(root, name))
        }
    }
    sort(files)
    return <- files
}

def results_path(cfg : Config) : string => empty(cfg.out) ? "{FUZZ_DIR}/__results.jsonl" : cfg.out

def run_sample(cfg : Config; bin, path : string; factor : int; worker : int) : Sample {
    let result = "{results_path(cfg)}.w{worker}.json"
    remove(result)
    let memcap = (cfg.memcap > 0 ? cfg.memcap : 8192) * 1024
    let no_inline = cfg.no_inline ? " --no-inline" : ""
    let compile_cmd = "exec '{bin}' {FUZZ_DIR}/main.das -- --compile '{path}'"
    let compile_args = " --result '{result}'{no_inline}"
    let argv <- ["/bin/sh", "-c", "ulimit -v {memcap}; {compile_cmd}{compile_args}"]
    let env <- ["DAS_SCALE_FUZZ={factor}", "DAS_SCALE_FUZZ_FILE={path}",
        "DAS_SCALE_FUZZ_KINDS={cfg.kinds}"]
    var out : string
    let ec = run_and_capture(argv, "", env, out, cfg.timeout > 0.0 ? cfg.timeout : 120.0)
    if (ec == popen_timed_out) {
        return Sample(factor = factor, status = "timeout")
    }
    let text = fread(result)
    remove(result)
    if (empty(text)) {
        let first = find(out, "\n")
        return Sample(factor = factor, status = is_death_exit_code(ec) ? "crash" : "fail",
            error = "exit {ec}: {first >= 0 ? slice(out, 0, first) : out}")
    }
    var err = ""
    var js = read_json(text, err)
    return Sample(factor = factor, status = js?.status ?? "fail",
        seconds = float(js?.seconds ?? 0.0lf), mem_mb = float(js?.mem_mb ?? 0.0lf),
        error = js?.error ?? "")
}

def run_file(cfg : Config; bin, path : string; factors : array<int>; worker : int) : FileReport {
    var rep = FileReport(file = path)
    rep.samples |> reserve(length(factors))
    for (f in factors) {
        let s = run_sample(cfg, bin, path, f, worker)
        let stop = s.status != "ok"
        rep.samples |> push(s)
        if (stop) {
            break
        }
    }
    return <- rep
}

def growth(rep : FileReport) : float {
    let ok <- [for (s in rep.samples); s; where s.status == "ok"]
    if (length(ok) < 2) {
        return 0.0
    }
    let a = ok[length(ok) - 2]
    let b = ok[length(ok) - 1]
    if (a.seconds <= 0.0 || b.seconds <= 0.0) {
        return 0.0
    }
    return log(b.seconds / a.seconds) / log(float(b.factor) / float(a.factor))
}

def mem_growth(rep : FileReport) : float {
    let ok <- [for (s in rep.samples); s; where s.status == "ok"]
    if (length(ok) < 3) {
        return 0.0
    }
    let base = ok[0]
    let a = ok[length(ok) - 2]
    let b = ok[length(ok) - 1]
    let da = a.mem_mb - base.mem_mb
    let db = b.mem_mb - base.mem_mb
    if (da <= 0.0 || db <= 0.0) {
        return 0.0
    }
    return log(db / da) / log(float(b.factor - base.factor) / float(a.factor - base.factor))
}

def report_line(rep : FileReport) : string => write_json_compact(JV(rep))

def run_worker(cfg : Config; bin : string; files : array<string>; factors : array<int>;
               out : string) {
    let shard = max(cfg.workers, 1)
    fopen(out, "wb") $(f) {
        if (f == null) {
            to_log(LOG_ERROR, "scale-fuzz: cannot write {out}\n")
            return
        }
        for (path, i in files, count()) {
            if (i % shard == cfg.worker) {
                let rep = run_file(cfg, bin, path, factors, cfg.worker)
                fwrite(f, "{report_line(rep)}\n")
                fflush(f)
            }
        }
    }
}

def summarize(cfg : Config; reports : array<FileReport>) : int {
    let limit = cfg.slope > 0.0 ? cfg.slope : 1.15
    let min_time = cfg.min_time > 0.0 ? cfg.min_time : 0.2
    let mem_limit = cfg.mem_slope > 0.0 ? cfg.mem_slope : 1.15
    let min_mem = cfg.min_mem > 0.0 ? cfg.min_mem : 32.0
    var base_fail = 0
    var flagged = 0
    for (rep in reports) {
        if (empty(rep.samples) || rep.samples[0].status != "ok") {
            base_fail++
            continue
        }
        let last = rep.samples[length(rep.samples) - 1]
        if (last.status != "ok") {
            flagged++
            let status = to_upper(last.status)
            to_log(LOG_WARNING, "SCALED-{status} x{last.factor} {rep.file}: {last.error}\n")
            continue
        }
        let g = growth(rep)
        if (g > limit && last.seconds >= min_time) {
            flagged++
            let slope = fmt(":.2f", g)
            let secs = fmt(":.3f", last.seconds)
            to_log(LOG_WARNING, "SUPERLINEAR slope {slope} x{last.factor} {secs}s {rep.file}\n")
        }
        let mg = mem_growth(rep)
        let extra = last.mem_mb - rep.samples[0].mem_mb
        if (mg > mem_limit && extra >= min_mem) {
            flagged++
            let slope = fmt(":.2f", mg)
            let mb = fmt(":.0f", extra)
            to_log(LOG_WARNING, "SUPERLINEAR-MEM slope {slope} x{last.factor} +{mb}MB {rep.file}\n")
        }
    }
    let files = length(reports)
    let skipped = "{base_fail} skipped (fail unscaled)"
    to_log(LOG_WARNING, "scale-fuzz: {files} file(s), {skipped}, {flagged} flagged\n")
    return flagged > 0 ? 1 : 0
}

def read_reports(path : string; var reports : array<FileReport>) {
    for (ln in split(fread(path), "\n")) {
        if (empty(ln)) {
            continue
        }
        var err = ""
        let js = read_json(ln, err)
        if (js == null) {
            continue
        }
        var rep <- from_JV(js, type<FileReport>)
        reports |> emplace(rep)
    }
}

[export]
def main : int {
    var r <- parse_args(type<Config>)
    if (r |> is_err) {
        to_log(LOG_ERROR, "error: {r |> unwrap_err}\n")
        print_help(get_command_info(type<Config>), "scale-fuzz")
        return 2
    }
    let cfg <- r |> move_unwrap
    if (cfg.help) {
        print_help(get_command_info(type<Config>), "scale-fuzz")
        return 0
    }
    if (!empty(cfg.compile)) {
        return compile_child(cfg.compile, cfg.result, cfg.no_inline, cfg.log_optimization)
    }
    let bin = empty(cfg.bin) ? "bin/daslang" : cfg.bin
    let factors <- parse_factors(cfg.factors)
    let files <- collect_files(cfg)
    if (cfg.workers > 0) {
        run_worker(cfg, bin, files, factors, "{results_path(cfg)}.w{cfg.worker}.jsonl")
        return 0
    }
    let threads = max(cfg.threads, 1)
    let res = results_path(cfg)
    let cmd = build_string() $(var w) {
        for (i in range(threads)) {
            let timeout = cfg.timeout > 0.0 ? cfg.timeout : 120.0
            w |> write("'{bin}' {FUZZ_DIR}/main.das -- --bin '{bin}'")
            w |> write(" --worker {i} --workers {threads}")
            w |> write(" --factors {join(factors, ",")} --timeout {timeout} --out '{res}'")
            if (cfg.memcap > 0) {
                w |> write(" --memcap {cfg.memcap}")
            }
            if (!empty(cfg.kinds)) {
                w |> write(" --kinds {cfg.kinds}")
            }
            if (cfg.no_inline) {
                w |> write(" --no-inline")
            }
            if (!empty(cfg.file)) {
                w |> write(" --file '{cfg.file}'")
            } elif (!empty(cfg.dir)) {
                w |> write(" --dir '{cfg.dir}'")
            }
            w |> write(" > '{res}.w{i}.log' 2>&1 & ")
        }
        w |> write("wait")
    }
    let shown = join(factors, ",")
    let count = length(files)
    to_log(LOG_WARNING, "scale-fuzz: {count} file(s) x factors {shown} on {threads} worker(s)\n")
    var out : string
    run_and_capture(["/bin/sh", "-c", cmd], out)
    var reports : array<FileReport>
    for (i in range(threads)) {
        read_reports("{res}.w{i}.jsonl", reports)
        remove("{res}.w{i}.jsonl")
        remove("{res}.w{i}.log")
    }
    fopen(res, "wb") $(f) {
        if (f != null) {
            for (rep in reports) {
                fwrite(f, "{report_line(rep)}\n")
            }
        }
    }
    return summarize(cfg, reports)
}
