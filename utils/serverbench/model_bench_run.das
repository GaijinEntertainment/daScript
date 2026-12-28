options gen2
options indenting = 4
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options _dasllama_internal = true

// model_bench_run - the model bench's runner: for each model of the config it starts a server with that model, waits
// until it answers, runs `model_bench.das` against it, stops the server, and writes the model's card - a ladder record
// with the bench's rows as its tests. ONE model process on the box at a time.
//
//   bin/daslang utils/serverbench/model_bench_run.das -- [--model <entry> ...] [--server-tree <daslang tree>]
//       [--llama-server <llama-server binary>] [--server-arg <argument> ... [--server-engine <name>]] [--gpu vulkan]
//       [--models-dir <dir>] [--out-dir <dir>] [--port 8911] [--config <json>] [--quick]
//       [--max-length N] [--cell-seconds S] [--reps N] [--wide] [--boot-seconds 900] [--report]
//       [--full-card] [--load] [--family] [--as-reference] [--family-check] [--behind] [--slot-dir <dir>] [--compile-threads N] [--note <text>] [--history-dir <dir>]
//
// The server runs from `--server-tree` (default: this tree) with that tree's own binary, so the bench of one tree can
// read the server of another. A model's server flags are its config entry's `server` object; the environment the
// runner was started under is the server's. The server and the bench are children of the runner: it keeps the
// server's output in a log, and a server that never answers or does not stop is killed with everything it started.
// Per model, under `--out-dir` (default `logs/model_bench` of this tree): `<entry>.card.json` (the record),
// `<entry>.bench.json` (the bench's own file: every row's fields, its flags, what it refused, how it ran),
// `<entry>.requests.jsonl` (every timed request), `<entry>.server.log`, and `<entry>.md` - the page a reader opens: every
// row the folder holds for the model, ours and the reference's side by side. `--report` writes the pages from the files a
// folder already holds and starts nothing.
// `--llama-server` runs the reference in ours' place: llama.cpp's server on the same file, every layer on the GPU, the
// slots and the context a slot of the config, greedy (`--temp 0`: the bench's requests name no temperature).
// Its files carry `.ref` in their names and its card is an engine `llama.cpp` run, so the two cards of a model sit
// side by side. `--server-arg` runs any other server: its command line an argument a flag, `{gguf}`, `{port}`,
// `{ctx}` and `{streams}` filled in; an arm's flags are the config's `das` side.
// A model whose entry lists arms gets one server start an arm: `off` runs the whole ladder, every other arm starts
// the server with the arm's flags from the config's `arm_flags` table and runs the bench's `--arm` rows. Every arm's
// rows land in the model's one card; an arm's own files carry its name. A model with arms gets one more bench run at
// its plain server - the arms' long-reply rows with no drafter (`--arm off`, files `.long`) - so every arm's row has
// a plain row of the same reply length beside it.
// `--behind` adds the behind pass: a server start under the entry's `ultralong_server` with a slot folder, and at a model
// with arms the plain long-reply rows on that start and one more start an arm, each behind the bases the plain rows saved.
// `--wide` adds the wide pass: one more server start under the entry's `wide_server` - the streams a wide wave takes,
// each with room for the longest width prompt - and the bench's `--wide` rows (8, 16, 32 streams at once).
// `--load` adds the load pass: a server start under the entry's `load_server`, and `load_bench.das` against it with the entry's `load`
// agents (rows `load-pp@8`, `load-tg@8`), some of them sending pictures where the server sees them.
// `--full-card` is the whole card of a model in one run: its family, every arm, the wide pass and the load pass.
// `--family` runs our server on the entry's `family`, with the entry's projector and its picture rows; without it our server is the
// shared engine, which gets no projector. `--as-reference` writes the run in the reference's place (files `.ref`). `--family-check` runs
// the shared engine there and the family beside it, with the load pass, and exits 1 where a row of the family's is more than a tenth slower.
// Exit 1 when a model's server did not serve, its bench reported a refusal, or its card could not be written.

require ../../modules/dasLLAMA/performance/bench_cards.das   // write_bench_card: the card's copy in the bench history folder
require dasllama/dasllama_env   // bench_history_root
require ../../modules/dasLLAMA/performance/profile_common.das   // BenchModel / BenchRun, gather_hardware, file_identity, bench_env_line, git_commit_at
require dashv/dashv_boost   // GET / POST: the server's model list and its shutdown
require daslib/clargs
require daslib/command_line   // get_das_exe: the bench child runs on this process's binary
require daslib/fio   // with_process: the server and the bench as children
require daslib/strings_boost   // join, replace, find
require strings
require math
require _model_bench  // the config's shape and the run file the bench writes
require ../common/container_memory.das   // the container's memory limit and its counters
require ../common/disk_room.das   // gb_text: the limit as its log line states it
require _model_bench_report  // the model's page over both sides' run files

[CommandLineArgs]
struct RunnerArgs {
    @clarg_short = "m"
    @clarg_doc = "A config entry to run (repeatable; default: every model of the config)"
    model : array<string>

    @clarg_name = "server-tree"
    @clarg_doc = "The daslang tree the server runs from, with its own binary (default: this tree)"
    server_tree : string

    @clarg_doc = "The server's --gpu, and the backend the card names (default: vulkan)"
    gpu : string

    @clarg_name = "llama-server"
    @clarg_doc = "Run the reference in ours' place: the llama-server binary of a llama.cpp build"
    llama_server : string

    @clarg_name = "server-arg"
    @clarg_doc = "Run another server in ours' place: its command line, one argument a flag (repeatable); \{gguf\}, \{port\}, \{ctx\} and \{streams\} in an argument stand for the model file, the port and the entry's server plan. It is sent the picture rows of an entry with a projector"
    server_arg : array<string>

    @clarg_name = "server-engine"
    @clarg_doc = "The engine the card names for a --server-arg server (default: custom)"
    server_engine : string

    @clarg_name = "models-dir"
    @clarg_doc = "Where the model files are (default: DASLLAMA_MODELS_DIR)"
    models_dir : string

    @clarg_name = "out-dir"
    @clarg_doc = "Where the cards and the logs go (default: logs/model_bench under this tree)"
    out_dir : string

    @clarg_short = "p"
    @clarg_doc = "The port the server listens on (default 8911)"
    port : int

    @clarg_doc = "The config file (default: utils/serverbench/model_bench.json)"
    config : string

    @clarg_doc = "Pass --quick to the bench: one rep a cell"
    quick : bool

    @clarg_name = "max-length"
    @clarg_doc = "Pass --max-length to the bench"
    max_length : int

    @clarg_name = "cell-seconds"
    @clarg_doc = "Pass --cell-seconds to the bench"
    cell_seconds : int

    @clarg_doc = "Pass --reps to the bench"
    reps : int

    @clarg_doc = "A note stored in each model's card in the bench history folder (DASLLAMA_BENCH_HISTORY)"
    note : string

    @clarg_name = "history-dir"
    @clarg_doc = "The bench history folder this run's cards go to, in place of DASLLAMA_BENCH_HISTORY and ~/.bench-history"
    history_dir : string

    @clarg_name = "run-id"
    @clarg_doc = "Pass --run-id to the bench: the same prompts as an earlier run under that id"
    run_id : string

    @clarg_doc = "What to run of a model, comma-separated: the bench's kinds of the plain start (pp, tg, width, image), load, long (the plain start's long-reply rows the arms are read against), arms by name, and eyeball (every start's eyeball; alone, no timed cell anywhere). A start nothing names is not made. Default: everything the entry lists"
    only : string

    @clarg_doc = "Pass --lengths to the bench: the prompt lengths in place of the config's"
    lengths : string

    @clarg_name = "full-card"
    @clarg_doc = "The whole card of a model: our server on the entry's family, every arm, the wide pass and the load pass. Its long prompts stay apart: --ultralong"
    full_card : bool

    @clarg_doc = "Add the wide pass: a server start under the entry's wide_server, and the bench's wide widths"
    wide : bool

    @clarg_doc = "Add the ultralong pass: a server start under the entry's ultralong_server - the model's whole context, one stream - and the bench's rows at 65536, 131072 and that context less a 64th (512 tokens at least). --only ultralong runs that pass alone"
    ultralong : bool

    @clarg_doc = "Add the load pass: a server start under the entry's load_server, and the load bench's standing agents against it. --only load runs it alone"
    load : bool

    @clarg_doc = "Run our server on the entry's family (its --family) and with the entry's projector, in place of the shared engine"
    family : bool

    @clarg_name = "as-reference"
    @clarg_doc = "Write this run in the reference's place (files .ref), whatever server it reads: the page then sets the next run beside it"
    as_reference : bool

    @clarg_name = "family-check"
    @clarg_doc = "Run each model of a family twice, on the shared engine (files .ref) and on its family's code, the load pass with them unless --only says otherwise, and fail where a row of the family's is more than a tenth slower. With --report: compare the files --out-dir already holds"
    family_check : bool

    @clarg_doc = "Add the behind pass: a server start under the entry's ultralong_server with a slot directory (--slot-save-path, ours and llama-server's alike), and the bench's --behind rows - a long base restored off its slot file or recorded once, then turns timed after it. --only behind runs it alone"
    behind : bool

    @clarg_doc = "Add the card pass: the config's `cards` profile of this name, a server start a cell - that many streams of that context, every stream opening on one base of the cell's tokens - and the bench's --shared-base rows there. The base is cut from the corpus files under the models directory (corpus/, `fetch_models.das -- -o corpus/ --fetch`). --only card runs the pass alone"
    card : string

    @clarg_name = "slot-dir"
    @clarg_doc = "Where the behind pass keeps its slot files from run to run (default: slots under --out-dir)"
    slot_dir : string

    @clarg_doc = "Start nothing: write each model's page (<entry>.md) from the run files and cards --out-dir already holds"
    report : bool

    @clarg_name = "compile-threads"
    @clarg_doc = "Threads our server's program compiles on, its start's -compile-threads (default: the binary's own)"
    compile_threads : int

    @clarg_name = "min-memory-gb"
    @clarg_doc = "The least memory limit, in GB (10^9 bytes), a container may give the servers this run starts (its cgroup's memory.max): under it no server starts - a short limit has a load thrash against it and the kernel kill it, and the rows time the limit. 60 is a fleet pod's class; 0 turns the check off. A box outside a container has no limit and is never refused"
    min_memory_gb : int = MIN_MEMORY_GB

    @clarg_name = "boot-seconds"
    @clarg_doc = "Seconds a server may take to answer after its start (default 900)"
    boot_seconds : int

    @clarg_short = "?"
    @clarg_name = "show-help"
    @clarg_doc = "Show this help and exit"
    help : bool
}

let STOP_SECONDS = 120
let PORT_CONNECT_SECONDS = uint16(1)   //! a local port that listens accepts well inside it
let DEFAULT_PORT = 8911
let DEFAULT_BOOT_SECONDS = 900

//! the daslang binary a tree built: the MSVC layout, else the single-config one; "" when the tree has neither
def tree_binary(tree : string) : string {
    for (rel in ["bin/Release/daslang.exe", "bin/daslang.exe", "bin/daslang"]) {
        let p = path_join(tree, rel)
        return p if (fexist(p))
    }
    return ""
}

//! the server's model list as it answers it; empty when nothing answers on `port`. The connect is bounded: a
//! closed local port refuses at once on Linux and macOS, and on Windows only when the client's own timeout ends
def server_models(port : int) : string {
    var body = ""
    with_http_request() $(var req) {
        req.method = http_method.GET
        req.url := "http://127.0.0.1:{port}/v1/models"
        req.connect_timeout = PORT_CONNECT_SECONDS
        request(req) $(resp) {
            if (resp != null && resp.status_code == http_status.OK) {
                body = string(resp.body)
            }
        }
    }
    return body
}

//! a command line as one text, for the card and the log: an argument with a blank in it quoted
def line_of(argv : array<string>) : string
    => join([for (a in argv); find(a, " ") >= 0 ? "\"{a}\"" : a], " ")

//! the server a run starts for a model; `argv` is empty when its binary is not there
struct Server {
    engine : string             //! the card's engine
    flavor : string
    tree : string               //! the directory it starts in ("": the runner's)
    sha : string
    asks_stop : bool            //! it has a shutdown route; any other server's process is stopped by its handle
    versioned : bool            //! a daslang build: the card carries its version
    argv : array<string>
    env : array<string>
}

//! the fields of a server a card carries, and every arm's command line
struct CardServer {
    engine : string
    flavor : string
    sha : string
    versioned : bool
    line : string
}

//! ours for one model, from a daslang tree with that tree's own binary
def our_server(args : RunnerArgs; gguf : string; port : int; plan : ServerPlan; extra : array<string>; family : string) : Server {
    let tree = empty(args.server_tree) ? get_das_root() : args.server_tree
    let binary = tree_binary(tree)
    var s <- Server(engine = empty(family) ? "das" : "das {family}", flavor = "tuned", tree = tree, sha = git_commit_at(tree), asks_stop = true, versioned = true)
    return <- s if (empty(binary))
    s.argv <- [binary, "-jit"]
    if (args.compile_threads > 0) {
        s.argv |> push_from(["-compile-threads", "{args.compile_threads}"])
    }
    s.argv |> push_from(["utils/dasllama-server/main.das", "--", "-m", gguf, "-p", "{port}", "--gpu", empty(args.gpu) ? "vulkan" : args.gpu])
    if (plan.ctx > 0) {
        s.argv |> push_from(["--ctx", "{plan.ctx}"])
    }
    if (plan.streams > 0) {
        s.argv |> push_from(["--streams", "{plan.streams}"])
    }
    if (!empty(family)) {
        s.argv |> push_from(["--family", family])
    }
    s.argv |> push_from(plan.flags, extra)
    s.env |> push("DAS_LOG_LEVEL=info")
    return <- s
}

//! the reference for one model: llama-server holds ONE context for all its slots, so it gets the plan's context a slot
def reference_server(args : RunnerArgs; gguf : string; port : int; plan : ServerPlan; extra : array<string>) : Server {
    let slots = max(plan.streams, 1)
    let tree = dir_name(args.llama_server)
    var s <- Server(engine = "llama.cpp", flavor = "stock", tree = tree, sha = git_commit_at(tree))
    return <- s if (!fexist(args.llama_server))
    s.argv <- [args.llama_server, "-m", gguf, "--port", "{port}", "-ngl", "99", "-np", "{slots}"]
    if (plan.ctx > 0) {
        s.argv |> push_from(["-c", "{plan.ctx * slots}"])
    }
    s.argv |> push_from(["--temp", "0"], extra)
    return <- s
}

//! `arg` with the model file, the port and the plan's context and streams in place of their placeholders
def private filled_arg(arg, gguf : string; port : int; plan : ServerPlan) : string {
    let named = replace(replace(arg, "\{gguf\}", gguf), "\{port\}", "{port}")
    return replace(replace(named, "\{ctx\}", "{plan.ctx}"), "\{streams\}", "{max(plan.streams, 1)}")
}

//! another server for one model: `--server-arg`'s command line with its placeholders filled, the arm's flags after it
def named_server(args : RunnerArgs; gguf : string; port : int; plan : ServerPlan; extra : array<string>) : Server {
    var s <- Server(engine = empty(args.server_engine) ? "custom" : args.server_engine, flavor = "stock")
    s.argv <- [for (a in args.server_arg); filled_arg(a, gguf, port, plan)]
    s.argv |> push_from(extra)
    return <- s
}

//! the server the flags ask for one model
def server_of(args : RunnerArgs; gguf : string; port : int; plan : ServerPlan; extra : array<string>; family : string) : Server {
    return <- named_server(args, gguf, port, plan, extra) if (!empty(args.server_arg))
    return <- reference_server(args, gguf, port, plan, extra) if (!empty(args.llama_server))
    return <- our_server(args, gguf, port, plan, extra, args.family ? family : "")
}

//! which `ArmPlan` side the flags' server reads
def reference_side(args : RunnerArgs) : bool => !empty(args.llama_server) && empty(args.server_arg)

//! a run's file names past its folder, an entry's own behind it: the reference's side, or ours
def side_stem(args : RunnerArgs; entry : string) : string => reference_side(args) || args.as_reference ? "{entry}.ref" : entry

//! the flags that give the entry's projector to the reference exe, or to our server on a family, at a start that sends pictures: the plain one and
//! the load pass, since the others keep its memory for the context. None where the entry names no file, or it is not there
def projector_flags(args : RunnerArgs; s : Settings; arm : string) : array<string> {
    let sends = arm == "off" || arm == "load"
    let takes = reference_side(args) || (args.family && empty(args.server_arg))
    return <- array<string>() if (empty(s.projector) || !sends || !takes)
    let path = path_join(run_models_dir(args), s.projector)
    if (!fexist(path)) {
        print("model_bench_run: the projector {path} is not there - no picture rows\n")
        return <- array<string>()
    }
    return <- [reference_side(args) ? "--mmproj" : "--image-mmproj", path]
}

//! the server of one start of the entry: `extra` arguments, then the `projector`'s, on the entry's plan and family
def entry_server(args : RunnerArgs; s : Settings; gguf : string; port : int; extra, projector : array<string>) : Server {
    var inscope more := extra
    more |> push_from(projector)
    return <- server_of(args, gguf, port, s.server, more, s.family)
}

//! the model's card: one run of a ladder record, the bench's rows as its tests; kept under `history` too
def write_card(path, gguf, gpu, note, history : string; server : CardServer; hardware : HardwareInfo; res : RunOut) : bool {
    let box = box_name()
    var run <- BenchRun(engine = server.engine, backend = gpu, flavor = card_flavor(res.bench.tune, server.flavor), box = box,
        date = format_time(get_clock(), "%Y-%m-%d"), cmd = "{server.line} ; {res.bench.cmd}", hardware = hardware,
        sha = server.sha, version = server.versioned ? das_version() : "", tune = res.bench.tune, exec_tier = res.bench.exec, env = bench_env_line())
    for (name, row in keys(res.tests), values(res.tests)) {
        run.tests |> insert(name, BenchTest(tok_s = row.tok_s, stddev = row.stddev))
    }
    run.files |> push(file_identity(gguf, "weights"))
    var model <- BenchModel(gguf = base_name(gguf))
    model.runs |> emplace(run)
    var models : array<BenchModel>
    models |> emplace(model)
    let wrote = write_bench_records(path, models)
    let history_card = wrote ? write_bench_card(history, box, "model_bench", gguf, note, sprint_json(models, true)) : ""
    if (!empty(history_card)) {
        print("{bench_card_line(history_card)}\n")
    }
    delete models
    return wrote
}

//! the bench's row kinds among `only`'s words, comma-joined: the plain start's main run under --only
def bench_kinds_of(only : string) : string {
    var words <- split(only, ",")
    var kinds <- [for (w in words); w; where is_bench_kind(w)]
    let text = join(kinds, ",")
    delete words
    delete kinds
    return text
}

def only_names(only, word : string) : bool {
    var words <- split(only, ",")
    let named = find_index(words, word) >= 0
    delete words
    return named
}

//! whether a model's `arm` gets its server start under `only`: every arm where it names nothing or the eyeball, the plain one
//! for a kind or its long-reply rows, another by its name
def arm_runs(only, arm : string) : bool
    => (empty(only) || only_names(only, "eyeball")
        || (arm == "off" ? !empty(bench_kinds_of(only)) || only_names(only, "long") : only_names(only, arm)))

//! whether `arm` gets its start of the behind pass under `only`: every arm where it names none of `arms`, else the ones
//! it names
def behind_arm_runs(only, arm : string; arms : array<string>) : bool {
    return true if (empty(only) || only_names(only, arm))
    for (other in arms) {
        return false if (other != "off" && only_names(only, other))
    }
    return true
}

let RUNNER_PASSES = fixed_array("load", "long", "ultralong", "behind", "card")     //! the words of `--only` past the bench's kinds and the arms

//! `only`'s first word that names no row kind, no pass and no arm of `arms`; "" when every word names something
def only_unknown(only : string; arms : array<string>) : string {
    var inscope words <- split(only, ",")
    for (w in words) {
        return w if (!is_bench_kind(w) && find_index(RUNNER_PASSES, w) < 0 && (w == "off" || find_index(arms, w) < 0))
    }
    return ""
}

//! a card start's bench flags: the cell's base and context, the corpus files, and the arm of a start that speculates -
//! `off` for the plain long-reply run
def card_bench_flags(args : RunnerArgs; arm : string; long_plain : bool; cell : CardCell) : array<string> {
    var inscope files <- card_corpus_files(args)
    var flags <- ["--shared-base", "{cell.base}", "--ctx", "{cell.ctx}"]
    flags |> reserve(6 + 2 * length(files))
    for (file in files) {
        flags |> push("--base-corpus")
        flags |> push(file)
    }
    if (long_plain || arm != "off") {
        flags |> push("--arm")
        flags |> push(long_plain ? "off" : arm)
    }
    return <- flags
}

//! the bench child's command line against the server at `port`, the runner's own bench flags passed on
def bench_argv(args : RunnerArgs; entry, stem, arm : string; port, streams : int; long_plain : bool = false; ctx : int = 0; behind_tag : string = "";
               cell : CardCell = CardCell(); sees : bool = true) : array<string> {
    var a <- [get_das_exe(), path_join(get_das_root(), "utils/serverbench/model_bench.das"), "-dasroot", get_das_root(), "--",
        "--url", "http://127.0.0.1:{port}", "--model", entry, "--out", "{stem}.bench.json", "--raw", "{stem}.requests.jsonl"]
    if (cell.streams > 0) {
        var inscope flags <- card_bench_flags(args, arm, long_plain, cell)
        a |> push_from(flags)
    } elif (long_plain) {
        a |> push_from(["--arm", "off"])
    } elif (arm == "wide") {
        a |> push("--wide")
    } elif (arm == "ultralong") {
        a |> push_from(["--ultralong", "{ctx}"])
    } elif (arm == "behind") {
        a |> push_from(["--behind", "{ctx}", "--slot-tag", base_name(stem)])
    } elif (arm != "off") {
        a |> push_from(["--arm", arm])
        if (empty(behind_tag) && !empty(args.only) && !only_names(args.only, arm)) {   // started for its eyeball alone
            a |> push_from(["--only", "eyeball"])
        }
    } elif (!empty(args.only)) {
        a |> push_from(["--only", bench_kinds_of(args.only)])
    }
    if (!empty(behind_tag)) {   // an arm's rows, or the plain rows they are read against, behind the plain pass's bases
        a |> push_from(["--behind", "{ctx}", "--slot-tag", behind_tag])
    }
    if (!empty(args.lengths)) {
        a |> push_from(["--lengths", args.lengths])
    }
    if (!sees) {
        a |> push("--no-pictures")
    }
    if (args.quick) {
        a |> push("--quick")
    }
    if (streams > 0) {
        a |> push_from(["--streams", "{streams}"])
    }
    if (args.max_length > 0) {
        a |> push_from(["--max-length", "{args.max_length}"])
    }
    if (args.cell_seconds > 0) {
        a |> push_from(["--cell-seconds", "{args.cell_seconds}"])
    }
    if (args.reps > 0) {
        a |> push_from(["--reps", "{args.reps}"])
    }
    if (!empty(args.run_id)) {
        a |> push_from(["--run-id", args.run_id])
    }
    if (!empty(args.config)) {
        a |> push_from(["--config", args.config])
    }
    return <- a
}

//! the load bench's command line against the server at `port`: an agent a stream unless the entry says otherwise, a minute under --quick
def load_argv(args : RunnerArgs; stem : string; port : int; s : Settings; sees : bool) : array<string> {
    let agents = s.load.agents > 0 ? s.load.agents : max(s.server.streams, 1)
    let planned = s.load.minutes > 0.0 ? s.load.minutes : 3.0
    let minutes = args.quick ? min(planned, 1.0) : planned
    var a <- [get_das_exe(), path_join(get_das_root(), "utils/serverbench/load_bench.das"), "-dasroot", get_das_root(), "--", "--url", "http://127.0.0.1:{port}",
        "--agents", "{agents}", "--minutes", "{minutes}", "--rows", "{stem}.bench.json", "--raw", "{stem}.requests.jsonl"]
    if (s.server.ctx > 0) {
        a |> push_from(["--context", "{s.server.ctx}"])
    }
    if (sees && !empty(s.projector) && s.load.picture_agents > 0) {
        a |> push_from(["--picture-agents", "{min(s.load.picture_agents, agents)}"])
    }
    return <- a
}

//! where the run's model files are: the folder asked, else the box's
def run_models_dir(args : RunnerArgs) : string => empty(args.models_dir) ? models_dir() : args.models_dir

//! the card pass's corpus files under the run's models directory, in `CARD_CORPUS`'s order
def card_corpus_files(args : RunnerArgs) : array<string>
    => <- [for (rel in CARD_CORPUS); path_join(run_models_dir(args), rel)]

//! the entries a run covers: the ones named, else every model of the config by name
def entries_of(config : BenchConfig; named : array<string>) : array<string> {
    return clone_to_move(named) if (!empty(named))
    var names <- [for (name in keys(config.models)); name]
    sort(names)
    return <- names
}

//! the server flags of `arm` for one side, the model's drafter path in place of `\{drafter\}`; empty for `off`, for an
//! arm the config does not name, and for one with no flags on that side
def arm_flags(var config : BenchConfig; arm, drafter : string; reference : bool) : array<string> {
    return <- array<string>() if (arm == "off" || !key_exists(config.arm_flags, arm))
    let plan & = unsafe(config.arm_flags[arm])
    return <- [for (f in reference ? plan.llama : plan.das); replace(f, "\{drafter\}", drafter)]
}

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

//! one side of `entry`'s page from the files under `dir`: `side` is "" for ours and ".ref" for the reference's. The card
//! says who ran; the rows are every run file's of the side, joined.
def report_side(dir, entry, side : string; config : BenchConfig; s : Settings) : ReportSide {
    var page : ReportSide
    var models : array<BenchModel>
    if (read_bench_records(path_join(dir, "{entry}{side}.card.json"), models) && !empty(models) && !empty(models[0].runs)) {
        let run & = unsafe(models[0].runs[0])
        page.engine = run.engine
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
    return <- page
}

//! `entry`'s page written under `dir` from both sides' files; false when neither side holds a row or the page does not write
def write_report(dir, entry : string; config : BenchConfig; s : Settings) : bool {
    var ours <- report_side(dir, entry, "", config, s)
    var theirs <- report_side(dir, entry, ".ref", config, s)
    let path = path_join(dir, "{entry}.md")
    let wrote = (!empty(ours.run.tests) || !empty(theirs.run.tests)) && fwrite(path, model_report(entry, ours, theirs))
    if (wrote) {
        print("model_bench_run: {entry}: page {path}\n")
    }
    delete ours
    delete theirs
    return wrote
}

//! how a server's run ended: `why` names what kept it from serving ("" when it served), `rc` the bench children's exit
//! codes or-ed, `stopped` whether it exited inside its stop time once asked
struct ServerRun {
    why : string
    rc : int
    stopped : bool
}

//! the lines a child has ready, each to `log`
def private pump(var p : process; log : FILE const?) {
    unsafe(process_drain(p) $(line) {
        fprint(log, "{line}\n")
    })
}

//! `bench` run to its end as a child, its lines printed as they come and `server`'s kept drained into `log` meanwhile
//! (a child whose output nobody reads stops at a full pipe); the bench's exit code
def private run_bench(bench : array<string>; var server : process; log : FILE const?) : int {
    var rc = process_running
    with_process(bench) $(var b) {
        while (rc == process_running) {
            unsafe(process_drain(b) $(line) {
                print("{line}\n")
            })
            pump(server, log)
            rc = unsafe(process_poll(b))
            if (rc == process_running) {
                sleep(50u)
            }
        }
        unsafe(process_drain(b) $(line) {
            print("{line}\n")
        })
    }
    return rc
}

//! true once `port` names `model` in its list; false with `why` set when the child exits first, when `secs` pass, or
//! when the list that answers does not name it - another process holds the port
def private wait_serving(var p : process; log : FILE const?; port, secs : int; model : string; var why : string&) : bool {
    for (_i in range(secs)) {
        pump(p, log)
        let models = server_models(port)
        if (!empty(models)) {
            why = find(models, model) >= 0 ? "" : "the server on port {port} does not name {model}: another process holds the port"
            return empty(why)
        }
        if (unsafe(process_poll(p)) != process_running) {
            why = "the server exited before it answered"
            return false
        }
        sleep(1000u)
    }
    why = "the server did not answer in {secs} s"
    return false
}

//! `server` up as a child of this process, every command line of `benches` run against it in turn, then the server
//! down. The child is the runner's to the end: its output goes to `log`, and closing its handle stops whatever of it
//! still runs, so a server that never answers or never stops takes no port into the next start.
def run_server(server : Server; port, boot_secs : int; log, model : string; benches : array<array<string>>) : ServerRun {
    var run : ServerRun
    let flog = fopen(log, "wb")
    if (flog == null) {
        run.why = "the log {log} does not open"
        return run
    }
    with_process(server.argv, server.tree, server.env) $(var p) {
        if (wait_serving(p, flog, port, boot_secs, model, run.why)) {
            for (bench in benches) {
                run.rc |= run_bench(bench, p, flog)
            }
            if (server.asks_stop) {
                POST("http://127.0.0.1:{port}/shutdown", "") $(_resp) {
                }
            } else {
                unsafe(process_terminate(p))
            }
            for (_i in range(STOP_SECONDS * 10)) {
                pump(p, flog)
                run.stopped = unsafe(process_poll(p)) != process_running
                break if (run.stopped)
                sleep(100u)
            }
        }
        pump(p, flog)
    }
    fclose(flog)
    return run
}

//! a start whose rows are read with no drafter: every one but a drafter's own
[arch(at = "ARCHITECTURE.md#model-bench")]
def private plain_start(arm : string) : bool => arm == "off" || arm == "wide" || arm == "load" || arm == "ultralong" || arm == "behind"

//! `--mtp=false` stays one argument: our server reads the flag alone as on
[arch(at = "ARCHITECTURE.md#model-bench")]
def pass_flags(args : RunnerArgs; arm, out_dir : string; var extra : array<string>; behind_arm : bool = false; card_plain : bool = false) {
    if ((card_plain || plain_start(arm)) && empty(args.llama_server) && empty(args.server_arg)) {
        extra |> push("--mtp=false")
    }
    if (arm == "behind" || behind_arm) {
        let slots = empty(args.slot_dir) ? path_join(out_dir, "slots") : args.slot_dir
        mkdir_rec(slots)
        extra |> push_from(["--slot-save-path", slots])
    }
}

//! a start's files under `out_dir`: the side's name for the plain start, the arm or pass after it for another, an
//! arm's start of the behind pass under that pass's name, and a card start under its cell (`card_stem`)
def start_stem(out_dir, side, arm : string; behind_arm : bool; cell : CardCell = CardCell()) : string {
    return path_join(out_dir, "{side}.{card_stem(cell, arm)}") if (cell.streams > 0)
    return path_join(out_dir, arm == "off" ? side : (behind_arm ? "{side}.behind.{arm}" : "{side}.{arm}"))
}

//! One arm or pass of one model: its server up, the bench against it, the server down - or no start at all, and true, where
//! `--only` leaves this start no row. The rows join `into`; false when the server did not serve or stop, or the bench
//! refused a cell. `card` takes the server and command line. `behind_arm` is an arm's start of the behind pass: `s.server`
//! is that pass's, with its slot folder, and the bench runs the arm behind the plain pass's bases. `cell` is a card start's:
//! `s.server` is the cell's, `arm` its speculative arm or `off`, and the bench runs its shared-base rows.
def run_arm(args : RunnerArgs; var config : BenchConfig; entry, arm, gguf, out_dir : string; s : Settings; var card : CardServer&; var into : RunOut; behind_arm : bool = false;
            cell : CardCell = CardCell()) : bool {
    let port = args.port > 0 ? args.port : DEFAULT_PORT
    let named = drafter_of(s, arm)
    let drafter = empty(named) ? "" : path_join(run_models_dir(args), named)
    let drafting = !plain_start(arm)
    var inscope extra <- arm_flags(config, arm, drafter, reference_side(args))
    pass_flags(args, arm, out_dir, extra, behind_arm, cell.streams > 0 && arm == "off")
    if (drafting && empty(extra)) {
        print("model_bench_run: {entry} arm {arm} SKIPPED - the config's arm_flags name no flags for it on this server\n")
        return false
    }
    var inscope projector <- projector_flags(args, s, cell.streams > 0 ? "card" : arm)
    let sees = !empty(projector) || !empty(args.server_arg)   // another server's command line says for itself what it takes
    var inscope server <- entry_server(args, s, gguf, port, extra, projector)
    if (empty(server.argv) || (drafting && !empty(drafter) && !fexist(drafter))) {
        print("model_bench_run: {entry} arm {arm} SKIPPED - the server's binary or the drafter {drafter} is not there\n")
        return false
    }
    if (!empty(server_models(port))) {
        print("model_bench_run: {entry} REFUSED - something already answers on port {port}: one model process a box\n")
        return false
    }
    let side = side_stem(args, entry)
    let stem = start_stem(out_dir, side, arm, behind_arm, cell)
    let behind_tag = behind_arm || arm == "behind" ? "{side}.behind" : ""   // the plain pass's slot files serve every start of the pass
    let line = line_of(server.argv)
    card = CardServer(engine = server.engine, flavor = server.flavor, sha = server.sha, versioned = server.versioned,
        line = empty(card.line) ? line : "{card.line} ; {line}")
    print("model_bench_run: {entry} [{arm}]: {line}\n")
    let carded = cell.streams > 0
    let long_plain = (length(s.arms) > 1 && (carded ? cell.arms && arm == "off"
        : (arm == "behind" || (arm == "off" && (empty(args.only) || only_names(args.only, "long"))))))
    let main_run = carded || arm != "off" || empty(args.only) || !empty(bench_kinds_of(args.only))
    var inscope benches : array<array<string>>
    remove("{stem}.requests.jsonl")
    remove("{stem}.bench.json")
    if (main_run) {
        benches |> emplace(arm == "load" ? load_argv(args, stem, port, s, sees)
            : bench_argv(args, entry, stem, arm, port, s.server.streams, false, s.server.ctx, behind_arm ? behind_tag : "", cell, sees))
    }
    if (long_plain) {
        remove("{stem}.long.bench.json")
        remove("{stem}.long.requests.jsonl")
        benches |> emplace(bench_argv(args, entry, "{stem}.long", arm, port, s.server.streams, true, s.server.ctx, behind_tag, cell))
    }
    if (empty(benches)) {   // --only long at a model with one arm: no long-reply rows to read
        print("model_bench_run: {entry} [{arm}] SKIPPED - nothing of --only {args.only} runs at this start\n")
        return true
    }
    let run = run_server(server, port, args.boot_seconds > 0 ? args.boot_seconds : DEFAULT_BOOT_SECONDS, "{stem}.server.log", base_name(gguf), benches)
    if (!empty(run.why)) {
        print("model_bench_run: {entry} [{arm}] FAILED - {run.why}; see {stem}.server.log\n")
        return false
    }
    if (!run.stopped) {
        print("model_bench_run: {entry} [{arm}]: the server ran {STOP_SECONDS} s past its stop and was killed\n")
    }
    var took = !main_run || take_run("{stem}.bench.json", into)
    if (long_plain) {
        took = take_run("{stem}.long.bench.json", into) && took
    }
    if (!took) {
        print("model_bench_run: {entry} [{arm}] FAILED - a bench run wrote no file under {stem} (exit {run.rc})\n")
    }
    return took && run.rc == 0 && run.stopped
}

//! false where the config names no such card, a corpus file is not under the models directory, or a start failed
[arch(at = "ARCHITECTURE_BASE.md#card-pass")]
def run_card(args : RunnerArgs; var config : BenchConfig; entry, gguf, out_dir : string; s : Settings; var card : CardServer&; var into : RunOut) : bool {
    if (!key_exists(config.cards, args.card)) {
        print("model_bench_run: {entry} REFUSED - the config names no card '{args.card}'\n")
        return false
    }
    for (file in card_corpus_files(args)) {
        if (!fexist(file)) {
            print("model_bench_run: {entry} REFUSED - the card pass's corpus file {file} is not there (fetch_models.das -- -o corpus/ --fetch)\n")
            return false
        }
    }
    var ok = true
    var cells := unsafe(config.cards[args.card]).cells
    for (cell in cells) {
        var at := s
        at.server.ctx = cell.ctx
        at.server.streams = cell.streams
        at.server.flags := cell.flags
        for (arm in s.arms) {
            continue if (arm != "off" && !(cell.arms && behind_arm_runs(args.only, arm, s.arms)))
            ok = run_arm(args, config, entry, arm, gguf, out_dir, at, card, into, false, cell) && ok
        }
        delete at
    }
    delete cells
    return ok
}

//! `run_arm` on a server of the pass's own `plan`
def private run_pass(args : RunnerArgs; var config : BenchConfig; entry, arm, gguf, out_dir : string; s : Settings; plan : ServerPlan; var card : CardServer&; var into : RunOut;
                     behind_arm : bool = false) : bool {
    var own := s
    own.server := plan
    let ok = run_arm(args, config, entry, arm, gguf, out_dir, own, card, into, behind_arm)
    delete own
    return ok
}

def out_dir_of(args : RunnerArgs) : string => empty(args.out_dir) ? path_join(get_das_root(), "logs/model_bench") : args.out_dir

//! the model file or folder of `entry` under the run's models directory: `<entry>.gguf`, or the entry's own `file`
def model_path(args : RunnerArgs; entry : string; s : Settings) : string
    => path_join(run_models_dir(args), empty(s.file) ? "{entry}.gguf" : s.file)

//! One model: the arms of its entry and the passes that `--only` and the flags start, then its card and page over their
//! rows; `--report` writes the page alone. False when a start failed, or a run that times rows wrote no card
[arch(at = "ARCHITECTURE.md#model-bench-runner")]
def run_model(args : RunnerArgs; var config : BenchConfig; entry : string; s : Settings; hardware : HardwareInfo) : bool {
    let gguf = model_path(args, entry, s)
    let out_dir = out_dir_of(args)
    return write_report(out_dir, entry, config, s) if (args.report)
    if (!stat(gguf).is_valid) {
        print("model_bench_run: {entry} SKIPPED - {gguf} is not there\n")
        return false
    }
    mkdir_rec(out_dir)
    var all : RunOut
    var card : CardServer
    var ok = true
    let unknown = only_unknown(args.only, s.arms)
    if (!empty(unknown)) {
        print("model_bench_run: {entry} REFUSED - --only names '{unknown}', which is no kind ({join(BENCH_KINDS, ", ")}), no pass ({join(RUNNER_PASSES, ", ")}) and no arm of the entry ({join(s.arms, ", ")})\n")
        return false
    }
    for (arm in s.arms) {
        continue if (!arm_runs(args.only, arm))
        ok = run_arm(args, config, entry, arm, gguf, out_dir, s, card, all) && ok
    }
    if (args.wide && s.wide_server.streams > 0) {
        ok = run_pass(args, config, entry, "wide", gguf, out_dir, s, s.wide_server, card, all) && ok
    }
    if ((args.load || only_names(args.only, "load")) && s.load_server.streams > 0) {
        ok = run_pass(args, config, entry, "load", gguf, out_dir, s, s.load_server, card, all) && ok
    }
    if ((args.ultralong || only_names(args.only, "ultralong")) && s.ultralong_server.ctx > 0) {
        ok = run_pass(args, config, entry, "ultralong", gguf, out_dir, s, s.ultralong_server, card, all) && ok
    }
    if ((args.behind || only_names(args.only, "behind")) && s.ultralong_server.ctx > 0) {
        ok = run_pass(args, config, entry, "behind", gguf, out_dir, s, s.ultralong_server, card, all) && ok
        for (arm in s.arms) {
            continue if (arm == "off" || !behind_arm_runs(args.only, arm, s.arms))
            ok = run_pass(args, config, entry, arm, gguf, out_dir, s, s.ultralong_server, card, all, true) && ok
        }
    }
    if (!empty(args.card)) {
        ok = run_card(args, config, entry, gguf, out_dir, s, card, all) && ok
    }
    let stem = path_join(out_dir, side_stem(args, entry))
    let history = empty(args.history_dir) ? bench_history_root() : args.history_dir
    let carded = !empty(all.tests) && write_card("{stem}.card.json", gguf, empty(args.gpu) ? "vulkan" : args.gpu, args.note, history, card, hardware, all)
    let eyes_alone = args.only == "eyeball"   // no timed row to card: the eyeball's verdicts are the run
    let card_note = carded ? "card {stem}.card.json" : (eyes_alone ? "no card - the eyeball alone" : "NO card written")
    print("model_bench_run: {entry}: {length(all.eyeball)} eyeball replies, {length(all.tests)} row(s) over {length(s.arms)} arm(s), {length(all.refused)} refused, {card_note}\n")
    delete all
    if (carded) {
        write_report(out_dir, entry, config, s)
    }
    return ok && (carded || eyes_alone)
}

//! `--full-card` as the flags it stands for: our server's family among them, since no other server has one
def spelled_out(args : RunnerArgs) : RunnerArgs {
    var all := args
    all.wide ||= args.full_card
    all.load ||= args.full_card
    all.family ||= args.full_card && empty(args.server_arg) && empty(args.llama_server)
    return <- all
}

//! what a family check runs: the shared engine in the reference's place, then the family, both on `entry`
struct FamilyCheck {
    shared_engine : RunnerArgs = RunnerArgs()
    family : RunnerArgs = RunnerArgs()
    entry : Settings
}

//! Both sides run one plan: the load pass with it unless --only says otherwise, and no picture agents in it, since the shared engine
//! sees no picture. Their files go to a folder of their own: a reference of another server in the run's folder is not read
def family_check_of(args : RunnerArgs; s : Settings) : FamilyCheck {
    var both := args
    both.load ||= empty(args.only)
    both.out_dir = path_join(out_dir_of(args), "family_check")
    var check <- FamilyCheck(shared_engine := both, family := both, entry := s)
    delete both
    check.shared_engine.family = false
    check.shared_engine.as_reference = true
    check.family.family = true
    check.entry.load.picture_agents = 0
    return <- check
}

//! the run files an earlier check of `entry` left under `dir`: a pass this one does not run would be compared off them
def private forget_check(dir, entry : string; config : BenchConfig; s : Settings) {
    var inscope parts <- run_file_suffixes(config, s)
    for (part in parts) {
        remove(path_join(dir, "{entry}{part}.bench.json"))
        remove(path_join(dir, "{entry}.ref{part}.bench.json"))
    }
}

//! why --family-check does not run beside the flags that name a server or a side, "" when it does: the two sides would be one server
def family_check_why(args : RunnerArgs) : string {
    let named = !empty(args.server_arg) || !empty(args.llama_server) || args.as_reference
    return args.family_check && named ? "--family-check starts both sides itself: it takes no --server-arg, no --llama-server and no --as-reference" : ""
}

//! the cells `run` refused, a line each; true where there is none
def private nothing_refused(entry, side : string; run : RunOut) : bool {
    for (cell in run.refused) {
        print("model_bench_run: {entry} REFUSED on {side}: {cell.cell}: {cell.why}\n")
    }
    return empty(run.refused)
}

//! One model on the shared engine, then on its family's code, and the rows the family is slower at. False where a side failed, a
//! row is slower, one was refused, or the two share none
[arch(at = "ARCHITECTURE_PASSES.md#family-check")]
def check_family(args : RunnerArgs; var config : BenchConfig; entry : string; s : Settings; hardware : HardwareInfo) : bool {
    if (empty(s.family)) {
        print("model_bench_run: {entry} REFUSED - --family-check reads an entry with a `family`, and it names none\n")
        return false
    }
    var inscope check <- family_check_of(args, s)
    let dir = check.family.out_dir
    var ok = true
    if (!args.report) {
        forget_check(dir, entry, config, s)
        ok = run_model(check.shared_engine, config, entry, check.entry, hardware)
        ok = run_model(check.family, config, entry, check.entry, hardware) && ok
    }
    var inscope ours <- report_side(dir, entry, "", config, s)
    var inscope theirs <- report_side(dir, entry, ".ref", config, s)
    ok = nothing_refused(entry, "the family", ours.run) && ok
    ok = nothing_refused(entry, "the shared engine", theirs.run) && ok
    let found = slower_rows(ours.run, theirs.run)
    for (line in found.slower) {
        print("model_bench_run: {entry} SLOWER {line}\n")
    }
    print("model_bench_run: {entry}: {length(found.slower)} of {found.compared} rows more than a tenth slower on --family {s.family} than on the shared engine\n")
    return ok && empty(found.slower) && found.compared > 0
}

//! every entry the flags name, each through `run_model`, or `check_family` under --family-check; the models that failed
def run_models(args : RunnerArgs; var config : BenchConfig) : int {
    var entries <- entries_of(config, args.model)
    let hardware = gather_hardware()
    var failed = 0
    for (entry in entries) {
        var picked <- settings_of(config, entry)
        let ok = args.family_check ? check_family(args, config, entry, picked.s, hardware) : run_model(args, config, entry, picked.s, hardware)
        failed += ok ? 0 : 1
        delete picked
    }
    print("model_bench_run: {length(entries)} model(s), {failed} failed\n")
    delete entries
    return failed
}

[export, arch(at = "ARCHITECTURE.md#model-bench-runner")]
def main : int {
    var r <- parse_args(type<RunnerArgs>)
    if (r |> is_err) {
        print("error: {r |> unwrap_err}\n\n")
        print_help(get_command_info(type<RunnerArgs>), "model_bench_run")
        return 1
    }
    let asked <- r |> move_unwrap
    let args <- spelled_out(asked)
    if (args.help) {
        print_help(get_command_info(type<RunnerArgs>), "model_bench_run")
        return 0
    }
    let stray = unclaimed_flag_refusal(get_user_args(), get_command_info(type<RunnerArgs>), "`model_bench_run --help`")
    if (!empty(stray)) {   // a mistyped flag would time another configuration under the asked one's name
        print("error: {stray}\n")
        return 1
    }
    let one_sided = family_check_why(args)
    if (!empty(one_sided)) {
        print("error: {one_sided}\n")
        return 1
    }
    let config_path = empty(args.config) ? default_config_path() : args.config
    var config : BenchConfig
    if (!read_config(config_path, config)) {
        print("error: the config {config_path} does not read\n")
        return 1
    }
    let limit = container_memory_limit()
    if (limit >= 0l) {
        print("model_bench_run: MEMORY the container's limit is {gb_text(limit)} GB (cgroup memory.max)\n")
    }
    let short = args.report ? "" : memory_floor_why(limit, args.min_memory_gb)
    if (!empty(short)) {
        print("error: MEMORY {short} - no server starts\n")
        return 1
    }
    let mem0 = container_memory_events()
    let failed = run_models(args, config)
    let mem = memory_step_line("the run", limit, mem0, container_memory_events())
    if (mem.kill) {
        print("error: MEMORY {mem.text} - its rows are not a measurement\n")
        return 1
    } elif (!empty(mem.text)) {
        print("model_bench_run: {mem.text}")
    }
    return failed > 0 ? 1 : 0
}
