options gen2
options indenting = 4

module _model_bench_report shared public

//! The model bench's page (`<entry>.md`): the rows two servers gave one model - ours and a reference - side by side, a
//! cell `ours / reference` and their ratio beside it, with no engine module behind it.

require _model_bench
require daslib/md_boost
require daslib/strings_convert
require daslib/cmp
require strings

//! one server's side of a page: what ran, and its rows joined over its run files; `engine` is "" for a side with no card
struct ReportSide {
    engine : string
    model : string
    drafters : string   //! the draft models its servers were started with, comma-joined
    backend : string
    box : string
    date : string
    commit : string
    cpu : string
    gpu : string
    run : RunOut
}

//! a row's name read back (`pp4096@4`, `tg512+4096:dflash2`); `known` is false for a name of another shape
struct RowKey {
    known : bool
    decode : bool
    reply : int
    length : int
    width : int
    arm : string
    behind : int   //! a behind row's base length (`pp4096+131072`, `tg128+4096+131072`, `restore131072`, `save131072`, `cold131072`); 0 for any other row
    slot : bool    //! a row of the behind pass's base itself: a slot route's, or its cold prefill
    pictured : bool   //! a picture row (`image640x480`), `length` its pixels
    loaded : bool     //! a row of the load pass (`load-pp@8`), `width` its agents
    based : bool   //! a row of the shared-base pass (`cold1000000@16`, `pp4096+1000000@16`): the base is every stream's, and the name carries the streams even at one
}

enum private Section {
    prefill
    decode
    streams
    pictures
    load
    arms
    behind
    based
    other
}

struct private PageRow {
    section : Section
    name : string
    key : RowKey
}

def private count_of(text : string) : int => try_to_int(text) ?? -1

def row_key(name : string) : RowKey {
    var key = RowKey(width = 1)
    if (starts_with(name, "image")) {
        let size = picture_size(slice(name, 5))
        key.known = size.x > 0
        key.pictured = key.known
        key.length = size.x * size.y
        return key
    }
    if (starts_with(name, "load-")) {
        key.width = count_of(slice(name, find(name, "@") + 1))
        key.decode = starts_with(name, "load-tg@")
        key.known = key.width > 0 && (key.decode || starts_with(name, "load-pp@"))
        key.loaded = key.known
        return key
    }
    var rest = name
    let colon = find(rest, ":")
    if (colon >= 0) {
        key.arm = slice(rest, colon + 1)
        rest = slice(rest, 0, colon)
    }
    let at = find(rest, "@")
    if (at >= 0) {
        key.width = count_of(slice(rest, at + 1))
        rest = slice(rest, 0, at)
    }
    for (route in ["restore", "save", "cold"]) {
        if (starts_with(rest, route)) {
            key.slot = true
            key.behind = count_of(slice(rest, length(route)))
            key.based = at >= 0 && route == "cold"
            key.known = key.behind > 0 && empty(key.arm) && (key.based ? key.width > 0 : at < 0)
            return key
        }
    }
    let last = rfind(rest, "+")
    let plus = find(rest, "+")
    key.decode = starts_with(rest, "tg")
    if (plus >= 0 && (last > plus || !key.decode)) {   // a base after the length: a decode row's second `+`, a prefill row's only one
        key.behind = count_of(slice(rest, last + 1))
        rest = slice(rest, 0, last)
        if (key.behind <= 0) {
            return key
        }
        key.based = at >= 0
    }
    let lead = key.decode ? find(rest, "+") : -1
    if (lead >= 0) {
        key.length = count_of(slice(rest, lead + 1))
        rest = slice(rest, 0, lead)
    }
    let count = length(rest) > 2 ? count_of(slice(rest, 2)) : -1
    if (key.decode) {
        key.reply = count
    } else {
        key.length = count
    }
    key.known = (key.decode || starts_with(rest, "pp")) && count >= 0 && key.length >= 0 && key.width > 0
    return key
}

def private section_of(key : RowKey) : Section {
    return Section.other if (!key.known)
    return Section.pictures if (key.pictured)
    return Section.load if (key.loaded)
    return Section.arms if (!empty(key.arm))
    return Section.based if (key.based)
    return Section.behind if (key.behind > 0)
    return Section.streams if (key.width > 1)
    return key.decode ? Section.decode : Section.prefill
}

def private page_rows(ours, theirs : RunOut) : array<PageRow> {
    var inscope names <- { for (name in keys(ours.tests)); name }
    for (name in keys(theirs.tests)) {
        names |> insert(name)
    }
    return <- rows_of(names)
}

//! the rows of those names, in the order a page has them
def private rows_of(names : table<string>) : array<PageRow> {
    var rows : array<PageRow>
    rows |> reserve(length(names))
    for (name in keys(names)) {
        let key = row_key(name)
        rows |> push(PageRow(section = section_of(key), name = name, key = key))
    }
    sort(rows) <| cmp_by(int(_.section), _.key.behind, _.key.arm, _.key.width, _.key.length, _.key.reply, _.name)
    return <- rows
}

def private rate_text(rate : double) : string => rate <= 0.0lf ? "-" : (rate >= 1000.0lf ? "{rate:.0f}" : "{rate:.1f}")

//! "" where neither side has a value
def private both_sides_cell(ours, theirs : string) : string => ours == "-" && theirs == "-" ? "" : "{ours} / {theirs}"

def private times_text(ours, theirs : double) : string => ours > 0.0lf && theirs > 0.0lf ? "{ours / theirs:.2f}" : ""

def private seconds_text(ms : double) : string => ms <= 0.0lf ? "-" : "{ms / 1000.0lf:.2f}"

def private share_text(part, whole : int64) : string => whole <= 0l ? "-" : "{double(part) * 100.0lf / double(whole):.0f}%"

def private over_text(rate, plain : double) : string => rate > 0.0lf && plain > 0.0lf ? "{rate / plain:.2f}x" : "-"

def private label_of(side : ReportSide; fallback : string) : string => empty(side.engine) ? fallback : side.engine

def private row_of(side : ReportSide; name : string) : TestRow => side.run.tests?[name] ?? TestRow()

def private flags_text(ours_label, ours_flags, theirs_label, theirs_flags : string) : string {
    return "" if (empty(ours_flags) && empty(theirs_flags))
    return "{theirs_label}: {theirs_flags}" if (empty(ours_flags))
    return "{ours_label}: {ours_flags}" if (empty(theirs_flags))
    return "{ours_label}: {ours_flags}; {theirs_label}: {theirs_flags}"
}

def private row_cells(row : PageRow; ours, theirs : ReportSide) : array<string> {
    let a = row_of(ours, row.name)
    let b = row_of(theirs, row.name)
    let a_rate = read_rate(row, a)
    let b_rate = read_rate(row, b)
    let rates = both_sides_cell(rate_text(a_rate), rate_text(b_rate))
    let times = times_text(a_rate, b_rate)
    let flags = flags_text(label_of(ours, "ours"), a.flags, label_of(theirs, "reference"), b.flags)
    let checks = both_sides_cell(check_text(a), check_text(b))
    let prompt = a.prompt_tokens > 0l ? a.prompt_tokens : b.prompt_tokens
    if (row.section == Section.prefill) {
        return <- [row.name, "{prompt}", rates, times, checks, flags]
    } elif (row.section == Section.decode) {
        return <- [row.name, "{prompt}", rates, times, both_sides_cell(seconds_text(a.ttft_ms), seconds_text(b.ttft_ms)), checks, flags]
    } elif (row.section == Section.streams) {
        return <- [row.name, "{row.key.width}", rates, times, both_sides_cell(rate_text(a.stream_tok_s), rate_text(b.stream_tok_s)),
            both_sides_cell(seconds_text(a.done_ms), seconds_text(b.done_ms)), checks, flags]
    } elif (row.section == Section.pictures) {
        return <- [row.name, both_sides_cell("{a.prompt_tokens}", "{b.prompt_tokens}"), both_sides_cell(seconds_text(a.ttft_ms), seconds_text(b.ttft_ms)),
            both_sides_cell(seconds_text(a.encode_ms), seconds_text(b.encode_ms)), rates, times, flags]
    } elif (row.section == Section.load) {
        return <- [row.name, "{row.key.width}", rates, times, flags]
    } elif (row.section == Section.behind) {
        return <- [row.name, "{prompt}", both_sides_cell(cached_text(a), cached_text(b)), rates, times, both_sides_cell(seconds_text(a.ttft_ms), seconds_text(b.ttft_ms)), flags]
    } elif (row.section == Section.based) {
        return <- [row.name, "{row.key.width}", "{prompt}", both_sides_cell(cached_text(a), cached_text(b)), rates, times,
            both_sides_cell(rate_text(a.stream_tok_s), rate_text(b.stream_tok_s)), both_sides_cell(seconds_text(a.done_ms), seconds_text(b.done_ms)),
            both_sides_cell(quotes_text(a), quotes_text(b)), flags]
    } elif (row.section == Section.arms) {
        let plain = slice(row.name, 0, find(row.name, ":"))
        return <- [row.name, rates, times,
            both_sides_cell(over_text(read_rate(row, a), read_rate(row, row_of(ours, plain))), over_text(read_rate(row, b), read_rate(row, row_of(theirs, plain)))),
            both_sides_cell(share_text(a.draft_n_accepted, a.draft_n), share_text(b.draft_n_accepted, b.draft_n)), checks, flags]
    }
    return <- [row.name, rates, times, flags]
}

//! the rate a row is read by, on the page and in `slower_rows`: a wave's tokens over its end for a row of several streams, else its own
def private read_rate(row : PageRow; test : TestRow) : double {
    let wave = row.section == Section.streams || (row.section == Section.arms && row.key.width > 1 && row.key.behind == 0)
    return wave ? wave_rate(row.key, test) : test.tok_s
}

[arch(at = "ARCHITECTURE.md#model-bench-runner")]
def private wave_rate(key : RowKey; row : TestRow) : double
    => key.decode && row.done_ms > 0.0lf ? double(key.width * key.reply) * 1000.0lf / row.done_ms : row.tok_s

def private cached_text(row : TestRow) : string => row.cached_tokens > 0l ? "{row.cached_tokens}" : "-"

def private quotes_text(row : TestRow) : string => row.quotes > 0 ? "{row.quotes_right} of {row.quotes}" : "-"

//! a reply of the row's check read wrong
def private is_broken(row : TestRow) : bool => !empty(row.check) && row.check != "ok"

def private check_text(row : TestRow) : string => empty(row.check) ? "-" : (is_broken(row) ? "BROKEN" : "ok")

def private section_title(section : Section) : string {
    if (section == Section.behind) {
        return "Behind a long context"
    } elif (section == Section.based) {
        return "Streams on one shared base"
    } elif (section == Section.prefill) {
        return "Prefill, one stream"
    } elif (section == Section.decode) {
        return "Decode, one stream"
    } elif (section == Section.streams) {
        return "Streams at once"
    } elif (section == Section.pictures) {
        return "A question about a picture"
    } elif (section == Section.load) {
        return "A standing load of agents"
    } elif (section == Section.arms) {
        return "Speculative arms"
    }
    return "Other rows"
}

def private section_headers(section : Section) : array<string> {
    if (section == Section.behind) {
        return <- ["row", "prompt tokens", "off the cache", "tok/s", "x", "first text, s", "flags"]
    } elif (section == Section.based) {
        return <- ["row", "streams", "prompt tokens", "off the cache", "tok/s, the streams summed", "x", "tok/s, one stream", "wave done, s", "sections quoted right", "flags"]
    } elif (section == Section.prefill) {
        return <- ["row", "prompt tokens", "tok/s", "x", "replies", "flags"]
    } elif (section == Section.decode) {
        return <- ["row", "prompt tokens", "tok/s", "x", "first text, s", "replies", "flags"]
    } elif (section == Section.streams) {
        return <- ["row", "streams", "tok/s over the wave", "x", "tok/s, one stream", "wave done, s", "replies", "flags"]
    } elif (section == Section.pictures) {
        return <- ["row", "prompt tokens", "first text, s", "encode, s", "tok/s", "x", "flags"]
    } elif (section == Section.load) {
        return <- ["row", "agents", "tok/s", "x", "flags"]
    } elif (section == Section.arms) {
        return <- ["row", "tok/s", "x", "over the plain row", "accepted of drafted", "replies", "flags"]
    }
    return <- ["row", "tok/s", "x", "flags"]
}

def private left_aligned(columns : int) : array<ColAlign> => [for (_c in range(columns)); ColAlign.left]

def private table_text(headers : array<string>; rows : array<array<string>>) : string {
    var aligns <- left_aligned(length(headers))
    let text = clone_string(render_md_table(headers, aligns, rows))
    delete aligns
    return text
}

def private section_text(section : Section; rows : array<PageRow>; ours, theirs : ReportSide) : string {
    var cells : array<array<string>>
    for (row in rows) {
        if (row.section == section) {
            cells |> emplace(row_cells(row, ours, theirs))
        }
    }
    var headers <- section_headers(section)
    let text = empty(cells) ? "" : "## {section_title(section)}\n\n{table_text(headers, cells)}\n\n"
    delete headers
    delete cells
    return text
}

def private wrong_replies(side : ReportSide) : int {
    var wrong = 0
    for (reply in side.run.eyeball) {
        wrong += empty(reply.why) ? 0 : 1
    }
    return wrong
}

def private apart_replies(side : ReportSide) : int {
    var apart = 0
    for (reply in side.run.eyeball) {
        apart += is_apart(reply) ? 1 : 0
    }
    return apart
}

def private sides_text(ours, theirs : ReportSide) : string {
    var headers <- ["", label_of(ours, "ours"), label_of(theirs, "reference")]
    var cells <- [["backend", ours.backend, theirs.backend],
        ["box", ours.box, theirs.box],
        ["date", ours.date, theirs.date],
        ["commit", ours.commit, theirs.commit],
        ["cpu", ours.cpu, theirs.cpu],
        ["gpu", ours.gpu, theirs.gpu],
        ["reps a cell", "{ours.run.bench.reps}", "{theirs.run.bench.reps}"],
        ["seconds a cell", "{ours.run.bench.cell_seconds}", "{theirs.run.bench.cell_seconds}"],
        ["rows", "{length(ours.run.tests)}", "{length(theirs.run.tests)}"],
        ["refused", "{length(ours.run.refused)}", "{length(theirs.run.refused)}"],
        ["eyeball replies, wrong", "{length(ours.run.eyeball)}, {wrong_replies(ours)}", "{length(theirs.run.eyeball)}, {wrong_replies(theirs)}"],
        ["... not the reply of one stream with no drafts", "{apart_replies(ours)}", "{apart_replies(theirs)}"]]
    let text = table_text(headers, cells)
    delete headers
    delete cells
    return text
}

def private refused_cells(var cells : array<array<string>>; who : string; run : RunOut) {
    cells |> reserve(length(cells) + length(run.refused) + length(run.eyeball))
    for (refusal in run.refused) {
        cells |> emplace([who, refusal.cell, md_escape(refusal.why)])
    }
    for (reply in run.eyeball) {
        if (!empty(reply.why)) {
            cells |> emplace([who, "eyeball {reply.mode} {reply.ask}", md_escape(reply.why)])
        }
    }
}

def private refused_text(ours, theirs : ReportSide) : string {
    var cells : array<array<string>>
    refused_cells(cells, label_of(ours, "ours"), ours.run)
    refused_cells(cells, label_of(theirs, "reference"), theirs.run)
    var headers <- ["server", "cell", "why"]
    let text = empty(cells) ? "" : "## Refused\n\n{table_text(headers, cells)}\n\n"
    delete headers
    delete cells
    return text
}

def private apart_cells(var cells : array<array<string>>; who : string; run : RunOut) {
    for (reply in run.eyeball) {
        if (is_apart(reply)) {
            cells |> emplace([who, "{reply.mode} {reply.ask}", reply.note, md_escape(reply.reply)])
        }
    }
}

//! the replies that read right and are not what one stream with no drafts said to the same ask, a line each
def private apart_text(ours, theirs : ReportSide) : string {
    var cells : array<array<string>>
    apart_cells(cells, label_of(ours, "ours"), ours.run)
    apart_cells(cells, label_of(theirs, "reference"), theirs.run)
    var headers <- ["server", "asked", "", "reply"]
    let text = empty(cells) ? "" : "## Replies that differ\n\n{table_text(headers, cells)}\n\n"
    delete headers
    delete cells
    return text
}

let SLOWER_SHARE = 0.9lf   //! a rate under this share of the other side's is slower, not a run's spread

//! the rows both sides have, how many, and a line for each where `ours` is under `SLOWER_SHARE` of `theirs`
def slower_rows(ours, theirs : RunOut) : tuple<compared : int; slower : array<string>> {
    var compared = 0
    var slower : array<string>
    var inscope rows <- page_rows(ours, theirs)
    for (row in rows) {
        let a = read_rate(row, ours.tests?[row.name] ?? TestRow())
        let b = read_rate(row, theirs.tests?[row.name] ?? TestRow())
        continue if (a <= 0.0lf || b <= 0.0lf)
        compared++
        if (a < SLOWER_SHARE * b) {
            slower |> push("{row.name}: {rate_text(a)} against {rate_text(b)} tok/s, {a / b:.2f}")
        }
    }
    return <- (compared = compared, slower <- slower)
}

[arch(at = "ARCHITECTURE.md#model-bench-runner")]
def model_report(entry : string; ours, theirs : ReportSide) : string {
    let a = label_of(ours, "ours")
    let b = label_of(theirs, "reference")
    var rows <- page_rows(ours.run, theirs.run)
    let text = build_string() $(writer) {
        writer |> write("# {entry}\n\n{sides_text(ours, theirs)}\n\n")
        writer |> write("Every rate cell reads `{a} / {b}`, in tokens a second; `x` is {a} over {b}, and `-` is a row that side did not run.\n\n")
        for (section in [Section.prefill, Section.decode, Section.streams, Section.pictures, Section.load, Section.arms, Section.behind, Section.based, Section.other]) {
            writer |> write(section_text(section, rows, ours, theirs))
        }
        writer |> write(refused_text(ours, theirs))
        writer |> write(apart_text(ours, theirs))
    }
    delete rows
    return text
}

//! a row of one run beside other runs': its rate, for several streams' replies with the seconds their wave took, prompts included; BROKEN where
//! its replies were checked and one is wrong; "" for a row the run does not have
def private run_cell(row : PageRow; side : ReportSide) : string {
    let test = row_of(side, row.name)
    return "" if (test.tok_s <= 0.0lf)
    var cell = rate_text(test.tok_s)
    if (row.key.decode && row.key.width > 1 && test.done_ms > 0.0lf) {
        cell += " in {seconds_text(test.done_ms)} s"
    }
    return is_broken(test) ? "{cell} BROKEN" : cell
}

//! a table's line: its name, then what `text` says of each run
def private runs_line(name : string; sides : array<ReportSide>; text : block<(side : ReportSide) : string>) : array<string> {
    var line <- [name]
    line |> reserve(1 + length(sides))
    for (side in sides) {
        line |> push(invoke(text, side))
    }
    return <- line
}

//! One table over any number of runs of one model, a line a row and a column a run, and above it what each run was
def runs_table(names : array<string>; sides : array<ReportSide>) : string {
    var inscope headers <- ["run"]
    headers |> push_from(names)
    var inscope about : array<array<string>>
    about |> emplace(runs_line("server", sides) $(side) => side.engine)
    about |> emplace(runs_line("model", sides) $(side) => side.model)
    about |> emplace(runs_line("drafters", sides) $(side) => side.drafters)
    about |> emplace(runs_line("gpu", sides) $(side) => side.gpu)
    about |> emplace(runs_line("backend", sides) $(side) => side.backend)
    about |> emplace(runs_line("date", sides) $(side) => side.date)
    about |> emplace(runs_line("commit", sides) $(side) => side.commit)
    let what = table_text(headers, about)
    var inscope known : table<string>
    for (side in sides) {
        for (name in keys(side.run.tests)) {
            known |> insert(name)
        }
    }
    var inscope rows <- rows_of(known)
    var inscope cells : array<array<string>>
    cells |> reserve(length(rows))
    for (row in rows) {
        cells |> emplace(runs_line(row.name, sides) $(side) => run_cell(row, side))
    }
    headers[0] = "tok/s"
    return "{what}\n\n{table_text(headers, cells)}\n"
}
