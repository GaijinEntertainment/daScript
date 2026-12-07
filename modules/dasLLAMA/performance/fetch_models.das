options gen2
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options indenting = 4
options _dasllama_internal = true

// fetch_models — the fetch/verify driver over the provenance view (BRINGUP.md §2). The data
// lives in model_specs.das (the model-set table) and profile_common's asr_catalog;
// models_provenance renders both, and the walk takes the test fixtures (test_fixtures) beside
// them. Per carrier: the exact HF source (revision-pinned where
// upstream re-uploads bit-different files under the same name), canonical bytes + sha256, and
// the on-box conversion recipe for the files no registry serves. Verify is the default;
// --fetch downloads what is absent. Roots
// come from the usual env: DASLLAMA_MODELS_DIR ("llm") and WHISPER_CPP_MODELS ("whisper" —
// point it at the llm dir to keep ONE dir per box). A file lands at its entry's name under its
// root, the path the tests open: the TTS files and their oracle folders at the top of the models
// dir, a folder only where the name carries one. Under --run the list is a test run's: the model
// files the runner's census (run.das --list-missing) names that the models directory lacks, each
// put under that directory, a fetched row's absent companions beside it, a plan printed first.
//   bin/daslang modules/dasLLAMA/performance/fetch_models.das -- [--fetch] [--dry-run] [-o <substr>]
//   bin/daslang modules/dasLLAMA/performance/fetch_models.das -- --run "--area llm" [--fetch]

require daslib/clargs
require daslib/fio
require strings
require profile_common
require daslib/tune             // [tune_policy]: provisioning only — never auto-tune
require llvm/daslib/llvm_tune   // the framework the annotation forwards to, and the visibility the auto-policy pass needs
require dasllama/dasllama_env
require ../../../utils/common/verified_download.das   // verified_download: the one curl-resume, size and sha256 rail
require ../../../utils/common/disk_room.das   // space_refusal, free_under, gb_text: the room a plan needs

[CommandLineArgs]
struct FetchArgs {
    @clarg_short = "f"
    @clarg_doc = "Download absent fetchable models (default: verify-only — report, touch nothing)"
    fetch : bool

    @clarg_short = "n"
    @clarg_doc = "Print what --fetch would download, download nothing"
    dry_run : bool

    @clarg_doc = "Run the on-box conversion recipes for absent converted entries (canary) — needs the setup_asr_rig nemo venv + refs; POSIX boxes only"
    convert : bool

    @clarg_doc = "Only the files the board sweeps read (official rows, the ASR and TTS catalogs) - a board box's fetch"
    board : bool

    @clarg_short = "o"
    @clarg_doc = "Only entries whose local name contains this substring"
    only : string

    @clarg_doc = "The run.das arguments of a test run (its --suite, --area, --category, --changed, --only, --exclude): the list is the model files that run names and the models directory lacks (run.das --list-missing), each with its fetched row's absent companions, all under the models directory. Prints the plan first and refuses a plan that does not fit; --fetch downloads it, without --fetch (or with --dry-run) the plan is all"
    run : string

    @clarg_doc = "--run's census read from this file (`run.das --list-missing`'s text, a `<path>\\t<the files that name it>` line a file) in place of a runner it spawns - the runner's own INCOMPLETE report reads the plan this way"
    list : string

    @clarg_name = "free-gb"
    @clarg_doc = "--run: the GB (10^9 bytes) free under the models directory where its filesystem cannot say - a network volume under a quota, whose df reads the whole cluster's; default what the filesystem reports"
    free_gb : int = -1

    @clarg_short = "?"
    @clarg_name = "show-help"
    @clarg_doc = "Show this help and exit"
    help : bool
}

def private entry_path(e : ProvEntry) : string {
    let root = e.root == "whisper" ? whisper_models_dir() : models_dir()
    return "{root}{e.name}"
}

// ===== the on-box conversion drivers (--convert) =====
// The recipes as executable steps, needing setup_asr_rig's rig: NEMO_PY (the venv python),
// WHISPER_CPP (the pinned checkout, parakeet converter + models dir), MTMD_BIN (whose own
// reference checkout serves the canary decoder's gguf writer — no extra env).

def private convert_nemo_py() : string {
    let p = g_env_prof.nemo_py
    return empty(p) ? "modules/dasLLAMA/benchmarks/asr/.venv-nemo/bin/python" : p
}

def private convert_hub_root() : string {
    let hf = g_env_core.hf_home
    return "{hf}/hub" if (!empty(hf))
    let home = g_env_core.home
    if (empty(home)) {
        to_log(LOG_ERROR, "convert: neither HF_HOME nor HOME is set - cannot locate the huggingface hub cache\n")
        return ""
    }
    return "{home}/.cache/huggingface/hub"
}

def private hub_download(py, expr : string) : string {
    let out = run_capture("{py} -c \"from huggingface_hub import {expr}\"", true)
    var last = ""
    for (ln in split(out, "\n")) {
        if (!empty(strip(ln))) {
            last = strip(ln)
        }
    }
    return last
}

def private convert_canary(path : string) {
    let py = convert_nemo_py()
    let hub = convert_hub_root()
    return if (empty(hub))
    hub_download(py, "snapshot_download; print(snapshot_download('nvidia/canary-qwen-2.5b'))")
    hub_download(py, "snapshot_download; print(snapshot_download('Qwen/Qwen3-1.7B', allow_patterns=['tokenizer*','*.json']))")
    // the mtmd reference sits at <checkout>/build-cpu/bin/llama-mtmd-cli (mtmd_bin: MTMD_BIN, else
    // setup_asr_rig's default) - its checkout carries the gguf writer the decoder conversion drives
    let lcpp = dir_name(dir_name(dir_name(mtmd_bin())))
    run_capture("{py} modules/dasLLAMA/harness/convert_canary_to_ggml.py --src \"{hub}/models--nvidia--canary-qwen-2.5b\" --qwen3-tokenizer \"{hub}/models--Qwen--Qwen3-1.7B\" --llama-cpp \"{lcpp}\" --out-dir \"{dir_name(path)}\" --decoder-outtype f16", false)
    // the serving artifact is the f16 decoder re-quantized to Q8_0 by the same checkout's quantize tool
    let f16 = "{dir_name(path)}/canary-qwen-2.5b-decoder-f16.gguf"
    let q8 = "{dir_name(path)}/canary-qwen-2.5b-decoder-q8_0.gguf"
    if (stat(f16).is_valid && !stat(q8).is_valid) {
        run_capture("\"{ref_tool("llama-quantize")}\" \"{f16}\" \"{q8}\" Q8_0", false)
    }
    if (!stat(q8).is_valid) {
        to_log(LOG_ERROR, "fetch_models: the canary decoder's Q8_0 serving artifact did not materialize ({q8}) - the f16 conversion or the quantize failed\n")
    }
}

// ===== the rows llama-quantize mints from a fetched row (each row's `quantize`) =====

//! the reference build's `tool` (the bin dir beside MTMD_BIN's), built into that tree when absent
def private ref_tool(tool : string) : string {
    let bin_dir = dir_name(mtmd_bin())
    if (!stat(cmake_built_bin(bin_dir, tool)).is_valid) {
        run_capture("cmake --build \"{dir_name(bin_dir)}\" --config Release --target {tool} -j 8", false)
    }
    return cmake_built_bin(bin_dir, tool)
}

//! The row `e` at `path`: its `quantize` source quantized with every plane in its format, the low-bit types reading an
//! importance matrix built once from benchmarks/nmt/corpus en + ru, the commands the row's recipe spells.
def private mint_quantized(e : ProvEntry; path : string) {
    let root = models_dir()
    let q = e.quantize
    let steps = mint_steps(stat("{root}{q.source}").is_valid, stat("{root}{q.imatrix}").is_valid)
    if (steps == MintSteps.refuse_no_source) {
        to_log(LOG_ERROR, "fetch_models: {base_name(path)} needs its source - run with --fetch -o {q.source} first\n")
        return
    }
    let dir = dir_name("{root}{q.imatrix}")
    mkdir_rec(dir)
    mkdir_rec(dir_name(path))
    let calib = "{dir}/calib.txt"
    if (steps == MintSteps.imatrix_then_quantize) {   // a tool resolves only when its step runs: resolving builds it
        fwrite(calib, fread("modules/dasLLAMA/benchmarks/nmt/corpus/en.txt") + fread("modules/dasLLAMA/benchmarks/nmt/corpus/ru.txt"))
        run_capture(quantize_commands(q, e.name, root, calib, "\"{ref_tool("llama-imatrix")}\"", "").imatrix, false)
    }
    run_capture(quantize_commands(q, e.name, root, calib, "", "\"{ref_tool("llama-quantize")}\"").quantize, false)
    if (!stat(path).is_valid) {
        to_log(LOG_ERROR, "fetch_models: {base_name(path)} did not materialize - the quantize tool refused {q.fmt}\n")
    }
}

// one canary invocation produces both the encoder and the decoder
def private try_convert(e : ProvEntry; path : string; var canary_done : bool&) {
    let route = convert_route(e, get_platform_name())
    if (route == ConvertRoute.refuse_platform) {
        to_log(LOG_ERROR, "fetch_models: --convert is POSIX-only (the venv/converter paths differ on Windows) - run the recipes by hand: {e.recipe}\n")
    } elif (route == ConvertRoute.quantize) {
        mint_quantized(e, path)
    } elif (route == ConvertRoute.canary) {
        if (!canary_done) {
            convert_canary(path)
            canary_done = true
        }
    } else {
        // parakeet v2's historic note still routes here via !empty(recipe) - say so, not silence
        to_log(LOG_WARNING, "fetch_models: --convert has no recipe for {e.name} ({e.recipe})\n")
    }
}

//! why a download of `e` that ended `got` failed: a refusal to read (HTTP 401 or 403) is a gated file, which a fetch
//! without a token never gets - an HTTP status speaks only for an incomplete transfer; "" where it
//! landed. Non-private: the fetch tests (tests/test_model_specs.das) read it
def fetch_failure(e : ProvEntry; got : DownloadOutcome) : string {
    return "" if (got.end == DownloadEnd.done)
    let incomplete = got.end == DownloadEnd.incomplete
    if (incomplete && (got.http == 401 || got.http == 403)) {
        return ("NEEDS-ACCESS {e.name}: {e.url} answered HTTP {got.http} - a gated file, and this tool fetches without"
            + " a token: the file comes onto the box by hand, or its row moves to a source anyone can read")
    }
    return "FAILED {e.name}: {e.url} answered HTTP {got.http}" if (incomplete && got.http >= 400)
    return "FAILED {e.name}: curl is not on the box" if (got.end == DownloadEnd.no_curl)
    return "FAILED {e.name}: {got.have_bytes} of {e.bytes} bytes arrived - a rerun resumes the partial file" if (incomplete)
    if (got.end == DownloadEnd.sha_mismatch) {
        return "FAILED {e.name}: sha256 {got.have_sha}, its row pins {e.sha256} - the partial file is removed; find the recorded repo and revision, never waive"
    }
    return "FAILED {e.name}: {e.url} serves the file gzipped and {gunzip_tool()} is not on the box to unpack it - nothing was downloaded" if (got.end == DownloadEnd.no_gunzip)
    return "FAILED {e.name}: the .gz from {e.url} did not unpack ({got.unpack_said}) - truncated or corrupt; it is removed, and a rerun downloads it whole" if (got.end == DownloadEnd.bad_gzip)
    return "FAILED {e.name}: the .gz from {e.url} unpacked to {got.have_bytes} bytes, its row pins {e.bytes} - removed; find the recorded run, never waive" if (got.end == DownloadEnd.unpacked_size)
    return "FAILED {e.name}: verified, and the partial file could not be renamed into place"
}

//! `e` downloaded to `path` through a partial file beside it - `<path>.partial`, or `<path>.partial.gz` unpacked before the
//! check for a row whose url serves the file gzipped (`gzipped_source`) -, accepted at its row's bytes and sha256 alone, a
//! `.sha` sidecar beside it; a partial file holding an HTTP error's body is removed. The failure line, "" where it landed
def private fetch_one(e : ProvEntry; path : string) : string {
    to_log(LOG_INFO, "fetch_models: START {e.name} ({e.bytes / 1000000l} MB)\n")
    mkdir_rec(dir_name(path))
    let gz = gzipped_source(e)
    let partial = gz ? "{path}.partial.gz" : "{path}.partial"
    var got : DownloadOutcome
    if (gz) {
        got = verified_gz_download(e.url, partial, path, "{path}.sha", e.sha256, e.bytes) $ {
            to_log(LOG_INFO, "fetch_models: VERIFY {e.name}\n")
        }
    } else {
        got = verified_download(e.url, partial, path, "{path}.sha", e.sha256, e.bytes) $ {
            to_log(LOG_INFO, "fetch_models: VERIFY {e.name}\n")
        }
    }
    if (got.http >= 400) {
        remove(partial)
    }
    return fetch_failure(e, got)
}

// ===== a test run's missing models (--run) =====

//! what the census can do for a model file a run names and the box lacks: fetch it by its row's url, mint it on-box by
//! llama-quantize from a fetched row, convert it on-box by its row's recipe, or nothing - no row, or a row with neither
enum FetchKind {
    fetch
    mint
    convert
    unfetchable
}

//! the kind of provenance entry `e`: a url fetches, else a quantize recipe mints, else a recipe converts
def fetch_kind(e : ProvEntry) : FetchKind {
    return FetchKind.fetch if (!empty(e.url))
    return FetchKind.mint if (!empty(e.quantize.fmt))
    return FetchKind.convert if (!empty(e.recipe))
    return FetchKind.unfetchable
}

//! one file of a run's plan: its name under the models directory, the test files that name it - or, for a companion, the
//! file whose row carries it -, its kind, its provenance entry (`name` "" where no row names it)
struct FetchItem {
    name : string
    asked : string
    beside : string
    kind : FetchKind
    sibling : string   //! for a file no row names: the row whose recipe makes it with its type swapped ("" where none)
    entry : ProvEntry
}

//! a run's plan: every listed file and the absent companions of the fetched ones, and the bytes the fetched take
struct FetchPlan {
    items : array<FetchItem>
    fetch_bytes : int64
}

//! the `run.das --list-missing` text as `(name, asked)` pairs, a line each (`<path>\t<the files that name it>`)
def missing_list_parse(text : string) : array<tuple<name : string; asked : string>> {
    var out : array<tuple<name : string; asked : string>>
    for (ln in split(text, "\n")) {
        let tab = find(ln, "\t")
        continue if (tab <= 0)
        out |> push((name = slice(ln, 0, tab), asked = strip(slice(ln, tab + 1))))
    }
    return <- out
}

//! The plan for the `listed` files a run names and `dir` lacks, over the provenance `entries` (``models_provenance``):
//! each by the kind of the entry naming it (``fetch_kind``), unfetchable where none does, and for each fetched one the
//! `companions` of its row (row file -> companion names) that `dir` lacks, once. Non-private: the fetch tests read it
def fetch_plan(listed : array<tuple<name : string; asked : string>>; entries : array<ProvEntry>;
               companions : table<string; array<string>>; dir : string) : FetchPlan {
    var plan : FetchPlan
    let by_name <- {for (e, i in entries, count()); e.name => i}
    var planned <- {for (m in listed); m.name}
    for (m in listed) {
        let at = by_name?[m.name] ?? -1
        if (at < 0) {
            plan.items |> push(FetchItem(name = m.name, asked = m.asked, kind = FetchKind.unfetchable, sibling = type_sibling(m.name, entries)))
            continue
        }
        let kind = fetch_kind(entries[at])
        plan.items |> push(FetchItem(name = m.name, asked = m.asked, kind = kind, entry = entries[at]))
        continue if (kind != FetchKind.fetch)
        plan.fetch_bytes += entries[at].bytes
        companions |> get(m.name) $(names) {
            for (c in names) {
                let ci = by_name?[c] ?? -1
                continue if (ci < 0 || key_exists(planned, c) || stat(path_join(dir, c)).is_valid)
                planned |> insert(c)
                let ckind = fetch_kind(entries[ci])
                plan.items |> push(FetchItem(name = c, beside = m.name, kind = ckind, entry = entries[ci]))
                if (ckind == FetchKind.fetch) {
                    plan.fetch_bytes += entries[ci].bytes
                }
            }
        }
    }
    return <- plan
}

//! the type a file name ends in - its last `-` word before the extension (`...-exps-Q4_K.gguf`: `Q4_K`) - and the name before it
def private type_split(name : string) : tuple<stem : string; kind : string> {
    let dash = rfind(name, "-")
    let ext = extension(name)
    let dot = length(name) - length(ext)
    return (stem = "", kind = "") if (dash < 0 || empty(ext) || dot < dash)
    return (stem = slice(name, 0, dash + 1), kind = slice(name, dash + 1, dot))
}

//! the entry among `entries` whose file differs from `name` only by its type and whose recipe spells that type: a row
//! that makes `name` with the type swapped; "" where none does. Non-private: the fetch tests read it
def type_sibling(name : string; entries : array<ProvEntry>) : string {
    let mine = type_split(name)
    return "" if (empty(mine.stem))
    for (e in entries) {
        let other = type_split(e.name)
        if (other.stem == mine.stem && !empty(other.kind) && find(e.recipe, "={other.kind} ") >= 0) {
            return e.name
        }
    }
    return ""
}

//! the refusal of a plan fetching `total` bytes into `dir` with `free` bytes free (-1: unknown), or "" where it fits
//! with DOWNLOAD_HEADROOM to spare. Non-private: the fetch tests read it
def fetch_space_refusal(dir : string; total, free : int64) : string {
    return "" if (total == 0l)
    return space_refusal("REFUSED the plan", "under {dir}", "{gb_text(total)} GB of files", "free that much, or narrow the run",
        total, DOWNLOAD_HEADROOM, free)
}

//! the plan's line for `item`, its kind first. Non-private: the fetch tests read it
def plan_line(item : FetchItem; dir : string) : string {
    let by = empty(item.beside) ? " (named by {item.asked})" : " (a companion on the row of {item.beside})"
    if (item.kind == FetchKind.fetch) {
        return "FETCH {item.name}: {item.entry.bytes} bytes ({gb_text(item.entry.bytes)} GB) from {item.entry.url}{by}"
    } elif (item.kind == FetchKind.mint) {
        let q = item.entry.quantize
        let source = stat(path_join(dir, q.source)).is_valid ? "on the box" : "not on the box (`-o {q.source} --fetch` brings it)"
        return ("MINT {item.name}: no url - minted on-box by llama-quantize {q.fmt} from {q.source}, {source}; this tool"
            + " mints it under `--convert -o {item.name}`, which builds the reference checkout's llama-quantize and"
            + " llama-imatrix beside MTMD_BIN{by}")
    } elif (item.kind == FetchKind.convert) {
        let how = (convert_route(item.entry, "linux") == ConvertRoute.canary ? "this tool converts it under `--convert -o {item.name}`"
            : "by hand")
        return "CONVERT {item.name}: no url - converted on-box, {how}: {item.entry.recipe}{by}"
    }
    let why = (!empty(item.entry.name) ? "its row has no url and no recipe"
        : !empty(item.sibling) ? "no row; made by the recipe of {item.sibling} with its type swapped; hosted nowhere"
        : "no model_specs or asr_catalog row names it")
    return "UNFETCHABLE {item.name}: {why}{by}"
}

//! the words of the run.das arguments `text` as a shell parts them: spaces and tabs part words, and a span in single or
//! double quotes - how `selection_args` (`tests/run.das`) writes a word holding a space - is part of its word, its quotes
//! dropped. Non-private: the fetch tests read it
def run_words(text : string) : array<string> {
    var words : array<string>
    var word : array<uint8>
    var in_word = false
    var quote = 0
    for (c in text) {
        if (quote != 0) {
            if (c == quote) {
                quote = 0
            } else {
                word |> push(uint8(c))
            }
        } elif (c == '\'' || c == '"') {
            quote = c
            in_word = true
        } elif (c == ' ' || c == '\t') {
            if (in_word) {
                words |> push(string(word))
                word |> clear()
                in_word = false
            }
        } else {
            word |> push(uint8(c))
            in_word = true
        }
    }
    if (in_word) {
        words |> push(string(word))
    }
    return <- words
}

//! the census a `--run` plans over: the `--list` file's text, or the runner's `--list-missing` over `cfg.run` and its exit,
//! the runner spawned by argv
def private run_census(cfg : FetchArgs) : tuple<text : string; rc : int> {
    return (text = fread(cfg.list), rc = 0) if (!empty(cfg.list))
    var text = ""
    var argv <- [get_command_line_arguments()[0], "-jit", "modules/dasLLAMA/tests/run.das", "--"]
    argv |> push_from(run_words(cfg.run), ["--list-missing"])
    let rc = run_and_capture(argv, text)
    return (text = text, rc = rc)
}

//! the entries a plan classifies by: every provenance entry, each spec row pinning nothing as an entry with neither url
//! nor recipe, and the test fixtures
def private plan_entries() : array<ProvEntry> {
    var entries <- models_provenance()
    let pinned <- {for (e in entries); e.name}
    for (s in model_specs()) {
        if (!key_exists(pinned, s.file)) {
            entries |> push(ProvEntry(name = s.file, root = "llm"))
        }
    }
    entries |> push_from(test_fixtures())
    return <- entries
}

//! the files a plan fetches beside a fetched one: each spec row's companions by its file, and a test fixture's corpora -
//! the fixtures named after it
def private plan_companions() : table<string; array<string>> {
    var companions <- {for (s in model_specs()); s.file => [for (c in s.companions); c.name]}
    var inscope fixtures <- test_fixtures()
    for (f in fixtures) {
        companions[f.name] <- [for (g in fixtures); g.name; where g.name |> starts_with("{f.name}.")]
    }
    return <- companions
}

//! `--run`: the runner's census of `cfg.run` planned over every provenance entry under the models directory, fetched under
//! --fetch (``fetch_census``)
def private fetch_for_run(cfg : FetchArgs) : int {
    if (empty(g_env_core.log_level)) {   //! the plan is the output: the to_log floor is info unless the environment set one
        set_env_variable("DAS_LOG_LEVEL", "info")
    }
    var inscope entries <- plan_entries()
    var inscope companions <- plan_companions()
    return fetch_census(run_census(cfg), cfg.run, entries, companions, models_dir(), cfg.free_gb, cfg.fetch && !cfg.dry_run)
}

//! A run's `census` (`run.das --list-missing`'s text and exit, of the run `what`) planned over `entries` and `companions`
//! into `dir` with `free_gb` GB free (-1: what the filesystem reports): the plan printed, refused where it does not fit,
//! then fetched where `fetch`. 0 when every fetched file landed (or nothing was asked), 1 when one did not, 2 when the
//! census failed or the plan does not fit - `--run`'s exit. Non-private: the fetch tests drive it over entries of their own
def fetch_census(census : tuple<text : string; rc : int>; what : string; entries : array<ProvEntry>;
                 companions : table<string; array<string>>; dir : string; free_gb : int; fetch : bool) : int {
    if (census.rc != 0) {
        to_log(LOG_ERROR, "fetch_models: the runner's census of `{what}` failed (exit {census.rc}):\n{census.text}\n")
        return 2
    }
    mkdir_rec(dir)
    var inscope plan <- fetch_plan(missing_list_parse(census.text), entries, companions, dir)
    var kinds : array<int>
    kinds |> resize(4)
    for (item in plan.items) {
        to_log(item.kind == FetchKind.fetch ? LOG_INFO : LOG_WARNING, "{plan_line(item, dir)}\n")
        kinds[int(item.kind)]++
    }
    let free = free_under(dir, free_gb)
    to_log(LOG_INFO, ("PLAN {kinds[int(FetchKind.fetch)]} file(s) to fetch, {plan.fetch_bytes} bytes ({gb_text(plan.fetch_bytes)} GB),"
        + " into {dir} with {gb_text(free)} GB free; {kinds[int(FetchKind.mint)]} to mint, {kinds[int(FetchKind.convert)]}"
        + " to convert, {kinds[int(FetchKind.unfetchable)]} unfetchable\n"))
    let refused = fetch_space_refusal(dir, plan.fetch_bytes, free)
    if (!empty(refused)) {
        to_log(LOG_ERROR, "{refused}\n")
        return 2
    }
    return 0 if (!fetch)
    var landed = 0
    var failed = 0
    for (item in plan.items) {
        continue if (item.kind != FetchKind.fetch)
        let why = fetch_one(item.entry, path_join(dir, item.name))
        if (empty(why)) {
            to_log(LOG_INFO, "FETCHED {item.name}\n")
            landed++
        } else {
            to_log(LOG_ERROR, "{why}\n")
            failed++
        }
    }
    to_log(failed > 0 ? LOG_ERROR : LOG_INFO, "FETCH-DONE {landed} fetched, {failed} failed\n")
    return failed > 0 ? 1 : 0
}

//! the entries the verify walk (no `--run` / `--list`) reads: the board's under `--board`, else every provenance row and the
//! test fixtures, which `-o` scopes like any row. Non-private: test_model_specs.das holds the fixtures to it
def walk_entries(board : bool) : array<ProvEntry> {
    var entries <- board ? board_provenance() : models_provenance()
    if (!board) {
        entries |> push_from(test_fixtures())
    }
    return <- entries
}

[export, tune_policy(missing = "fallback")]
def main() : int {
    var r <- parse_args(type<FetchArgs>)
    if (r |> is_err) {
        to_log(LOG_ERROR, "fetch_models: {r |> unwrap_err}\n")
        print_help(get_command_info(type<FetchArgs>), "fetch_models")
        return 1
    }
    let cfg <- r |> move_unwrap
    if (cfg.help) {
        print_help(get_command_info(type<FetchArgs>), "fetch_models")
        return 0
    }
    return fetch_for_run(cfg) if (!empty(cfg.run) || !empty(cfg.list))
    var ok = 0
    var fetched = 0
    var pending = 0
    var failed = 0
    var canary_done = false
    var entries <- walk_entries(cfg.board)
    for (e in entries) {
        if (!empty(cfg.only) && find(e.name, cfg.only) < 0) {
            continue
        }
        let path = entry_path(e)
        var st = stat(path)
        let rig_derived = e.recipe == REF_Q8_RECIPE || e.recipe == CRISPASR_Q8_RECIPE || e.recipe == GIGAAM_KQ_MIX_RECIPE
        if (!st.is_valid && empty(e.url) && cfg.convert && !empty(e.recipe) && !rig_derived) {
            try_convert(e, path, canary_done)
            st = stat(path)
        }
        if (!st.is_valid && !empty(e.url)) {
            if (!cfg.fetch || cfg.dry_run) {
                to_log(LOG_WARNING, "fetch_models: {e.name} - ABSENT{cfg.dry_run ? ", would fetch" : ""} ({e.url})\n")
                pending++
                continue
            }
            let why = fetch_one(e, path)
            st = stat(path)
            if (st.is_valid) {
                fetched++
            } else {
                to_log(LOG_ERROR, "fetch_models: {why}\n")
            }
        }
        if (!st.is_valid) {
            if (empty(e.recipe)) {
                to_log(LOG_ERROR, "fetch_models: {e.name} - ABSENT and the fetch produced nothing ({e.url})\n")
                failed++
            } else {
                to_log(LOG_WARNING, "fetch_models: {e.name} - ABSENT, converted on-box: {e.recipe}\n")
                pending++
            }
            continue
        }
        if (empty(e.sha256)) {
            to_log(LOG_INFO, "fetch_models: {e.name} - present; {e.recipe}\n")
            ok++
            continue
        }
        if (int64(st.size) != e.bytes) {
            to_log(LOG_ERROR, "fetch_models: {e.name} - SIZE MISMATCH (have {int64(st.size)}, provenance {e.bytes}) - different bytes would silently bench a different model\n")
            failed++
            continue
        }
        let fi = file_identity(path, "weights")
        if (fi.sha256 != e.sha256) {
            to_log(LOG_ERROR, "fetch_models: {e.name} - sha MISMATCH (have {slice(fi.sha256, 0, 12)}..., provenance {slice(e.sha256, 0, 12)}...) - wrong upstream build, find the recorded repo/revision, never waive\n")
            failed++
            continue
        }
        to_log(LOG_INFO, "fetch_models: {e.name} - ok\n")
        ok++
    }
    to_log(failed > 0 ? LOG_ERROR : LOG_INFO,
        "fetch_models: {ok} ok, {fetched} fetched, {pending} pending, {failed} failed\n")
    return failed > 0 || pending > 0 ? 1 : 0
}
