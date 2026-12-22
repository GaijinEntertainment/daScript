options gen2
options _dasllama_internal = true

module dasllama_scheduler shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_llm_engine public   // the sessions and the prompt cache behind the streams
require dasllama/dasllama_llm public   // MediaSpan: the prompt spans a request carries
require dasllama/dasllama   // the public facade — the scheduler reaches no engine internals
require dasllama/dasllama_env   // g_env_engine.turn_close: the finished turn's close; g_env_gpu.gpu_prof: the reap's time line
require math
require strings             // tail bookkeeping for the poll surface (length / slice / peek_data)
require daslib/utf8_utils   // is_first_byte_of_utf8_char: codepoint-safe tail/head trims

// Continuous-batching scheduler over the dasLLAMA facade. One thread, synchronous: each
// scheduler_step admits queued requests, runs ONE eval_batch decode step over every decoding
// stream (decode priority), then ONE prefill call over every prefilling stream's next chunk, the
// quantum shared FCFS — a long prompt stalls decode by T_chunk, not T_prefill. Results flow out as SchedEvents; no HTTP here — the wiring
// (openai_server) owns the writers, so the whole scheduler unit-tests with zero network.

//! Stream lifecycle: prefilling (prompt chunks pending) -> decoding (one token per step) -> done.
enum StreamState {
    prefilling
    decoding
    done
}

//! What a SchedEvent reports: a generated piece, or the stream's completion.
enum SchedEventKind {
    piece
    finished
}

//! One scheduler output: a text piece for a stream, or its completion (with usage + timing).
//! The wiring dispatches these to HTTP writers; tests assert on them directly.
struct SchedEvent {
    stream : int64                          // Stream/PendingReq id
    kind : SchedEventKind = SchedEventKind.piece
    token : int64 = -1l                     // piece: the sampled token id; -1 on the text a stop-string hold releases at the finish, which no one token made
    text : string = ""                      // piece: its decoded text; finished "unserved": why
    finish : string = ""                    // finished: "stop" | "length" | "evicted" | "media_lost" | "unserved"
    n_prompt : int64 = 0l                   // finished: prompt tokens prefilled
    n_gen : int64 = 0l                      // finished: tokens generated
    n_cached : int64 = 0l                   // finished: prefix-cache hit length (tokens attached at admit)
    ttft_us : int64 = 0l                    // finished: admit -> first sampled token (microseconds)
    gen_us : int64 = 0l                     // finished: first sampled token -> finish (microseconds)
    n_drafted : int64 = 0l                  //! finished: tokens the stream's speculative rounds drafted
    n_accepted : int64 = 0l                 //! finished: the drafted tokens its verify accepted
}

//! A parsed + rendered request awaiting admission: tokens only, NO session — queued requests hold
//! no KV memory. The caller renders (create_chat_renderer / render_assistant / render_turn, or a
//! raw encode) and assigns unique ids.
struct PendingReq {
    id : int64
    prompt : array<int64>                   // the full rendered prompt
    close_toks : array<int64>               // the turn-terminating tokens (render_close; evaled at donation so the next turn extends the cached prefix)
    stop_ids : array<int64>                 // sampling one of these finishes "stop" (the token is not emitted)
    stop_strs : array<string>               //! a reply that reaches one of these finishes "stop" where it begins; the text that could still begin one is held back (`stop_scan`)
    nothink : NothinkStopGuard = NothinkStopGuard()   // the instruct-mode channel-marker guard (`make_nothink_guard`); unarmed = every token passes
    params : SamplingParams = SamplingParams()
    max_new : int64 = 256l                  // reply token budget (>= 1)
    seed : int = 0                          // != 0 => set_seed at admit (reproducible sampling)
    t_submit : int64 = 0l                   // ref_time_ticks at submit (queue-wait logging; 0 = unset)
    stable_at : int64 = 0l                  //! prompt tokens the request's own last turn does not reach (`render_turn_marked`): where the requests sharing this history part; a recurrent model's prefill leaves a checkpoint there (0 = unknown)
    system_at : int64 = 0l                  //! prompt tokens of the conversation's opening every request on this system prompt and tool set shares (`ChatSession.first_opening`); a recurrent model's prefill leaves a second checkpoint there when it sits a page or more under `stable_at` (0 = unknown)
    system_head_at : int64 = 0l             //! the opening's tokens shared beyond this system prompt and tool set - its system text or its tool block, whichever the template writes first (`ChatSession.system_head_at`): a third checkpoint, a page or more under `system_at` (0 = unknown)
    messages_end_at : int64 = 0l            //! prompt tokens through the last message's close, ahead of the generation prompt (`RenderedTurn.messages_end`): the last checkpoint sits there, where the conversation's next turn still matches whatever its replayed assistant turn renders (0 = unknown; the prompt's end less one token stands in)
    think_budget : int64 = 0l               //! reasoning tokens the reply may spend before the span is closed for it (0 = no budget)
    think_marks : ThinkBudgetMarks = ThinkBudgetMarks()   //! the span's open and forced-close tokens (`think_budget_marks_`); an empty close leaves the budget inert
    think_repeat_stop : bool = false        //! the span is closed for the reply where its reasoning loops (`think_repeat_feed`)
    call_open_tok : int64 = -1l             //! the one token the family writes to open a tool call, and the one that closes it; -1 where the family has no such pair of single tokens - a stream missing either is never inside a call
    call_close_tok : int64 = -1l
    // MEDIA splice (images today; audio rides the same fields): `n_media` embedding rows that
    // prefill BETWEEN prompt[media_at-1] and prompt[media_at] — the render seam hands the two
    // token spans and the encoder hands the rows. Zero rows = an ordinary text request.
    media_embd : array<float>               // n_media rows: dim-wide (audio), dim*(1+n_deepstack)-wide (images — what encode_image emits)
    n_media : int64
    media_at : int64                        // prompt index the rows splice at (0 <= media_at <= |prompt|)
    media_non_causal : bool                 // the rows attend each other in full (gemma vision); audio is causal
    media_grid : int2                       // qwen mrope: the merged image grid (nx, ny) roping the rows; (0,0) = sequential positions (gemma, audio)
    spans : array<MediaSpan>                //! media already INLINE in `prompt` as position ids (a transcript renderer's form); `submit` folds the splice fields above into one
    constraint : TokenConstraintBox         //! the token admission the stream samples under (null = unconstrained); the stream takes it over at admission, an evicted request frees it
    no_cache : bool                         //! the request takes no part in the prefix cache: it attaches no cached opening, stops at no checkpoint and leaves nothing behind
}

//! Why a speculating tick steps a stream plain beside its round
enum RoundSkip {
    none
    held            //! constrained, or a forced close pending
    outside_call    //! under `mtp_calls_only`, the reply is not inside a tool call
}

//! One active generation stream: the owned KV session plus its request state. Managed wholly by
//! the scheduler; readable for stats and tests.
struct Stream {
    id : int64
    params : SamplingParams = SamplingParams()
    prompt : array<int64>
    close_toks : array<int64>
    stop_ids : array<int64>
    stop_strs : array<string>
    stop_hold : string = ""                 //! generated text not yet emitted: it could still begin a stop string
    nothink : NothinkStopGuard = NothinkStopGuard()
    n_prefilled : int64                     // prompt positions whose K/V stands: attached or evaled
    spans : array<MediaSpan>                // the prompt's media spans, in prompt order (see PendingReq)
    n_media : int64                         // media positions in the prompt, every span's
    max_new : int64
    n_gen : int64                           // tokens emitted so far
    cur_tok : int64 = -1l                   // sampled but not yet evaled — the next decode step's input
    stop_row_tok : int64 = -1l              //! the stop token a speculative round's verify evaled before it finished the stream (its row stands); -1 = none
    think_budget : int64 = 0l               //! the request's reasoning budget (0 = none)
    think_marks : ThinkBudgetMarks = ThinkBudgetMarks()   //! the span's marks the budget acts on
    think_repeat_stop : bool                //! the request's ask to close a looping span (`PendingReq.think_repeat_stop`)
    think_track : ThinkRepeatTrack = ThinkRepeatTrack()   //! the span's paragraphs, kept while `think_repeat_stop` reads them
    n_think : int64                         //! reasoning tokens emitted so far
    think_state : int = 0                   //! 0 = the span not opened, 1 = inside the span, 2 = past it (closed by the model or forced)
    forced : array<int64>                   //! tokens the next steps emit in place of their samples - the budget's forced close
    call_open_tok : int64 = -1l             //! the request's tool-call marks (`PendingReq.call_open_tok`, `call_close_tok`)
    call_close_tok : int64 = -1l
    in_call : bool                          //! the reply's last token left it inside a tool call: past the open mark, short of the close
    round_skip : RoundSkip = RoundSkip.none //! a speculating tick's ruling on the stream, taken once at the tick's start (`round_skips`)
    think_open_at : int = 0                 //! how many tokens of the span's open sequence the reply has written in a row
    state : StreamState = StreamState.prefilling
    start_held : bool                       //! the prompt is in and the first token waits for the next tick: prefill first starts no stream while another is on its prompt
    finish : string = ""
    constraint : TokenConstraintBox         //! owned here (freed with the stream); the session carries the pointer and never frees it
    n_cached : int64                        // prefix-cache hit length (set at admit; 0 in flat mode)
    no_cache : bool                         //! the request's own (`PendingReq.no_cache`): nothing attached at admit, nothing donated or parked at the reap
    ckpt_at : int64                         //! the prompt position the prefill stops at to leave a recurrent checkpoint (0 = none)
    ckpt_sys_at : int64                     //! an earlier stop for the checkpoint at the shared system opening (0 = none; always under `ckpt_at`)
    ckpt_head_at : int64                    //! an earlier stop still, at the opening's shared head - the system text ahead of the tool block, or the tool block ahead of the text (0 = none; always under `ckpt_sys_at`)
    ckpt_at_tail : bool                     //! `ckpt_at` is the request's own stable opening and no shared stop: its checkpoint is a tail, which only this conversation's next turn extends
    ckpt_end_at : int64                     //! the last stop - the last message's close when the request names it, else one token short of the prompt - so the same prompt asked again and the conversation's next turn attach there (0 = none; a page or more past `ckpt_at`)
    ckpt_shared_to : int64                  //! a device-home stream's deepest stop other requests share (the opening's head, the system opening): the host pool keeps a stop at or under it as an opening, past it as this conversation's tail
    t_admit : int64                         // ref_time_ticks at admit
    t_first : int64                         // ref_time_ticks at the first sampled token (0 until then)
    ttft_us : int64
    prompt_head : string = ""               // poll surface: first ~160 chars of the detokenized prompt
    gen_tail_bytes : array<uint8>           // poll surface: last ~240..480 generated BYTES — a reused
                                            // buffer (string(bytes) only at poll/reap), so the hot
                                            // decode path allocates no strings per token
}

//! A finished stream's summary, kept ~10 s on the scheduler for the poll surface (the page
//! moves it to its history), then dropped.
struct DoneStream {
    id : int64
    finish : string
    n_prompt : int64
    n_cached : int64
    n_gen : int64
    ttft_us : int64
    prompt_head : string
    gen_tail : string
    done_at : int64                         // ref_time_ticks at reap
}

//! prefill first (`#prefill-first`): no decode step runs between two prefill calls
def private prefills_first(sch : Scheduler) : bool => sch.prefill_decode_steps == 0l

//! true while a stream sits in `state`: decoding (the tick's prefill call is a stall every one of them waits out),
//! prefilling, done (the tick ends before its prefill, so the finished event reaches the caller first)
def private any_stream_in(sch : Scheduler; state : StreamState) : bool {
    for (st in sch.streams) {
        return true if (st.state == state)
    }
    return false
}

//! the least a device-home stream of `m` prefills a call: the Metal home's chunk, else the armed driver's prompt window
def private device_chunk_floor(m : Model) : int64 => m.metal_blob ? METAL_IDLE_CHUNK_TOKENS : gpu_device_prefill_window()

//! on a host-cached stream `chunk_tokens` while a stream decodes between two calls (`prefill_decode_steps` above 0) and at least `idle_chunk_tokens` where none does; on a device-home stream at least the device's window, and the whole head at once for a model whose device prefill cannot continue past zero (a recurrent hyper-connection model)
def private prefill_chunk(m : Model; sch : Scheduler; head_end : int64) : int64 {
    let stalls = !prefills_first(sch) && any_stream_in(sch, StreamState.decoding)
    let chunk = stalls ? sch.chunk_tokens : max(sch.chunk_tokens, sch.idle_chunk_tokens)
    if (!sch.eng.device_kv) {
        return chunk
    }
    let cap = prefill_window_cap(m)   //! the device's window bound: a longer call goes in pieces of it anyway
    let wide = max(chunk, device_chunk_floor(m))
    return gpu_device_prefill_continues(m) ? (cap > 0l ? min(wide, cap) : wide) : head_end   // a chunk under the device's window is one submit per chunk for no bounded-stall gain
}

let DEFAULT_CHUNK_TOKENS = 512l   //! one prefill window: a window's cost is mostly fixed, so a smaller chunk runs a prompt at a fraction of the window's rate
let CPU_CHUNK_TOKENS = 64l        //! the CPU's chunk while a stream decodes: a CPU chunk's time is its token count, so the stall follows it down - under 32 tokens a batch leaves the batched kernels
let GPU_IDLE_CHUNK_TOKENS = 2048l   //! the idle chunk's floor on a GPU: the Metal home's is `METAL_IDLE_CHUNK_TOKENS`; on Vulkan the chunk follows the driver's prompt window (`idle_chunk_default`), since a window streams the routed layers' expert stacks through the device once and a chunk under it streams them again per chunk
let GPU_CHUNK_TOKENS = 4096l   //! a discrete GPU's chunk while a stream decodes: the resident driver's wide prompt window - a window that streams the routed layers' expert stacks through the device pays that sweep whole, a chunk under it once a chunk
let METAL_IDLE_CHUNK_TOKENS = 4096l   //! the Metal home's chunk, a stream decoding or none: one whole window a call - a 512-row window costs half as much again a row, and a wider one no less

//! The chunk while a stream decodes on a backend: the wide window where a GPU prefills, `CPU_CHUNK_TOKENS` on the CPU.
def chunk_default(on_gpu : bool; on_metal : bool = false) : int64
    => on_metal ? METAL_IDLE_CHUNK_TOKENS : (on_gpu ? GPU_CHUNK_TOKENS : CPU_CHUNK_TOKENS)

//! The idle chunk where the device prefills `window` positions a call: the wider of the floor and the window
def idle_chunk_default(on_gpu : bool; window : int64) : int64
    => on_gpu ? max(GPU_IDLE_CHUNK_TOKENS, window) : DEFAULT_CHUNK_TOKENS

//! The prefill quantum's two sizes on the backend `m` is served by: `chunk` while a stream decodes, `idle` while none does.
def chunk_defaults(m : Model) : tuple<chunk : int64; idle : int64> {
    let on_gpu = m.metal_blob || gpu_tier_status().supported
    return (chunk = chunk_default(on_gpu, m.metal_blob), idle = idle_chunk_default(on_gpu, m.metal_blob ? METAL_IDLE_CHUNK_TOKENS : gpu_device_prefill_window()))
}

struct Scheduler {
    eng : LlmEngine <- LlmEngine()     //! the sessions, one row a stream at the stream's own index, and the prompt cache
    streams : array<Stream>                 // admission order (the FCFS prefill scan is first-to-last)
    queue : array<PendingReq>
    max_streams : int64 = 4l
    max_queue : int64 = 32l
    chunk_tokens : int64 = DEFAULT_CHUNK_TOKENS   // prefill quantum K for TEXT chunks of a host-cached stream (`prefill_chunk` widens a device-home one); a media span evals as ONE body (per-call mask), so it may stall decode by its row count
    idle_chunk_tokens : int64 = DEFAULT_CHUNK_TOKENS   //! the quantum's floor on a tick with no stream decoding (0 = `chunk_tokens` always)
    // paged serving (page_rows > 0 at create): sessions page KV out of the pool, and finished
    // streams donate their pages to the prefix cache so repeat prefixes skip their prefill
    turn_close : int = TURN_CLOSE_BY_KIND   //! a finished turn's close: `turn_closes` reads it
    mtp_calls_only : bool                  //! a speculating scheduler runs a stream's rounds only while its reply is inside a tool call (`Stream.in_call`); every other step of it is plain
    mtp : bool                             // MTP/NextN self-spec ticks for every decoding stream - sampled and penalized ones draw the walk through their own sampler (the server also sets the engine's prefill-warm gate)
    // per-step gather scratch. @do_not_delete is load-bearing: delete of a plain array<T?>
    // CASCADES to the pointees — these are borrowed rows into streams[i].session
    @do_not_delete batch_rows : array<Session?>
    batch_toks : array<int64>
    batch_idx : array<int64>                // batch row -> streams index
    mtp_acc : array<int64>                  // the joint speculative tick's answer per batch row: the accepted draft, or -1
    @do_not_delete seg_rows : array<Session?>   //!< the tick's prefill segments' sessions, borrowed like batch_rows
    seg_toks : array<array<int64>>              //!< segment i's tokens
    seg_stream_idx : array<int64>               //!< segment i -> streams index
    chunk : array<int64>                    // the current prefill chunk
    chunk_tail : array<int64>               // a media body's text past its span
    @exact_size body : array<float>         // a media body's rows
    // counters (/v1/stats and scheduler_bench read these)
    n_admitted : int64
    mrope_streams : int64                   // admitted streams whose media rode the mrope grid walk
    n_finished : int64                      // reaped streams (any finish, evictions included)
    chunk_owed : bool                       //! the prefill call the decode ticks put off: the next tick runs it first and decodes nothing
    steps_since_prefill : int64             //! decode steps since the last prefill call, counted while a stream is on its prompt
    prefill_decode_steps : int64            //! decode steps between two prefill calls while a stream is on its prompt; 0 is prefill first
    n_evicted : int64                       // evictions, active or still queued
    decode_steps : int64
    gen_tokens : int64
    sum_batch : int64                       // Σ decode batch size (avg batch = sum_batch / decode_steps)
    peak_active : int64
    cached_tokens : int64                   // prefix-cache hits (tokens attached instead of prefilled)
    recent_done : array<DoneStream>         // finished-stream linger for the poll surface (~10 s)
    prefill_tokens : int64                  // prompt tokens actually computed (cache hits excluded)
    prefill_evals : int64                   // prefill calls those tokens took
    ttft_sum_us : int64                     // Σ ttft over reaped streams that produced a token
    ttft_count : int64
    last_ttft_us : int64                    // most recently reaped stream's ttft
    mtp_drafted : int64                     // self-spec telemetry across streams (drafts attempted / accepted)
    mtp_accepted : int64
    mtp_joined_max : int64                  // the most streams one joint verify carried in a tick (0 = every tick stepped its streams alone)
    mtp_stop_rows : int64                   //! streams a round finished on an accepted draft among their stop ids (the stop's row stands in the session)
}

//! why `streams` streams cannot each hold one of the `regions` device regions the armed driver keeps, "" where they can;
//! `remedy` ends the sentence - the one text dasllama-server's slot refusal and `create_scheduler` give
def streams_regions_why(streams, regions : int64; remedy : string) : string
    => regions >= streams ? "" : "its {streams} streams cannot each hold a device region ({regions} regions): {remedy}"

//! why a scheduler of `streams` streams over `model` is not served, "" where it is: a model with no weight plane on the host
//! serves a stream from a device region alone, so past one stream each needs a region of its own
def scheduler_regions_why(model : Model; streams : int64) : string {
    return "" if (streams <= 1l || !model.planes_trimmed)
    return streams_regions_why(streams, gpu_device_sessions(),
        "load it with a region a stream (set_gpu_resident_regions before the load) and admit device-home sessions (set_device_kv), or ask fewer streams")
}

let TURN_CLOSE_BY_KIND = -1   //! a scheduler's turn close left to the stream's kind; 0 names it off, 1 on

//! Whether a finished turn is closed - its closing tokens evaled in line: the scheduler's own ask (`turn_close`) where
//! it names one, else on for a paged stream and off for a device-home one; never with the knob off (`env_on`).
def turn_closes(turn_close : int; device_home, env_on : bool) : bool
    => env_on && (turn_close < 0 ? !device_home : turn_close != 0)

//! the scheduler's environment override off its default, one line as the module comes up
[init]
def private scheduler_env_announce {
    if (!g_env_engine.turn_close) {
        to_log(LOG_WARNING, "dasLLAMA scheduler: DASLLAMA_TURN_CLOSE=0 - a finished turn is not filed into the prefix cache, and a device-home stream parks with no closing token evaled\n")
    }
}

//! Create a scheduler over `model`: `max_streams` concurrent sessions, `max_queue` waiting
//! requests, `chunk_tokens` the prefill quantum while a stream decodes and `idle_chunk_tokens` its
//! floor while none does (0 = `chunk_tokens` always); a `chunk_tokens` under 1 or a negative
//! `idle_chunk_tokens` takes the backend's default (`chunk_defaults`). `page_rows` > 0 switches to PAGED serving — KV
//! pages allocate on demand (memory tracks actual context, not seq_len × streams) and a prefix
//! cache reuses completed streams' pages across requests (`prefix_groups` caps its retention;
//! 0 = unbounded; a recurrent model keeps `prefix_states` checkpoints instead, 0 = none, within
//! `prefix_state_bytes`, 0 = the count alone); 0 keeps today's flat preallocated sessions. Free with
//! `unsafe(delete sch)` — live sessions, the pool, and the workspace go with it. On a model that holds no weight plane on
//! the host, more streams than the armed driver's device regions is refused here by name (`scheduler_regions_why`): such a
//! stream has no region and no CPU rail to fall to. `regions_checked` false leaves that to a caller that refuses the shape
//! itself (dasllama-server's slot refusal). A scheduler over a Metal-image model starts in device mode (`set_device_kv`):
//! its streams' K/V lives only in their device regions, and `set_device_kv(sch, false)` is the mode-off control. In device
//! mode a prefill call takes at least the Metal home's 4096-token chunk, within the device's window bound: a smaller
//! `chunk_tokens` asked there does not shorten a decoding stream's stall; the mode-off control keeps it
def create_scheduler(model : Model; max_streams : int64 = 4l; max_queue : int64 = 32l;
                     chunk_tokens : int64 = 0l; page_rows : int64 = 0l;
                     prefix_groups : int64 = 0l; kv_dtype : KVDtype = KVDtype.automatic;
                     mtp : bool = false; idle_chunk_tokens : int64 = -1l;
                     prefix_states : int64 = DEFAULT_PREFIX_STATES; prefix_state_bytes : int64 = 0l;
                     regions_checked : bool = true; kv_fixed : bool = false;
                     turn_close : int = TURN_CLOSE_BY_KIND; mtp_calls_only : bool = false;
                     prefill_decode_steps : int64 = 0l) : Scheduler {
    if (regions_checked) {
        let why = scheduler_regions_why(model, max(1l, max_streams))
        if (!empty(why)) {
            panic("dasllama_scheduler: a {model.arch} model that holds no weight plane on the host - {why}")
        }
    }
    if (mtp) {
        mtp_head_left_refusal(model)
    }
    let dflt = chunk_defaults(model)
    var eng <- create_llm_engine(model, max(1l, max_streams), page_rows, prefix_groups, kv_dtype, mtp && mtp_capable_(model),
                                 prefix_states, prefix_state_bytes, kv_fixed)
    var sch <- Scheduler(eng <- eng, max_streams = max(1l, max_streams),
                         max_queue = max(1l, max_queue), chunk_tokens = chunk_tokens > 0l ? chunk_tokens : dflt.chunk,
                         idle_chunk_tokens = idle_chunk_tokens >= 0l ? idle_chunk_tokens : dflt.idle,
                         mtp = mtp && mtp_capable_(model))
    sch.turn_close = turn_close
    sch.mtp_calls_only = mtp_calls_only
    sch.prefill_decode_steps = max(prefill_decode_steps, 0l)
    return <- sch
}

//! Active stream count (prefilling + decoding).
def n_active(sch : Scheduler) : int64 => long_length(sch.streams)

//! the streams' own speculative telemetry summed, read around a joint tick for the scheduler's totals
def private mtp_totals(sch : Scheduler) : tuple<drafted : int64; accepted : int64> {
    var d = 0l
    var a = 0l
    for (row in sch.eng.rows) {
        d += row.session.mtp_drafted
        a += row.session.mtp_accepted
    }
    return (drafted = d, accepted = a)
}

//! Queued (not yet admitted) request count.
def n_queued(sch : Scheduler) : int64 => long_length(sch.queue)

//! A splice request as an inline span: the rows' position ids enter the prompt at the splice, keyed by the rows' own
//! bytes, so a caller that hands rows with no key still shares a prefix with a request carrying the same rows.
def splice_to_span(var req : PendingReq) {
    var key = 0x9e3779b97f4a7c15ul
    for (v in req.media_embd) {
        key = hash_combine64(key, uint64(unsafe(reinterpret<uint>(v))))
    }
    var inscope tail <- [for (i in range64(req.media_at, long_length(req.prompt))); req.prompt[i]]
    req.prompt |> resize(req.media_at)
    req.prompt |> reserve(req.media_at + req.n_media + long_length(tail))
    for (r in range64(req.n_media)) {
        req.prompt |> push(media_position_id(key, r))
    }
    req.prompt |> push_from(tail)
    req.spans |> emplace(MediaSpan(at = req.media_at, n = req.n_media, non_causal = req.media_non_causal,
                                   grid = req.media_grid, rows <- req.media_embd))
    req.n_media = 0l
    req.media_at = 0l
    req.media_non_causal = false
    req.media_grid = int2(0)
}

//! a media request under device mode: the Metal home's window serves a span, the whole-model driver's device-home session none
def private device_media_check(model : Model; sch : Scheduler; id : int64) {
    if (sch.eng.device_kv && !model.metal_blob) {
        panic("dasllama_scheduler: a media request in device mode (stream {id}) - the whole-model driver's device-home session serves no media span; the wiring keeps `set_device_kv` off for a model that takes media")
    }
}

//! a request's inline spans: in prompt order, over position ids, each with rows of the model's width or none
def private check_spans(model : Model; sch : Scheduler; req : PendingReq) {
    return if (empty(req.spans))
    device_media_check(model, sch, req.id)
    var floor = 0l
    for (sp in req.spans) {
        if (sp.n <= 0l || sp.at < floor || sp.at + sp.n > long_length(req.prompt)) {
            panic("dasllama_scheduler: media span [{sp.at}, {sp.at + sp.n}) outside the {length(req.prompt)}-position prompt or out of order (stream {req.id})")
        }
        if (!is_media_position(req.prompt[sp.at]) || !is_media_position(req.prompt[sp.at + sp.n - 1l])) {
            panic("dasllama_scheduler: media span [{sp.at}, {sp.at + sp.n}) does not stand on position ids (stream {req.id})")
        }
        let need = sp.n * model.config.dim * (1l + (sp.non_causal ? model.config.n_deepstack : 0l))
        if (!empty(sp.rows) && long_length(sp.rows) != need) {
            panic("dasllama_scheduler: a {sp.n}-row media span needs {need} floats, got {length(sp.rows)} (stream {req.id})")
        }
        floor = sp.at + sp.n
    }
}

//! Queue a request; false = queue full (the wiring answers 503). Preconditions PANIC — the wiring
//! must reject them first (its 400s): a non-empty prompt that fits the model context with room to
//! generate, and max_new >= 1.
def submit(model : Model; var sch : Scheduler; var req : PendingReq) : bool {
    let np = long_length(req.prompt)
    if (np <= 0l) {
        panic("dasllama_scheduler: empty prompt (stream {req.id}) - the wiring must reject it first")
    }
    if (req.n_media < 0l) {
        panic("dasllama_scheduler: negative n_media {req.n_media} (stream {req.id})")
    }
    if (req.n_media > 0l) {
        device_media_check(model, sch, req.id)
    }
    if (req.n_media > 0l) {
        if (req.media_at < 0l || req.media_at > np) {
            panic("dasllama_scheduler: media splice at {req.media_at} outside the {np}-token prompt (stream {req.id})")
        }
        // image rows on a deepstack decoder must arrive (1+n)·dim-wide (what the tower's
        // encode_image emits) — a narrow feed would silently skip the per-layer slice adds
        let media_ds = req.media_non_causal ? model.config.n_deepstack : 0l
        let media_need = req.n_media * model.config.dim * (1l + media_ds)
        if (long_length(req.media_embd) != media_need) {
            panic("dasllama_scheduler: {req.n_media} media rows need {media_need} floats ({media_ds} deepstack slices at dim {model.config.dim}), got {length(req.media_embd)} (stream {req.id})")
        }
        if (min(req.media_grid.x, req.media_grid.y) < 0 || ((req.media_grid.x > 0) != (req.media_grid.y > 0))) {
            panic("dasllama_scheduler: media_grid {req.media_grid} is neither (0,0) nor a positive grid (stream {req.id})")
        }
        if (req.media_grid.x > 0) {
            if (int64(req.media_grid.x) * int64(req.media_grid.y) != req.n_media) {
                panic("dasllama_scheduler: media_grid {req.media_grid} shapes {req.media_grid.x * req.media_grid.y} rows but n_media is {req.n_media} (stream {req.id})")
            }
            if (!req.media_non_causal) {
                panic("dasllama_scheduler: media_grid on causal media rows (stream {req.id}) - the mrope walk is an image-span contract")
            }
        }
    } elif (long_length(req.media_embd) != 0l || req.media_at != 0l || req.media_grid != int2(0)) {
        panic("dasllama_scheduler: media rows, media_at, or media_grid set with n_media == 0 (stream {req.id}) - the rows would be silently dropped")
    }
    if (req.n_media > 0l) {
        if (!empty(req.spans)) {
            panic("dasllama_scheduler: a request with both a media splice and inline spans (stream {req.id})")
        }
        splice_to_span(req)
    }
    check_spans(model, sch, req)
    if (long_length(req.prompt) + 1l > model.config.seq_len) {
        panic("dasllama_scheduler: {length(req.prompt)}-position prompt does not fit seq_len {model.config.seq_len} (stream {req.id}) - the wiring must reject it first")
    }
    if (req.max_new < 1l) {
        panic("dasllama_scheduler: max_new {req.max_new} < 1 (stream {req.id}) - the wiring must clamp it first")
    }
    if (long_length(sch.queue) >= sch.max_queue) {
        return false
    }
    req.t_submit = ref_time_ticks()
    sch.queue |> emplace(req)
    if (long_length(sch.queue) + long_length(sch.streams) > sch.max_streams) {
        to_log(LOG_INFO, "[req {sch.queue[length(sch.queue) - 1].id}] queued: depth {length(sch.queue)}, active {length(sch.streams)}/{sch.max_streams}\n")
    }
    return true
}

//! the stream's checkpoint stops in row order, 0 for one not planned: the opening's head, the system opening, the request's own, the turn's end
def private ckpt_stops(st : Stream) => fixed_array(st.ckpt_head_at, st.ckpt_sys_at, st.ckpt_at, st.ckpt_end_at)

def private at_checkpoint(st : Stream) : bool => find_index(ckpt_stops(st), st.n_prefilled) >= 0

//! a stop at row `at` this conversation's next turn attaches at, not an opening other requests share
def private checkpoint_is_tail(st : Stream; at : int64) : bool => (st.ckpt_at_tail && at == st.ckpt_at) || at == st.ckpt_end_at

//! a checkpoint stop inside the rows [lo, hi]: the span's one-call prefill cannot take them, since the stop needs the eval to end there
def private checkpoint_within(st : Stream; lo, hi : int64) : bool {
    for (at in ckpt_stops(st)) {
        if (at > lo && at <= hi) {
            return true
        }
    }
    return false
}

//! The text a stop-string scan releases once `piece` joins `hold`: everything before the first stop string when one
//! is complete (true), else everything that cannot still begin one, the rest staying in `hold` (false).
def stop_scan(var hold : string&; piece : string; stops : array<string>; var emit : string&) : bool {
    let whole = empty(hold) ? piece : "{hold}{piece}"
    var at = -1
    for (s in stops) {
        let i = find(whole, s)
        if (i >= 0 && (at < 0 || i < at)) {
            at = i
        }
    }
    if (at >= 0) {
        emit = at > 0 ? slice(whole, 0, at) : ""
        hold = ""
        return true
    }
    var keep = 0
    peek_data(whole) $(d) {
        let n = length(d)
        for (s in stops) {
            var k = min(n, length(s) - 1)
            while (k > keep) {
                if (starts_with(d, n - k, s, uint(k))) {
                    keep = k
                    break
                }
                k --
            }
        }
    }
    if (keep == 0) {
        emit = whole
        hold = ""
    } else {
        emit = slice(whole, 0, length(whole) - keep)
        hold = slice(whole, length(whole) - keep)
    }
    return false
}

let THINK_PARAGRAPH_WORDS = 30   //! the longest one-line paragraph the repeat rule counts
let THINK_PARAGRAPH_BYTES = 4096   //! a paragraph past this many bytes is none the repeat rule counts: its bytes are not kept
let THINK_LOOP_REPEATS = 2   //! the repeated paragraphs at which a span is looping

//! How the repeat rule reads one paragraph of reasoning (`think_paragraph`).
struct ThinkParagraph {
    key : uint64      //! its bytes hashed with the edge whitespace gone and ASCII case folded
    words : int
    one_line : bool
    lettered : bool   //! it holds a letter; a byte past ASCII counts as one
}

def think_paragraph(bytes : array<uint8> const implicit; from, to : int) : ThinkParagraph {
    //! The paragraph in ``bytes[from .. to)`` as the repeat rule reads it: two paragraphs that differ in their edge
    //! whitespace or in ASCII case alone share a key.
    var lo = from
    var hi = to
    while (lo < hi && is_white_space(int(bytes[lo]))) {
        lo++
    }
    while (hi > lo && is_white_space(int(bytes[hi - 1]))) {
        hi--
    }
    var para = ThinkParagraph(key = 0xcbf29ce484222325ul, one_line = true)
    var in_word = false
    for (i in range(lo, hi)) {
        var ch = int(bytes[i])
        para.one_line &&= ch != '\n'
        para.lettered ||= is_alpha(ch) || ch >= 0x80
        let white = is_white_space(ch)
        if (!white && !in_word) {
            para.words++
        }
        in_word = !white
        if (ch >= 'A' && ch <= 'Z') {
            ch += 'a' - 'A'
        }
        para.key = (para.key ^ uint64(ch)) * 0x100000001b3ul
    }
    return para
}

//! A reasoning span read as the reply writes it, a paragraph at a time, for the paragraphs it repeats (`think_repeat_feed`).
struct ThinkRepeatTrack {
    para : array<uint8>    //! the paragraph being written
    seen : table<uint64>   //! the keys of the one-line paragraphs the span holds
    repeats : int          //! paragraphs the span wrote that it already held
    overlong : bool        //! the paragraph being written outgrew THINK_PARAGRAPH_BYTES
}

def private think_paragraph_repeats(var track : ThinkRepeatTrack; end : int) : bool {
    let para = think_paragraph(track.para, 0, end)
    return false if (!para.one_line || !para.lettered || para.words > THINK_PARAGRAPH_WORDS)
    if (key_exists(track.seen, para.key)) {
        track.repeats++
        return track.repeats >= THINK_LOOP_REPEATS
    }
    track.seen |> insert(para.key)
    return false
}

def think_repeat_feed(var track : ThinkRepeatTrack; text : string) : bool {
    //! ``text`` joins the span. True where it ends a paragraph - one line of at most THINK_PARAGRAPH_WORDS words - that
    //! the span already holds, for the THINK_LOOP_REPEATS-th time: the reasoning is looping. A paragraph ends at a
    //! blank line, and no other byte of the span is looked at twice.
    var scan = max(length(track.para) - 1, 0)
    peek_data(text) $(bytes) {
        for (b in bytes) {
            track.para |> push(b)
        }
    }
    var looped = false
    while (scan + 1 < length(track.para)) {
        if (int(track.para[scan]) != '\n' || int(track.para[scan + 1]) != '\n') {
            scan++
            continue
        }
        looped ||= !track.overlong && think_paragraph_repeats(track, scan)
        track.overlong = false
        track.para |> erase(0, scan + 2)
        scan = 0
    }
    if (length(track.para) > THINK_PARAGRAPH_BYTES) {
        let ends_line = int(track.para[length(track.para) - 1]) == '\n'
        track.overlong = true
        track.para |> clear()
        if (ends_line) {   // the first half of a blank line the next piece may finish
            track.para |> push(uint8('\n'))
        }
    }
    return looped
}

def private finish_stream(var st : Stream; row : EngineRow; finish : string; var events : array<SchedEvent>) {
    if (!empty(st.stop_hold)) {   //! held back for a stop string that never completed
        events |> push(SchedEvent(stream = st.id, text = st.stop_hold))
        st.stop_hold = ""
    }
    st.state = StreamState.done
    st.finish = finish
    let gen_us = st.t_first != 0l ? int64(get_time_usec(st.t_first)) : 0l
    let rate = gen_us > 0l ? 1000000.0 * float(st.n_gen) / float(gen_us) : 0.0
    to_log(LOG_INFO, "[stream {st.id}] finish: reason={finish}, gen={st.n_gen} tok in {gen_us / 1000l}ms ({rate} tok/s), total {int64(get_time_usec(st.t_admit)) / 1000l}ms\n")
    events |> push(SchedEvent(stream = st.id, kind = SchedEventKind.finished, finish = finish,
                              n_prompt = long_length(st.prompt), n_gen = st.n_gen,
                              n_cached = st.n_cached, ttft_us = st.ttft_us,
                              gen_us = gen_us,
                              n_drafted = row.session.mtp_drafted, n_accepted = row.session.mtp_accepted))
}

//! The stream leaves "unserved", `why` its finished event's text: the home that holds the model whole cannot serve the
//! stream's next call (`eval_unserved_why`), so the call is never made and nothing of the stream is kept for a later turn
[cold_path]
def private finish_unserved(var st : Stream; var row : EngineRow; why : string; var events : array<SchedEvent>) {
    to_log(LOG_WARNING, "[stream {st.id}] unserved: {why}\n")
    st.no_cache = true
    row.no_cache = true
    finish_stream(st, row, "unserved", events)
    events[length(events) - 1].text = why
}

//! The stream's next decode step is not made, the stream finished here: "length" where its position is the context's end,
//! "unserved" where the home that holds the model whole cannot serve the step (`eval_unserved_why`)
def private step_refused(m : Model; var st : Stream; var row : EngineRow; var events : array<SchedEvent>) : bool {
    if (row.session.n_past + 1l > m.config.seq_len) {
        finish_stream(st, row, "length", events)
        return true
    }
    let unserved = eval_unserved_why(m, row.session)
    return false if (empty(unserved))
    finish_unserved(st, row, unserved, events)
    return true
}

//! a span of the stream's prompt still to eval is non-causal
def private prompt_has_non_causal_span(st : Stream) : bool {
    for (sp in st.spans) {
        return true if (!sp.done && sp.non_causal)
    }
    return false
}

// Sample the next token from row.session's fresh logits and run the emit protocol — stop-id check,
// piece event, recent push, budget check — identical for the inline first token and every decode
// step (generate_'s ordering). Returns true when a piece was emitted (the caller counts it).
// Shared emit bookkeeping for one FINAL token (freshly sampled, or a verified spec draft):
// ttft stamp, stop-token finish, event + repetition window + budget accounting.
//! Drop a trailing INCOMPLETE UTF-8 sequence (a lead byte whose continuations are missing) —
//! byte-fallback BPE pieces can end mid-codepoint; display surfaces call this before shipping.
def utf8_trim_partial_end(s : string) : string {
    let n = length(s)
    var cut = n
    peek_data(s) $(bytes) {
        var i = n - 1
        while (i >= 0 && !is_first_byte_of_utf8_char(bytes[i])) {
            i --
        }
        if (i >= 0) {
            let lead = int(bytes[i])
            var need = 1
            if ((lead & 0xE0) == 0xC0) {
                need = 2
            } elif ((lead & 0xF0) == 0xE0) {
                need = 3
            } elif ((lead & 0xF8) == 0xF0) {
                need = 4
            }
            if (n - i < need) {
                cut = i
            }
        }
    }
    return cut == n ? s : slice(s, 0, cut)
}

def private advance_with(m : Model; var st : Stream; var row : EngineRow; tok : int64; var events : array<SchedEvent>) : bool {
    if (tok < 0l) {   //! the constraint admits no token: the reply ends where the grammar left it
        finish_stream(st, row, "constraint", events)
        return false
    }
    if (st.t_first == 0l) {
        st.t_first = ref_time_ticks()
        st.ttft_us = int64(get_time_usec(st.t_admit))
        to_log(LOG_INFO, "[stream {st.id}] first token after {st.ttft_us / 1000l}ms\n")
    }
    for (sid in st.stop_ids) {
        if (tok == sid) {
            finish_stream(st, row, "stop", events)
            return false
        }
    }
    let ptxt = piece(m, tok)
    if (nothink_stop_here(st.nothink, tok, ptxt)) {
        finish_stream(st, row, "stop", events)
        return false
    }
    think_budget_track(st, tok, ptxt)
    call_span_track(st, tok)
    var emit = ptxt
    if (!empty(st.stop_strs) && stop_scan(st.stop_hold, ptxt, st.stop_strs, emit)) {
        if (!empty(emit)) {
            events |> push(SchedEvent(stream = st.id, token = tok, text = emit))
        }
        finish_stream(st, row, "stop", events)
        return false
    }
    peek_data(ptxt) $(bytes) {
        for (b in bytes) {
            st.gen_tail_bytes |> push(b)
        }
    }
    if (length(st.gen_tail_bytes) > 480) {
        // compact in place to the last ~240 bytes, landing on a codepoint boundary — capacity
        // stays, so steady-state decode allocates nothing here
        var cut = length(st.gen_tail_bytes) - 240
        while (cut < length(st.gen_tail_bytes) && !is_first_byte_of_utf8_char(st.gen_tail_bytes[cut])) {
            cut ++
        }
        st.gen_tail_bytes |> erase(0, cut)
    }
    events |> push(SchedEvent(stream = st.id, token = tok, text = emit))
    row.session.recent |> push(tok)
    st.n_gen ++
    st.cur_tok = tok
    if (st.n_gen >= st.max_new) {
        finish_stream(st, row, "length", events)
    }
    return true
}

//! the stream's reasoning budget can still force a close: a token it emits may queue one, so its round drafts one token
def private think_budget_armed(st : Stream) : bool => (st.think_budget > 0l || st.think_repeat_stop) && !empty(st.think_marks.close) && st.think_state != 2

def private round_depth_cap(st : Stream) : int64 => think_budget_armed(st) ? 1l : max(st.max_new - st.n_gen, 1l)

[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#mtp-calls-only")]
def private call_span_track(var st : Stream; tok : int64) {
    return if (st.call_open_tok < 0l || st.call_close_tok < 0l)
    if (tok == st.call_open_tok) {
        st.in_call = true
    } elif (tok == st.call_close_tok) {
        st.in_call = false
    }
}

//! why the stream steps plain on a tick whose other streams run rounds; a tick asks once, at its start (`Stream.round_skip`)
[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#mtp-calls-only")]
def private round_skips(sch : Scheduler; st : Stream) : RoundSkip {
    return RoundSkip.held if (st.constraint.constraint != null || !empty(st.forced))
    return sch.mtp_calls_only && !st.in_call ? RoundSkip.outside_call : RoundSkip.none
}

//! Where the emitted token stands against the reasoning budget: the span's open token enters it, every token inside it counts,
//! the close token the model writes leaves it, and the budget reached inside it - or the length cap drawing closer than the
//! forced close is long - queues the forced close for the steps that follow.
[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#think-budget")]
def private think_budget_track(var st : Stream; tok : int64; text : string) {
    return if (!think_budget_armed(st))
    if (st.think_state == 0) {
        let nopen = length(st.think_marks.open)
        return if (nopen == 0)
        st.think_open_at = tok == st.think_marks.open[st.think_open_at] ? st.think_open_at + 1 : (tok == st.think_marks.open[0] ? 1 : 0)
        if (st.think_open_at >= nopen) {
            st.think_state = 1
            st.think_open_at = 0
        }
        return
    }
    if (tok == st.think_marks.close_tok) {
        st.think_state = 2
        return
    }
    st.n_think ++
    let left = st.max_new - st.n_gen - 1l   //! the steps after this token, which the length check has not counted yet
    let nclose = long_length(st.think_marks.close)
    let looped = st.think_repeat_stop && think_repeat_feed(st.think_track, text)
    let spent = st.think_budget > 0l && (st.n_think >= st.think_budget || left <= nclose)
    if (spent || looped) {
        if (left >= nclose) {
            st.forced := st.think_marks.close
        } elif (left >= 1l) {
            //! a cap too close for the whole close keeps its marker alone - the sentence and the blank line go, the span still ends
            st.forced <- [st.think_marks.close_tok]
        }
        st.think_state = 2
        think_budget_forced_log(st, left, looped)
    }
}

[cold_path]
def private think_budget_forced_log(st : Stream; left : int64; looped : bool) {
    let spent = st.think_budget > 0l && st.n_think >= st.think_budget
    let why = looped ? "the reasoning repeats a paragraph for the {THINK_LOOP_REPEATS}nd time after {st.n_think} tokens" : (spent ? "thinking budget of {st.think_budget} tokens reached" : "{left} tokens left under max_tokens")
    to_log(LOG_INFO, "[stream {st.id}] {why}: the span's close is forced\n")
}

//! the step's token: the sample, or the next forced token where the budget queued a close - the sample is still drawn, so a
//! device pick landed for the step is consumed and the sampler's state advances as on every other step
[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#think-budget")]
def private sample_advance(m : Model; var st : Stream; var row : EngineRow; var events : array<SchedEvent>) : bool {
    let sampled = sample(row.session, st.params)
    if (empty(st.forced)) {
        return advance_with(m, st, row, sampled, events)
    }
    let tok = st.forced[0]
    st.forced |> erase(0)
    let alive = advance_with(m, st, row, tok, events)
    if (empty(st.forced) && !empty(st.think_marks.reopen)) {
        //! the forced close is out: from here a re-opened span ends the turn, as a marker after content does in instruct mode
        st.nothink.ids := st.think_marks.reopen
        st.nothink.content_seen = true
    }
    return alive
}

// one plain decode step over the gathered batch arrays (nothing when they are empty): the device pick
// asked for an argmax stream with no constraint, then every row sampled and advanced
def private plain_batch_step(m : Model; var sch : Scheduler; var events : array<SchedEvent>) {
    return if (empty(sch.batch_rows))
    let ts_step = prof_ticks()
    for (si in sch.batch_idx) {
        sch.eng.rows[si].session.pick_asked = sampler_is_argmax(sch.streams[si].params) && sch.streams[si].constraint.constraint == null
    }
    eval_batch(m, sch.eng.ws, sch.batch_rows, sch.batch_toks)
    prof_add("sched_eval_batch", ts_step)
    sch.decode_steps ++
    sch.sum_batch += long_length(sch.batch_rows)
    let ts_sample = prof_ticks()
    for (bi in range64(long_length(sch.batch_idx))) {
        if (sample_advance(m, sch.streams[sch.batch_idx[bi]], sch.eng.rows[sch.batch_idx[bi]], events)) {
            sch.gen_tokens ++
        }
        sch.eng.rows[sch.batch_idx[bi]].session.pick_asked = false   //! the ask is a step's
        sch.eng.rows[sch.batch_idx[bi]].session.spec_params = null
    }
    prof_add("sched_sample", ts_sample)
}

//! Finish every stream and queued request "unserved", `why` the finished event's `text`, and release them now with no
//! step: the model cannot step (its home is gone), so nothing of theirs parks or joins the prefix cache
def refuse_all(var sch : Scheduler; why : string; var events : array<SchedEvent>) {
    for (st, row in sch.streams, sch.eng.rows) {
        if (st.state != StreamState.done) {
            finish_unserved(st, row, why, events)
        }
        if (sch.eng.paged) {
            release_kv_pages(row.session)
        }
        sch.n_finished ++
    }
    delete sch.streams
    delete sch.eng.rows
    events |> reserve(length(events) + length(sch.queue))
    for (q in sch.queue) {
        events |> push(SchedEvent(stream = q.id, kind = SchedEventKind.finished, finish = "unserved", text = why,
                                  n_prompt = long_length(q.prompt)))
    }
    delete sch.queue
}

//! Evict a stream (the client disconnected): an active stream finishes "evicted" (its finished
//! event appends NOW; the session is reaped next step), a queued request is dropped with the same
//! event. False = unknown id.
def evict(var sch : Scheduler; id : int64; var events : array<SchedEvent>) : bool {
    for (i in range64(long_length(sch.streams))) {
        if (sch.streams[i].id == id && sch.streams[i].state != StreamState.done) {
            to_log(LOG_WARNING, "[stream {id}] evicting: client disconnected mid-generation\n")
            finish_stream(sch.streams[i], sch.eng.rows[i], "evicted", events)
            sch.n_evicted ++
            return true
        }
    }
    for (i in range64(long_length(sch.queue))) {
        if (sch.queue[i].id == id) {
            events |> push(SchedEvent(stream = id, kind = SchedEventKind.finished, finish = "evicted",
                                      n_prompt = long_length(sch.queue[i].prompt)))
            delete sch.queue[i]   // erase is a raw memmove — finalize the owned arrays first
            sch.queue |> erase(i)
            sch.n_evicted ++
            return true
        }
    }
    return false
}

//! What a finished stream leaves for later prompts. A "length" finish leaves the last emitted token pending (sampled, never fed
//! back); a "stop" finish already evaled every emitted token, so only the close tokens are pending, less a stop token a
//! speculative round's verify evaled itself. An evicted stream keeps only what ran.
def private stream_end_how(sch : Scheduler; st : Stream) : RowEnd {
    let closes = turn_closes(sch.turn_close, sch.eng.device_kv, g_env_engine.turn_close)
    var how <- RowEnd(keep = !st.no_cache && (sch.eng.device_kv || (closes && st.finish != "media_lost")), head = st.prompt_head)
    let stop_closes = st.stop_row_tok >= 0l && !empty(st.close_toks) && st.close_toks[0] == st.stop_row_tok
    let close_from = st.stop_row_tok < 0l ? 0l : (stop_closes ? 1l : long_length(st.close_toks))
    if (closes && st.finish != "evicted") {
        how.feed |> reserve(length(st.close_toks) + 1)
        if (st.finish == "length" && st.cur_tok >= 0l) {
            how.feed |> push(st.cur_tok)
        }
        for (k in range64(close_from, long_length(st.close_toks))) {
            how.feed |> push(st.close_toks[k])
        }
    }
    if (close_from < long_length(st.close_toks)) {
        how.close_toks := st.close_toks
    }
    return <- how
}

def private reap_finished(m : Model; var sch : Scheduler) {
    var i = 0
    while (i < length(sch.streams)) {
        if (sch.streams[i].state == StreamState.done) {
            if (sch.streams[i].ttft_us > 0l) {
                sch.ttft_sum_us += sch.streams[i].ttft_us
                sch.ttft_count ++
                sch.last_ttft_us = sch.streams[i].ttft_us
            }
            sch.recent_done |> push(DoneStream(
                id = sch.streams[i].id, finish = sch.streams[i].finish,
                n_prompt = long_length(sch.streams[i].prompt),
                n_cached = sch.streams[i].n_cached,
                n_gen = sch.streams[i].n_gen, ttft_us = sch.streams[i].ttft_us,
                prompt_head = sch.streams[i].prompt_head, gen_tail = string(sch.streams[i].gen_tail_bytes),
                done_at = ref_time_ticks()))
            var how <- stream_end_how(sch, sch.streams[i])
            row_end(m, sch.eng, i, how)
            delete how
            delete sch.streams[i]   // erase is a raw memmove — finalize the entry first
            sch.streams |> erase(i)
            sch.n_finished ++
        } else {
            i ++
        }
    }
}

//! why a context file can neither be written nor read while the scheduler has work; "" with none
def private busy_why(sch : Scheduler) : string
    => empty(sch.streams) && empty(sch.queue) ? "" : "a request is in flight ({length(sch.streams)} active, {length(sch.queue)} queued)"

def context_save(m : Model; var sch : Scheduler; path : string) : ContextFile
    => <- context_save(m, sch.eng, path, busy_why(sch))

def context_restore(m : Model; var sch : Scheduler; path : string) : ContextFile
    => <- context_restore(m, sch.eng, path, busy_why(sch))

def cache_drop(var sch : Scheduler) : CacheDropped => cache_drop(sch.eng)

//! `set_device_kv` of the scheduler's engine
def set_device_kv(var sch : Scheduler; on : bool) : bool => set_device_kv(sch.eng, on)

//! One scheduler tick: events append to `events` (the caller drains it); true while any stream or queued request remains
[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#scheduler-step")]
def scheduler_step(m : Model; var sch : Scheduler; var events : array<SchedEvent>) : bool {  // nolint:STYLE037,STYLE038 - linger/reap/admit/decode/prefill, one linear pass
    let ts_head = prof_ticks()
    // drop finished-stream linger entries past their poll window (bounded backstop at 32).
    // get_time_nsec, NOT get_time_usec: the usec helper returns int and wraps at ~35.8 min,
    // which would freeze this comparison for any entry that survived a wrap
    while (!empty(sch.recent_done)
           && (get_time_nsec(sch.recent_done[0].done_at) > 10_000_000_000l || length(sch.recent_done) > 32)) {
        delete sch.recent_done[0]
        sch.recent_done |> erase(0)
    }
    reap_finished(m, sch)
    while (!empty(sch.queue) && long_length(sch.streams) < sch.max_streams && !any_prefilling_before_a_shared_checkpoint(sch)) {
        var st <- Stream(id = sch.queue[0].id,
                         params = sch.queue[0].params, prompt <- sch.queue[0].prompt,
                         close_toks <- sch.queue[0].close_toks, stop_ids <- sch.queue[0].stop_ids,
                         stop_strs <- sch.queue[0].stop_strs, nothink <- sch.queue[0].nothink,
                         spans <- sch.queue[0].spans, constraint <- sch.queue[0].constraint,
                         max_new = sch.queue[0].max_new, t_admit = ref_time_ticks(),
                         think_budget = sch.queue[0].think_budget, think_marks <- sch.queue[0].think_marks,
                         think_repeat_stop = sch.queue[0].think_repeat_stop,
                         call_open_tok = sch.queue[0].call_open_tok, call_close_tok = sch.queue[0].call_close_tok,
                         no_cache = sch.queue[0].no_cache)
        var row <- EngineRow(id = st.id, prompt := st.prompt, no_cache = st.no_cache)
        st.think_state = st.think_marks.opened ? 1 : 0
        if (sch.eng.device_kv && st.no_cache) {
            row.session <- device_session_in_spare(m, sch.eng)
            if (device_pool_on(m, sch.eng, row.session)) {   // the fresh session takes a region a parked claim may hold: that claim's tails go to the pool first
                flush_victims(m, sch.eng)
            }
            to_log(LOG_INFO, "[stream {st.id}] device prefix: none asked for, full {length(st.prompt)}-tok prefill, no stops\n")
        } elif (sch.eng.device_kv) {
            let t_attach = prof_ticks()
            row.session <- device_session_in_spare(m, sch.eng)
            let hit = device_attach(m, sch.eng, row.session, st.prompt)
            prof_add("sched_device_attach", t_attach)
            var matched = hit.n
            if (cuts_a_span(st.spans, matched)) {   //! a span evals whole: a hit that ends inside one is no hit, and the session starts at its region's first row
                matched = 0l
                row.session.n_past = 0l
            }
            adopt_spans(st, row, matched)
            device_checkpoints_plan(st, row, sch.queue[0], matched, device_checkpoint_rows(sch.eng))
            st.n_prefilled = matched
            row.n_prefilled = matched
            st.n_cached = matched
            sch.cached_tokens += matched
            to_log(LOG_INFO, "[stream {st.id}] device prefix: {matched}/{length(st.prompt)} tok {hit.pooled ? "taken up from the host pool" : hit.copied ? "copied off another stream's region" : "already on the device"} (stops at {st.ckpt_head_at}, {st.ckpt_sys_at}, {st.ckpt_at}, {st.ckpt_end_at}; pool {length(sch.eng.prefix.states)} checkpoints, {sch.eng.prefix.state_bytes / 1048576l} MB)\n")
        } elif (sch.eng.paged && st.no_cache) {
            row.session <- create_session(m, sch.eng.pool)
            to_log(LOG_INFO, "[stream {st.id}] prefix cache: none asked for, full {length(st.prompt)}-tok prefill, no checkpoints\n")
        } elif (sch.eng.paged) {
            row.session <- create_session(m, sch.eng.pool)
            var matched = prefix_attach(sch.eng.prefix, sch.eng.pool, row.session, st.prompt)
            if (cuts_a_span(st.spans, matched)) {   // a span evals whole: a hit that ends inside one is no hit
                release_kv_pages(row.session)
                delete row.session
                row.session <- create_session(m, sch.eng.pool)
                matched = 0l
            }
            adopt_spans(st, row, matched)
            st.n_prefilled = matched
            row.n_prefilled = matched
            st.n_cached = matched
            sch.cached_tokens += matched
            st.ckpt_at = prefix_checkpoint_at(sch.eng.prefix, sch.eng.pool, row.session, st.prompt, matched, sch.queue[0].stable_at)
            //! the shared system opening gets its own stop when it sits a page or more past the hit and under the request's
            //! own stop - a request's own stop under a page past the opening yields to it instead, since the opening serves
            //! every request on it - and the opening's shared head one more, a page or more under the opening's
            let pr = sch.eng.pool.page_rows
            let sys_at = sch.queue[0].system_at
            if (st.ckpt_at > 0l && sys_at >= matched + pr) {
                if (sys_at + pr <= st.ckpt_at) {
                    st.ckpt_sys_at = sys_at
                } elif (sys_at <= st.ckpt_at) {
                    st.ckpt_at = sys_at
                }
            }
            let head_at = sch.queue[0].system_head_at
            let above = st.ckpt_sys_at > 0l ? st.ckpt_sys_at : st.ckpt_at
            if (above > 0l && head_at >= matched + pr && head_at + pr <= above) {
                st.ckpt_head_at = head_at
            }
            st.ckpt_at_tail = st.ckpt_at > 0l && st.ckpt_at == sch.queue[0].stable_at && st.ckpt_at != sys_at && st.ckpt_at != head_at
            //! the prompt's own end: the last message's close when the request names it - a generation prompt a client replays
            //! otherwise, the think block a thinking-off turn opens, ends the match a few tokens short of a stop past it, and a
            //! checkpoint needs its every token - else one token short of the prompt so a token is left to eval; a page or more
            //! past the last stop, else that stop stands for it
            let msg_end = sch.queue[0].messages_end_at
            let end_at = msg_end > 0l && msg_end < long_length(st.prompt) ? msg_end : long_length(st.prompt) - 1l
            if (sch.eng.prefix.max_states > 0l && !empty(row.session.dn_state_prefix) && end_at >= max(st.ckpt_at, matched) + pr) {
                st.ckpt_end_at = end_at
            }
            if (matched > 0l) {
                to_log(LOG_INFO, "[stream {st.id}] prefix cache HIT: {matched}/{length(st.prompt)} tok attached, no prefill for them (checkpoints planned at {st.ckpt_head_at}, {st.ckpt_sys_at}, {st.ckpt_at}, {st.ckpt_end_at}; stable {sch.queue[0].stable_at}, system {sys_at}, head {head_at})\n")
            } else {
                to_log(LOG_INFO, "[stream {st.id}] prefix cache MISS: full {length(st.prompt)}-tok prefill (checkpoints planned at {st.ckpt_head_at}, {st.ckpt_sys_at}, {st.ckpt_at}, {st.ckpt_end_at}; stable {sch.queue[0].stable_at}, system {sys_at}, head {head_at})\n")
            }
        } else {
            row.session <- create_session(m, sch.eng.kv_dtype)
        }
        if (sch.queue[0].seed != 0) {
            set_seed(row.session, sch.queue[0].seed)
        }
        row.session.constrain = st.constraint.constraint   // the sampler's view; a constrained stream never joins a speculative round or asks the device for its pick
        var lost = false
        for (sp in st.spans) {
            st.n_media += sp.n
            lost ||= !sp.done && empty(sp.rows)
            if (sp.grid.x > 0) {
                sch.mrope_streams ++
            }
        }
        let wait_ms = sch.queue[0].t_submit != 0l ? int64(get_time_usec(sch.queue[0].t_submit)) / 1000l : 0l
        let media_note = st.n_media > 0l ? " ({st.n_media} media rows in {length(st.spans)} span(s))" : ""
        to_log(LOG_INFO, "[stream {st.id}] start: prompt={length(st.prompt)} pos{media_note} (cached={st.n_cached}), queue_wait={wait_ms}ms, active={length(sch.streams) + 1}/{sch.max_streams}\n")
        if (lost) {   // the request counted on the cache for a span the cache no longer holds: the caller encodes it and asks again
            finish_stream(st, row, "media_lost", events)
        } else {
            let unserved = eval_unserved_why(m, row.session, long_length(st.prompt) - st.n_prefilled, prompt_has_non_causal_span(st))
            if (!empty(unserved)) {
                finish_unserved(st, row, unserved, events)
            }
        }
        for (tk in st.prompt) {   // poll-surface preview: whole pieces up to the head cap
            continue if (is_media_position(tk))
            let p = piece(m, tk)
            break if (length(st.prompt_head) + length(p) > 160)
            st.prompt_head += p
        }
        st.prompt_head = utf8_trim_partial_end(st.prompt_head)   // byte-fallback pieces can end mid-codepoint
        st.gen_tail_bytes |> reserve(512)   // one allocation per stream; the compaction keeps it
        sch.eng.rows |> emplace(row)
        sch.streams |> emplace(st)
        delete sch.queue[0]   // erase is a raw memmove — finalize what the move-out left behind
        sch.queue |> erase(0)
        sch.n_admitted ++
    }
    sch.peak_active = max(sch.peak_active, long_length(sch.streams))
    if (prefills_first(sch)) {
        return true if (prefill_tick(m, sch, events) || start_held_streams(m, sch, events))
    }
    if (sch.chunk_owed) {
        sch.chunk_owed = false
        sch.steps_since_prefill = 0l
        prefill_tick(m, sch, events)
        return !empty(sch.streams) || !empty(sch.queue)
    }
    prof_add("sched_head", ts_head)
    let ts_gather = prof_ticks()
    let n_events0 = length(events)
    // ONE batched decode step over every decoding stream (decode priority). Rows are gathered
    // fresh each step: admission above may have reallocated `streams`, and nothing below grows it.
    sch.batch_rows |> clear()
    sch.batch_toks |> clear()
    sch.batch_idx |> clear()
    var free = 0l
    var picks = true
    if (sch.mtp) {
        for (st in sch.streams) {
            st.round_skip = round_skips(sch, st)
            if (st.state == StreamState.decoding && st.round_skip == RoundSkip.none) {
                free++
                picks = picks && sampler_is_argmax(st.params)
            }
        }
    }
    let rounds = sch.mtp && mtp_tick_rounds(m, free, picks)
    for (i in range64(long_length(sch.streams))) {
        //! a stream the round skips is asked here too, and decodes plain after the speculative round (below)
        if (sch.streams[i].state != StreamState.decoding || step_refused(m, sch.streams[i], sch.eng.rows[i], events) || (rounds && sch.streams[i].round_skip != RoundSkip.none)) {
            continue
        }
        //! the stream's sampler at the step: the selection ask and the sampled chain read it on the plain tick, the round on its own;
        //! the pointer aims into `streams`, which admission and reaping move, so every tick clears it after the step
        sch.eng.rows[i].session.spec_params = unsafe(addr(sch.streams[i].params))
        if (rounds) {
            // self-spec tick: the stream trades its cross-stream batch row for the round's positions per
            // tick, every stream's round verified together below.
            sch.eng.rows[i].session.spec_stops = unsafe(addr(sch.streams[i].stop_ids))
            sch.eng.rows[i].session.pick_asked = sampler_is_argmax(sch.streams[i].params)
            sch.eng.rows[i].session.mtp_depth_cap = round_depth_cap(sch.streams[i])
        }
        sch.batch_rows |> push(unsafe(addr(sch.eng.rows[i].session)))
        sch.batch_toks |> push(sch.streams[i].cur_tok)
        sch.batch_idx |> push(i)
    }
    if (rounds && !empty(sch.batch_rows)) {
        let ts_step = prof_ticks()
        let before = mtp_totals(sch)
        let joined = mtp_spec_eval_batch(m, sch.batch_rows, sch.batch_toks, sch.mtp_acc)
        note_batch_step(joined == long_length(sch.batch_rows))
        sch.mtp_joined_max = max(sch.mtp_joined_max, joined)
        prof_add("sched_eval_batch", ts_step)
        for (i, acc in sch.batch_idx, sch.mtp_acc) {
            for (j in range64(1l, acc + 1l)) {   //! the round's accepted drafts in order, each evaled already
                break if (sch.streams[i].state != StreamState.decoding)
                if (advance_with(m, sch.streams[i], sch.eng.rows[i], sch.eng.rows[i].session.mtp_vbatch[j], events)) {
                    sch.gen_tokens ++
                }
                if (sch.streams[i].state == StreamState.done) {
                    sch.streams[i].cur_tok = -1l   //! the accepted draft is evaled already: the close has nothing pending
                    if (sch.streams[i].finish == "stop") {
                        sch.streams[i].stop_row_tok = sch.eng.rows[i].session.mtp_vbatch[j]
                        sch.mtp_stop_rows ++
                    }
                }
            }
            if (sch.streams[i].state == StreamState.decoding) {
                if (sample_advance(m, sch.streams[i], sch.eng.rows[i], events)) {
                    sch.gen_tokens ++
                }
            }
            sch.eng.rows[i].session.spec_params = null
            sch.eng.rows[i].session.spec_stops = null
            sch.eng.rows[i].session.pick_asked = false
        }
        let after = mtp_totals(sch)
        sch.mtp_drafted += after.drafted - before.drafted
        sch.mtp_accepted += after.accepted - before.accepted
        sch.decode_steps ++
        sch.sum_batch += long_length(sch.batch_rows)
        sch.batch_rows |> clear()
        sch.batch_toks |> clear()
        sch.batch_idx |> clear()
    }
    if (rounds) {
        for (i in range64(long_length(sch.streams))) {   // the streams the round skipped, and one whose round's own tokens queued a forced close: one plain step, round or no round
            if (sch.streams[i].state == StreamState.decoding && (sch.streams[i].round_skip != RoundSkip.none || !empty(sch.streams[i].forced))) {
                //! a stream the round stepped stands past the position the tick asked about
                continue if (sch.streams[i].round_skip == RoundSkip.none && step_refused(m, sch.streams[i], sch.eng.rows[i], events))
                if (sch.streams[i].round_skip == RoundSkip.outside_call) {
                    sch.eng.rows[i].session.spec_params = unsafe(addr(sch.streams[i].params))   //! outside its call the stream's step is a plain tick's, its sampler's selection ask with it
                }
                sch.batch_rows |> push(unsafe(addr(sch.eng.rows[i].session)))
                sch.batch_toks |> push(sch.streams[i].cur_tok)
                sch.batch_idx |> push(i)
            }
        }
    }
    prof_add("sched_gather", ts_gather)
    plain_batch_step(m, sch, events)
    let ts_tail = prof_ticks()
    sch.batch_rows |> clear()
    sch.batch_toks |> clear()
    sch.batch_idx |> clear()
    // a decode step that emitted events ends the tick here, so the caller drains them first; the prefill call is owed once
    // `prefill_decode_steps` such steps ran
    let next = next_prefilling(sch)
    prof_add("sched_tail", ts_tail)
    if (next >= 0l) {
        if (length(events) > n_events0) {
            sch.steps_since_prefill ++
            sch.chunk_owed = sch.steps_since_prefill >= sch.prefill_decode_steps
            return true
        }
        sch.steps_since_prefill = 0l
        prefill_tick(m, sch, events)
    }
    return !empty(sch.streams) || !empty(sch.queue)
}

//! the first stream still on its prompt, -1 with none: the tick's window opens with its chunk (FCFS)
def private next_prefilling(sch : Scheduler) : int64 {
    for (i in range64(long_length(sch.streams))) {
        return i if (sch.streams[i].state == StreamState.prefilling && !sch.streams[i].start_held)
    }
    return -1l
}

[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#prefill-first")]
def private start_held_streams(m : Model; var sch : Scheduler; var events : array<SchedEvent>) : bool {
    var started = false
    for (i in range64(long_length(sch.streams))) {
        if (sch.streams[i].start_held) {
            sch.streams[i].start_held = false
            begin_decoding(m, sch, events, i)
            started = true
        }
    }
    return started
}

//! a prefilling stream with a SHARED checkpoint stop still ahead - the opening's head, the system opening, a stable opening
//! that is no tail: a request admitted now would prefill the opening that stop is about to leave for it, so admission
//! waits; a stream past its shared stops, with only its own conversation's stops ahead, or with none, holds nothing back
def private any_prefilling_before_a_shared_checkpoint(sch : Scheduler) : bool {
    return false if (sch.eng.device_kv)   //! a live device-home stream's checkpoint is its own region's: no request adopts it before the stream parks
    for (st in sch.streams) {
        continue if (st.state != StreamState.prefilling)
        return true if (st.ckpt_head_at > st.n_prefilled || st.ckpt_sys_at > st.n_prefilled || (!st.ckpt_at_tail && st.ckpt_at > st.n_prefilled))
    }
    return false
}

//! whether a media span's K/V is still to stand for the stream: its body, and the text around it, eval as one call of their own
def private stream_has_span_ahead(st : Stream) : bool => next_span(st.spans) >= 0

//! The rows a stream's next window takes of the `left` it still owes, a window holding `quantum` at most: all of them where
//! they fit, else the odd part first - every window after it is a whole one, and the short one, which costs the most a row,
//! runs where the fewest keys lie behind it
def window_take(left, quantum : int64) : int64 {
    return max(left, 0l) if (left <= quantum || quantum <= 0l)
    let odd = left % quantum
    return odd != 0l ? odd : quantum
}

//! ... within `budget` rows of the tick's window, and cut at the stream's checkpoint stops
def private chunk_take(st : Stream; row : EngineRow; quantum, budget, prompt_end : int64) : int64
    => take_within_rows(st, row, min(budget, window_take(prompt_end - st.n_prefilled, quantum)))

//! `take` rows of a window from row `lo`, cut where it would hold more of `stops` strictly inside it than `rows`: the window
//! ends at the stop past that count
[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#prefix-recurrent-checkpoints")]
def take_within_stops(stops : int64[4]; lo, take, rows : int64) : int64 {
    var inside <- [for (at in stops); at; where at > lo && at < lo + take]   // a stream's stops are distinct rows
    sort(inside)
    let cut = long_length(inside) > rows ? inside[rows] - lo : take
    delete inside
    return cut
}

//! `take` rows of a recurrent stream's next window, cut where it would hold more checkpoint stops than a region keeps rows: the
//! window ends at the stop past that count, which the window's end files. A region a home keeps for itself (`kv_pinned`)
//! takes no stop inside a window: its window ends at the first one
[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#prefix-recurrent-checkpoints")]
def private take_within_rows(st : Stream; row : EngineRow; take : int64) : int64 {
    return take if (empty(row.session.dn_state_prefix))
    return take_within_stops(ckpt_stops(st), st.n_prefilled, take, row.session.kv_pinned ? 0l : gpu_device_kv_checkpoint_rows())
}

[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#prefix-recurrent-checkpoints")]
def private window_stops(st : Stream; var row : EngineRow; take : int64) {
    row.session.dn_stops |> clear()
    let lo = st.n_prefilled
    let hi = lo + take
    for (at in ckpt_stops(st)) {
        if (at > lo && at < hi && find_index(row.session.dn_stops, at) < 0) {
            row.session.dn_stops |> push(at)
        }
    }
    sort(row.session.dn_stops)
}

[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#prefix-recurrent-checkpoints")]
def private file_captures(m : Model; var sch : Scheduler; i : int64) {
    for (k in range64(long_length(sch.eng.rows[i].session.dn_captures))) {
        file_checkpoint(m, sch, i, sch.eng.rows[i].session.dn_captures[k].pos, k)
    }
    sch.eng.rows[i].session.dn_captures |> resize(0)
    sch.eng.rows[i].session.dn_stops |> clear()
}

//! Stream `i`'s checkpoint at row `at` is filed: a device-home stream notes a stop its region kept for the park's host
//! pool copy, a host-cached one inserts the state into the prefix pool - capture `cap` of the window's `dn_captures`,
//! or the session's own state at the window's end when `cap` is -1.
[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#prefix-recurrent-checkpoints")]
def private file_checkpoint(m : Model; var sch : Scheduler; i, at, cap : int64) {
    var st & = unsafe(sch.streams[i])
    var row & = unsafe(sch.eng.rows[i])
    let site = cap >= 0l ? "inside the window" : "at the window's end"
    if (sch.eng.device_kv) {
        let kept = cap >= 0l || gpu_device_kv_checkpoint(row.session)
        if (kept && device_pool_on(m, sch.eng, row.session)) {   //! the host pool's copy waits for the park: nothing crosses the bus before the first token
            row.pool_stops |> push((at = at, opening = at <= st.ckpt_shared_to))
        }
        to_log(LOG_INFO, "[stream {st.id}] device checkpoint at {at} tok {site}: {kept ? "the region keeps the recurrent state here" : "not kept"}\n")
        return
    }
    let tail = checkpoint_is_tail(st, at)
    if (cap >= 0l) {
        prefix_insert_snapshot(sch.eng.prefix, sch.eng.pool, row.session, st.prompt, row.session.dn_captures[cap], !tail, at)
    } else {
        moe_gpu_hydrate_session(m, row.session)   //! the pages the checkpoint holds come down from a GPU driver's copy first
        prefix_insert(sch.eng.prefix, sch.eng.pool, row.session, st.prompt, "", !tail)
    }
    to_log(LOG_INFO, "[stream {st.id}] prefix checkpoint at {at} tok {site}: {tail ? "this conversation's next turn" : "the next prompt on this opening"} attaches here ({length(sch.eng.prefix.states)} checkpoints, {sch.eng.prefix.state_bytes / 1048576l} MB)\n")
}

//! false when no stream is on its prompt: no call ran
[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#scheduler-step")]
def private prefill_tick(m : Model; var sch : Scheduler; var events : array<SchedEvent>) : bool {
    let first = next_prefilling(sch)
    return false if (first < 0l)
    if (stream_has_span_ahead(sch.streams[first]) || (sch.eng.device_kv && !gpu_device_prefill_segments(m))) {
        prefill_one_chunk(m, sch, events, first)
        return true
    }
    let quantum = prefill_chunk(m, sch, 0l)
    var budget = quantum
    sch.seg_rows |> clear()
    sch.seg_toks |> resize(0)
    sch.seg_stream_idx |> clear()
    for (i in range64(long_length(sch.streams))) {
        break if (budget <= 0l)
        var st & = unsafe(sch.streams[i])
        var row & = unsafe(sch.eng.rows[i])
        continue if (st.state != StreamState.prefilling || stream_has_span_ahead(st))
        let take = chunk_take(st, row, quantum, budget, long_length(st.prompt))
        continue if (take <= 0l)
        window_stops(st, row, take)
        let k = long_length(sch.seg_stream_idx)
        sch.seg_toks |> resize(k + 1l)
        sch.seg_toks[k] |> resize(take)
        for (j in range64(take)) {
            sch.seg_toks[k][j] = st.prompt[st.n_prefilled + j]
        }
        sch.seg_rows |> push(unsafe(addr(row.session)))
        sch.seg_stream_idx |> push(i)
        budget -= take
    }
    let nseg = long_length(sch.seg_stream_idx)   //! at least the first stream's: it has no span ahead and rows left
    eval_segments(m, sch.seg_rows, sch.seg_toks)
    sch.prefill_evals ++
    for (k in range64(nseg)) {
        note_prefilled(m, sch, events, sch.seg_stream_idx[k], long_length(sch.seg_toks[k]))
    }
    sch.seg_rows |> clear()
    return true
}

//! `take` rows of stream `i`'s prompt stand after an eval: the counts move, a checkpoint the rows end at is inserted,
//! and a wholly prefilled stream is held or turns to decoding
def private note_prefilled(m : Model; var sch : Scheduler; var events : array<SchedEvent>; i, take : int64) {
    sch.streams[i].n_prefilled += take
    sch.eng.rows[i].n_prefilled += take
    sch.prefill_tokens += take
    if (!empty(sch.eng.rows[i].session.dn_captures)) {
        file_captures(m, sch, i)
    }
    if (at_checkpoint(sch.streams[i])) {
        file_checkpoint(m, sch, i, sch.streams[i].n_prefilled, -1l)
    }
    hold_or_begin_decoding(m, sch, events, i)
}

//! a stream whose prompt is wholly prefilled: held for the tick that starts it under prefill first, else decoding from here
def private hold_or_begin_decoding(m : Model; var sch : Scheduler; var events : array<SchedEvent>; i : int64) {
    return if (sch.streams[i].n_prefilled < long_length(sch.streams[i].prompt))
    if (prefills_first(sch)) {
        sch.streams[i].start_held = true
        return
    }
    begin_decoding(m, sch, events, i)
}

//! stream `i` turns to decoding and samples its first token from its last window's logits
def private begin_decoding(m : Model; var sch : Scheduler; var events : array<SchedEvent>; i : int64) {
    let np = long_length(sch.streams[i].prompt)
    let pf_ms = int64(get_time_usec(sch.streams[i].t_admit)) / 1000l
    let pf_tok = np - sch.streams[i].n_cached
    let pf_rate = pf_ms > 0l ? 1000.0 * float(pf_tok) / float(pf_ms) : 0.0
    to_log(LOG_INFO, "[stream {sch.streams[i].id}] prefill done: {pf_tok} tok in {pf_ms}ms ({pf_rate} tok/s)\n")
    sch.streams[i].state = StreamState.decoding   //! before sampling: sample_advance may finish it
    if (sample_advance(m, sch.streams[i], sch.eng.rows[i], events)) {
        sch.gen_tokens ++
    }
}

//! ONE prefill chunk of stream `i`, a bounded prefill quantum
def private prefill_one_chunk(m : Model; var sch : Scheduler; var events : array<SchedEvent>; i : int64) {
    {
        let np = long_length(sch.streams[i].prompt)
        // a media span takes the whole quantum: its rows eval as ONE body, because the mask (gemma vision's
        // non-causal span) is per-call and a chunk boundary would split it. Text chunks normally up to the next span.
        let si = next_span(sch.streams[i].spans)
        if (si >= 0 && prefill_media_body(m, sch, sch.streams[i], sch.eng.rows[i], si)) {
            pass
        } elif (si >= 0 && sch.streams[i].n_prefilled >= sch.streams[i].spans[si].at) {
            let sn = sch.streams[i].spans[si].n
            if (sch.streams[i].spans[si].grid.x > 0) {   // qwen mrope: grid angles + the session-tracked position delta
                eval_embd_span_mrope(m, sch.eng.rows[i].session, sch.streams[i].spans[si].rows, sn, 0l, sn,
                                     sch.streams[i].spans[si].grid)
            } else {
                eval_embd(m, sch.eng.rows[i].session, sch.streams[i].spans[si].rows, sn, sch.streams[i].spans[si].non_causal)
            }
            sch.streams[i].spans[si].done = true
            sch.streams[i].n_prefilled += sn
            sch.eng.rows[i].n_prefilled += sn
            sch.prefill_tokens += sn
            sch.prefill_evals ++
        } else {
            let head_end = si >= 0 ? sch.streams[i].spans[si].at : np   //! never past the next media span's start: a stop inside or past a span waits for the span's own eval
            var quantum = prefill_chunk(m, sch, head_end)
            var whole = false
            if (sch.eng.device_kv && !m.metal_blob && quantum >= gpu_device_prefill_window()) {   // the armed driver's window chain: a short part that can ride a window's layers goes last, in one call with the window before it: whole windows until then
                let left = head_end - sch.streams[i].n_prefilled
                let odd = left % quantum
                if (left > quantum && odd != 0l && odd <= gpu_device_prefill_ride()) {
                    whole = left > quantum + odd
                    quantum = whole ? quantum : left
                }
            }
            let take = whole ? take_within_rows(sch.streams[i], sch.eng.rows[i], quantum) : chunk_take(sch.streams[i], sch.eng.rows[i], quantum, quantum, head_end)
            window_stops(sch.streams[i], sch.eng.rows[i], take)
            sch.chunk |> resize(take)
            for (k in range64(take)) {
                sch.chunk[k] = sch.streams[i].prompt[sch.streams[i].n_prefilled + k]
            }
            eval(m, sch.eng.rows[i].session, sch.chunk)
            sch.prefill_evals ++
            note_prefilled(m, sch, events, i, take)
            return
        }
        hold_or_begin_decoding(m, sch, events, i)
    }
}

//! One eval for span `si` and the text around it, up to a chunk of text: a prefill call's cost is mostly fixed, so
//! the text either side of a span rides the span's call. False where the body is not one eval - a recurrent
//! checkpoint ends a chunk, the span stands bare.
def private prefill_media_body(m : Model; var sch : Scheduler; var st : Stream; var row : EngineRow; si : int) : bool {
    let lo = st.n_prefilled
    let at = st.spans[si].at
    let sn = st.spans[si].n
    let head = at - lo
    let room = prefill_chunk(m, sch, at)
    return false if (head > room)
    let stop = si + 1 < length(st.spans) ? st.spans[si + 1].at : long_length(st.prompt)
    let hi = min(stop, at + sn + room - head)
    return false if (hi - lo == sn || checkpoint_within(st, lo, hi))
    sch.chunk |> resize(head)
    for (k in range64(head)) {
        sch.chunk[k] = st.prompt[lo + k]
    }
    let ntail = hi - at - sn
    sch.chunk_tail |> resize(ntail)
    for (k in range64(ntail)) {
        sch.chunk_tail[k] = st.prompt[at + sn + k]
    }
    media_body_rows(m, row.session, sch.chunk, st.spans[si].rows, sn, long_length(st.spans[si].rows) / sn, sch.chunk_tail, sch.body)
    let masked = st.spans[si].non_causal || st.spans[si].grid.x > 0
    eval_embd_body(m, row.session, sch.body, hi - lo, masked ? head : 0l, masked ? head + sn : 0l, st.spans[si].grid)
    st.spans[si].done = true
    st.n_prefilled = hi
    row.n_prefilled = hi
    sch.prefill_tokens += hi - lo
    sch.prefill_evals ++
    return true
}

//! the first span whose K/V does not stand yet; -1 when every span's does
def private next_span(spans : array<MediaSpan>) : int {
    for (sp, i in spans, count()) {
        return i if (!sp.done)
    }
    return -1
}

//! whether a prefix hit of `matched` positions ends inside a span
def private cuts_a_span(spans : array<MediaSpan>; matched : int64) : bool {
    for (sp in spans) {
        return true if (matched > sp.at && matched < sp.at + sp.n)
    }
    return false
}

//! The spans a prefix hit of `matched` positions covers stand as attached: their rows are never evaled, and a grid
//! span's rope advance is restored on the session, which ropes the positions after it by that delta.
def private adopt_spans(var st : Stream; var row : EngineRow; matched : int64) {
    for (sp in st.spans) {
        continue if (sp.at + sp.n > matched)
        sp.done = true
        if (sp.grid.x > 0) {
            row.session.rope_pos_delta += int64(max(sp.grid.x, sp.grid.y)) - sp.n
        }
    }
}

//! the stops a region of `rows` checkpoint rows keeps out of a request's markers `marks`, given in the order later requests take
//! them up: each past the `matched` rows and short of the prompt's `n`, `rows` of them at most, ascending, 0 past the last
def checkpoint_stops_plan(marks : int64[4]; matched, n, rows : int64) : int64[4] {
    var stops : array<int64>   // nolint:STYLE027 - the rows left and the stops already taken bound each push
    for (at in marks) {
        if (at > matched && at < n && long_length(stops) < rows && find_index(stops, at) < 0) {
            stops |> push(at)
        }
    }
    sort(stops)
    var fields : int64[4]
    var k = 0
    for (at in stops) {   // in order, each past the one before: a marker at or under the last kept one adds no stop
        if (k == 0 || at > fields[k - 1]) {
            fields[k] = at
            k++
        }
    }
    delete stops
    return fields
}

//! a request's checkpoint markers in the order later requests take them up. Non-private: test_scheduler.das pins it
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#device-home-checkpoints")]
def device_checkpoint_marks(req : PendingReq) : int64[4]
    => fixed_array(req.system_at, req.messages_end_at, req.stable_at, req.system_head_at)

//! a device-home recurrent stream's checkpoint stops: the request's openings, its last message's start and end, each past the
//! adopted rows and short of the prompt's end, in order - its region keeps the state at each for a later request that shares it
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#device-home-checkpoints")]
def private device_checkpoints_plan(var st : Stream; row : EngineRow; req : PendingReq; matched, rows : int64) {
    return if (empty(row.session.dn_state_prefix))
    let fields = checkpoint_stops_plan(device_checkpoint_marks(req), matched, long_length(st.prompt), rows)
    st.ckpt_head_at = fields[0]
    st.ckpt_sys_at = fields[1]
    st.ckpt_at = fields[2]
    st.ckpt_end_at = fields[3]
    st.ckpt_shared_to = max(req.system_head_at, req.system_at)
}

