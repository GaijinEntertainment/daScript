options gen2
options indenting = 4
options _dasllama_internal = true

module _model_bench_files shared public

//! The files a run of the model bench leaves in its folder, read back: which there are, and one side of a page off them.

require ../../modules/dasLLAMA/performance/profile_common.das   // BenchModel, read_bench_records: the card
require _model_bench
require _model_bench_report
require daslib/fio
require daslib/strings_boost
require strings

//! the rows, the refusals and the command line of the bench run file at `path` joined to `into`; false when the file does not read
def take_run(path : string; var into : RunOut) : bool {
    var res : RunOut
    return false if (!sscan_json(fread(path), res))
    for (name, row in keys(res.tests), values(res.tests)) {
        into.tests |> insert(name, row)
    }
    into.refused |> push_from(res.refused)
    into.eyeball |> push_from(res.eyeball)
    let cmd = empty(into.bench.cmd) ? res.bench.cmd : "{into.bench.cmd} ; {res.bench.cmd}"
    if (empty(into.bench.cmd)) {
        into.bench = res.bench   // the first file's run stands for the side: its reps and its cell time
    }
    into.bench.cmd = cmd
    delete res
    return true
}

//! the parts of a model's file names past its side: the plain run, its long-reply rows, the wide, load, ultralong and behind
//! passes, an arm each, and every card's cells - each with its long-reply rows and an arm each, a cell several cards
//! hold once
def run_file_suffixes(config : BenchConfig; s : Settings) : array<string> {
    var parts <- ["", ".long", ".wide", ".load", ".ultralong", ".behind"]
    for (arm in s.arms) {
        if (arm != "off") {
            parts |> push(".{arm}")
        }
    }
    var cells = 0
    for (plan in values(config.cards)) {
        cells += length(plan.cells)
    }
    parts |> reserve(length(parts) + cells * (1 + length(s.arms)))
    var seen : table<string>
    for (plan in values(config.cards)) {
        for (cell in plan.cells) {
            continue if (key_exists(seen, card_stem(cell, "off")))
            seen |> insert(card_stem(cell, "off"))
            parts |> push(".{card_stem(cell, "off")}")
            parts |> push(".{card_stem(cell, "off")}.long")
            for (arm in s.arms) {
                if (arm != "off") {
                    parts |> push(".{card_stem(cell, arm)}")
                }
            }
        }
    }
    delete seen
    return <- parts
}

//! the names of the draft models a card's command lines give their servers, comma-joined
def drafters_in(cmd : string) : string {
    var inscope words <- split(cmd, " ")
    var inscope found : array<string>
    for (i in range(length(words) - 1)) {
        let file = base_name(words[i + 1])
        if ((words[i] == "--drafter" || words[i] == "--spec-draft-model") && find_index(found, file) < 0) {
            found |> push(file)
        }
    }
    return join(found, ", ")
}

//! one side of `entry`'s page from the files under `dir`: `side` is "" for ours and ".ref" for the reference's. The card
//! says who ran; the rows are every run file's of the side, joined.
def report_side(dir, entry, side : string; config : BenchConfig; s : Settings) : ReportSide {
    var page : ReportSide
    var models : array<BenchModel>
    if (read_bench_records(path_join(dir, "{entry}{side}.card.json"), models) && !empty(models) && !empty(models[0].runs)) {
        let run & = unsafe(models[0].runs[0])
        page.engine = run.engine
        page.model = models[0].gguf
        page.drafters = drafters_in(run.cmd)
        page.backend = run.backend
        page.box = run.box
        page.date = run.date
        page.commit = run.sha
        page.cpu = run.hardware.cpu
        page.gpu = run.hardware.gpu
    }
    delete models
    var parts <- run_file_suffixes(config, s)
    for (part in parts) {
        let path = path_join(dir, "{entry}{side}{part}.bench.json")
        if (fexist(path)) {
            take_run(path, page.run)
        }
    }
    delete parts
    note_apart(page.run)
    return <- page
}
