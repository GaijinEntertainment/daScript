// The scheduler tests' shared rig: build a request, step a scheduler until it is idle, read a stream's events back.

options gen2
options _dasllama_internal = true

module _scheduler_rig shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_llm_adapter public
require dasllama/dasllama public
require dasllama/dasllama_common   // embed_text_rows: a media request's rows

def make_req(id : int64; prompt : array<int64>; params : SamplingParams; max_new : int64;
             stop_ids : array<int64>; seed : int = 0) : PendingReq {
    var r <- PendingReq(id = id, params = params, max_new = max_new, seed = seed)
    r.prompt := prompt
    r.stop_ids := stop_ids
    return <- r
}

def make_req(id : int64; prompt : array<int64>; max_new : int64) : PendingReq {
    var r <- PendingReq(id = id, params = SamplingParams(), max_new = max_new)
    r.prompt := prompt
    return <- r
}

//! step until idle, bounded: a runaway scheduler must not hang the suite
def drain(m : Model; var sch : Scheduler; var events : array<SchedEvent>) {
    var steps = 0
    while (scheduler_step(m, sch, events)) {
        steps ++
        if (steps > 4096) {
            panic("_scheduler_rig: the scheduler did not go idle in 4096 steps")
        }
    }
}

def toks_of(events : array<SchedEvent>; id : int64) : array<int64>
    => <- [for (e in events); e.token; where e.stream == id && e.kind == SchedEventKind.piece]

//! what `sched_replies` reads back: each prompt's reply ids, and the drafts the streams' rounds made and landed
struct SchedReplies {
    ids : array<array<int64>>
    drafted : int64
    accepted : int64
}

//! `prompts`' greedy replies of `max_new` tokens, each a stream of one scheduler over `kv` sessions, under speculative rounds where `mtp`
def sched_replies(m : Model; prompts : array<array<int64>>; max_new : int64; kv : KVDtype; mtp : bool) : SchedReplies {
    let n = long_length(prompts)
    var sch <- create_scheduler(m, n, 8l, 0l, 0l, 0l, kv, mtp)
    var events : array<SchedEvent>
    for (i in range64(n)) {
        var req <- make_req(i + 1l, prompts[i], max_new)
        verify(submit(m, sch, req), "_scheduler_rig: the stream queues")
    }
    drain(m, sch, events)
    var out : SchedReplies
    out.ids |> reserve(n)
    for (i in range64(n)) {
        out.ids |> emplace <| toks_of(events, i + 1l)
        let fin = finished_of(events, i + 1l)
        out.drafted += fin.n_drafted
        out.accepted += fin.n_accepted
    }
    delete sch
    delete events
    return <- out
}

//! stream `id`'s finished event, or one whose `stream` is -1 when it never finished
def finished_of(events : array<SchedEvent>; id : int64) : SchedEvent {
    for (e in events) {
        if (e.stream == id && e.kind == SchedEventKind.finished) {
            return e
        }
    }
    return SchedEvent(stream = -1l)
}

// Build a media request whose ROWS are the prompt's own embedding rows for [lo, hi): the tokens
// outside the span stay ids, so the stream must reproduce the all-token reference exactly. Any
// splice bug — wrong position, a head chunk running past media_at, rows evaled twice or never —
// changes the KV and diverges.
def media_req(m : Model; id : int64; prompt : array<int64>; lo, hi : int64;
              non_causal : bool; params : SamplingParams; max_new : int64;
              grid : int2 = int2(0)) : PendingReq {
    let np = long_length(prompt)
    var r <- PendingReq(id = id, params = params, max_new = max_new,
                        media_at = lo, n_media = hi - lo, media_non_causal = non_causal,
                        media_grid = grid)
    r.prompt <- [for (k in range64(np)); prompt[k]; where k < lo || k >= hi]
    var mid <- [for (k in range64(lo, hi)); prompt[k]]
    r.media_embd |> resize((hi - lo) * m.config.dim)
    embed_text_rows(m, mid, r.media_embd, 0l)
    delete mid
    return <- r
}

//! one turn through `sch`: request `id` over `prompt`, `max_new` tokens; the tokens it emitted and the prompt positions it
//! found cached
def sched_turn(m : Model; var sch : Scheduler; id : int64; prompt : array<int64>; max_new : int64 = 8l) : tuple<toks : array<int64>; cached : int64> {
    var none : array<int64>
    var events : array<SchedEvent>
    let cached0 = sch.cached_tokens
    submit(m, sch, make_req(id, prompt, SamplingParams(), max_new, none))
    drain(m, sch, events)
    var toks <- toks_of(events, id)
    delete events
    return <- (toks <- toks, cached = sch.cached_tokens - cached0)
}
