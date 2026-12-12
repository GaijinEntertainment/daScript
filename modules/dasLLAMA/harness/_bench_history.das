options gen2
options indenting = 4
options _dasllama_internal = true

module _bench_history public

require ../performance/bench_cards.das public
require ../../../utils/common/git_signature.das   // extract_status_path
require daslib/strings_boost
require strings

let private ROWS_A_LINE = 4

//! A run's rows by name, `ROWS_A_LINE` to a line, each line indented as the entry's own.
def card_rows_text(tests : table<string; BenchTest>) : string {
    var names <- [for (name in keys(tests)); name]
    sort(names)
    let text = build_string() $(var w) {
        for (name, i in names, count()) {
            let test = tests?[name] ?? BenchTest()
            let reading = card_test_reading(test)
            let tail = test.stddev > 0.0lf ? " +-{test.stddev:.1f}" : ""
            write(w, i % ROWS_A_LINE == 0 ? (i == 0 ? "    " : "\n    ") : "   ")
            write(w, "{name} {reading.value:.1f}{tail} {reading.unit}")
        }
    }
    delete names
    return text
}

//! What a lookup prints for one run: its line, its note where it has one, its rows, its card.
def card_entry_text(entry : CardEntry) : string {
    let kind = "{entry.run.engine}/{entry.run.backend}/{entry.run.flavor}"
    let lanes = entry.run.threads > 0 ? "  {entry.run.threads}t" : ""
    let note = empty(entry.note) ? "" : "    note: {entry.note}\n"
    let head = "{entry.written}  {entry.box}  {entry.tool}  {entry.gguf}  {kind}{lanes}\n"
    return "{head}{note}{card_rows_text(entry.run.tests)}\n    {entry.path}\n"
}

//! One row of `now` against the same row of `before`: both readings, the change in percent
//! where `before` reads above zero, or the new reading alone where `before` has no such row.
def card_row_change(name : string; now, before : table<string; BenchTest>) : string {
    let reading = card_test_reading(now?[name] ?? BenchTest())
    if (!key_exists(before, name)) {
        return "    {name}: {reading.value:.1f} {reading.unit}   (no row before)"
    }
    let old = card_test_reading(before?[name] ?? BenchTest())
    let readings = "    {name}: {old.value:.1f} -> {reading.value:.1f} {reading.unit}"
    return readings if (old.value <= 0.0lf)
    let change = (reading.value / old.value - 1.0lf) * 100.0lf
    let sign = change >= 0.0lf ? "+" : ""
    return "{readings}   {sign}{change:.1f}%"
}

//! What `--diff` prints: the run, the two cards' times and notes, then a line a row of `now`.
def card_diff_text(now, before : CardEntry) : string {
    var names <- [for (name in keys(now.run.tests)); name]
    sort(names)
    let text = build_string() $(var w) {
        let kind = "{now.run.engine}/{now.run.backend}/{now.run.flavor}"
        write(w, "{now.gguf}  {kind}  on {now.box}\n")
        write(w, "    now    {now.written}  {now.note}\n    before {before.written}  {before.note}\n")
        for (name in names) {
            write(w, "{card_row_change(name, now.run.tests, before.run.tests)}\n")
        }
    }
    delete names
    return text
}

//! A path as git lists it: one holding a space comes inside double quotes, its `"` and `\` escaped.
def listed_path(name : string) : string {
    return name if (length(name) < 2 || !starts_with(name, "\"") || !ends_with(name, "\""))
    return slice(name, 1, length(name) - 1) |> replace("\\\"", "\"") |> replace("\\\\", "\\")
}

//! The cards among the paths a `git status --porcelain` or a `git log --name-only` text lists,
//! each once, in the order they come.
def cards_listed(listing : string; porcelain : bool) : array<string> {
    var cards : array<string>
    for (line in split(listing, "\n")) {
        let name = listed_path(strip(porcelain ? extract_status_path(line) : line))
        if (ends_with(name, BENCH_CARD_SUFFIX) && find_index(cards, name) < 0) {
            cards |> push(name)
        }
    }
    return <- cards
}

//! The `git add` that stages `cards` alone, a deleted card too: nothing else the folder holds.
def cards_add_argv(cards : array<string>) : array<string> {
    var argv <- ["add", "-A", "--"]
    argv |> push_from(cards)
    return <- argv
}

//! The `git commit` of `cards` alone: whatever else the folder's index holds stays staged.
def cards_commit_argv(message : string; cards : array<string>) : array<string> {
    var argv <- ["commit", "-q", "-m", message, "--"]
    argv |> push_from(cards)
    return <- argv
}

//! The boxes a list of card paths names: each path's first folder, once.
def card_boxes(cards : array<string>) : array<string> {
    var boxes : array<string>
    for (card in cards) {
        let box = slice(card, 0, find(card, "/"))
        if (find_index(boxes, box) < 0) {
            boxes |> push(box)
        }
    }
    return <- boxes
}

//! The commit's message: how many cards from which boxes, then a line a card with its note.
def cards_commit_message(cards, notes : array<string>) : string {
    var lines : array<string>
    lines |> reserve(length(cards) + 1)
    lines |> push("cards: {length(cards)} from {join(card_boxes(cards), ", ")}\n")
    for (card, note in cards, notes) {
        lines |> push(empty(note) ? card : "{card}: {note}")
    }
    let text = join(lines, "\n")
    delete lines
    return text
}
