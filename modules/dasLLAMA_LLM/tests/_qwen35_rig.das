options gen2
options _dasllama_internal = true

module _qwen35_rig shared public

require dastest/testing_boost public
require dasllama/dasllama_chat_template public   // ModelText, encode_, decode_
require dasllama/dasllama_math   // with_dasllama_jobque_
require dasllama/dasllama_sampler public
require dasllama_llm/dasllama_context_file public
require dasllama_llm/dasllama_llm public
require dasllama_llm/dasllama_slots public
require daslib/fio public
require daslib/jobque_boost
require daslib/linq   // sequence_equal
require math public
require strings public
require dasllama/dasllama_env public   // models_dir_resolved

// What the tests of every home of this family stand on. A program tests one home, whose test file says which, and requires that home's
// driver alone; the checks the homes share ask `g_home`. A model is loaded once for all that is asked of it, each check a test of its own.

let MODELS = models_dir_resolved()
//! the file every check is asked of, unless the check is about another
let MODEL = path_join(MODELS, "Qwen3.5-0.8B-Q8_0.gguf")
let MODEL_K = path_join(MODELS, "Qwen3.5-0.8B-Q4_K_M.gguf")
//! the model with routed experts: the whole of it, in the smallest format it is published in
let MODEL_ROUTED = path_join(MODELS, "Qwen3.6-35B-A3B-UD-IQ2_XXS.gguf")
//! ... and with a drafting head in the file, which that format is not published with
let DRAFTING_ROUTED = path_join(MODELS, "Qwen3.6-35B-A3B-MTP-IQ4_XS-pure.gguf")
let TOWER = path_join(MODELS, "mmproj-Qwen3.5-0.8B-F16.gguf")
let TOWER_ROUTED = path_join(MODELS, "mmproj-Qwen3.6-35B-A3B-F16.gguf")

let NEAR_TIE = 0.25             //! two tokens whose logits lie no farther apart are told from each other by how a card rounds
let NEAR_TIE_WIDE = 1.0         //! ... where a last bit that rounds the other way is another of a cache's sixteen codes, or another expert

//! A home as its tests drive it: the driver's own calls, and what a check looks up in a model the driver serves. The CPU's drafts nothing
//! and has no card, and leaves those unanswered
class Qwen35Home {
    def abstract const name : string
    def abstract const away : string                            //! why this box has no such home, "" = it has
    def abstract const refuses(path : string; how : LlmSettings) : string
    def abstract const image_name(path : string; how : LlmSettings) : string
    def abstract const image_ready(path : string; how : LlmSettings) : bool
    def abstract const bake(path : string; how : LlmSettings) : string
    def abstract const load(path : string; how : LlmSettings; var why : string&) : LlmModel?
    def const keeps(_kv : KVDtype) : bool => true               //! this box's card keeps a cache so
    def const repeats : string => ""                            //! what the model goes on with word for word, told it over and over; "" = the checks' tale
    //! how far under a step's pick a token may lie that another way to take the same rows says in its place; 0 = every way says the same
    def const near_tie(in_4_bits : bool) : float => in_4_bits ? NEAR_TIE_WIDE : NEAR_TIE
    //! the drafts a check asks for that names none, `_blocks` = a block drafter's; -1 = as many as the driver has of itself
    def const drafts(_blocks : bool) : int64 => -1l
    //! the driver's own record of a stream
    def const slot_of(_m : LlmModel?; _id : int64) : Slot? => null
    //! the descriptor sets a model has made: those that bind the same places are one
    def const sets_made(_m : LlmModel?) : int64 => 0l
    //! the bytes of weights a model has the card hold
    def const weight_bytes(_m : LlmModel?) : uint64 => 0ul
    //! the bytes a model planned on the card beyond its streams and the cache's spare rows; 0 = the home has no spare rows
    def const bytes_beside_cache(_m : LlmModel?; _kv : KVDtype) : uint64 => 0ul
    //! what one conversation takes in a file
    def const cut_of(_m : LlmModel?) : ContextCut => ContextCut()
    //! What a stream on a card, or its checkpoint `save` (-1 = the stream), goes on from: the states of its first deltanet and its last,
    //! the rows ahead of their next convolutions, and the model's last row, in the order of `GOES_ON`
    def const goes_on_from(_m : LlmModel?; _id, _save : int64) : array<array<float>> => <- array<array<float>>()
    //! the first `rows` rows of a stream's ring, a made drafter's one layer: keys, then values
    def const ring_rows(_m : LlmModel?; _id, _rows : int64) : array<uint> => <- array<uint>()
    //! the span of rows the block drafter has for a stream
    def const drafter_rows(_m : LlmModel?; _id : int64) : range64 => range64(0l)
    //! the extra cache is off the card, in memory the card reaches
    def const extra_off_card(_m : LlmModel?) : bool => false
}

let GOES_ON = ["the first state", "the rows ahead of it", "the last state", "the rows ahead of the last", "the last row"]

//! the home this program tests
var g_home : Qwen35Home?

//! what is asked of a served model
typedef Check = function<(t : T?; var m : LlmModel?; words : ModelText) : void>
typedef Asked = tuple<string; Check>

//! skips the test, `why` said where a run at the usual log level shows it
def not_run(t : T?; why : string) {
    to_log(LOG_WARNING, "not run: {why}\n")
    t |> skip(why)
}

//! whether this box lacks the home, or one of `files` ("" = none): the test is skipped for that
def lacks(t : T?; files : array<string>) : bool {
    let away = g_home->away()
    if (!empty(away)) {
        t |> not_run(away)
        return true
    }
    for (file in files) {
        if (!empty(file) && !stat(file).is_valid) {
            t |> not_run("needs {file}")
            return true
        }
    }
    return false
}

//! `blk` with the file at `path` served as `asked` says. A home or a file this box does not have is a skip; a cache format its card does not keep is a
//! line in the log, and no skip
def with_model(t : T?; path : string; asked : LlmSettings; blk : block<(var m : LlmModel?; words : ModelText) : void>) {
    return if (lacks(t, [path, asked.tower]))
    if (!g_home->keeps(asked.kv)) {
        to_log(LOG_WARNING, "left out: a cache of {asked.kv}, which this box's {g_home->name()} does not keep\n")
        return
    }
    var how := asked
    how.home = g_home->name()
    if (how.drafts < 0l) {
        how.drafts = g_home->drafts(!empty(how.drafter))
    }
    let what = "{base_name(path)} on {how.home}"
    with_dasllama_jobque_() {
        if (!g_home->image_ready(path, how)) {
            t |> equal(g_home->bake(path, how), "", "{what} is baked")
        }
        var why = ""
        var m = g_home->load(path, how, why)
        t |> equal(why, "", "{what} is served")
        if (m != null) {
            let made = g_home->sets_made(m)
            invoke(blk, m, *(m->text()->words()))
            t |> equal(g_home->sets_made(m), made, "{what}: every descriptor set is made at load")
            unsafe {
                delete m
            }
        }
    }
}

//! `checks` of one model, each a test of its own on a model with no stream and nothing kept: one that fails leaves the others their turn
def ask_all(t : T?; var m : LlmModel?; checks : array<Asked>) {
    for (one in checks) {
        let (what, check) = one
        m->drop_all()
        m->cache_clear()
        t |> run(what) @ capture(= m, = check) (own : T ?) {
            invoke(check, own, m, *(m->text()->words()))
        }
    }
}

//! ... of the file at `path`, loaded once
def ask_model(t : T?; path : string; how : LlmSettings; checks : array<Asked>) {
    with_model(t, path, how) $(var m; _words) {
        ask_all(t, m, checks)
    }
}

//! `blk` with a temporary folder, removed when it returns
def in_a_folder(t : T?; blk : block<(folder : string) : void>) {
    var err = ""
    let folder = create_temp_directory("qwen35", err)
    t |> equal(err, "")
    invoke(blk, folder)
    rmdir_rec(folder)
}

//! how far `a` is from `b`, as a part of `b`'s length
def apart(a, b : array<float>) : float {
    var off, whole = 0.0lf
    for (x, y in a, b) {
        off += double(x - y) * double(x - y)
        whole += double(y) * double(y)
    }
    return float(sqrt(off / whole))
}

// ===== what a stream says, and what steps say in its place =====

struct Said {
    toks : array<int64>
    why : string
    most : int64                //! the tokens of the longest answer
    drafted : int64
    accepted : int64
    highest : int64             //! the highest id of a draft that stood
    rng : int4                  //! where its random numbers stand after the last
    under : float               //! the farthest a token of `forced` lay under the step's own pick, where the host has the logits
}

//! what stream `id` says next, `n` tokens of it or up to a refusal, `feed` its last token (-1 = its prompt was all) and `a_call` the
//! most asked for at once; stream `twin` (-1 = none) goes along with it. Steps go on from the tokens of `forced` where it has any, in
//! place of the stream's own
def says(var m : LlmModel?; id, feed, n, a_call : int64; twin : int64 = -1l; forced : array<int64> = array<int64>()) : Said {
    var said = Said()
    var inscope asks <- [DecodeAsk(id = id, feed = feed)]
    if (twin >= 0l) {
        asks |> push(DecodeAsk(id = twin, feed = feed))
    }
    var inscope answers : array<DecodeAnswer>
    while (empty(said.why) && long_length(said.toks) < n) {
        asks[0].max_tokens = min(a_call, n - long_length(said.toks))
        m->decode(asks, answers)
        let got & = unsafe(answers[0])
        break if (empty(got.toks) && empty(got.why))        // the constraint admits none
        said.toks |> push_from(got.toks)
        said.why = got.why
        said.most = max(said.most, long_length(got.toks))
        said.drafted += got.drafted
        said.accepted += got.accepted
        for (r in range64(got.accepted)) {
            said.highest = max(said.highest, got.toks[r])
        }
        if (!empty(forced) && got.toks[0] != forced[long_length(said.toks) - 1l]) {
            let row & = unsafe(g_home->slot_of(m, id).s.logits)
            said.under = max(said.under, row[got.toks[0]] - row[forced[long_length(said.toks) - 1l]])
        }
        if (!empty(said.toks)) {
            for (ask in asks) {
                ask.feed = empty(forced) ? said.toks |> back() : forced[long_length(said.toks) - 1l]
            }
        }
    }
    let slot = g_home->slot_of(m, id)
    said.rng = slot != null ? slot.s.rng : int4()
    return <- said
}

//! reads `prompt` from row `from` on in calls that end at each of `marks`, a checkpoint there
def feed_cut(var m : LlmModel?; id, from : int64; prompt, marks : array<int64>) {
    var at = from
    for (to in [for (x in marks); x; where x > from]) {
        var inscope asks <- [PrefillAsk(id = id, rows = to - at, keep_at <- [KeepAt(at = to, opening = to == marks[0])])]
        m->prefill(asks)
        at = to
    }
    var inscope rest <- [PrefillAsk(id = id, rows = long_length(prompt) - at)]
    m->prefill(rest)
}

//! opens stream `id` on `prompt` and reads what the cache has none of, `mark` a checkpoint's row where that is above 0; how many rows it had
def reads_all(var m : LlmModel?; id : int64; prompt : array<int64>; how : SamplingParams = SamplingParams(); mark : int64 = 0l) : int64 {
    var ask = StreamAsk(id = id, sampler = how, seed = 7)
    ask.prompt := prompt
    let had = m->begin(ask).cached
    feed_cut(m, id, had, prompt, [mark])
    return had
}

//! What a stream says in steps (`a_call` 1) or in rounds. On CUDA one row takes kernels that round otherwise than those of several:
//! there the steps are of two streams that say the same
def alone(var m : LlmModel?; prompt : array<int64>; n, a_call : int64; how : SamplingParams = SamplingParams(); mark : int64 = 0l; forced : array<int64> = array<int64>()) : Said {
    let twin = a_call == 1l && m->info().home == "cuda" && m->info().max_streams > 1l ? 1l : -1l
    m->cache_clear()
    reads_all(m, 0l, prompt, how, mark)
    if (twin >= 0l) {
        reads_all(m, twin, prompt, how, mark)
    }
    var said <- says(m, 0l, -1l, n, a_call, twin, forced)
    m->end(0l, StreamEnd())
    if (twin >= 0l) {
        m->end(twin, StreamEnd())
    }
    return <- said
}

let private EDGE_ONE_IN = 12l           //! of a reply that is drawn one token in so many may be another, at the edge between two tokens

def private in_4_bits(m : LlmModel?) : bool {
    let kept = m->stats().kept
    return starts_with(kept, "{KVDtype.tq4} ") || starts_with(kept, "{KVDtype.nvfp4} ")
}

//! `said`, a reply to `prompt` in rounds or off a state read otherwise, is what steps say, `plain`. Where a home rounds by how many rows it
//! takes at once, it is token by token what a step says after the tokens ahead of it, near ties aside
def as_steps_say(t : T?; var m : LlmModel?; prompt, said, plain : array<int64>; what : string; how : SamplingParams = SamplingParams()) {
    let near = g_home->near_tie(in_4_bits(m))
    if (near == 0.0 || sequence_equal(said, plain)) {
        t |> equal(said, plain, what)
        return
    }
    t |> equal(long_length(said), long_length(plain), what)
    let best = sampler_is_argmax(how)
    let by_host = SamplingParams(presence_penalty = 1.0e-6)     // too small to change a word: the host has the logits then
    var inscope steps <- alone(m, prompt, long_length(said), 1l, best ? by_host : how, 0l, said)
    var differ = long_length(said) - long_length(steps.toks)
    t |> equal(best ? differ : 0l, 0l, what)
    for (tok, step in said, steps.toks) {
        differ += tok == step ? 0l : 1l
    }
    if (best) {
        t |> success(steps.under < near, "{what}: {differ} of {long_length(said)} tokens are others than a step says, one {steps.under} under its pick")
    } else {
        t |> success(differ * EDGE_ONE_IN <= long_length(said), "{what}: {differ} of {long_length(said)} tokens are others than a step draws")
    }
}
