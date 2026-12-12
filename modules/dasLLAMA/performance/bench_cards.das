options gen2
options indenting = 4

module bench_cards shared public

require strings
require daslib/fio
require daslib/strings_boost
require daslib/cmp
require bench_record public

let BENCH_CARD_SUFFIX = ".card.json"

//! A card as the history reads it: who measured, where and when, the note, the records.
struct BenchCard {
    tool : string
    box : string
    written : string
    note : string
    records : array<BenchModel>
}

//! One run of one card with the card's own fields beside it: what a lookup lists and compares.
struct CardEntry {
    path : string
    tool : string
    box : string
    written : string
    note : string
    gguf : string
    run : BenchRun
}

//! `<stamp>-<tool>-<model>.card.json`; a second card of one second, tool and model takes `.2`.
def bench_card_name(stamp, tool, gguf : string; serial : int = 1) : string {
    let tail = serial > 1 ? ".{serial}" : ""
    return "{stamp}-{tool}-{stem(base_name(gguf))}{tail}{BENCH_CARD_SUFFIX}"
}

//! Where a card written at `stamp` (`YYYYMMDD-HHMMSS`) goes: `<root>/<box>/<YYYY-MM>/<name>`.
def bench_card_path(root, box, stamp, tool, gguf : string; serial : int = 1) : string {
    let month = "{slice(stamp, 0, 4)}-{slice(stamp, 4, 6)}"
    let folder = path_join(path_join(root, box), month)
    return path_join(folder, bench_card_name(stamp, tool, gguf, serial))
}

//! The card: who measured, where and when, the note, then the tool's records as it built them.
def bench_card_text(tool, box, written, note, records : string) : string {
    return build_string() $(var w) {
        write(w, "\{\n  \"tool\": {sprint_json(tool, false)},\n")
        write(w, "  \"box\": {sprint_json(box, false)},\n")
        write(w, "  \"written\": {sprint_json(written, false)},\n")
        write(w, "  \"note\": {sprint_json(note, false)},\n")
        write(w, "  \"records\": {records}\n\}\n")
    }
}

//! `text` with its note replaced, the records byte for byte as they were; "" when `text` is
//! not a card.
def bench_card_with_note(text, note : string) : string {
    let note_key = "\n  \"note\": "
    let note_at = find(text, note_key)
    let records_at = find(text, "\n  \"records\": ")
    return "" if (note_at < 0 || records_at < note_at)
    let line_end = find(text, "\n", note_at + 1)
    return "{slice(text, 0, note_at)}{note_key}{sprint_json(note, false)},{slice(text, line_end)}"
}

//! Writes the card of one finished run under `root` and returns its path; "" when `root` is
//! empty or the file cannot be written - a card never fails the run that measured.
[arch(at = "../ARCHITECTURE_MEASUREMENT.md#bench-cards")]
def write_bench_card(root, box, tool, gguf, note, records : string) : string {
    return "" if (empty(root))
    let clock = get_clock()
    let stamp = format_time(clock, "%Y%m%d-%H%M%S")
    var serial = 1
    var path = bench_card_path(root, box, stamp, tool, gguf)
    while (fexist(path)) {
        serial ++
        path = bench_card_path(root, box, stamp, tool, gguf, serial)
    }
    mkdir_rec(dir_name(path))
    let written = format_time(clock, "%Y-%m-%dT%H:%M:%S")
    if (!fwrite(path, bench_card_text(tool, box, written, note, records))) {
        to_log(LOG_WARNING, "dasLLAMA bench: could not write the card {path}\n")
        return ""
    }
    return to_generic_path(path)
}

def private undotted_names(folder : string) : array<string> {
    var names : array<string>
    dir(folder) $(name) {
        if (!starts_with(name, ".")) {
            names |> push(name)
        }
    }
    sort(names)
    return <- names
}

//! Every card under `root` - `<box>/<month>/<card>` - as generic paths.
def bench_card_files(root : string) : array<string> {
    var files : array<string>
    for (box in undotted_names(root)) {
        let box_dir = path_join(root, box)
        for (month in undotted_names(box_dir)) {
            let month_dir = path_join(box_dir, month)
            for (name in undotted_names(month_dir)) {
                if (ends_with(name, BENCH_CARD_SUFFIX)) {
                    files |> push(to_generic_path(path_join(month_dir, name)))
                }
            }
        }
    }
    return <- files
}

//! The runs of the card `text`, each beside the card's own fields; none when it is not a card.
def bench_card_entries(path, text : string) : array<CardEntry> {
    var entries : array<CardEntry>
    var card : BenchCard
    if (sscan_json(text, card)) {
        for (model in card.records) {
            entries |> reserve(length(entries) + length(model.runs))
            for (run in model.runs) {
                var entry = CardEntry(path = path, tool = card.tool, box = card.box,
                    written = card.written, note = card.note, gguf = model.gguf)
                entry.run := run
                entries |> emplace(entry)
            }
        }
    }
    delete card
    return <- entries
}

//! Every run of every card under `root`, the newest first.
def bench_history_entries(root : string) : array<CardEntry> {
    var entries : array<CardEntry>
    for (path in bench_card_files(root)) {
        var of_card <- bench_card_entries(path, fread(path))
        entries |> push_clone_from(of_card)
        delete of_card
    }
    sort(entries) <| cmp_by(-_.written)
    return <- entries
}

//! True when every word is somewhere in the entry's tool, box, model, engine, backend, flavor
//! or note, letter case aside.
def card_entry_matches(entry : CardEntry; words : array<string>) : bool {
    let run = "{entry.run.engine} {entry.run.backend} {entry.run.flavor}"
    let hay = to_lower("{entry.tool} {entry.box} {entry.gguf} {run} {entry.note}")
    for (word in words) {
        return false if (find(hay, to_lower(word)) < 0)
    }
    return true
}

//! The index of the run before `entries[at]` of the same tool, box, model, engine, backend and
//! flavor in a newest-first list; -1 when it is the first of its kind.
def previous_card_entry(entries : array<CardEntry>; at : int) : int {
    for (i in range(at + 1, length(entries))) {
        let same_run = (entries[i].run.engine == entries[at].run.engine
            && entries[i].run.backend == entries[at].run.backend
            && entries[i].run.flavor == entries[at].run.flavor)
        let same_card = (entries[i].tool == entries[at].tool && entries[i].box == entries[at].box
            && entries[i].gguf == entries[at].gguf)
        return i if (same_run && same_card)
    }
    return -1
}

//! A row's reading and its unit: the wall where the row has one, else the rate.
def card_test_reading(test : BenchTest) : tuple<value : double; unit : string> =>
    test.ms > 0.0lf ? (value = test.ms, unit = "ms") : (value = test.tok_s, unit = "tok/s")
