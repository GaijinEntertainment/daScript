options gen2
options indenting = 4
options _dasllama_internal = true

// Runs of one model side by side, in one table: a line a row, a column a run, in tokens a second.
//
//   daslang utils/serverbench/model_bench_compare.das -- -m Qwen3.8-27B-Q4_K_M --run m5=logs/m5 --run rizen=logs/rizen
//       [--config utils/serverbench/model_bench.json]
//
// A run is a folder `model_bench_run.das` wrote (`--out-dir`), under any name. The reference a folder holds beside it (files `.ref`) is
// asked for with a colon: `--run sglang=logs/rtx6000:ref`. A row a run does not have is a blank cell, and one whose replies were
// checked and read wrong says BROKEN. Exit 1 when a folder has no row of the model.

require _model_bench
require _model_bench_files   // report_side: a run's rows off its folder
require _model_bench_report
require daslib/clargs
require strings

[CommandLineArgs]
struct CompareArgs {
    @clarg_short = "m"
    @clarg_doc = "The model's entry in the config"
    model : string

    @clarg_doc = "A column: its name, `=`, and the folder of the run (repeatable); `:ref` after the folder for the reference's files in it"
    run : array<string>

    @clarg_doc = "The config file (default: utils/serverbench/model_bench.json)"
    config : string

    @clarg_short = "?"
    @clarg_name = "show-help"
    @clarg_doc = "Show this help and exit"
    help : bool
}

//! a `--run` read: its column's name, its folder, and which side's files; an empty name for one that says no folder
def run_asked(text : string) : tuple<name : string; dir : string; side : string> {
    let at = find(text, "=")
    return (name = "", dir = "", side = "") if (at <= 0 || at + 1 >= length(text))
    let rest = slice(text, at + 1)
    let reference = ends_with(rest, ":ref")
    return (name = slice(text, 0, at), dir = reference ? slice(rest, 0, length(rest) - 4) : rest, side = reference ? ".ref" : "")
}

//! the table of the runs `args` asks for, or why there is none
def compared(args : CompareArgs) : tuple<ok : bool; text : string> {
    var config : BenchConfig
    let config_path = empty(args.config) ? default_config_path() : args.config
    return (ok = false, text = "the config {config_path} does not read") if (!read_config(config_path, config))
    let picked <- settings_of(config, args.model)
    var names : array<string>
    var sides : array<ReportSide>
    names |> reserve(length(args.run))
    sides |> reserve(length(args.run))
    for (text in args.run) {
        let asked = run_asked(text)
        return (ok = false, text = "--run {text} is not <name>=<folder>") if (empty(asked.name))
        var side <- report_side(asked.dir, args.model, asked.side, config, picked.s)
        return (ok = false, text = "{asked.dir} has no {empty(asked.side) ? "" : "reference "}row of {args.model}") if (empty(side.run.tests))
        names |> push(asked.name)
        sides |> emplace(side)
    }
    return (ok = true, text = runs_table(names, sides))
}

[export]
def main : int {
    var r <- parse_args(type<CompareArgs>)
    if (r |> is_err) {
        print("error: {r |> unwrap_err}\n\n")
        print_help(get_command_info(type<CompareArgs>), "model_bench_compare")
        return 1
    }
    let args <- r |> move_unwrap
    if (args.help || empty(args.model) || empty(args.run)) {
        print_help(get_command_info(type<CompareArgs>), "model_bench_compare")
        return args.help ? 0 : 1
    }
    let res = compared(args)
    print(res.ok ? res.text : "error: {res.text}\n")
    return res.ok ? 0 : 1
}
