options gen2
options gc
options persistent_heap     // heap_collect requires it; declared rather than inherited from the host's defaults

require daslib/lint
require daslib/perf_lint
require daslib/style_lint
require daslib/lint_config
require daslib/cmp
require daslib/ast_boost
require daslib/fio
require daslib/clargs
require daslib/json
require daslib/json_boost
require math
require strings
require daslib/strings_boost
require daslib/rtti
require daslib/module_group   // module_group_module_name: a require path's module
require dastest/review_gate   // das_requires: a file's require paths
require dastest/file_census   // def_decl_name: a `def` header's name
require ../common/parallel_workers.das
require ../common/arch_citations.das

let JSON_PREFIX = "##lint##\n"

struct LintResult {
    file : string
    count : int
    issues : array<LintIssue>
    failed : bool
    compile_errors : string
    skip_reason : string
    excluded : int      // findings dropped by the .lint_config [paths] exclude policy
    fixed : int
    fixed_rows : array<string>
    cached : bool       // a clean result the cache vouched for: nothing was compiled
    promoted_modules : int   // counted under --shared-modules alone
}

struct LintJson {
    results : array<LintResult>
    folder_issues : array<LintIssue>
    totals : LintTotals
}

struct LintTotals {
    issues : int
    errors : int
    skipped : int
    excluded : int
    fixable : int
}

[CommandLineArgs]
struct Config {
    @clarg_short = "q"
    @clarg_doc = "Suppress PASS lines and progress messages"
    quiet : bool

    @clarg_doc = "Do not print source lines under warnings"
    silent : bool

    @clarg_doc = "Enable STYLE014/STYLE015 comment-length checks"
    comment_hygiene : bool

    @clarg_doc = "Lint fixture-named files too (underscore-led names containing 'fixture'; for tests exercising this tool)"
    lint_fixtures : bool

    @clarg_doc = "Report findings in paths the .lint_config [paths] exclude policy would drop"
    lint_excluded_paths : bool

    @clarg_doc = "Only run paranoid lint (skip perf and style)"
    paranoid_only : bool

    @clarg_doc = "Only run performance lint (skip paranoid and style)"
    perf_only : bool

    @clarg_doc = "Only run style lint (skip paranoid and perf)"
    style_only : bool

    @clarg_doc = "Apply the fixes rules attach to their findings, then re-lint each changed file; a fix that breaks the compile is rolled back"
    fix : bool
    @clarg_doc = "Print only one JSON document: every finding with its fix, and the totals"
    json : bool
    @clarg_doc = "Skip the result cache: compile and lint every file, record nothing"
    no_cache : bool
    @clarg_doc = "Compile each file's modules in its own group"
    no_shared_modules : bool
    @clarg_doc = "Leave every file and folder under this path out of the run. Repeatable"
    exclude : array<string>
    @clarg_doc = "Where the result cache lives (one entry per clean file: the content hash of every input its compile read)"
    cache_dir : string = LINT_CACHE_DEFAULT_DIR

    @clarg_short = "j"
    @clarg_doc = "Parallel workers (default 1 = serial; 0 = auto = physical cores, at most 16). Below 16 files, stays serial regardless."
    workers : int = 1

    @clarg_doc = "Worker mode: read newline-delimited file paths and emit one JSON-wrapped LintResult per file on stdout. Internal — used by parallel driver. Skips positional args, banner, summary."
    paths_from : string

    @clarg_doc = "Resolve requires through this .das_project module map"
    project : string
    @clarg_doc = "Set a CodeOfPolicies field for every compile, as name=value (a bool or an integer). Repeatable"
    cop : array<string>

    @clarg_short = "d"
    @clarg_doc = "Disable rule(s). Repeatable or comma-separated. Codes only (e.g. PERF001,STYLE024). On overlap with --enable, --disable wins."
    disable : array<string>

    @clarg_short = "e"
    @clarg_doc = "Enable rule(s) — whitelist. If used, only listed rules run (subject to --disable). Repeatable or comma-separated."
    enable : array<string>

    @clarg_short = "?"
    @clarg_doc = "Show this help and exit"
    help : bool
}

var private source_text_cache : table<string; string>

// Same shape the *_collect string overloads emit: pass prefix + message + LineInfo::describe location.
def private format_issue(issue : LintIssue) : string {
    let kind = (issue.code |> starts_with("PERF") ? "performance warning: "
        : (issue.code |> starts_with("STYLE") ? "style warning: " : ""))
    let loc = empty(issue.file) ? "" : "{issue.file}:{issue.line}:{issue.column}"
    return "{kind}{issue.message} at {loc}"
}

//! Lines ``first``..``last`` of ``file``, line breaks kept.
def private source_lines(file : string; first, last : int) : string {
    if (!source_text_cache |> key_exists(file)) {
        source_text_cache[file] = fread(file)
    }
    return text_lines(source_text_cache[file], first, last)
}

def private text_lines(text : string; first, last : int) : string {
    return "" if (empty(text))
    var start = 0
    var fin = -1
    peek_data(text) $(d) {
        for (_ in range(first - 1)) {
            let nl = find(d, "\n", start)
            return if (nl < 0)
            start = nl + 1
        }
        fin = start
        for (_ in range(last - first + 1)) {
            let nl = find(d, "\n", fin)
            fin = nl < 0 ? length(d) : nl + 1
            break if (nl < 0)
        }
    }
    return "" if (fin < 0)
    return slice(text, start, fin)
}

def private source_line_at(file : string; lineno : int) : string =>
    strip(source_lines(file, lineno, lineno))

//! The non-blank lines of ``text``, ``indent`` columns dropped.
def private dedented_lines(text : string; indent : int) : array<string> {
    return <- [for (line in split(replace(text, "\r\n", "\n"), "\n"));
        strip_right(slice(line, min(indent, length(line) - length(strip_left(line)))));
        where !empty(strip(line))]
}

//! The lines ``fix`` replaces and the lines it leaves, as diff rows.
def private fix_diff(text : string; fix : LintFix) : array<string> {
    let span = text_lines(text, fix.line, fix.last_line)
    var rebased = fix
    rebased.line = 1
    rebased.last_line = fix.last_line - fix.line + 1
    let fixed = apply_lint_fixes(span, [rebased])
    let indent = length(span) - length(strip_left(span))
    var rows <- [for (line in dedented_lines(span, indent)); "- {line}"]
    rows |> push_from([for (line in dedented_lines(fixed.text, indent)); "+ {line}"])
    return <- rows
}

def write_deduped(var writer : StringBuilderWriter; issues : array<LintIssue>; prefix : string = "  "; show_source : bool = true) {
    var counts : table<string; int>
    var order : array<int>  // index of first occurrence per unique message
    for (i in range(length(issues))) {
        let msg = format_issue(issues[i])
        if (key_exists(counts, msg)) {
            counts[msg]++
        } else {
            counts[msg] = 1
            order |> push(i)
        }
    }
    for (i in order) {
        let msg = format_issue(issues[i])
        let n = counts[msg]
        if (n > 1) {
            writer |> write("{prefix}{msg} (x{n})\n")
        } else {
            writer |> write("{prefix}{msg}\n")
        }
        continue if (!show_source || empty(issues[i].file) || issues[i].line <= 0)
        if (issues[i].fix.line > 0) {
            if (!source_text_cache |> key_exists(issues[i].file)) {
                source_text_cache[issues[i].file] = fread(issues[i].file)
            }
            for (row in fix_diff(source_text_cache[issues[i].file], issues[i].fix)) {
                writer |> write("{prefix}  {row}\n")
            }
            continue
        }
        let src = source_line_at(issues[i].file, issues[i].line)
        if (!empty(src)) {
            writer |> write("{prefix}  > {src}\n")
        }
    }
}

def is_skip_file(name : string) : bool => name == "builtin.das"

def is_skip_dir(name : string) : bool => name |> starts_with(".") || name == "node_modules" || name == "logs"   //! `logs/` is the gitignored run and audit log tree: a report quotes anchors it never cites

// A CMake build tree is not source, whatever it is named: FetchContent checkouts under it
// carry .das and .md the tree never wrote. Neither is another repository's checkout inside this
// one (the EASTL local-verify clones): its comments cite documents of its own.
def is_build_tree(path : string) : bool =>
    stat("{path}/CMakeCache.txt").is_valid || stat("{path}/.git").is_valid

var lint_exclude_roots : array<string>   //! --exclude's roots, absolute generic paths

def is_excluded_path(path : string) : bool =>
    owning_root(to_generic_path(path), lint_exclude_roots) != "."

def is_skip_tree(path : string) : bool => is_build_tree(path) || is_excluded_path(path)

def scan_das_files(path : string; var files : array<string>; var cache : table<string; void?>; var skipped : int&) {
    let st = stat(path)
    return if (!st.is_valid)
    if (st.is_reg) {
        if (path |> ends_with(".das") && !cache |> key_exists(path)) {
            // extract filename from path
            let last_slash = max(rfind(path, "/"), rfind(path, "\\"))
            let fname = last_slash >= 0 ? slice(path, last_slash + 1) : path
            if (!is_skip_file(fname)) {
                cache |> insert(path, null)
                files |> push(path)
            } else {
                skipped++
            }
        }
        return
    }
    return if (!st.is_dir)
    fio::dir(path) $(name) {
        return if (name == "." || name == ".." || name |> starts_with("_") || is_skip_dir(name))
        let full = in_folder(path, name)
        let fst = stat(full)
        return if (!fst.is_valid)
        if (fst.is_dir) {
            return if (is_skip_tree(full))
            scan_das_files(full, files, cache, skipped)
        } elif (fst.is_reg && name |> ends_with(".das") && !cache |> key_exists(full)) {
            if (is_skip_file(name)) {
                skipped++
            } else {
                cache |> insert(full, null)
                files |> push(full)
            }
        }
    }
}

// LINT027's cap on one rule document, in lines.
let RULE_DOC_MAX_LINES = 300

// The .md basenames a `[docs] rule_docs_only = true` folder may carry: the folder's
// checklists (REVIEW.md and its routed companions) and its architecture doc (and companion
// splits). Everything else is a ledger, a plan or a note.
def is_rule_doc_name(name : string) : bool {
    return (name == "REVIEW.md" || name == "ARCHITECTURE.md"
        || name |> starts_with("REVIEW_") || name |> starts_with("ARCHITECTURE_"))
}

// A rule runs unless --disable names it, or --enable put the run in whitelist mode without it.
def rule_is_on(code : string; disabled_codes, enabled_codes : table<string>) : bool =>
    !key_exists(disabled_codes, code) && (empty(enabled_codes) || key_exists(enabled_codes, code))

// Directories under `path` the two tagged-or-present folder rules answer for: a folder whose
// OWN .lint_config sets rule_docs_only feeds LINT025, and any folder holding a rule document
// feeds LINT027's line gate. Folder property, no cascade - each directory answers for itself.
// Skip rules mirror scan_das_files so all passes see one tree.
def scan_docs_folders(path : string; want_rule_docs, want_doc_lines : bool;
                      var folders, line_folders : array<string>; var seen : table<string; void?>) {
    let st = stat(path)
    return if (!st.is_valid || !st.is_dir || seen |> key_exists(path))
    seen |> insert(path, null)
    if (want_rule_docs && rule_docs_only_at("{path}/.lint_config")) {
        folders |> push(path)
    }
    if (want_doc_lines && folder_holds_rule_doc(path)) {
        line_folders |> push(path)
    }
    fio::dir(path) $(name) {
        return if (name == "." || name == ".." || name |> starts_with("_") || is_skip_dir(name))
        let full = in_folder(path, name)
        let fst = stat(full)
        if (fst.is_valid && fst.is_dir && !is_skip_tree(full)) {
            scan_docs_folders(full, want_rule_docs, want_doc_lines, folders, line_folders, seen)
        }
    }
}

// One walk of the run's scan roots for the two folder-keyed rules - the tree is walked once
// however many of them are on, and not at all when none is.
def collect_docs_folders(roots : array<string>; want_rule_docs, want_doc_lines : bool;
                         var folders, line_folders : array<string>&) {
    return if (!want_rule_docs && !want_doc_lines)
    var seen : table<string; void?>
    for (root in roots) {
        scan_docs_folders(root, want_rule_docs, want_doc_lines, folders, line_folders, seen)
    }
    folders |> sort
    line_folders |> sort
}

// A folder holds a rule document when any of its own (non-recursive) .md files is one
def folder_holds_rule_doc(path : string) : bool {
    var docs : array<string>
    collect_folder_mds(path, true, docs)
    return !empty(docs)
}

// The .md files in `folder` (non-recursive) on one side of `is_rule_doc_name`: the strays
// LINT025 reports, or the rule documents LINT027 sizes.
def collect_folder_mds(folder : string; rule_docs : bool; var out : array<string>) {
    fio::dir(folder) $(name) {
        return if (name == "." || name == ".." || !(name |> ends_with(".md"))
                   || is_rule_doc_name(name) != rule_docs)
        let full = in_folder(folder, name)
        let fst = stat(full)
        if (fst.is_valid && fst.is_reg) {
            out |> push(full)
        }
    }
}

//! A folder pass's finding: ``message`` starts with its code;
//! ``line`` 0 when it is about the whole file.
def folder_issue(file : string; line : int; message : string) : LintIssue =>
    LintIssue(code = extract_lint_code(message), message = message, file = file, line = line,
              last_line = line)

// Folder-docs pass: one sweep per invocation over the folders the walk found armed.
// A ledger or plan parked beside shipped code is read by nobody and goes stale unnoticed,
// so a tagged folder admits rule documents only.
def run_rule_docs_pass(folders : array<string>) : array<LintIssue> {
    var found : array<LintIssue>
    for (folder in folders) {
        var inscope strays : array<string>
        collect_folder_mds(folder, false, strays)
        strays |> sort
        found |> push_from([for (md in strays); folder_issue(md, 0,
            "LINT025: stray .md beside shipped code - rule documents only (REVIEW*.md, " +
            "ARCHITECTURE*.md); ledgers and notes live at the module root, plan " +
            "documents stay out of the tree")])
    }
    return <- found
}

// The file extensions a backticked token in a rule document is read as a path by.
let RULE_DOC_PATH_EXTS <- [".das", ".md", ".rst", ".py", ".sh", ".cpp", ".h", ".hpp", ".ypp", ".cmake"]

// The phrases a checklist cites a neighbouring rule by position with; REVIEW_COMMON.md bans
// citing a rule by number, position or nickname, since rules are order-independent.
let POSITIONAL_HEADS <- ["the rule", "the gate list", "the list", "the clause", "the definition", "see"]   //! "the rules below" scopes a block; "the rule below" points at one

def is_word_byte(ch : int) : bool => is_alpha(ch) || is_number(ch) || ch == '_'

def line_cites_by_position(line : string) : bool {
    let low = to_lower(line)
    var hit = false
    peek_data(low) $(d) {
        for (h in POSITIONAL_HEADS) {
            var from = 0
            while (!hit) {
                let at = find(d, h, from)
                break if (at < 0)
                let after = at + length(h)
                let word_start = at == 0 || !is_word_byte(int(d[at - 1]))   //! "foresee below" is not "see below"
                hit = word_start && (starts_with(d, after, " above") || starts_with(d, after, " below"))
                from = at + 1
            }
        }
    }
    return hit
}

//! the scan root that holds `folder` (the folder itself, or an ancestor), else the working directory
def owning_root(folder : string; roots : array<string>) : string {
    for (root in roots) {
        return root if (folder == root || folder |> starts_with(in_folder(root, "")))
    }
    return "."
}

// A path a rule document cites resolves against the document's folder, then each ancestor up
// to the run's root, then the working directory - a checklist spells its own folder's files
// bare and the repo's with their root-relative prefix.
def rule_doc_path_resolves(folder, root, token : string) : bool {
    var dir = folder
    while (true) {
        return true if (stat(path_join(dir, token)).is_valid)
        break if (dir == root || dir == "." || dir == "/" || empty(dir))
        let up = dir_name(dir)
        break if (up == dir)
        dir = up
    }
    return stat(token).is_valid
}

def token_is_rule_doc_path(tok : string) : bool {
    return false if (tok |> starts_with(".") || tok |> starts_with("$") || tok |> starts_with("~") || tok |> starts_with("/"))
    for (ext in RULE_DOC_PATH_EXTS) {
        return true if (tok |> ends_with(ext))
    }
    return false
}

def token_is_test_cell(tok : string) : bool {
    return false if (!(tok |> starts_with("test_")))
    var underscores = 0
    for (ch in tok) {
        return false if (!is_word_byte(ch))
        underscores += ch == '_' ? 1 : 0
    }
    return underscores >= 2   //! `test_aot` is a binary; a cell is test_<subject>_<claim>
}

// Every file basename under `path`, `.github` included: a checklist spells a file of another
// tree by bare name, and the name resolves anywhere in the repo.
def collect_basenames(path : string; var out : table<string; void?>) {
    let st = stat(path)
    return if (!st.is_valid || !st.is_dir)
    fio::dir(path) $(name) {
        return if (name == "." || name == ".." || (is_skip_dir(name) && name != ".github"))
        let full = in_folder(path, name)
        let fst = stat(full)
        return if (!fst.is_valid)
        if (fst.is_dir) {
            return if (is_skip_tree(full))
            collect_basenames(full, out)
        } else {
            out |> insert(name, null)
        }
    }
}

def collect_file_def_names(text : string; var out : table<string; void?>) {
    peek_data(text) $(d) {
        var from = 0
        while (true) {
            let at = find(d, "def", from)
            break if (at < 0)
            from = at + length("def")
            var line_start = at   //! a `def` only counts at the head of its line - `// def test_gone` is a comment
            while (line_start > 0 && (int(d[line_start - 1]) == ' ' || int(d[line_start - 1]) == '\t')) {
                line_start --
            }
            continue if (line_start != 0 && int(d[line_start - 1]) != '\n')
            let eol = find(d, "\n", at)
            out |> insert(def_decl_name(slice(d, at, eol < 0 ? length(d) : eol)), null)
        }
    }
}

// Every function name under `path`, `_`-prefixed fixture files
// included: a checklist may name a cell its folder's shared fixture
// defines.
def collect_def_names(path : string; var out : table<string; void?>) {
    let st = stat(path)
    return if (!st.is_valid)
    if (st.is_reg) {
        return if (!(path |> ends_with(".das")))
        let text = fread(path)
        return if (empty(text))
        collect_file_def_names(text, out)
        return
    }
    return if (!st.is_dir)
    fio::dir(path) $(name) {
        return if (name == "." || name == ".." || is_skip_dir(name))
        let full = in_folder(path, name)
        return if (is_skip_tree(full))
        collect_def_names(full, out)
    }
}

// The backticked tokens of one line: a span's first whitespace-delimited word, spans carrying a
// wildcard or a placeholder dropped.
def backticked_tokens(line : string; var out : array<string>) {
    return if (empty(line))
    peek_data(line) $(d) {
        var from = 0
        while (true) {
            let open = find(d, "`", from)
            break if (open < 0)
            let close = find(d, "`", open + 1)
            break if (close < 0)
            from = close + 1
            var end = close
            let sp = find(d, " ", open + 1)
            if (sp > open + 1 && sp < close) {
                end = sp
            }
            continue if (end <= open + 1)
            var skip = false
            for (i in range(open + 1, end)) {
                let c = int(d[i])
                if (c == '*' || c == '<' || c == '{' || c == '|' || c == '?' || c == '[') {
                    skip = true
                    break
                }
            }
            continue if (skip)
            out |> push(slice(d, open + 1, end))
        }
    }
}

// Rule-document text passes: a checklist cites its neighbours by name, and a cite that stops
// resolving turns the rule into noise nobody can apply. LINT032 reports a checklist citing a
// rule by position; LINT033 a rule document naming a path or a test cell the tree no longer has.
def run_rule_doc_text_pass(folders : array<string>; roots : array<string>;
                           want_pos, want_names : bool) : array<LintIssue> {
    var found : array<LintIssue>
    var names : table<string; void?>
    var names_indexed = false
    for (folder in folders) {
        let root = owning_root(folder, roots)
        var inscope docs : array<string>
        collect_folder_mds(folder, true, docs)
        docs |> sort
        var cells : table<string; void?>
        var cells_indexed = false
        for (md in docs) {
            let is_checklist = base_name(md) |> starts_with("REVIEW")
            continue if (!is_checklist)
            var inscope lines <- fread(md) |> split("\n")
            for (line, i in lines, count()) {
                if (want_pos && line_cites_by_position(line)) {
                    found |> push(folder_issue(md, i + 1,
                        "LINT032: a checklist cites a rule by position (\"above\" / \"below\") - " +
                        "name what the rule binds instead; rules are order-independent"))
                }
                continue if (!want_names)
                var inscope toks : array<string>
                backticked_tokens(line, toks)
                for (tok in toks) {
                    if (token_is_rule_doc_path(tok)) {
                        continue if (rule_doc_path_resolves(folder, root, tok))
                        if (find(tok, "/") < 0) {
                            if (!names_indexed) {
                                if (empty(roots)) {
                                    collect_basenames(".", names)
                                }
                                for (r in roots) {
                                    collect_basenames(r, names)
                                }
                                names_indexed = true
                            }
                            continue if (names |> key_exists(tok))
                        }
                        found |> push(folder_issue(md, i + 1,
                            "LINT033: cited path `{tok}` does not resolve from {folder}, its " +
                            "tree, its ancestors or the working directory - the file moved " +
                            "or was renamed; fix the cite or drop it"))
                    } elif (token_is_test_cell(tok)) {
                        if (!cells_indexed) {
                            collect_def_names(folder, cells)
                            cells_indexed = true
                        }
                        if (!(cells |> key_exists(tok))) {
                            found |> push(folder_issue(md, i + 1,
                                "LINT033: cited test cell `{tok}` is defined by no .das under " +
                                "{folder} - the cell was renamed or removed; fix the cite or " +
                                "drop it"))
                        }
                    }
                }
            }
        }
    }
    return <- found
}

// Newline count, plus the last line when the file does not end in one.
def count_text_lines(text : string) : int {
    return 0 if (empty(text))
    var lines = 0
    var from = 0
    peek_data(text) $(d) {
        while (true) {
            let at = find(d, "\n", from)
            break if (at < 0)
            lines ++
            from = at + 1
        }
    }
    return from < length(text) ? lines + 1 : lines
}

// Folder-docs pass: a rule document nobody reads end to end has stopped being a contract, so a
// tagged folder's checklists and architecture docs are capped. The fix is always a companion
// split, never a trim - every criterion survives.
def run_doc_lines_pass(folders : array<string>) : array<LintIssue> {
    var found : array<LintIssue>
    for (folder in folders) {
        var inscope docs : array<string>
        collect_folder_mds(folder, true, docs)
        docs |> sort
        for (md in docs) {
            let lines = count_text_lines(fread(md))
            continue if (lines <= RULE_DOC_MAX_LINES)
            found |> push(folder_issue(md, 0,
                "LINT027: rule document exceeds {RULE_DOC_MAX_LINES} lines ({lines}) - split " +
                "it: ARCHITECTURE_<CONCERN>.md companions for architecture docs, routed " +
                "REVIEW_<KIND>.md companions for checklists"))
        }
    }
    return <- found
}

let NUMBERED_HEADING_WORDS <- ["step", "phase", "stage", "part", "section", "chapter"]
let NUMBER_CITE_WORDS <- ["row", "rows", "item", "items", "section", "rule", "step", "entry"]
let SECTION_SIGN = "\xC2\xA7"

def private digits_end(d : array<uint8> const implicit; from : int) : int {
    var at = from
    while (at < length(d) && is_number(int(d[at]))) {
        at ++
    }
    return at
}

def private digit_follows(d : array<uint8> const implicit; at : int) : bool {
    let num = skip_white_space(d, at)
    return num < length(d) && is_number(int(d[num]))
}

//! A letter right after the digits makes a title (`Stage 2D`).
def private word_then_number(d : array<uint8> const implicit; at : int;
                             words : array<string>) : bool {
    for (w in words) {
        let end = at + length(w)
        let spaced = end < length(d) && int(d[end]) == ' '
        if (spaced && starts_with(d, at, w) && digit_follows(d, end)) {
            let stop = digits_end(d, skip_white_space(d, end))
            return stop >= length(d) || !is_alpha(int(d[stop]))
        }
    }
    return false
}

//! A changelog's dotted version heading is a name, not a position.
def private title_is_numbered(d : array<uint8> const implicit; from : int;
                              changelog : bool) : bool {
    let n = length(d)
    var at = digits_end(d, from)
    return word_then_number(d, from, NUMBERED_HEADING_WORDS) if (at == from)
    var dotted = false
    while (at + 1 < n && int(d[at]) == '.' && is_number(int(d[at + 1]))) {
        at = digits_end(d, at + 1)
        dotted = true
    }
    return false if (dotted && changelog)
    if (!dotted && at < n && is_alpha(int(d[at]))) {
        at ++
    }
    if (at < n && (int(d[at]) == '.' || int(d[at]) == ')')) {
        at ++
    } elif (!dotted) {
        return false
    }
    return at < n && int(d[at]) == ' '
}

def private is_numbered_heading(line : string; changelog : bool) : bool {
    return false if (!starts_with(line, skip_white_space(line, 0), "#"))
    let low = to_lower(line)
    var hit = false
    peek_data(low) $(d) {
        let hashes = md_block_start(d)
        if (hashes >= 0 && int(d[hashes]) == '#') {
            let at = md_run_end(d, hashes)
            if (at - hashes <= 6 && at < length(d) && is_tab_or_space(int(d[at]))) {
                hit = title_is_numbered(d, skip_white_space(d, at), changelog)
            }
        }
    }
    return hit
}

def private backtick_run(d : array<uint8> const implicit; from, width : int) : int {
    var at = find(d, "`", from)
    while (at >= 0) {
        let end = md_run_end(d, at)
        return at if (end - at == width)
        at = find(d, "`", end)
    }
    return -1
}

//! Every inline code span becomes `?`; a span holding only a `.md`
//! name is unwrapped: a cite backticks its document.
def private outside_code_spans(line : string) : string {
    return line if (find(line, "`") < 0)
    return build_string() $(var w) {
        peek_data(line) $(d) {
            var from = 0
            var open = find(d, "`", 0)
            while (open >= 0) {
                let body = md_run_end(d, open)
                let close = backtick_run(d, body, body - open)
                if (close < 0) {
                    open = find(d, "`", body)
                    continue
                }
                write_string(w, d, from, open)
                let lo = skip_white_space(d, body)
                var hi = close
                while (hi > lo && is_white_space(int(d[hi - 1]))) {
                    hi --
                }
                let space = find(d, " ", lo)
                if (hi - lo > 3 && starts_with(d, hi - 3, ".md") && (space < 0 || space >= hi)) {
                    write_string(w, d, lo, hi)
                } else {
                    w |> write("?")
                }
                from = close + body - open
                open = find(d, "`", from)
            }
            write_string(w, d, from, length(d))
        }
    }
}

def private head_then_number(d : array<uint8> const implicit; head : string) : bool {
    var from = 0
    while (true) {
        let at = find(d, head, from)
        break if (at < 0)
        let starts_word = at == 0 || !is_word_byte(int(d[at - 1]))
        return true if (starts_word && digit_follows(d, at + length(head)))
        from = at + 1
    }
    return false
}

def private md_name_then_number(d : array<uint8> const implicit) : bool {
    let n = length(d)
    var from = 0
    while (true) {
        let dot = find(d, ".md", from)
        break if (dot < 0)
        from = dot + 1
        var at = dot + 3
        let named = dot > 0 && is_word_byte(int(d[dot - 1]))
        continue if (!named || (at < n && is_word_byte(int(d[at]))))
        if (starts_with(d, at, "'s")) {
            at += 2
        }
        if (at < n && int(d[at]) == ',') {
            at ++
        }
        let word = skip_white_space(d, at)
        continue if (word == at || word == n)
        let hash_number = int(d[word]) == '#' && word + 1 < n && is_number(int(d[word + 1]))
        return true if (hash_number || word_then_number(d, word, NUMBER_CITE_WORDS))
    }
    return false
}

def private line_cites_by_number(line : string) : bool {
    let low = to_lower(outside_code_spans(line))
    var hit = false
    peek_data(low) $(d) {
        let by_head = head_then_number(d, "sec.") || head_then_number(d, SECTION_SIGN)
        hit = by_head || md_name_then_number(d)
    }
    return hit
}

// Every .md under the roots, not only the rule documents: a section
// number shifts with every insert, so a numbered heading or a cite by
// number ends up naming whatever sits there today.
def run_doc_numbers_pass(mds : array<string>) : array<LintIssue> {
    var found : array<LintIssue>
    for (md in mds) {
        continue if (is_excluded_path(md))
        let upper = to_upper(base_name(md))
        let changelog = starts_with(upper, "CHANGE") || starts_with(upper, "RELEASE")
        var fence = ""
        var inscope lines <- fread(md) |> split("\n")
        for (line, i in lines, count()) {
            continue if (md_fenced_line(line, fence))
            if (is_numbered_heading(line, changelog)) {
                found |> push(folder_issue(md, i + 1,
                    "LINT036: heading carries a number - name the section instead: a number " +
                    "shifts with every insert, and a name stays true"))
            } elif (line_cites_by_number(line)) {
                found |> push(folder_issue(md, i + 1,
                    "LINT036: cites a section, a row or an item by number - cite it by name or " +
                    "by its \{#anchor\}: a number points at whatever sits there today"))
            }
        }
    }
    return <- found
}

// Forward direction: one finding per citation the shared scanner
// (`utils/common/arch_citations.das`) cannot resolve, in that
// scanner's words; "" when it does.
def private arch_citation_failure(file : string; c : ArchCitation; var docs : ArchDocs) : string {
    let reason = citation_failure_reason(docs, file, c)
    return empty(reason) ? "" : "LINT026: [arch] citation does not resolve - {reason} (\"{c.raw}\")"
}

// Both halves of the citation check in one walk: the .md files that declare anchors and the
// .das and C/C++ sources that may cite them. Same pruning as scan_das_files; `seen` folds
// nested roots.
def private scan_arch_folder(path : string; var mds, dases : array<string>; var seen : table<string; void?>) {
    return if (seen |> key_exists(path))
    seen |> insert(path, null)
    fio::dir(path) $(name) {
        return if (name == "." || name == ".." || name |> starts_with("_") || is_skip_dir(name))
        let full = in_folder(path, name)
        let fst = stat(full)
        return if (!fst.is_valid)
        if (fst.is_dir) {
            return if (is_skip_tree(full))
            scan_arch_folder(full, mds, dases, seen)
        } elif (fst.is_reg && name |> ends_with(".md")) {
            mds |> push(full)
        } elif (fst.is_reg && arch_cites_source(name) && !is_skip_file(name)) {
            dases |> push(full)
        }
    }
}

// One walk of the run's scan roots: every .md, which LINT026 and
// LINT036 both read, and the citing sources beside them, each list
// sorted.
def collect_arch_files(roots : array<string>; var mds, dases : array<string>&;
                       var seen : table<string; void?>&) {
    for (root in roots) {
        scan_arch_folder(root, mds, dases, seen)
    }
    mds |> sort
    dases |> sort
}

def private ancestor_docs(roots : array<string>; seen : table<string; void?>) : array<string> {
    var docs : array<string>
    var visited : table<string>
    for (root in roots) {
        var dir = dir_name(root)
        while (!empty(dir) && dir != "." && !key_exists(visited, dir)) {
            visited |> insert(dir)
            if (!key_exists(seen, dir)) {
                fio::dir(dir) $(name) {
                    let full = in_folder(dir, name)
                    if (name |> ends_with(".md") && stat(full).is_reg) {
                        docs |> push(full)
                    }
                }
            }
            let up = dir_name(dir)
            break if (up == dir)
            dir = up
        }
    }
    return <- docs
}

// The C/C++ sources under `path` the positional roots did not cover:
// a C++ pointer is not bound to its document's folder tree, so the
// reverse pass reads these as citers and reports nothing about them.
def private scan_cpp_citers(path : string; var out : array<string>;
                            var seen : table<string; void?>) {
    return if (seen |> key_exists(path))
    seen |> insert(path, null)
    fio::dir(path) $(name) {
        return if (name == "." || name == ".." || name |> starts_with("_") || is_skip_dir(name))
        let full = in_folder(path, name)
        let fst = stat(full)
        return if (!fst.is_valid)
        if (fst.is_dir) {
            return if (is_skip_tree(full))
            scan_cpp_citers(full, out, seen)
        } elif (fst.is_reg && is_cpp_source(name)) {
            out |> push(full)
        }
    }
}

// The C/C++ citers of every project the positional roots sit in,
// beyond the roots themselves; none when no document needs them.
def private cpp_citer_files(roots : array<string>; var seen : table<string; void?>;
                            wanted : bool) : array<string> {
    var files : array<string>
    return <- files if (!wanted)
    var projects : table<string>
    for (root in roots) {
        let project = arch_project_root(root)
        if (!empty(project)) {
            projects |> insert(project)
        }
    }
    for (project in keys(projects)) {
        for (croot in cpp_citer_roots(project)) {
            scan_cpp_citers(croot, files, seen)
        }
    }
    return <- files
}

// Every resolving citation the C++ homes make joins `cited`; a
// failure there is not the pass's to report.
def private cite_from_cpp_homes(files : array<string>; var docs : ArchDocs;
                                var cited : table<string>) {
    for (f in files) {
        let text = fread(f)
        continue if (empty(text) || find(text, ".md#") < 0)
        for (c in collect_arch_citations(f, text)) {
            continue if (empty(c.anchor) || !empty(citation_failure_reason(docs, f, c)))
            cited |> insert("{c.doc}#{c.anchor}")
        }
    }
}

// [arch] citation pass, both directions off one read of each file: forward reports every
// citation that does not resolve and every .das citation that resolves but sits inside a
// comment, reverse every anchor no citation names - an anchor is a
// promise that some code answers for the section, so an uncited one is either code that forgot
// to say so or a section that was never anyone's contract. The roots are read as ONE set (a
// daslib citer satisfies a module's anchor), each .md parsed once through the shared index.
// A folder pass like LINT025 - once per invocation, not once per file.
def run_arch_pass(roots, mds, dases : array<string>;
                  var seen : table<string; void?>&) : array<LintIssue> {
    let cpp_citers <- cpp_citer_files(roots, seen, !empty(mds))
    var found : array<LintIssue>
    var docs : ArchDocs
    var cited : table<string>
    for (f in dases) {
        let text = fread(f)
        continue if (empty(text) || (find(text, "arch") < 0 && find(text, ".md#") < 0))
        for (c in collect_arch_citations(f, text)) {
            let failure = arch_citation_failure(f, c, docs)
            if (!empty(failure)) {
                found |> push(folder_issue(f, c.line, failure))
            }
            continue if (empty(c.anchor))
            cited |> insert("{c.doc}#{c.anchor}")
        }
        continue if (!(f |> ends_with(".das")))
        for (c in collect_commented_arch_citations(f, text)) {
            continue if (!empty(citation_failure_reason(docs, f, c)))
            found |> push(folder_issue(f, c.line,
                "LINT026: [arch] citation sits inside a comment, where it annotates nothing " +
                "- move it into the declaration's annotation list, or name the section as " +
                "plain `<doc>.md#<anchor>` (\"{c.raw}\")"))
        }
    }
    cite_from_cpp_homes(cpp_citers, docs, cited)
    for (md in mds) {
        let text = fread(md)
        continue if (empty(text) || find(text, ".md#") < 0)
        for (c in collect_md_citations(md, text)) {
            let reason = citation_failure_reason(docs, c)
            if (!empty(reason)) {
                found |> push(folder_issue(md, c.line,
                    "LINT026: citation does not resolve - {reason} (\"{c.raw}\")"))
                continue
            }
            cited |> insert("{c.doc}#{c.anchor}")
        }
    }
    for (md in ancestor_docs(roots, seen)) {
        let text = fread(md)
        continue if (empty(text) || find(text, ".md#") < 0)
        for (c in collect_md_citations(md, text)) {
            if (empty(citation_failure_reason(docs, c))) {
                cited |> insert("{c.doc}#{c.anchor}")
            }
        }
    }
    for (md in mds) {
        let doc = arch_path(md)
        each_arch_anchor(docs, doc) $(a) {
            return if (cited |> key_exists("{doc}#{a.name}"))
            found |> push(folder_issue(md, a.line,
                "LINT026: anchor \{#{a.name}\} has no citation - cite it from the owning " +
                "code or from the rule document that leans on it, or strip the anchor to " +
                "demote the section to narrative"))
        }
    }
    return <- found
}

// Validates a rule code: ^(LINT|PERF|STYLE)\d{3}$. Returns true if shape matches.
def is_valid_rule_code(code : string) : bool {
    let n = length(code)
    return false if (n < 7 || n > 8)
    var prefix_len = 0
    if (code |> starts_with("LINT") || code |> starts_with("PERF")) {
        prefix_len = 4
    } elif (code |> starts_with("STYLE")) {
        prefix_len = 5
    } else {
        return false
    }
    let digits = slice(code, prefix_len)
    return false if (length(digits) != 3)
    var all_digits = true
    peek_data(digits) $(d) {
        for (c in d) {
            if (!is_number(int(c))) {
                all_digits = false
            }
        }
    }
    return all_digits
}

// Comma-split, strip, uppercase, validate. On bad token returns the bad token
// (caller emits error + exits); on success returns "" and dest is populated.
def normalize_rule_list(raw : array<string>; var dest : table<string>) : string {
    for (entry in raw) {
        var inscope parts <- entry |> split(",")
        for (p in parts) {
            let token = p |> strip |> to_upper
            continue if (empty(token))
            return token if (!is_valid_rule_code(token))
            dest |> insert(token)
        }
    }
    return ""
}

def set_skip_reason(file : string; lint_fixtures : bool; var result : LintResult) : bool {
    // --lint-fixtures lifts the `expect` skip; a lint-skip-file directive always wins
    let content_skip = lint_file_skip_reason(file, !lint_fixtures)
    if (!empty(content_skip)) {
        result.skip_reason = content_skip
        return true
    }
    // the lint tool's own rule fixtures violate rules BY DESIGN (warning-expectation
    // files carry no `expect` directive, so the content skip above misses them).
    // --lint-fixtures is how this tool's OWN tests ask to see those findings, so it
    // lifts this arm too; normalize() emits the platform's preferred separator.
    if (!lint_fixtures && (normalize(file) |> replace("\\", "/") |> find("utils/lint/tests/") >= 0
            || is_lint_fixture_name(base_name(file)))) {
        result.skip_reason = "(lint rule fixture)"
        return true
    }
    return false
}

def private file_nolint_codes(prog : ProgramPtr; base : table<string>) : table<string> {
    var merged : table<string>
    for (code in keys(base)) {
        merged |> insert(code)
    }
    add_module_rule_overrides(prog, merged)
    return <- merged
}

def private lint_policies(var cop : CodeOfPolicies; cop_overrides : array<string>; share : bool) {
    cop.ignore_shared_modules = !share
    cop.promote_shared_unoptimized = share
    cop.export_all = true
    cop.lint_check = true
    cop.no_optimizations = true
    cop.no_infer_time_folding = true
    cop.no_fold_unsafe = true
    apply_cop_overrides(cop, cop_overrides)
}

var lint_cache_dir = ""
//! this runner's semantic hash, written by the `lint_tool_hash` macro
//! once the globals are initialized; 0 where the macro did not run
var lint_tool_version = 0ul
var lint_cache_version = ""   //! what an entry records as its writer
var lint_shared_modules = false   //! the run's compiles promote and reuse the shared modules
def private apply_cop_overrides(var cop : CodeOfPolicies; cop_overrides : array<string>) : bool {
    var ok = true
    for (o in cop_overrides) {
        let refused = set_policy(cop, o)
        if (!empty(refused)) {
            to_log(LOG_ERROR, "error: --cop {o}: {refused}\n")
            ok = false
        }
    }
    return ok
}

def private resolve_cop_overrides(cfg : Config) : bool {
    var ok = true
    using() $(var probe : CodeOfPolicies) {
        ok = apply_cop_overrides(probe, cfg.cop)
    }
    return ok
}
var lint_cache_header = ""
var content_hashes : table<string; string>

//! The hash of ``path``'s bytes, ``-`` for a missing file; memoized for the run
def content_hash(path : string) : string {
    let known = content_hashes?[path] ?? ""
    return known if (!empty(known))
    var st : FStat
    let digest = stat(path, st) && st.is_reg ? "{hash(fread(path))}" : "-"
    content_hashes[path] = digest
    return digest
}

def sort_keys(tab : table<string>) : array<string> {
    var keys <- [for (k in keys(tab)); k]
    sort(keys)
    return <- keys
}

//! The modules the host was started without (`--disable-module X`
//! ahead of the script), sorted: a file that compiles with a module
//! and not without it is clean under one host and not the other,
//! so the cache keys on the set
def host_disabled_modules() : array<string> {
    var names : array<string>
    let args <- get_command_line_arguments()
    var i = 1
    while (i < length(args) && args[i] != "--") {
        let flag = args[i] == "--disable-module" || args[i] == "-disable-module"
        if (flag && i + 1 < length(args)) {
            names |> push(args[i + 1])
            i++
        }
        i++
    }
    sort(names)
    return <- names
}

//! The cache entry of ``file`` under these options: one per file and
//! option set, replaced on a re-lint, so the folder never outgrows
//! the tree
def lint_cache_entry(file : string; run_paranoid, run_perf, run_style, comment_hygiene, lint_fixtures, lint_excluded_paths : bool;
                     disabled_codes, enabled_codes : table<string>;
                     cop_overrides : array<string>) : string {
    content_hashes |> erase(file)
    if (empty(lint_cache_header)) {
        let config_env = has_env_variable("DAS_LINT_CONFIG_PATH") ? get_env_variable("DAS_LINT_CONFIG_PATH") : ""
        let modules = join(host_disabled_modules(), ",")
        lint_cache_header = "version {lint_cache_version} config {config_env} modules {modules}"
        mkdir_rec(lint_cache_dir)
    }
    let codes = "{join(sort_keys(disabled_codes), ",")}|{join(sort_keys(enabled_codes), ",")}"
    let flags = ("{run_paranoid}{run_perf}{run_style}{comment_hygiene}{lint_fixtures}"
        + "{lint_excluded_paths}{cop_overrides}")
    let key = "{normalize(file)}|{flags}|{codes}"
    return "{lint_cache_dir}/{hash(key)}"
}

//! True when ``entry`` was written under this config and every input it lists still has the content it was recorded with
def lint_cache_hit(entry : string) : bool {
    let text = fread(entry)
    return false if (empty(text))
    for (line, i in split(text, "\n"), count()) {
        if (i == 0) {
            return false if (line != lint_cache_header)
            continue
        }
        continue if (empty(line))
        let sp = find(line, " ")
        return false if (sp < 0 || content_hash(slice(line, sp + 1)) != slice(line, 0, sp))
    }
    return true
}

//! The inputs a clean lint of ``file`` depended on: every module source of ``program`` and every config that can steer it
def lint_cache_inputs(program : ProgramPtr; file : string) : array<string> {
    var inputs : array<string>
    program_for_each_module(program) $(m) {
        inputs |> push(string(m.fileName)) if (!empty(m.fileName))
    }
    inputs |> push_from(lint_configs_for(file))
    return <- inputs
}

def lint_cache_store(entry : string; inputs : array<string>) {
    publish_lint_cache_file(entry, build_string() $(var w) {
        w |> write("{lint_cache_header}\n")
        for (path in inputs) {
            w |> write("{content_hash(path)} {path}\n")
        }
    })
}

//! a missing prerequisite or an [extern] dlopen miss aborts the
//! compile first, so the first diagnostic alone decides the skip; a
//! name collision or a circular require, also error[20605], fails it
def private note_compile_failure(issue_str : string; var result : LintResult) {
    var first_diag = ""
    let err_start = find(issue_str, "error[")
    if (err_start >= 0) {
        first_diag = slice(issue_str, err_start, min(err_start + 240, length(issue_str)))
    }
    result.compile_errors = issue_str
    if (first_diag |> starts_with("error[20605]: missing prerequisite")) {
        result.skip_reason = "(missing prerequisite — install daspkg deps to lint)"
    } elif (find(first_diag, "can't load library") >= 0) {
        result.skip_reason = "(native library unavailable — install it to lint this file)"
    } else {
        result.failed = true
    }
}

//! True when the compile stopped on a `require` that took a shared
//! module of the run while it resolves to another file
def private shared_name_taken(result : LintResult) : bool {
    return (result.failed
        && find(result.compile_errors, "and the shared module this process loaded from '") >= 0)
}

//! One compile and lint of ``file``, its clean result stored under
//! ``entry``; with ``share`` the compile promotes the shared modules
//! it builds and takes the ones the run already promoted
def private lint_compile(file : string; run_paranoid, run_perf, run_style,
                         comment_hygiene, lint_excluded_paths : bool;
                         disabled_codes, enabled_codes : table<string>;
                         cop_overrides : array<string>; project, entry : string;
                         share : bool) : LintResult {
    var result = LintResult(file = file)
    var inputs : array<string>
    var inscope access <- make_file_access(project)
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            lint_policies(cop, cop_overrides, share)
            compile_file(file, access, unsafe(addr(mg)), cop) $(ok; program; issues) {
                if (!ok) {
                    note_compile_failure(string(issues), result)
                    return
                }
                inputs |> push_from(lint_cache_inputs(program, file)) if (!empty(entry))
                if (share) {
                    program_for_each_module(program) $(mod) {
                        return if (!mod.moduleFlags.promoted || empty(mod.fileName))
                        // builtin promotes under every policy
                        result.promoted_modules++ if (mod.name != "builtin")
                    }
                }
                let file_disabled <- file_nolint_codes(program, disabled_codes)
                if (run_paranoid) {
                    var paranoid_issues : array<LintIssue>
                    result.count += paranoid_collect_issues(program, paranoid_issues, file_disabled, enabled_codes)
                    result.issues |> push_from(paranoid_issues)
                }
                if (run_perf) {
                    var perf_issues : array<LintIssue>
                    result.count += perf_lint_collect_issues(program, perf_issues, file_disabled, enabled_codes)
                    result.issues |> push_from(perf_issues)
                }
                if (run_style) {
                    var style_issues : array<LintIssue>
                    result.count += style_lint_collect_issues(program, style_issues, file_disabled, enabled_codes, comment_hygiene)
                    result.issues |> push_from(style_issues)
                }
                if (run_paranoid && run_perf && run_style) {
                    var stale : array<LintIssue>
                    result.count += stale_nolint_collect(program, file, fread(file), disabled_codes, enabled_codes, stale)
                    result.issues |> push_from(stale)
                }
                result.compile_errors = lint_rule_panics(program)
                result.failed = !empty(result.compile_errors)
            }
        }
    }
    result.count -= drop_skipped_file_issues(file, result.issues)
    if (!lint_excluded_paths) {
        apply_path_excludes(result)
    }
    lint_cache_store(entry, inputs) if (!empty(inputs) && result.count == 0 && !result.failed && empty(result.skip_reason))
    return <- result
}

//! The lint of ``file``, from the cache when its entry stands. A file
//! that meets a shared module of the run under a name one of its own
//! modules has is linted again without sharing, so sharing changes no
//! file's status.
def lint_file(file : string; run_paranoid, run_perf, run_style,
              comment_hygiene, lint_fixtures, lint_excluded_paths : bool;
              disabled_codes, enabled_codes : table<string>; cop_overrides : array<string>;
              project : string = "") : LintResult {
    var result = LintResult(file = file)
    if (set_skip_reason(file, lint_fixtures, result)) {
        return <- result
    }
    let entry = (!empty(lint_cache_dir) && empty(project)
        ? lint_cache_entry(file, run_paranoid, run_perf, run_style,
            comment_hygiene, lint_fixtures, lint_excluded_paths,
            disabled_codes, enabled_codes, cop_overrides) : "")
    if (!empty(entry) && lint_cache_hit(entry)) {
        result.cached = true
        return <- result
    }
    var linted <- lint_compile(file, run_paranoid, run_perf, run_style, comment_hygiene,
        lint_excluded_paths, disabled_codes, enabled_codes, cop_overrides, project, entry,
        lint_shared_modules)
    if (shared_name_taken(linted)) {
        delete linted
        linted <- lint_compile(file, run_paranoid, run_perf, run_style, comment_hygiene,
            lint_excluded_paths, disabled_codes, enabled_codes, cop_overrides, project, entry,
            false)
    }
    return <- linted
}

def lint_file_fixing(file : string; run_paranoid, run_perf, run_style,
                     comment_hygiene, lint_fixtures,
                     lint_excluded_paths : bool;
                     disabled_codes, enabled_codes : table<string>; cop_overrides : array<string>;
                     fix : bool; project : string = "") : LintResult {
    var result <- lint_file(file, run_paranoid, run_perf, run_style,
        comment_hygiene, lint_fixtures, lint_excluded_paths,
        disabled_codes, enabled_codes, cop_overrides, project)
    return <- result if (!fix || result.failed || !empty(result.skip_reason))
    var fixed = 0
    var rows : array<string>
    let max_passes = 8
    for (_ in range(max_passes)) {
        var after <- lint_fix_pass(file, result, run_paranoid, run_perf, run_style,
                                   comment_hygiene, lint_fixtures, lint_excluded_paths,
                                   disabled_codes, enabled_codes, cop_overrides, project)
        let applied = after.fixed
        rows |> push_from(after.fixed_rows)
        delete result
        result <- after
        fixed += applied
        break if (applied == 0)
    }
    result.fixed = fixed
    result.fixed_rows <- rows
    return <- result
}

//! One --fix pass over ``file``: applies the fixes ``result``
//! carries, drops each that breaks the compile, and re-lints;
//! ``fixed`` counts the edits applied.
def private fixed_finding_rows(text : string; issue : LintIssue) : array<string> {
    var rows <- [format_issue(issue)]
    rows |> push_from([for (row in fix_diff(text, issue.fix)); "  {row}"])
    return <- rows
}

def lint_fix_pass(file : string; result : LintResult; run_paranoid, run_perf, run_style,
                  comment_hygiene, lint_fixtures, lint_excluded_paths : bool;
                  disabled_codes, enabled_codes : table<string>; cop_overrides : array<string>;
                  project : string = "") : LintResult {
    var fixable <- [for (issue in result.issues); issue; where issue.fix.line > 0
        && (empty(issue.file) || normalize(issue.file) == normalize(file))]
    var fixes <- [for (issue in fixable); issue.fix]
    if (empty(fixes)) {
        var same := result
        same.fixed = 0
        same.fixed_rows |> clear()
        return <- same
    }
    let original = fread(file)
    var patched = apply_lint_fixes(original, fixes)
    fwrite(file, patched.text)
    var after <- lint_file(file, run_paranoid, run_perf, run_style,
        comment_hygiene, lint_fixtures, lint_excluded_paths,
        disabled_codes, enabled_codes, cop_overrides, project)
    var kept_idx <- [for (k in range(length(fixes))); k]
    if (after.failed || !empty(after.skip_reason)) {
        kept_idx |> clear()
        var kept : array<LintFix>
        kept |> reserve(length(fixes))
        for (f, k in fixes, count()) {
            kept |> push(f)
            kept_idx |> push(k)
            patched = apply_lint_fixes(original, kept)
            fwrite(file, patched.text)
            delete after
            after <- lint_file(file, run_paranoid, run_perf, run_style,
                comment_hygiene, lint_fixtures, lint_excluded_paths,
                disabled_codes, enabled_codes, cop_overrides, project)
            if (after.failed || !empty(after.skip_reason)) {
                kept |> pop()
                kept_idx |> pop()
            }
        }
        patched = apply_lint_fixes(original, kept)
        fwrite(file, patched.text)
        delete after
        after <- lint_file(file, run_paranoid, run_perf, run_style,
            comment_hygiene, lint_fixtures, lint_excluded_paths,
            disabled_codes, enabled_codes, cop_overrides, project)
    }
    after.fixed = patched.applied
    let kept_fixes <- [for (k in kept_idx); fixes[k]]
    for (sp in applied_lint_fix_spans(original, kept_fixes)) {
        after.fixed_rows |> push_from(fixed_finding_rows(original, fixable[kept_idx[sp.z]]))
    }
    return <- after
}

// .lint_config [paths] excludes filter findings at REPORT time only - the compile
// still ran (generic instantiation + nolint consumption stay whole-tree honest)
def apply_path_excludes(var result : LintResult) {
    return if (empty(result.issues))
    var kept : array<LintIssue>
    for (issue in result.issues) {
        if (is_lint_path_excluded(empty(issue.file) ? result.file : issue.file)) {
            result.excluded ++
        } else {
            kept |> push(issue)
        }
    }
    if (result.excluded > 0) {
        delete result.issues
        result.issues <- kept
        result.count = length(result.issues)
    }
}

def private promoted_suffix(result : LintResult) : string =>
    lint_shared_modules ? " (promoted {result.promoted_modules})" : ""

// Print a single LintResult in the user-facing format. Shared by serial and
// parallel paths; per-file output matches, though serial mode appends its
// LINT019 findings as a trailing block while parallel reports them inline.
def print_result(result : LintResult; quiet, silent : bool) {
    if (result.fixed > 0) {
        print("FIXED {result.file} ({result.fixed})\n")
        if (!silent) {
            for (row in result.fixed_rows) {
                print("  {row}\n")
            }
        }
    }
    if (!empty(result.skip_reason)) {
        if (!quiet) {
            print("SKIP {result.file} {result.skip_reason}\n")
        }
        return
    }
    if (result.failed) {
        print("FAIL {result.file}\n")
        if (!empty(result.compile_errors)) {
            print("  {result.compile_errors}\n")
        }
        if (result.count > 0) {
            print(build_string() $(var w) {
                write_deduped(w, result.issues, "  ", !silent)
            })
        }
    } elif (result.count > 0) {
        print("WARN {result.file} ({result.count}){promoted_suffix(result)}\n")
        print(build_string() $(var w) {
            write_deduped(w, result.issues, "  ", !silent)
        })
    } elif (!quiet) {
        let line = (result.cached ? "CACHED {result.file}"
            : "PASS {result.file}{promoted_suffix(result)}")
        print("{line}\n")
    }
}

// Read a newline-delimited paths file (blanks and `#` comments skipped).
def read_paths_from(path : string; var out : array<string>) : bool {
    let text = fread(path)
    return false if (empty(text))
    let lines <- text |> split("\n")
    for (line in lines) {
        let trimmed = line |> strip
        continue if (empty(trimmed) || trimmed |> starts_with("#"))
        out |> push(trimmed)
    }
    return true
}

// Each compile_file leaves AST/module residue only the GC can reclaim - on a
// whole-tree run that grows to gigabytes. Collect every N files (needs `options gc`).
let COLLECT_EVERY = 100

[unsafe_heap_collect]
def maybe_collect(var since_collect : int&) {
    since_collect ++
    if (since_collect >= COLLECT_EVERY) {
        since_collect = 0
        // a JIT'd context cannot collect - the run stays grow-only there
        if (!jit_enabled()) {
            unsafe(heap_collect(true, false))
        }
    }
}

// Worker entry: lint every file in `paths`, emit one JSON-wrapped
// LintResult per file between `##lint##\n` markers. Caller (driver)
// parses the stream and aggregates.
[unsafe_heap_collect]
def run_worker(paths : array<string>; run_paranoid, run_perf, run_style,
               comment_hygiene, lint_fixtures, lint_excluded_paths : bool;
               disabled_codes, enabled_codes : table<string>; cop_overrides : array<string>;
               fix : bool; project : string = "") {
    var since_collect = 0
    var inscope order <- lint_order(paths)
    for (idx in order) {
        let result = lint_file_fixing(paths[idx], run_paranoid, run_perf,
            run_style, comment_hygiene, lint_fixtures, lint_excluded_paths,
            disabled_codes, enabled_codes, cop_overrides, fix, project)
        print("{JSON_PREFIX}{write_json(JV(result))}\n{JSON_PREFIX}")
        maybe_collect(since_collect)
    }
}

// Worker argv: spawn prefix + `--paths-from <chunk>` + the driver's pass/filter flags.
def build_worker_argv(spawn_prefix : array<string>; chunk_path : string; cfg : Config) : array<string> {
    var argv : array<string>
    argv |> reserve(length(spawn_prefix) + 14)
    argv |> push_from(spawn_prefix)
    argv |> push("--")
    argv |> push("--paths-from")
    argv |> push(chunk_path)
    if (cfg.quiet) {
        argv |> push("--quiet")
    }
    if (cfg.no_shared_modules) {
        argv |> push("--no-shared-modules")
    }
    if (cfg.comment_hygiene) {
        argv |> push("--comment-hygiene")
    }
    if (cfg.lint_fixtures) {
        argv |> push("--lint-fixtures")
    }
    if (cfg.lint_excluded_paths) {
        argv |> push("--lint-excluded-paths")
    }
    if (cfg.fix) {
        argv |> push("--fix")
    }
    if (cfg.no_cache) {
        argv |> push("--no-cache")
    }
    argv |> push("--cache-dir")
    argv |> push(cfg.cache_dir)
    if (cfg.paranoid_only) {
        argv |> push("--paranoid-only")
    }
    if (cfg.perf_only) {
        argv |> push("--perf-only")
    }
    if (cfg.style_only) {
        argv |> push("--style-only")
    }
    if (!empty(cfg.disable)) {
        argv |> push("--disable")
        argv |> push(cfg.disable |> join(","))
    }
    if (!empty(cfg.enable)) {
        argv |> push("--enable")
        argv |> push(cfg.enable |> join(","))
    }
    if (!empty(cfg.project)) {
        argv |> push("--project={cfg.project}")
    }
    for (o in cfg.cop) {
        argv |> push("--cop")
        argv |> push(o)
    }
    return <- argv
}

// Driver: chunk files, write per-chunk paths-from tempfiles, spawn N
// workers via parallel_workers::run_chunk_workers, parse JSON-marker
// blocks back into LintResult records. Returns the flat result list
// (caller sorts).
def run_parallel_lint(files : array<string>; cfg : Config) : array<LintResult> {
    var results : array<LintResult>
    let n = parallel_workers::compute_worker_count(length(files), cfg.workers)
    let chunks <- parallel_workers::chunk_files(files, n)
    let n_chunks = length(chunks)

    let spawn_prefix <- parallel_workers::spawn_argv_prefix()
    if (length(spawn_prefix) < 2) {
        // fail hard: returning empty results here would print a clean summary and exit 0 with nothing linted
        panic("--workers requires `daslang main.das` invocation ({length(spawn_prefix)} argv entries)")
    }
    let tag = "{ref_time_ticks()}"
    var tmperr : string
    let tmpdir = temp_directory(tmperr)
    if (!empty(tmperr)) {
        to_log(LOG_ERROR, "error: cannot resolve temp directory: {tmperr}\n")
        return <- results
    }

    var chunk_paths : array<string>
    chunk_paths |> reserve(n_chunks)
    var argvs : array<array<string>>
    argvs |> reserve(n_chunks)
    for (k in range(n_chunks)) {
        let cp = "{tmpdir}/lint-paths-{tag}-{k}.txt"
        // Push the path BEFORE attempting to write so the cleanup loop
        // sweeps it even on a partial-write or future fopen-semantic
        // change where fopen creates the file but `fw` becomes null
        // before our write block runs. Extra remove() of a non-existent
        // file is a no-op.
        chunk_paths |> push(cp)
        var write_ok = false
        fopen(cp, "wb") $(fw) {
            if (fw == null) return
            write_ok = true
            for (entry in chunks[k]) {
                fw |> fprint("{entry}\n")
            }
        }
        if (!write_ok) {
            for (p in chunk_paths) {
                remove(p)
            }
            to_log(LOG_ERROR, "error: could not write chunk file {cp}\n")
            return <- results
        }
        var inscope argv <- build_worker_argv(spawn_prefix, cp, cfg)
        argvs |> emplace(argv)
    }

    if (!cfg.quiet && !cfg.json) {
        print("Linting {length(files)} file(s) across {n_chunks} worker(s)...\n\n")
    }

    let chunk_results <- parallel_workers::run_chunk_workers(argvs)
    for (cr in chunk_results) {
        parse_worker_output(cr, results)
    }

    for (p in chunk_paths) {
        remove(p)
    }

    return <- results
}

// Parse one worker's stdout — alternating JSON_PREFIX-delimited blocks — into LintResult records.
def parse_worker_output(cr : parallel_workers::ChunkResult; var results : array<LintResult>) : void {
    if (cr.exit_code != 0) {
        results |> emplace(LintResult(file = "worker {cr.index}",
            failed = true,
            compile_errors = "exit code {cr.exit_code}\n{cr.stdout}"))
    }
    // Normalize CRLF → LF: on Windows the popen pipe text-mode reader
    // translates child `\n` to `\r\n`, which prevents `split(JSON_PREFIX)`
    // (which ends in `\n`) from finding the markers. Strip the trailing
    // `\r` from each split-on-LF segment, then re-join with LF.
    let normalized = cr.stdout |> split("\r\n") |> join("\n")
    let pieces <- normalized |> split(JSON_PREFIX)
    // Stream emits <PREFIX><json><PREFIX> per file. Splitting on the
    // marker yields odd-indexed pieces as JSON, even-indexed as
    // outside-marker text (compile_file chatter, blank). Indexing
    // by parity is robust to pre/post-marker stdout from the child.
    for (i in range(length(pieces))) {
        continue if (i % 2 == 0)
        let piece = pieces[i]
        continue if (empty(piece |> strip))
        var jerr : string
        let jv = piece |> read_json(jerr)
        if (jv == null) {
            to_log(LOG_ERROR, "error: worker {cr.index} emitted invalid JSON: {jerr}\n")
            continue
        }
        let lr <- from_JV(jv, type<LintResult>)
        results |> push_clone(lr)
    }
}

// CLI --disable/--enable → code tables, layered with repo policy (default-off rules + .lint_config).
// Prints the error and returns false on an invalid rule code.
def resolve_rule_filters(cfg : Config; var disabled_codes : table<string>&; var enabled_codes : table<string>&) : bool {
    let dis_bad = normalize_rule_list(cfg.disable, disabled_codes)
    if (!empty(dis_bad)) {
        to_log(LOG_ERROR, "error: invalid rule code \"{dis_bad}\" in --disable"
            + " (expected LINT|PERF|STYLE + 3 digits)\n")
        return false
    }
    let en_bad = normalize_rule_list(cfg.enable, enabled_codes)
    if (!empty(en_bad)) {
        to_log(LOG_ERROR, "error: invalid rule code \"{en_bad}\" in --enable"
            + " (expected LINT|PERF|STYLE + 3 digits)\n")
        return false
    }
    // Layer repo-wide policy on top of CLI flags: default-off rules + .lint_config.
    // Skipped under --enable (whitelist mode) so the user's explicit pick wins.
    if (empty(enabled_codes)) {
        seed_default_disabled(disabled_codes)
        load_lint_config(disabled_codes)
    }
    return true
}

// Driver-mode positionals → sorted .das file list, plus the folder-docs pass's scan roots
// (`dirs`: directory positionals, and each file positional's folder). Returns a process
// exit code, or -1 to proceed.
def collect_input_files(var files : array<string>&; var dirs : array<string>&) : int {
    let cli_args <- get_user_args()
    let paths <- collect_positional_args(cli_args,
        get_command_info(type<Config>))
    if (empty(paths)) {
        print("Error: no files or directories specified\n\n")
        return print_lint_help(1)
    }
    var cache : table<string; void?>
    var skipped = 0
    for (p in paths) {
        // absolutize: module identity is spelling-sensitive — a relative root file registers
        // same-dir requires under a relative key while module-mount-routed requires register
        // absolute, tripping error 20605 "several modules with the same name" (e.g. dasPEG)
        let full = get_full_file_name(p)
        let target = empty(full) ? p : replace(full, "\\", "/")
        continue if (is_excluded_path(target))
        let st = stat(target)
        if (st.is_valid && st.is_dir) {
            dirs |> push(target)
        } elif (st.is_valid) {
            // a file positional arms its folder too - the PR lint shape passes changed
            // files one by one, and LINT025 must not go silent there
            dirs |> push(dir_name(target))
        }
        scan_das_files(target, files, cache, skipped)
    }
    if (empty(files) && empty(dirs)) {
        // All inputs were intentionally skipped (e.g. builtin.das) -- success.
        // Distinguishes a clean "nothing to lint" from a genuine "no .das at the
        // given path", which still errors. A directory root proceeds even with no
        // .das under it: the folder-docs pass still owes its verdict.
        return 0 if (skipped > 0)
        print("Error: no .das files found\n")
        return 1
    }
    // Sort so output is deterministic across runs (filesystem traversal
    // order varies by FS) and matches parallel mode byte-for-byte.
    files |> sort
    return -1
}

def tally_result(result : LintResult; var totals : LintTotals&) : void {
    totals.excluded += result.excluded
    if (!empty(result.skip_reason)) {
        totals.skipped++
    } elif (result.failed) {
        totals.errors++
    } elif (result.count > 0) {
        totals.issues += result.count
        totals.fixable += count_fixable(result.issues)
    }
}

def count_fixable(issues : array<LintIssue>) : int {
    var n = 0
    for (issue in issues) {
        n += issue.fix.line > 0 ? 1 : 0
    }
    return n
}

// Folder policy, not file policy: the three folder rules answer for the run's scan ROOTS rather
// than its file list, so they run once per invocation, in both driver modes. Returns the
// combined finding count.
def run_folder_passes(docs_roots : array<string>;
                      disabled_codes, enabled_codes : table<string>) : array<LintIssue> {
    let want_rule_docs = rule_is_on("LINT025", disabled_codes, enabled_codes)
    let want_arch = rule_is_on("LINT026", disabled_codes, enabled_codes)
    let want_doc_lines = rule_is_on("LINT027", disabled_codes, enabled_codes)
    let want_pos = rule_is_on("LINT032", disabled_codes, enabled_codes)
    let want_names = rule_is_on("LINT033", disabled_codes, enabled_codes)
    let want_numbers = rule_is_on("LINT036", disabled_codes, enabled_codes)
    var rule_docs_folders, line_folders : array<string>
    collect_docs_folders(docs_roots, want_rule_docs, want_doc_lines || want_pos || want_names, rule_docs_folders, line_folders)
    var mds, dases : array<string>
    var arch_seen : table<string; void?>
    if (want_arch || want_numbers) {
        collect_arch_files(docs_roots, mds, dases, arch_seen)
    }
    var found : array<LintIssue>
    if (want_rule_docs) {
        found |> push_from(run_rule_docs_pass(rule_docs_folders))
    }
    if (want_arch) {
        found |> push_from(run_arch_pass(docs_roots, mds, dases, arch_seen))
    }
    if (want_doc_lines) {
        found |> push_from(run_doc_lines_pass(line_folders))
    }
    if (want_pos || want_names) {
        found |> push_from(run_rule_doc_text_pass(line_folders, docs_roots, want_pos, want_names))
    }
    if (want_numbers) {
        found |> push_from(run_doc_numbers_pass(mds))
    }
    return <- found
}

// Prints the summary block; returns the process exit code (0 clean, 1 errors, 2 issues).
def print_summary(files_count : int; totals : LintTotals; quiet, fix : bool) : int {
    if (quiet && totals.issues == 0 && totals.errors == 0) return 0
    print("\n--- Summary ---\n")
    let skip_part = totals.skipped > 0 ? ", {totals.skipped} skipped" : ""
    let excl_part = totals.excluded > 0 ? ", {totals.excluded} excluded by path policy" : ""
    print("{files_count} files, {totals.issues} issue(s), {totals.errors} " +
        "error(s){skip_part}{excl_part}\n")
    if (totals.fixable > 0 && fix) {
        print("{totals.fixable} fix(es) left unapplied - each breaks the compile; " +
            "apply them by hand\n")
    } elif (totals.fixable > 0) {
        print("{totals.fixable} issue(s) can be fixed inline - run lint with --fix to apply them\n")
    }
    return lint_exit_code(totals)
}

//! 1 when a file failed to compile, 2 when there are findings,
//! else 0.
def lint_exit_code(totals : LintTotals) : int => totals.errors > 0 ? 1 : (totals.issues > 0 ? 2 : 0)

// --help / bad-argv banner. Returns the process exit code so main stays a dispatcher.
def print_lint_help(rc : int) : int {
    if (rc == 0) {
        print("Unified lint checker for daslang files.\n")
        print("Runs paranoid, performance, and style lint passes with recursive directory scanning.\n\n")
    }
    print_help(get_command_info(type<Config>), "utils/lint/main.das")
    if (rc == 0) {
        print("\nPositional arguments: one or more files or directories to lint.\n")
    }
    return rc
}

struct private RequireNode {
    id : int
    before : table<int>
}

//! the files' indices in require order - a module ahead of every
//! file that requires it. A file's compile promotes the shared
//! modules it requires, and a module promoted before its own compile
//! would collide with it, so each file lints before anything that
//! requires it. A require names a file by the file's name (the module
//! it declares is that name wherever the compiler resolves it), the
//! first file keeps a repeated name, and a name no file of the set
//! carries is left to the compiler
def private require_order(files : array<string>) : array<int> {
    var name_of : table<string; int>
    for (file, i in files, count()) {
        let name = module_group_module_name(file)
        if (!key_exists(name_of, name)) {
            name_of[name] = i
        }
    }
    var nodes : array<RequireNode>
    nodes |> reserve(length(files))
    for (file, i in files, count()) {
        var node <- RequireNode(id = i)
        for (path in das_requires(file)) {
            let j = name_of?[module_group_module_name(path)] ?? -1
            node.before |> insert(j) if (j >= 0 && j != i)
        }
        nodes |> emplace(node)
    }
    return <- release_order(nodes)
}

//! Kahn's walk over `nodes`, a node free once nothing it waits on is
//! left; a cycle (a require the sources spell and the compiler never
//! takes; a true one compiles nowhere) releases the lowest index left
def private release_order(var nodes : array<RequireNode>) : array<int> {
    var order : array<int>
    order |> reserve(length(nodes))
    while (!empty(nodes)) {
        var pick = 0
        for (node, k in nodes, count()) {
            if (empty(node.before)) {
                pick = k
                break
            }
        }
        let id = nodes[pick].id
        nodes |> erase(pick)
        for (other in nodes) {
            other.before |> erase(id)
        }
        order |> push(id)
    }
    return <- order
}

//! the order a run lints `files` in: the require order under sharing,
//! the given one without
def private lint_order(files : array<string>) : array<int> =>
    <- lint_shared_modules ? require_order(files) : [for (i in range(length(files))); i]

def private configure_lint(cfg : Config) {
    // a run no version names caches nothing: a `-jit` run of the script,
    // which the `lint_tool_hash` macro leaves alone, is one
    if (is_standalone_exe()) {
        lint_cache_version = standalone_lint_version()
    } elif (lint_tool_version != 0ul) {
        lint_cache_version = "{lint_tool_version}"
    }
    lint_cache_dir = cfg.no_cache || empty(lint_cache_version) ? "" : cfg.cache_dir
    if (is_standalone_exe() && !empty(lint_cache_dir)) {
        // the version check `lint_tool_hash` does while the runner
        // compiles; a standalone exe never compiles, so it runs here
        reset_lint_cache_in(lint_cache_dir, lint_cache_version)
    }
    lint_shared_modules = !cfg.no_shared_modules && empty(cfg.project)
    lint_exclude_roots |> reserve(length(cfg.exclude))
    for (x in cfg.exclude) {
        let full = get_full_file_name(x)
        lint_exclude_roots |> push(
            to_generic_path(empty(full) ? x : full))
    }
}

//! Lints ``files`` - on workers when there are enough - and prints
//! each file's result as it lands unless ``cfg.json`` asks for the
//! one JSON document at the end.
def lint_files(files : array<string>; cfg : Config; run_paranoid, run_perf, run_style : bool;
               disabled_codes, enabled_codes : table<string>) : LintJson {
    var report : LintJson
    let quiet = cfg.quiet || cfg.json

    if (parallel_workers::should_parallelize(length(files), cfg.workers)) {
        var results <- run_parallel_lint(files, cfg)
        // Sort by file path so output is deterministic across worker counts.
        sort(results, cmp_by(_.file))
        for (result in results) {
            if (!cfg.json) {
                print_result(result, cfg.quiet, cfg.silent)
            }
            tally_result(result, report.totals)
        }
        if (cfg.json) {
            report.results <- results
        }
    } else {
        if (!quiet) {
            print("Linting {length(files)} file(s)...\n\n")
        }
        var since_collect = 0
        var inscope order <- lint_order(files)
        for (idx in order) {
            let file = files[idx]
            if (!quiet) {
                print("checking {file}...\n")
            }
            var result <- lint_file_fixing(file, run_paranoid, run_perf, run_style,
                cfg.comment_hygiene, cfg.lint_fixtures, cfg.lint_excluded_paths, disabled_codes,
                enabled_codes, cfg.cop, cfg.fix, cfg.project)
            tally_result(result, report.totals)
            if (cfg.json) {
                report.results |> emplace(result)
            } else {
                print_result(result, cfg.quiet, cfg.silent)
            }
            maybe_collect(since_collect)
        }
    }

    return <- report
}

//! Prints the JSON document, or the folder findings and the summary;
//! returns the exit code.
def print_report(report : LintJson; files_count : int; cfg : Config) : int {
    if (cfg.json) {
        print("{write_json(JV(report))}\n")
        return lint_exit_code(report.totals)
    }
    for (issue in report.folder_issues) {
        let at = issue.line > 0 ? "{issue.file}:{issue.line}" : issue.file
        print("{at}: {issue.message}\n")
    }
    return print_summary(files_count, report.totals, cfg.quiet, cfg.fix)
}

[export, unsafe_heap_collect, lint_tool_entry]
def main() : int {
    var r <- parse_args(type<Config>)
    if (r |> is_err) {
        to_log(LOG_ERROR, "error: {r |> unwrap_err}\n\n")
        return print_lint_help(1)
    }
    let cfg <- r |> move_unwrap
    if (cfg.help) {
        return print_lint_help(0)
    }
    let any_only = cfg.paranoid_only || cfg.perf_only || cfg.style_only
    let run_paranoid = !any_only || cfg.paranoid_only
    let run_perf = !any_only || cfg.perf_only
    let run_style = !any_only || cfg.style_only

    var disabled_codes, enabled_codes : table<string>
    let filters_ok = resolve_rule_filters(cfg, disabled_codes, enabled_codes)
    if (!filters_ok || !resolve_cop_overrides(cfg)) return 1
    configure_lint(cfg)

    // Worker mode: lint a pre-resolved list from a paths-from file and emit
    // JSON-wrapped results. No banner, no summary, no exit-code derivation.
    if (!empty(cfg.paths_from)) {
        var paths : array<string>
        if (!read_paths_from(cfg.paths_from, paths)) {
            to_log(LOG_ERROR, "error: cannot read paths-from file: {cfg.paths_from}\n")
            return 1
        }
        run_worker(paths, run_paranoid, run_perf, run_style,
            cfg.comment_hygiene, cfg.lint_fixtures, cfg.lint_excluded_paths,
            disabled_codes, enabled_codes, cfg.cop, cfg.fix, cfg.project)
        return 0
    }

    // Driver mode: scan positional paths, collect file list.
    var files, docs_roots : array<string>
    let collect_rc = collect_input_files(files, docs_roots)
    if (collect_rc >= 0) return collect_rc

    var report <- lint_files(files, cfg, run_paranoid, run_perf, run_style, disabled_codes,
                             enabled_codes)
    report.folder_issues <- run_folder_passes(docs_roots, disabled_codes, enabled_codes)
    report.totals.issues += length(report.folder_issues)
    return print_report(report, length(files), cfg)
}
