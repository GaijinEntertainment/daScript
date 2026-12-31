options gen2
module dasllama_mem_plan shared public

require math

//! What a served model gets, settled before anything is allocated. The family says what things cost, the server what the
//! user asked for and what the machine has; the answer is a whole plan or a refusal with its numbers. A value the user
//! typed is never changed: AUTO alone is filled in.

let AUTO = -1l
let DEFAULT_STREAMS = 4l
let AUTO_CHECKPOINTS = 4l
let AUTO_GOOD_CTX = 32768l          //! auto gives checkpoints up, down to one, to reach this context
let AUTO_MIN_CTX = 4096l            //! auto refuses under this (or under the model's own limit, where that is smaller)
let AUTO_CTX_STEP = 1024l
let EXTRA_TOKENS_A_CHECKPOINT = 16384l
let EXTRA_PAGE = 256l               //! the extra cache holds whole pages of so many tokens

enum ExtraPlace {
    gpu
    host
}

//! from the family, for this file in this mode
struct MemCosts {
    max_ctx : int64
    token : uint64                  //! K/V bytes of one token, all layers
    stream : uint64                 //! fixed bytes of one stream: its live recurrent state, a drafter's rows
    checkpoint : uint64             //! one saved recurrent state; 0 = dense, it restarts from any token
    beside : uint64                 //! what a drafter keeps beside each state of the extra cache
    gpu_fixed : uint64              //! weights and scratch on the GPU
    host_fixed : uint64             //! weights the host keeps (a hybrid)
    gpu_token : uint64              //! GPU bytes a token of context takes once, however many the streams
    host_token : uint64             //! host bytes a token of context takes once, however many the streams: a rope's row
}

struct MemBox {
    gpu : uint64                    //! what this process may use, not what the card has
    host : uint64
    one_memory : bool               //! a Mac, or the CPU serves: `gpu` is the host's memory too
    spared : bool                   //! `gpu` is past what the home keeps free: auto keeps no more of it
}

struct MemAsk {
    ctx : int64 = AUTO
    streams : int64 = AUTO
    checkpoints : int64 = AUTO      //! a stream
    extra_tokens : int64 = 0l
    extra_checkpoints : int64 = AUTO
    extra_place : ExtraPlace = ExtraPlace.gpu
}

struct MemPlan {
    why : string                    //! why it is refused; empty = served
    ctx : int64
    streams : int64
    checkpoints : int64
    extra_tokens : int64
    extra_checkpoints : int64
    extra_place : ExtraPlace
    streams_bytes : uint64          //! allocated at load, on the GPU
    extra_bytes : uint64            //! allocated at load, at extra_place
    gpu_bytes : uint64              //! everything on the GPU
    host_bytes : uint64
}

let private MOST = 0xFFFFFFFFFFFFFFFFul

//! sums and products that stop at the most there is, so a plan past 64 bits reads as too big, never as small
def private plus(a, b : uint64) : uint64 => a > MOST - b ? MOST : a + b
def private times(a, b : uint64) : uint64 => b != 0ul && a > MOST / b ? MOST : a * b

def private mb(b : uint64) : string => "{int64(plus(b, 1048575ul) >> 20ul)} MB"

def private refused(why : string) : MemPlan => MemPlan(why = why)

//! `n` things of `each` bytes are more than all of `room`: caught by division, ahead of a product that would wrap
def private past(n : int64; each, room : uint64) : bool => n > 0l && each > 0ul && uint64(n) > room / each

//! what is wrong with the ask itself, before any memory is counted
def private bad_ask(c : MemCosts; a : MemAsk; box : MemBox) : string {
    if (a.ctx != AUTO && a.ctx < 1l) return "context length {a.ctx} is not a length"
    if (a.ctx > c.max_ctx) return "context length {a.ctx} is past the model's {c.max_ctx}"
    if (a.streams != AUTO && a.streams < 1l) return "{a.streams} streams is not a count"
    if (a.checkpoints < AUTO || a.extra_checkpoints < AUTO || a.extra_tokens < 0l) return "a cache size is negative"
    if (c.checkpoint == 0ul && (a.checkpoints > 0l || a.extra_checkpoints > 0l)) return "checkpoints asked of a model that restarts from any token"
    if (a.extra_tokens > 0l && a.extra_tokens < EXTRA_PAGE) return "an extra cache of {a.extra_tokens} tokens holds nothing: its pages are {EXTRA_PAGE} tokens each"
    if (a.extra_tokens == 0l && a.extra_checkpoints > 0l) return "extra cache checkpoints asked with no extra cache tokens"
    if (a.extra_tokens == 0l && a.extra_place == ExtraPlace.host) return "an extra cache in main memory asked with no extra cache tokens"
    if (a.extra_place == ExtraPlace.host && box.one_memory) return "host extra cache asked where there is one memory for it all"
    if (c.checkpoint != 0ul && a.extra_tokens > 0l && a.extra_checkpoints == 0l) return "extra cache tokens asked with no checkpoint: this model restarts only from one"
    let extra_room = a.extra_place == ExtraPlace.host ? box.host : box.gpu
    let place = box.one_memory ? "" : "{a.extra_place} "
    if (past(a.streams, c.token, box.gpu)) return "{a.streams} streams are more than {mb(box.gpu)} of memory holds"
    if (past(a.checkpoints, c.checkpoint, box.gpu)) return "{a.checkpoints} checkpoints a stream are more than {mb(box.gpu)} of memory holds"
    if (past(a.extra_tokens, c.token, extra_room)) return "an extra cache of {a.extra_tokens} tokens is more than {mb(extra_room)} of {place}memory holds"
    if (past(a.extra_checkpoints, plus(c.checkpoint, c.beside), extra_room)) return "{a.extra_checkpoints} extra cache checkpoints are more than {mb(extra_room)} of {place}memory holds"
    return ""
}

def private fill(c : MemCosts; a : MemAsk; ctx, streams, checkpoints : int64) : MemPlan {
    var p = MemPlan(ctx = ctx, streams = streams, checkpoints = checkpoints, extra_tokens = a.extra_tokens, extra_place = a.extra_place)
    if (c.checkpoint != 0ul && a.extra_tokens > 0l) {
        p.extra_checkpoints = (a.extra_checkpoints != AUTO ? a.extra_checkpoints
            : max(1l, (a.extra_tokens + EXTRA_TOKENS_A_CHECKPOINT - 1l) / EXTRA_TOKENS_A_CHECKPOINT))
    }
    p.streams_bytes = times(uint64(streams), plus(plus(times(uint64(ctx), c.token), c.stream), times(uint64(checkpoints), c.checkpoint)))
    p.extra_bytes = plus(times(uint64(p.extra_tokens), c.token), times(uint64(p.extra_checkpoints), plus(c.checkpoint, c.beside)))
    let on_host = a.extra_place == ExtraPlace.host
    p.gpu_bytes = plus(plus(plus(c.gpu_fixed, times(uint64(ctx), c.gpu_token)), p.streams_bytes), on_host ? 0ul : p.extra_bytes)
    p.host_bytes = plus(plus(c.host_fixed, times(uint64(ctx), c.host_token)), on_host ? p.extra_bytes : 0ul)
    return p
}

//! why a filled plan does not fit, the numbers named; empty = it fits
def private too_big(p : MemPlan; c : MemCosts; box : MemBox; gpu : uint64) : string {
    let gpu_all = plus(p.gpu_bytes, box.one_memory ? p.host_bytes : 0ul)
    let extra = p.extra_bytes > 0ul ? ", extra cache {mb(p.extra_bytes)}" : ""
    if (gpu_all > gpu) return "needs {mb(gpu_all)}, has {mb(gpu)}: model {mb(c.gpu_fixed)}, {p.streams} streams of {p.ctx} tokens {mb(p.streams_bytes)}{extra}"
    if (!box.one_memory && p.host_bytes > box.host) return "needs {mb(p.host_bytes)} on the host, has {mb(box.host)}: model {mb(c.host_fixed)}{extra}"
    return ""
}

//! the longest context, in steps, that fits; 0 = none
def private longest(c : MemCosts; a : MemAsk; box : MemBox; gpu : uint64; streams, checkpoints : int64) : int64 {
    if (empty(too_big(fill(c, a, c.max_ctx, streams, checkpoints), c, box, gpu))) return c.max_ctx
    var lo = 0l
    var hi = (c.max_ctx - 1l) / AUTO_CTX_STEP + 1l     // lo steps fit (or lo is 0), hi steps do not
    while (hi - lo > 1l) {
        let mid = (lo + hi) / 2l
        if (empty(too_big(fill(c, a, mid * AUTO_CTX_STEP, streams, checkpoints), c, box, gpu))) {
            lo = mid
        } else {
            hi = mid
        }
    }
    return lo * AUTO_CTX_STEP
}

//! the streams a plan of `a` has, for what is sized ahead of the plan
def streams_of(a : MemAsk) : int64 => a.streams == AUTO ? DEFAULT_STREAMS : a.streams

def plan_memory(c : MemCosts; a : MemAsk; box : MemBox) : MemPlan {
    let bad = bad_ask(c, a, box)
    if (!empty(bad)) return refused(bad)
    let streams = streams_of(a)
    let auto_ctx = a.ctx == AUTO
    let gpu = auto_ctx && !box.spared ? box.gpu / 10ul * 9ul : box.gpu        // auto leaves a tenth free; a typed context may use it all
    let good = min(c.max_ctx, AUTO_GOOD_CTX)
    let auto_ck = a.checkpoints == AUTO && c.checkpoint != 0ul
    var n = auto_ck ? AUTO_CHECKPOINTS : max(a.checkpoints, 0l)
    var p : MemPlan
    while (true) {
        let ctx = auto_ctx ? longest(c, a, box, gpu, streams, n) : a.ctx
        p = fill(c, a, ctx, streams, n)
        let why = too_big(p, c, box, gpu)
        if (empty(why) && (!auto_ctx || ctx >= good)) return p
        if (!auto_ck || n <= 1l) {
            if (auto_ctx && ctx == 0l) return refused("no context fits: the model and {streams} streams leave no room in {mb(gpu)}{box.spared ? "" : ", a tenth kept free"}")
            if (!empty(why)) return refused(why)
            let least = min(c.max_ctx, AUTO_MIN_CTX)
            if (ctx < least) return refused("only {ctx} tokens of context fit {streams} streams, under the {least} auto accepts")
            return p
        }
        n--
    }
    return p
}
