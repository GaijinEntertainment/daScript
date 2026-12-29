options gen2
options _dasllama_internal = true

module dasllama_llm shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_chat_template   // ModelText
require dasllama/dasllama_prefix   // ContextFile
require dasllama/dasllama_sampler   // SamplingParams, TokenConstraint
require dasllama/dasllama_vision   // VisionImage
require dasllama/dasllama_kv_dtype public

//! What the scheduler and the server may ask of a served language model, and nothing else: no session, no config, no
//! weight crosses here. A family implements `LlmModel` and registers an `LlmFamily`.

//! One media span of a prompt: `n` positions from prompt index `at`, each entry a `media_position_id` of the media's
//! content key, so the prefix cache matches across the span as across text. `rows` are the span's soft tokens (dim-wide
//! audio, dim*(1+n_deepstack)-wide images), or `picture` is what the family makes them from itself; a request leaves both empty
//! for a span it counts on the cache to hold.
struct MediaSpan {
    at : int64
    n : int64
    non_causal : bool                       // the rows attend each other in full (an image span); audio is causal
    grid : int2                             // qwen mrope: the merged image grid roping the rows; (0,0) = sequential positions
    rows : array<float>
    picture : VisionImage                   // a family that takes pictures (`picture_grid`) gets no rows
    done : bool                             // the span's K/V stands: attached off the prefix cache, or evaled
}

//! the rows a picture on that grid has
def rows_of(grid : int2) : int64 => int64(grid.x) * int64(grid.y)

//! Why a span's picture is not one a model lays on the grid `taken`, its `picture_grid` for a picture of that size; "" = it is. One with no
//! pixels, whose rows the cache is counted on to hold, has its own grid's word alone
def refuse_picture(sp : MediaSpan; taken : int2) : string {
    let shown = !empty(sp.picture.rgb)
    let grid = shown ? taken : sp.grid
    if (sp.grid != grid || grid.x < 1 || grid.y < 1 || rows_of(grid) != sp.n) return "a {sp.n}-row picture on a grid of {sp.grid}: the model takes it on {grid}"
    let bytes = int64(sp.picture.width) * int64(sp.picture.height) * 3l
    if (shown && long_length(sp.picture.rgb) != bytes) return "a {sp.picture.width}x{sp.picture.height} picture of {long_length(sp.picture.rgb)} bytes"
    return ""
}

struct StreamAsk {
    id : int64
    prompt : array<int64>
    spans : array<MediaSpan>
    sampler : SamplingParams = SamplingParams()
    seed : int = 0                  //! 0 = the model's own start
    @do_not_delete constraint : TokenConstraint?   //! borrowed; the scheduler owns it
    stop_ids : array<int64>         //! lets a speculative round end at a stop by itself
    no_cache : bool
}

enum BeginState {
    ok
    wait            //! not now: no room, or another stream is prefilling an opening this one shares
    need_media      //! a span has neither rows nor a picture, and the cache does not hold it
    refused         //! never: `why` says it
}

struct BeginAnswer {
    state : BeginState
    cached : int64  //! prompt tokens already in place, always fewer than the prompt: the first token is sampled from a window's logits
    keeps : int64   //! the checkpoints this stream may leave; 0 = its rows are taken up at any length, or nothing of it is kept
    fork : int64    //! where an earlier checkpoint's tokens part from this prompt, a gap or more past `cached`; 0 = nowhere
    why : string
}

//! A prompt length to leave a checkpoint at
struct KeepAt {
    at : int64
    opening : bool   //! other requests open with these tokens; false = this conversation's next turn alone does
}

//! One stream's part of a prefill call. The server cuts the prompts; the model runs exactly these rows
struct PrefillAsk {
    id : int64
    rows : int64    //! the stream's next prompt tokens; a media span is inside them whole, or not at all, but where the model `cuts_media`
    keep_at : array<KeepAt>  //! the checkpoints to leave within these rows, their end included, the first of them first; a family that can resume anywhere ignores them
}

struct DecodeAsk {
    id : int64
    feed : int64 = -1l          //! the stream's last token, which the server may have swapped for its own; -1 = the first call after the prompt
    max_tokens : int64 = 1l     //! 1 = no speculation on this stream this call
}

struct DecodeAnswer {
    id : int64
    toks : array<int64>         //! 1 .. max_tokens tokens, in order; all but the last are fed already; empty = the constraint admits none
    why : string                //! the step cannot be served and never will be, and this is the reason; "" = it was
    drafted : int64             //! tokens this call drafted for the stream, and those it accepted
    accepted : int64
}

//! Fixed once the model is loaded
struct LlmInfo {
    family : string
    home : string               //! cpu, cuda, metal, vulkan; a family may add its own word: "cuda hybrid"
    ctx : int64
    max_streams : int64
    prefill_rows : int64        //! the fewest rows worth a prefill call, all its streams together; 0 = any
    prefill_cap : int64         //! the most rows a call takes in one piece; 0 = no bound
    prefill_ride : int64        //! rows past a full call that ride it for less than a call of their own
    prefill_whole : bool        //! a prompt goes in one call, whatever its length
    prefill_joint : bool        //! a call takes several streams
    cuts_media : bool           //! a call may end inside a media span and the next one go on there: a long picture does not keep decoding streams waiting whole
    keep_gap : int64            //! the fewest rows between two checkpoints worth keeping
    keep_inside : int64         //! the checkpoints one call takes strictly inside a stream's rows; the rest end a call
    picks_top : bool            //! a device picks a sampled row's largest logits out; false = the host reads every row whole
    shares_filed : bool         //! an opening reaches other streams once its checkpoint is filed: a request that shares one waits for it
    dim : int64                 //! an embedding's width
    media_width : int64         //! floats per image row, and per audio row; 0 = it takes none
    audio_width : int64
    can_embed : bool
    speculates : bool           //! a decode call may answer a stream several tokens
    keeps_unclosed : bool       //! a finished turn is worth keeping with its close not fed
    chunk : int64               //! the prefill call that suits it while a stream decodes, and while none does; 0 = no word
    chunk_idle : int64
}

struct LlmStats {
    kv_bytes : int64            //! host memory the streams' rows and the cache take
    cache_pages : int64         //! pages the prompt cache holds of it
    on_card : bool              //! the streams' rows live on the card alone
    steps_ahead : int64         //! decode steps a device had before they were asked for
    kept : string               //! how the rows are kept, a few words for the log
}

//! One prompt the cache holds
struct CachedPrompt {
    tokens : int64
    pages : int64
    hits : int64
    born_at : int64             //! ref_time_ticks
    last_hit_at : int64         //! 0 until the first hit
    preview : string
}

//! What `cache_clear` let go of
struct CacheDropped {
    pages : int64        //! host pages the prefix cache held
    checkpoints : int64  //! a recurrent model's host checkpoints
    parked : int64       //! finished turns whose rows waited in a device region
    context : int64      //! tokens of the last finished context, which `context_save` can write no more
}

//! How a stream ends
struct StreamEnd {
    keep : bool                 //! what the stream fed stays for later prompts
    feed : array<int64>         //! tokens still to feed ahead of the keep: the pending one, the turn's close
    head : string               //! the prompt's first words, for a listing of the cache
}

//! The model's words, on the CPU
class LlmText {
    //! what prompts render and replies are read off; null = the caller holds the `Model` this text is of
    def const words : ModelText const? => null
    def const piece(tok : int64) : string => piece_(*words(), tok)
}

class LlmModel {
    // the four that do the work, and a stream is the model's from a `begin` that answers ok to its `end`: any other answer leaves
    // nothing behind, and `wait` leaves the ask as it came. Each takes many streams at once; which streams, and when, is the server's decision
    def abstract begin(var ask : StreamAsk) : BeginAnswer
    def abstract prefill(asks : array<PrefillAsk>) : void
    def abstract decode(asks : array<DecodeAsk>; var out : array<DecodeAnswer>) : void
    def abstract end(id : int64; how : StreamEnd) : void
    //! every stream is over and nothing of one is kept: the model can step no more
    def abstract drop_all : void
    // questions
    def abstract const info : LlmInfo
    def abstract const text : LlmText const?
    def abstract const stats : LlmStats
    def abstract const cached_len(prompt : array<int64>) : int64
    // the rest may be left out by a family
    //! The tokens a picture of that size, an `image_url` part of a chat request, takes across and down, and with them its span's length;
    //! (0, 0) = the model takes no pictures
    def const picture_grid(width, height : int64) : int2 => int2(0)
    //! the time the model's own encoder took for a stream's pictures so far: its part of the `timings.encode_ms` a streamed chat reply ends on
    def const encode_us(id : int64) : int64 => 0l
    def const cache_list : array<CachedPrompt> => <- array<CachedPrompt>()
    def cache_clear : CacheDropped => CacheDropped()
    //! the last finished stream's tokens and what stands for them, to a file and back
    def context_save(path : string) : ContextFile => <- ContextFile(why = "{info().family} keeps no context file")
    def context_restore(path : string) : ContextFile => <- ContextFile(why = "{info().family} keeps no context file")
    def embed(prompts : array<array<int64>>; pooling : int64; var out : array<array<float>>) : string =>
        "{info().family} makes no embeddings"
    // several models, one card: what a stream has on it alone comes down to the host
    def leave_card : void {
        pass
    }
    def take_card : string => ""
}

//! whether the model takes pictures as they are
def sees(m : LlmModel?) : bool => m->picture_grid(1l, 1l).x > 0

struct LlmSettings {
    home : string               //! cpu, cuda, metal, vulkan
    mode : string               //! the family's own word for a way to serve: "" or "hybrid"
    ctx : int64
    streams : int64
    kv : KVDtype = KVDtype.automatic    //! what the cache's keys and values are kept as; automatic = the family's pick
    checkpoints : int64 = -1l       //! a stream's; -1 = the plan's pick
    extra_tokens : int64            //! room for conversations that lost their slot; 0 = none
    extra_checkpoints : int64 = -1l //! the states there; -1 = the plan's pick
    extra_host : bool               //! the extra cache lies in main memory and not on the card
    drafter : string            //! a drafter file ("" = the one the model's file has, or that is published beside it)
    drafts : int64 = -1l        //! the most tokens drafted ahead of a step for a stream; 0 = none; -1 = the family's pick
    must_draft : bool           //! a model with nothing to draft with is refused, not served plain
    tower : string              //! the file the model sees through, "" = it takes no pictures
    picture_cap : int64         //! the most tokens a picture takes, a larger one is scaled down; 0 = the family's pick
}

//! A family, before any weights are loaded. One instance a family, registered at init.
class LlmFamily {
    def abstract name : string
    def abstract takes_by_default(path : string) : bool     //! it is this file's default, for a caller that names no family
    def abstract refuses(path : string; how : LlmSettings) : string      //! "" = it serves this file this way
    def abstract image_name(path : string; how : LlmSettings) : string   //! blah.cuda.dlim, blah.cuda.hybrid.dlim; a drafter's still to bake too, for the log
    def abstract image_ready(path : string; how : LlmSettings) : bool    //! it stands, and was baked for this box and settings
    def abstract bake(path : string; how : LlmSettings) : string         //! "" = done, else why not
    def abstract load(path : string; how : LlmSettings; var why : string&) : LlmModel?   //! serves a ready image, never bakes
}

var private g_families : table<string; LlmFamily?>

//! a family's module calls it at init, with the one instance there is
def register_llm_family(var family : LlmFamily?) {
    g_families |> insert(family->name(), family)
}

//! the family of that name, null where this build has none
def find_llm_family(name : string) : LlmFamily? => g_families?[name] ?? null

//! every family this build has, by name
def llm_family_names : array<string> {
    var names <- [for (n in keys(g_families)); n]
    sort(names)
    return <- names
}

//! the family that serves the file at `path` where nobody names one, "" = none of them
def default_llm_family(path : string) : string {
    for (name in llm_family_names()) {
        return name if (g_families[name]->takes_by_default(path))
    }
    return ""
}

//! A model may be slow, never quietly: a driver says at load what it goes the slow way for. `who` is the family and its home,
//! `what` names the kernel that is missing
def log_slow_path(who, what : string) {
    to_log(LOG_WARNING, "SLOW PATH: {who}: {what}\n")
}
