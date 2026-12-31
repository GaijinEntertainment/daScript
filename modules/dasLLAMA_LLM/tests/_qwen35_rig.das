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
let TOWER = path_join(MODELS, "mmproj-Qwen3.5-0.8B-F16.gguf")
let TOWER_ROUTED = path_join(MODELS, "mmproj-Qwen3.6-35B-A3B-F16.gguf")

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
    def const near_tie : float => 0.25      //! two tokens whose logits lie no farther apart are told from each other by how a card rounds
    def const repeats : string => ""                            //! what the model goes on with word for word, told it over and over; "" = the checks' tale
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
