options gen2
options indenting = 4

module _model_bench shared public

//! What the model bench (`model_bench.das`) and its runner (`model_bench_run.das`) share, with no engine module behind
//! it: the config file's shape, a model's settings resolved from it, and the run file the bench writes for the runner.

require math
require daslib/fio
require strings   // find, slice
require daslib/strings_boost   // split
require daslib/strings_convert   // try_to_int

//! how a runner starts the server for a model
struct ServerPlan {
    @optional ctx : int                    //! the context a stream gets, in tokens
    @optional streams : int
    @optional flags : array<string>        //! more server arguments, one an element
}

//! how a speculative arm starts each server: more arguments, `\{drafter\}` in one standing for the model's drafter file
struct ArmPlan {
    @optional das : array<string>
    @optional llama : array<string>
}

//! the load pass's agents (`load_bench.das`)
struct LoadPlan {
    @optional agents : int
    @optional minutes : float
    @optional picture_agents : int         //! the ones that open every conversation on a picture, where the model has a projector; -1 = none, over a default that names some
}

//! what a model's cells run under: the config's defaults, a field of its own entry over each
struct Settings {
    @optional lengths : array<int>         //! prompt lengths in tokens, ascending; 0 is the task alone
    @optional widths : array<int>
    @optional wide_widths : array<int>
    @optional width_lengths : array<int>
    @optional reply_tokens : int
    @optional eyeball_reply_tokens : int   //! an eyeball turn's reply, where a model reasons ahead of every answer; 0 leaves the bench's own
    @optional arm_reply_tokens : int       //! the reply of a speculative arm's rows, and of the plain rows they are read against: long enough to be past the reply's opening
    @optional reps : int
    @optional cell_seconds : int
    @optional count_alone : bool           //! too small a model to give a phrase back out of a text: its rows' checks ask it for the count alone
    @optional arms : array<string>         //! the arms a runner starts a server for, in order; `off` is the plain one and runs the whole ladder
    @optional drafter : string             //! the draft model of the arms that take one, a path under the models directory
    @optional drafters : table<string; string>   //! an arm's own draft model, where a model has more than one
    @optional file : string                //! the model under the models directory where it is not `<entry>.gguf`: a file in a folder, or a checkpoint's folder
    @optional cliff_share : float          //! a rate under this share of the rung before it is a cliff
    @optional stall_times : float          //! a gap between reply chunks past this many times the usual one (`has_stall`) is a stall
    @optional unfair_times : float         //! a wave whose last first text comes past this many times its width times the first one's is unfair
    @optional server : ServerPlan
    @optional ultralong_server : ServerPlan   //! the ultralong pass's server: the model's whole context, one stream
    @optional wide_server : ServerPlan     //! the wide pass's server: the streams its widest wave takes, each with room for the longest width prompt
    @optional load_server : ServerPlan     //! the load pass's server: a stream an agent, each with room for an agent's conversation
    @optional load : LoadPlan
    @optional family : string              //! our server's `--family` for it: the module that serves it on its own code; "" = the shared engine
    @optional projector : string           //! the file it sees pictures through, a path under the models directory; "" = it takes no picture row
    @optional pictures : array<string>     //! the sizes of the picture rows, `640x480` one, from the smallest up
}

//! one server start of a card's pass: `streams` streams of `ctx` tokens, every stream opening on one base of `base` tokens
struct CardCell {
    streams : int
    ctx : int
    base : int
    @optional flags : array<string>        //! more server arguments, one an element
    @optional arms : bool                  //! the entry's speculative arms get a start of their own at this cell
}

//! what a card holds at once, in explicit numbers: its cells run in order, and one that does not fit its card fails
struct CardPlan {
    cells : array<CardCell>
}

struct BenchConfig {
    defaults : Settings
    @optional arm_flags : table<string; ArmPlan>
    @optional cards : table<string; CardPlan>   //! the card pass's profiles, a card's name each
    models : table<string; Settings>
}

//! one row as a ladder record's `tests` entry
struct TestRow {
    tok_s : double              //! the median over the reps
    stddev : double
    @optional prompt_tokens : int64
    @optional reps : int
    @optional ttft_ms : double  //! a decode row's median time to the first reply text
    @optional server_tok_s : double   //! the same rate on the server's own clock, where it reports one
    @optional stream_tok_s : double   //! a width row's median rate of one stream
    @optional done_ms : double        //! a width row's median time from the wave's send to its last stream's last text
    @optional draft_n : int64         //! a speculative row's drafted tokens over its reps
    @optional draft_n_accepted : int64
    @optional encode_ms : double      //! a picture row's median time of the picture's encode, on the server's own clock, where it reports one
    @optional cached_tokens : int64   //! a behind row's prompt tokens read off the cache: its rate is over the rest
    @optional quotes : int            //! a shared-base row's replies, each asked to quote a section of the base
    @optional quotes_right : int      //! ... and the ones that opened on their section's text
    @optional check : string          //! what the row's untimed check read: "ok", why it read wrong, "" for a row that asks none
    @optional check_reply : string    //! ... and a reply of it, the first wrong one's where one is
    @optional flags : string
}

//! a cell the run could not report
struct Refusal {
    cell : string
    why : string
}

//! what the run was, beside its rows
struct Provenance {
    cmd : string
    url : string
    entry : string
    reply_tokens : int
    reps : int
    cell_seconds : int
    corpus : string
    corpus_bytes : int
    chars_per_token : float
    base_tokens : int64         //! the prompt tokens of the task alone, the chat template's among them
    stopped : string            //! why the ladder ended short of its last length, "" when it did not
    @optional tune : string     //! the server's own word for how its kernels were chosen, "" where it says none
    @optional exec : string     //! the server's own word for how its program runs, "" where it says none
}

[arch(at = "ARCHITECTURE.md#model-bench-runner")]
def card_flavor(tune, runner_flavor : string) : string {
    let word_end = find(tune, " ")
    return empty(tune) ? runner_flavor : (word_end < 0 ? tune : slice(tune, 0, word_end))
}

//! one reply of a run's eyeball: the mode it was asked in (`plain`, `@2`, `:dflash2`), the ask, the reply's opening, why it
//! reads wrong ("" when it reads right), and what a reader should know of a reply that reads right ("" for nothing)
struct EyeballReply {
    mode : string
    ask : string
    why : string
    note : string
    reply : string
}

let APART_FROM_PLAIN = "not the plain one-stream reply"    //! a reply that is not what the plain start said to the same ask at one stream

//! the file a bench run writes (`--out`)
struct RunOut {
    bench : Provenance
    tests : table<string; TestRow>
    refused : array<Refusal>
    @optional eyeball : array<EyeballReply>
}

//! a reply that reads right and is noted as not what one stream with no drafts said to the same ask
def is_apart(reply : EyeballReply) : bool => empty(reply.why) && reply.note == APART_FROM_PLAIN

//! Notes every reply that reads right and is not the plain start's one-stream reply to the same ask - a wave's and an arm's alike,
//! whatever its own server said alone - and clears the note of one that is. The plain start's is the run's first plain reply that
//! reads right: the later passes' plain servers are other settings. How many replies of the run are apart (`is_apart`)
def note_apart(var run : RunOut) : int {
    var plain : table<string; string>   // nolint:STYLE027 an ask's first reply stays; a comprehension would keep its last
    for (reply in run.eyeball) {
        if (reply.mode == "plain" && empty(reply.why) && !key_exists(plain, reply.ask)) {
            plain |> insert(reply.ask, reply.reply)
        }
    }
    var apart = 0
    for (reply in run.eyeball) {
        if (empty(reply.why) && key_exists(plain, reply.ask)) {
            reply.note = (plain?[reply.ask] ?? "") != reply.reply ? APART_FROM_PLAIN : ""
        }
        apart += is_apart(reply) ? 1 : 0
    }
    delete plain
    return apart
}

//! the draft model `arm` takes under `s`: the arm's own, else the model's one; "" where it names none
def drafter_of(s : Settings; arm : string) : string => s.drafters?[arm] ?? s.drafter

//! where the files the bench reads by default sit: the folder of a baked program, else the daslang root
def bench_root() : string => is_standalone_exe() ? dir_name(get_executable_path()) : get_das_root()

def default_config_path() : string => path_join(bench_root(), "utils/serverbench/model_bench.json")

//! the card pass's text under the models directory, in the order a base is cut from it: `performance/model_specs.das`
//! pins each as a fixture, so `fetch_models.das -- -o corpus/ --fetch` brings them to a box
let CARD_CORPUS = fixed_array("corpus/miniaudio.h", "corpus/PureDOOM.h")

//! the part of a card start's file names past its side: the cell, and the arm of a start that speculates
def card_stem(cell : CardCell; arm : string) : string {
    let stem = "card.{cell.streams}x{cell.base}"
    return arm == "off" || empty(arm) ? stem : "{stem}.{arm}"
}

//! `over`'s set fields of a server plan laid over `base`
def private overlay_server(var base : ServerPlan; over : ServerPlan) {
    base.ctx = over.ctx > 0 ? over.ctx : base.ctx
    base.streams = over.streams > 0 ? over.streams : base.streams
    if (!empty(over.flags)) {
        base.flags := over.flags
    }
}

def private overlay_load(var base : LoadPlan; over : LoadPlan) {
    base.agents = over.agents > 0 ? over.agents : base.agents
    base.minutes = over.minutes > 0.0 ? over.minutes : base.minutes
    base.picture_agents = over.picture_agents != 0 ? over.picture_agents : base.picture_agents
}

//! `over`'s set fields laid over `base`
def private overlay(var base : Settings; over : Settings) {
    if (!empty(over.lengths)) {
        base.lengths := over.lengths
    }
    if (!empty(over.widths)) {
        base.widths := over.widths
    }
    if (!empty(over.wide_widths)) {
        base.wide_widths := over.wide_widths
    }
    if (!empty(over.width_lengths)) {
        base.width_lengths := over.width_lengths
    }
    if (!empty(over.arms)) {
        base.arms := over.arms
    }
    base.reply_tokens = over.reply_tokens > 0 ? over.reply_tokens : base.reply_tokens
    base.arm_reply_tokens = over.arm_reply_tokens > 0 ? over.arm_reply_tokens : base.arm_reply_tokens
    base.eyeball_reply_tokens = over.eyeball_reply_tokens > 0 ? over.eyeball_reply_tokens : base.eyeball_reply_tokens
    base.reps = over.reps > 0 ? over.reps : base.reps
    base.cell_seconds = over.cell_seconds > 0 ? over.cell_seconds : base.cell_seconds
    base.count_alone ||= over.count_alone
    base.cliff_share = over.cliff_share > 0.0 ? over.cliff_share : base.cliff_share
    base.stall_times = over.stall_times > 0.0 ? over.stall_times : base.stall_times
    base.unfair_times = over.unfair_times > 0.0 ? over.unfair_times : base.unfair_times
    overlay_server(base.server, over.server)
    base.drafter = !empty(over.drafter) ? over.drafter : base.drafter
    base.file = !empty(over.file) ? over.file : base.file
    for (arm, path in keys(over.drafters), values(over.drafters)) {
        base.drafters |> insert(arm, path)
    }
    overlay_server(base.wide_server, over.wide_server)
    overlay_server(base.ultralong_server, over.ultralong_server)
    overlay_server(base.load_server, over.load_server)
    overlay_load(base.load, over.load)
    base.family = !empty(over.family) ? over.family : base.family
    base.projector = !empty(over.projector) ? over.projector : base.projector
    if (!empty(over.pictures)) {
        base.pictures := over.pictures
    }
}

//! The config at `path` read into `config`; false when the file does not read.
def read_config(path : string; var config : BenchConfig) : bool => sscan_json(fread(path), config)

//! The settings of `entry`: the defaults, with the entry's own fields over them where the config names it. `known` says whether it did.
def settings_of(var config : BenchConfig; entry : string) : tuple<s : Settings; known : bool> {
    var s := config.defaults
    let known = !empty(entry) && key_exists(config.models, entry)
    if (known) {
        overlay(s, unsafe(config.models[entry]))
    }
    return <- (s <- s, known = known)
}

//! the bench's row kinds, the words its `--only` takes
let BENCH_KINDS = fixed_array("pp", "tg", "width", "image", "eyeball")

def is_bench_kind(word : string) : bool => find_index(BENCH_KINDS, word) >= 0

let PICTURE_SIDE_MAX = 8192

//! `640x480` as its two sides; (0, 0) for a text that is no size, or has a side past `PICTURE_SIDE_MAX`
def picture_size(text : string) : int2 {
    var inscope sides <- split(text, "x")
    return int2(0) if (length(sides) != 2)
    let size = int2(try_to_int(sides[0]) ?? 0, try_to_int(sides[1]) ?? 0)
    return min(size.x, size.y) > 0 && max(size.x, size.y) <= PICTURE_SIDE_MAX ? size : int2(0)
}
