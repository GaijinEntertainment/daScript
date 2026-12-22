options gen2
options _dasllama_internal = true

module dasllama_llm_engine shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_llm public   // what a scheduler asks and the engine answers
require dasllama/dasllama
require dasllama/dasllama_env   // g_env_gpu.gpu_prof: the reap's time line
require math

//! A finished device-home stream's K/V rows - and a recurrent model's state at their end - kept on the device for the next request that opens with the same tokens.
struct ParkedKv {
    claim : int64           //! the region claim the rows sit under (`gpu_device_kv_park`)
    tokens : array<int64>   //! the tokens those rows hold, in order
    whole : bool            //! a recurrent model's claim: its state stands after the last of `tokens` alone, so only a prompt opening with all of them adopts it
    tails : array<int64>    //! the positions whose states the region alone holds (the conversation's own stops, the finished turn - all its rows on a dense model): the host pool takes them before the region is lost (`flush_parked`)
}

//! a context a scheduler stated to the GPU driver (`gpu_kv_fixed_room`): its deletion withdraws it, so the rooms the
//! driver holds are the live schedulers'
struct KvFixedRoom {
    sessions : int64
    rows : int64
}

def finalize(var room : KvFixedRoom) {
    if (room.sessions > 0l) {
        gpu_kv_fixed_room(-room.sessions, room.rows)
    }
    room.sessions = 0l
}

let METAL_IDLE_CHUNK_TOKENS = 4096l   //! the Metal home's chunk, a stream decoding or none: one whole window a call - a 512-row window costs half as much again a row, and a wider one no less

//! One stream's half on the engine's side, at the same index as the scheduler's `Stream`
struct EngineRow {
    id : int64
    session : Session
    prompt : array<int64>
    spans : array<MediaSpan>
    params : SamplingParams = SamplingParams()
    stop_ids : array<int64>
    n_prefilled : int64     //! prompt positions whose K/V stands: attached or evaled
    no_cache : bool         //! nothing attached at the start, nothing kept at the end
    pool_stops : array<tuple<at : int64; opening : bool>>   //! a device-home stream's checkpoint stops its region kept, in order, copied into the host pool at the park
}

//! The sessions and everything they leave behind for later prompts: the page pool and its prefix cache, the finished turns
//! parked in device regions. It knows no queue, no sampling and no reply.
struct LlmEngine {
    ws : BatchWorkspace
    rows : array<EngineRow>
    max_streams : int64 = 4l
    mtp : bool                              //! the streams speculate: a host pool behind device regions must carry the head's rows
    paged : bool
    pooled : bool                           //! a Metal-image model's scheduler asked for pages and keeps a host pool (`DASLLAMA_DEVICE_POOL`): `pool` and `prefix` stand behind its device-home streams' regions alone
    pool : KVPool
    prefix : PrefixCache
    @pool spare_buffers : array<SessionBuffers>   //! reaped device-home sessions' buffers, a set a stream at most: the next admission sizes inside one
    kv_dtype : KVDtype = KVDtype.automatic       // KV codec for every stream (pool-wide when paged)
    device_kv : bool                        //! admitted sessions are DEVICE-HOME: their K/V lives only in the GPU driver's regions (`set_device_kv`)
    slice_ckpt_rows : int64                 //! a Metal-image recurrent stream's slice keeps this many checkpoint rows, picked at the fit and handed to each of its sessions (0: the whole-model driver's count)
    kv_room : KvFixedRoom                   //! the context `kv_fixed` stated, withdrawn when the scheduler is deleted
    parked : array<ParkedKv>
    pool_host : Session                     //! device mode's carrier between the regions and the prefix cache: a paged session of `pool` whose pages hold the rows a device-home stream's opening brings down or a pooled opening takes up, released after each move (`pool_carrier`)
    pool_host_made : bool
    donate_toks : array<int64>              // reap-time scratch: tail eval + the insert token list
    // a decode call's scratch: @do_not_delete is load-bearing, since delete of a plain array<T?> frees the pointees - these are borrowed off `rows`
    @do_not_delete batch_rows : array<Session?>
    batch_toks : array<int64>
    joined_max : int64                      //! the most streams one joint verify carried (0 = every round stepped its streams alone)
    batch_idx : array<int64>                // batch row -> the ask it steps
    mtp_acc : array<int64>                  // the joint speculative tick's answer per batch row: the accepted draft, or -1
    // a prefill call's scratch; the sessions are borrowed off `rows`
    @do_not_delete seg_rows : array<Session?>   //!< the tick's prefill segments' sessions, borrowed like batch_rows
    seg_toks : array<array<int64>>              //!< segment i's tokens
    chunk : array<int64>                    // the current prefill chunk
    chunk_tail : array<int64>               // a media body's text past its span
    @exact_size body : array<float>         // a media body's rows
    last_toks : array<int64>                //! the token list the last finished stream's rows hold: the context `context_save` writes
}

def create_llm_engine(model : Model; max_streams, page_rows, prefix_groups : int64; kv_dtype : KVDtype; mtp : bool;
                      prefix_states, prefix_state_bytes : int64; kv_fixed : bool) : LlmEngine {
    let dfit = model.metal_blob ? device_fit_checked(model, kv_dtype, max_streams) : (fit = DeviceFit(), snaps = 0)   //! refused ahead of every room and workspace the engine states
    let fit = dfit.fit
    var eng <- LlmEngine(ws <- create_batch_workspace(model), max_streams = max_streams, mtp = mtp, kv_dtype = kv_dtype)
    if (model.metal_blob && model.config.recr_mask != 0ul) {
        eng.slice_ckpt_rows = int64(dfit.snaps)
    }
    if (kv_fixed || model.metal_blob) {   //! the streams' device K/V stated ahead of them: a Metal-image model's streams hold a region each
        gpu_kv_fixed_room(eng.max_streams, model.config.seq_len)
        eng.kv_room = KvFixedRoom(sessions = eng.max_streams, rows = model.config.seq_len)
    }
    if (page_rows > 0l) {
        eng.paged = !model.metal_blob   //! a Metal-image model's streams take no page: their K/V is a device region each
        eng.pool <- create_kv_pool(model, page_rows, kv_dtype)
        let stream_rows = eng.paged ? eng.max_streams * (model.config.seq_len + page_rows) : model.config.seq_len + page_rows   //! the pooled form holds the carrier's one context beside the cache's pages
        let positions = stream_rows + prefix_groups * page_rows
        eng.pooled = model.metal_blob && device_pool_kept(fit, kv_pool_row_bytes(eng.pool) * uint64(positions))
        if (eng.pooled || eng.paged) {
            kv_pool_reserve(eng.pool, positions)
            eng.prefix <- create_prefix_cache(prefix_groups, prefix_states, prefix_state_bytes)
        }
    }
    if (model.metal_blob) {   //! a Metal-image stream's K/V is its region alone: device mode is what keeps it between turns; the regions are cut for `max_streams` above
        set_device_kv(eng, true)
    }
    return <- eng
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#device-home-checkpoints")]
def device_fit_checked(model : Model; kv_dtype : KVDtype; streams : int64) : tuple<fit : DeviceFit; snaps : int> {
    let kdt = kv_codec_for(model.config, kv_dtype)
    let snaps = device_home_snaps(model, kdt, streams)   //! a recurrent slice's checkpoint rows: the most the device holds, down to one
    let fit = device_home_fit(model, kdt, kdt, streams, 0ul, snaps)
    let why = device_fit_why(fit, streams, model.config.seq_len, kdt)
    if (!empty(why)) {
        panic("dasllama_scheduler: {why}")
    }
    return (fit = fit, snaps = snaps)
}

//! why `streams` streams of `rows` rows of `kdt` K/V pass the working set `fit` reads, the bytes named; "" where they fit or `fit` names none
def device_fit_why(fit : DeviceFit; streams, rows : int64; kdt : KVDtype) : string {
    let arena = fit.regions + fit.states
    if (fit.buffer_max > 0ul && arena > fit.buffer_max) {
        return "{streams} stream(s) of {rows} rows of {kdt} K/V in {fit.slices} region(s) take {int64(arena >> 20ul)} MiB of regions and recurrent state, past the device's largest buffer of {int64(fit.buffer_max >> 20ul)} MiB, which holds them as one arena: serve fewer streams or a shorter context"
    }
    let need = fit_need(fit, 0ul)
    return "" if (fit_holds(fit, need))
    return "{streams} stream(s) of {rows} rows of {kdt} K/V in {fit.slices} region(s) - the other schedulers' streams and the regions asked beside them - take {int64(fit.regions >> 20ul)} MiB of regions and {int64(fit.states >> 20ul)} MiB of recurrent state beside {int64(fit.image >> 20ul)} MiB of weights - {int64(need >> 20ul)} MiB, past the device's working set of {int64(fit.working_set >> 20ul)} MiB: serve fewer streams or a shorter context"
}

//! the device memory `fit`'s weights, regions and states take beside a host pool of `pool_bytes`
def private fit_need(fit : DeviceFit; pool_bytes : uint64) : uint64 => fit.image + fit.regions + fit.states + pool_bytes

//! `need` bytes fit `fit`'s working set: under it, or a device that names none and so bounds nothing
def private fit_holds(fit : DeviceFit; need : uint64) : bool => fit.working_set == 0ul || need <= fit.working_set

//! whether a Metal-image scheduler keeps a host pool of `pool_bytes` under `mode` beside `fit`
[arch(at="../ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-prefix-copy")]
def device_pool_choice(mode : DevicePoolMode; fit : DeviceFit; pool_bytes : uint64) : bool
    => mode == DevicePoolMode.on || (mode == DevicePoolMode.auto_fit && fit_holds(fit, fit_need(fit, pool_bytes)))

//! the host pool's choice for a scheduler under the knob, said with the knob's spelling and, under auto, the bytes it weighed
def device_pool_kept(fit : DeviceFit; pool_bytes : uint64) : bool {
    let mode = device_pool_mode()
    let kept = device_pool_choice(mode, fit, pool_bytes)
    let need = fit_need(fit, pool_bytes)
    let weighed = mode == DevicePoolMode.auto_fit ? ": {int64(need >> 20ul)} MiB with the pool's {int64(pool_bytes >> 20ul)} MiB {kept ? "fits" : "passes"} the device's working set of {int64(fit.working_set >> 20ul)} MiB" : ""
    to_log(LOG_INFO, "dasLLAMA scheduler: {kept ? "a host pool keeps openings behind the streams' regions" : "no host pool: a new stream copies its opening off another stream's region on the device"} (DASLLAMA_DEVICE_POOL={device_pool_spelling()}{weighed}; on, off or auto)\n")
    return kept
}

//! Serve the streams admitted from here on as DEVICE-HOME sessions (`on`) - a Metal-image model's scheduler starts so -, or
//! as HOST-CACHED ones (`!on`). Only an idle
//! scheduler switches - one batched step takes one kind of session - so the answer is what it now does.
def set_device_kv(var eng : LlmEngine; on : bool) : bool {
    if (eng.device_kv != on && empty(eng.rows)) {
        eng.device_kv = on
        to_log(LOG_INFO, "dasLLAMA scheduler: streams admitted from here on are {on ? "device-home (their K/V lives only on the GPU)" : "host-cached"} (set_device_kv)\n")
        if (on && (eng.paged || eng.pooled)) {
            let pool_words = (gpu_device_kv_pool_armed()
                ? "keeps their openings in host RAM too (DASLLAMA_DEVICE_POOL=off turns it off)"
                : "is off (DASLLAMA_DEVICE_POOL=off): the regions' claims alone hold openings")
            to_log(LOG_INFO, "dasLLAMA scheduler: the host pool {pool_words}\n")
            if (eng.mtp && gpu_device_kv_pool_armed()) {
                to_log(LOG_INFO, "dasLLAMA scheduler: a speculating scheduler keeps the host pool only where the driver runs its whole round on the device (gpu_resident_mtp_device_home); elsewhere the regions' claims alone hold openings\n")
            }
        }
        if (!on) {
            forget_parked(eng)
        }
    }
    return eng.device_kv
}

//! the last reaped session's buffers, or an empty set where none waits
def private spare_buffers_take(var eng : LlmEngine) : SessionBuffers {
    return <- SessionBuffers() if (empty(eng.spare_buffers))
    var kept <- eng.spare_buffers[length(eng.spare_buffers) - 1]
    eng.spare_buffers |> pop()
    return <- kept
}

//! a device-home session for the next stream, sized inside the last reaped session's buffers where the scheduler holds a set
def device_session_in_spare(m : Model; var eng : LlmEngine) : Session {
    var kept <- spare_buffers_take(eng)
    let t_make = ref_time_ticks()
    let held = kept.bytes
    var s <- create_device_session(m, m.metal_blob ? eng.kv_dtype : gpu_device_session_dtype(), kept)   //! the Metal home serves the scheduler's codec, the driver its armed one
    s.dn_slice_snaps = int(eng.slice_ckpt_rows)   //! its slice keeps the rows the scheduler's checkpoint stops plan
    if (g_env_gpu.gpu_prof) {
        to_log(LOG_INFO, "device session made in {get_time_usec(t_make) / 1000} ms inside {held >> 20l} MB of a reaped session's buffers\n")
    }
    delete kept
    return <- s
}

//! the engine's window sizes and checkpoint room as the scheduler reads them
def engine_info(m : Model; eng : LlmEngine) : LlmInfo {
    let window = m.metal_blob ? METAL_IDLE_CHUNK_TOKENS : gpu_device_prefill_window()
    let spans = m.metal_blob || !eng.device_kv   //! the whole-model driver's device-home session serves no media span
    return LlmInfo(family = m.arch, ctx = m.config.seq_len, max_streams = eng.max_streams, dim = m.config.dim,
        prefill_rows = eng.device_kv ? window : 0l,
        prefill_cap = eng.device_kv ? prefill_window_cap(m) : 0l,
        prefill_ride = eng.device_kv && !m.metal_blob ? gpu_device_prefill_ride() : 0l,
        prefill_whole = eng.device_kv && !gpu_device_prefill_continues(m),
        prefill_joint = !eng.device_kv || (gpu_device_prefill_segments(m) && gpu_device_prefill_continues(m)),
        keep_gap = eng.device_kv ? 0l : eng.pool.page_rows,
        keep_inside = eng.device_kv && m.metal_blob ? 0l : gpu_device_kv_checkpoint_rows(),
        shares_filed = !eng.device_kv, keeps_unclosed = eng.device_kv, speculates = eng.mtp,
        media_width = spans ? m.config.dim * (1l + m.config.n_deepstack) : 0l, audio_width = spans ? m.config.dim : 0l)
}

//! the row of stream `id`, -1 where none is
def row_of(eng : LlmEngine; id : int64) : int {
    for (row, i in eng.rows, count()) {
        return i if (row.id == id)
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
def private adopt_spans(var row : EngineRow; matched : int64) {
    for (sp in row.spans) {
        continue if (sp.at + sp.n > matched)
        if (sp.grid.x > 0) {
            row.session.rope_pos_delta += int64(max(sp.grid.x, sp.grid.y)) - sp.n
        }
    }
}

//! the row's first span whose K/V does not stand, -1 where every span's does
def private span_ahead(row : EngineRow) : int {
    for (sp, i in row.spans, count()) {
        return i if (sp.at + sp.n > row.n_prefilled)
    }
    return -1
}

//! A session for `ask`'s stream, the last of `rows` where the answer is ok, standing past the longest opening of its prompt the
//! engine holds. A media span is attached whole or evaled whole: a hit that ends inside one is no hit.
def row_begin(m : Model; var eng : LlmEngine; var ask : StreamAsk) : BeginAnswer {
    var row <- EngineRow(id = ask.id, prompt <- ask.prompt, spans <- ask.spans, params = ask.sampler, stop_ids <- ask.stop_ids,
                         no_cache = ask.no_cache)
    var out = BeginAnswer()
    if (eng.device_kv) {
        let t_attach = prof_ticks()
        row.session <- device_session_in_spare(m, eng)
        out.cached = row.no_cache ? device_begin_uncached(m, eng, row) : device_begin(m, eng, row)
        prof_add("sched_device_attach", t_attach)
        out.keeps = row.no_cache || empty(row.session.dn_state_prefix) ? 0l : device_checkpoint_rows(eng)
    } elif (eng.paged) {
        row.session <- create_session(m, eng.pool)
        if (!row.no_cache) {
            out.cached = prefix_attach(eng.prefix, eng.pool, row.session, row.prompt)
            if (cuts_a_span(row.spans, out.cached)) {
                release_kv_pages(row.session)
                delete row.session
                row.session <- create_session(m, eng.pool)
                out.cached = 0l
            }
            out.keeps = eng.prefix.max_states > 0l && !empty(row.session.dn_state_prefix) ? HOST_CHECKPOINTS : 0l
            out.fork = prefix_checkpoint_at(eng.prefix, eng.pool, row.session, row.prompt, out.cached)
        }
        let how = row.no_cache ? "none asked for" : out.cached > 0l ? "HIT" : "MISS"
        to_log(LOG_INFO, "[stream {row.id}] prefix cache {how}: {out.cached}/{length(row.prompt)} tok attached, no prefill for them\n")
    } else {
        row.session <- create_session(m, eng.kv_dtype)
    }
    adopt_spans(row, out.cached)
    row.n_prefilled = out.cached
    if (ask.seed != 0) {
        set_seed(row.session, ask.seed)
    }
    row.session.constrain = ask.constraint   // the sampler's view; a constrained stream never joins a speculative round or asks the device for its pick
    var lost = false
    var non_causal = false
    for (sp in row.spans) {
        if (sp.at + sp.n > row.n_prefilled) {
            lost ||= empty(sp.rows)
            non_causal ||= sp.non_causal
        }
    }
    if (lost) {   // the request counted on the cache for a span the cache no longer holds
        out.state = BeginState.need_media
    } else {
        out.why = eval_unserved_why(m, row.session, long_length(row.prompt) - row.n_prefilled, non_causal)
        out.state = empty(out.why) ? BeginState.ok : BeginState.refused
    }
    eng.rows |> emplace(row)
    if (out.state != BeginState.ok) {   //! an opening the region already holds goes back to the parked ones
        let how = StreamEnd(keep = lost && eng.device_kv && !ask.no_cache)
        row_end(m, eng, length(eng.rows) - 1, how)
    }
    return out
}

let private HOST_CHECKPOINTS = 4l   //! the checkpoints a host-cached prompt leaves: its opening's head, the system opening, its own opening, its end

//! a stream that asks for no cache takes a region a parked claim may hold: that claim's tails go to the pool first
def private device_begin_uncached(m : Model; var eng : LlmEngine; row : EngineRow) : int64 {
    if (device_pool_on(m, eng, row.session)) {
        flush_victims(m, eng)
    }
    to_log(LOG_INFO, "[stream {row.id}] device prefix: none asked for, full {length(row.prompt)}-tok prefill\n")
    return 0l
}

def private device_begin(m : Model; var eng : LlmEngine; var row : EngineRow) : int64 {
    let hit = device_attach(m, eng, row.session, row.prompt)
    let cut = cuts_a_span(row.spans, hit.n)
    if (cut) {   //! the session starts at its region's first row
        row.session.n_past = 0l
    }
    let n = cut ? 0l : hit.n
    to_log(LOG_INFO, "[stream {row.id}] device prefix: {n}/{length(row.prompt)} tok {hit.pooled ? "taken up from the host pool" : hit.copied ? "copied off another stream's region" : "already on the device"}\n")
    return n
}

//! One prefill call: each ask's rows stand after it, its checkpoints left. Several streams share a window of text; a stream
//! with a media span ahead goes alone, and so does every stream where the device takes one a window.
def row_prefill(m : Model; var eng : LlmEngine; asks : array<PrefillAsk>) {
    return if (empty(asks))
    if (length(asks) == 1) {
        let at = row_of(eng, asks[0].id)
        let si = span_ahead(eng.rows[at])
        if (si >= 0 || (eng.device_kv && !gpu_device_prefill_segments(m))) {
            prefill_alone(m, eng, at, si, asks[0])
            return
        }
    }
    eng.seg_rows |> clear()
    eng.seg_rows |> reserve(length(asks))
    eng.seg_toks |> resize(length(asks))
    for (ask, toks in asks, eng.seg_toks) {
        var row & = unsafe(eng.rows[row_of(eng, ask.id)])
        window_stops(row, ask)
        row_tokens(row, row.n_prefilled, ask.rows, toks)
        eng.seg_rows |> push(unsafe(addr(row.session)))
    }
    eval_segments(m, eng.seg_rows, eng.seg_toks)
    eng.seg_rows |> clear()
    for (ask in asks) {
        rows_stand(m, eng, row_of(eng, ask.id), ask)
    }
}

//! `n` tokens of the row's prompt from `lo`, into `out`
def private row_tokens(row : EngineRow; lo, n : int64; var out : array<int64>) {
    out |> resize(n)
    for (k in range64(n)) {
        out[k] = row.prompt[lo + k]
    }
}

//! Stream `at`'s rows in a call of their own: text, a media span bare, or a span with the text around it as one body - the mask
//! of a non-causal span is a call's, so a span is never split
def private prefill_alone(m : Model; var eng : LlmEngine; at, si : int; ask : PrefillAsk) {
    var row & = unsafe(eng.rows[at])
    let lo = row.n_prefilled
    if (si < 0 || lo + ask.rows <= row.spans[si].at) {
        window_stops(row, ask)
        row_tokens(row, lo, ask.rows, eng.chunk)
        eval(m, row.session, eng.chunk)
        rows_stand(m, eng, at, ask)
        return
    }
    let sn = row.spans[si].n
    let head = row.spans[si].at - lo
    if (head == 0l && ask.rows == sn) {
        if (row.spans[si].grid.x > 0) {   // qwen mrope: grid angles + the session-tracked position delta
            eval_embd_span_mrope(m, row.session, row.spans[si].rows, sn, 0l, sn, row.spans[si].grid)
        } else {
            eval_embd(m, row.session, row.spans[si].rows, sn, row.spans[si].non_causal)
        }
    } else {
        row_tokens(row, lo, head, eng.chunk)
        row_tokens(row, lo + head + sn, ask.rows - head - sn, eng.chunk_tail)
        media_body_rows(m, row.session, eng.chunk, row.spans[si].rows, sn, long_length(row.spans[si].rows) / sn, eng.chunk_tail, eng.body)
        let masked = row.spans[si].non_causal || row.spans[si].grid.x > 0
        eval_embd_body(m, row.session, eng.body, ask.rows, masked ? head : 0l, masked ? head + sn : 0l, row.spans[si].grid)
    }
    row.n_prefilled += ask.rows
}

//! the ask's checkpoints strictly inside its rows, for the eval to capture on its way
[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#prefix-recurrent-checkpoints")]
def private window_stops(var row : EngineRow; ask : PrefillAsk) {
    row.session.dn_stops |> clear()
    for (keep in ask.keep_at) {
        if (keep.at > row.n_prefilled && keep.at < row.n_prefilled + ask.rows) {
            row.session.dn_stops |> push(keep.at)
        }
    }
    sort(row.session.dn_stops)
}

//! the ask's rows stand: the checkpoints the eval captured inside them are filed, then the one at their end
[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#prefix-recurrent-checkpoints")]
def private rows_stand(m : Model; var eng : LlmEngine; at : int; ask : PrefillAsk) {
    var row & = unsafe(eng.rows[at])
    row.n_prefilled += ask.rows
    for (k in range64(long_length(row.session.dn_captures))) {
        let pos = row.session.dn_captures[k].pos
        file_checkpoint(m, eng, row, pos, k, kept_opening(ask, pos))
    }
    row.session.dn_captures |> resize(0)
    row.session.dn_stops |> clear()
    for (keep in ask.keep_at) {
        if (keep.at == row.n_prefilled) {
            file_checkpoint(m, eng, row, keep.at, -1l, keep.opening)
        }
    }
}

//! whether the ask's checkpoint at `at` is an opening other requests share
def private kept_opening(ask : PrefillAsk; at : int64) : bool {
    for (keep in ask.keep_at) {
        return keep.opening if (keep.at == at)
    }
    return false
}

//! The row's checkpoint at row `at` is filed: a device-home stream notes a stop its region kept for the park's host
//! pool copy, a host-cached one inserts the state into the prefix pool - capture `cap` of the window's `dn_captures`,
//! or the session's own state at the window's end when `cap` is -1.
[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#prefix-recurrent-checkpoints")]
def private file_checkpoint(m : Model; var eng : LlmEngine; var row : EngineRow; at, cap : int64; opening : bool) {
    let site = cap >= 0l ? "inside the window" : "at the window's end"
    if (eng.device_kv) {
        let kept = cap >= 0l || gpu_device_kv_checkpoint(row.session)
        if (kept && device_pool_on(m, eng, row.session)) {   //! the host pool's copy waits for the park: nothing crosses the bus before the first token
            row.pool_stops |> push((at = at, opening = opening))
        }
        to_log(LOG_INFO, "[stream {row.id}] device checkpoint at {at} tok {site}: {kept ? "the region keeps the recurrent state here" : "not kept"}\n")
        return
    }
    if (cap >= 0l) {
        prefix_insert_snapshot(eng.prefix, eng.pool, row.session, row.prompt, row.session.dn_captures[cap], opening, at)
    } else {
        moe_gpu_hydrate_session(m, row.session)   //! the pages the checkpoint holds come down from a GPU driver's copy first
        prefix_insert(eng.prefix, eng.pool, row.session, row.prompt, "", opening)
    }
    to_log(LOG_INFO, "[stream {row.id}] prefix checkpoint at {at} tok {site}: {opening ? "the next prompt on this opening" : "this conversation's next turn"} attaches here ({length(eng.prefix.states)} checkpoints, {eng.prefix.state_bytes / 1048576l} MB)\n")
}

//! One decode call: each ask's last token is fed and its next ones answered, in the asks' order. The streams that may take several
//! tokens share a speculative round where the home runs one, the rest one batched step.
def row_decode(m : Model; var eng : LlmEngine; asks : array<DecodeAsk>; var out : array<DecodeAnswer>) {
    let ts_gather = prof_ticks()
    delete out
    out |> reserve(length(asks))
    var free = 0l
    var picks = true
    for (ask in asks) {
        var row & = unsafe(eng.rows[row_of(eng, ask.id)])
        var ans = DecodeAnswer(id = ask.id)
        if (ask.feed >= 0l) {
            ans.why = eval_unserved_why(m, row.session)
            if (!empty(ans.why)) {
                row.no_cache = true
            } else {
                row.session.recent |> push(ask.feed)
                if (ask.max_tokens > 1l) {
                    free++
                    picks &&= sampler_is_argmax(row.params)
                }
            }
        }
        out |> emplace(ans)
    }
    let rounds = eng.mtp && free > 0l && mtp_tick_rounds(m, free, picks)
    prof_add("sched_gather", ts_gather)
    for (ask, ans in asks, out) {   // the first token after a prompt: its logits stand
        if (ask.feed < 0l) {
            row_answer(eng.rows[row_of(eng, ask.id)], 0l, ans)
        }
    }
    if (rounds) {
        batch_gather(eng, asks, out, true, true)
        let joined = decode_round(m, eng, out)
        eng.joined_max = max(eng.joined_max, joined)
    }
    batch_gather(eng, asks, out, rounds, false)
    if (!empty(eng.batch_rows)) {
        decode_plain(m, eng, out)
    }
    eng.batch_rows |> clear()
}

//! The rows of a round (`in_round`) or of the plain step beside it into the batch, each with its sampler set for the step: the
//! selection ask, the sampled chain and the round's draft walk read it off the session, and the step clears it
def private batch_gather(var eng : LlmEngine; asks : array<DecodeAsk>; out : array<DecodeAnswer>; rounds, in_round : bool) {
    eng.batch_rows |> clear()
    eng.batch_toks |> clear()
    eng.batch_idx |> clear()
    eng.batch_rows |> reserve(length(asks))
    eng.batch_toks |> reserve(length(asks))
    eng.batch_idx |> reserve(length(asks))
    for (ask, ans, k in asks, out, count()) {
        continue if (ask.feed < 0l || !empty(ans.why) || (rounds && ask.max_tokens > 1l) != in_round)
        var row & = unsafe(eng.rows[row_of(eng, ask.id)])
        row.session.spec_params = unsafe(addr(row.params))
        row.session.pick_asked = sampler_is_argmax(row.params) && row.session.constrain == null
        if (in_round) {
            row.session.spec_stops = unsafe(addr(row.stop_ids))
            row.session.mtp_depth_cap = ask.max_tokens - 1l
        }
        eng.batch_rows |> push(unsafe(addr(row.session)))
        eng.batch_toks |> push(ask.feed)
        eng.batch_idx |> push(int64(k))
    }
}

//! the batch's rows through one speculative round, every stream's drafts verified together; the streams one verify joined
def private decode_round(m : Model; var eng : LlmEngine; var out : array<DecodeAnswer>) : int64 {
    let ts_step = prof_ticks()
    for (k in eng.batch_idx) {
        var row & = unsafe(eng.rows[row_of(eng, out[k].id)])
        out[k].drafted = -row.session.mtp_drafted
        out[k].accepted = -row.session.mtp_accepted
    }
    let joined = mtp_spec_eval_batch(m, eng.batch_rows, eng.batch_toks, eng.mtp_acc)
    note_batch_step(joined == long_length(eng.batch_rows))
    prof_add("sched_eval_batch", ts_step)
    for (k, acc in eng.batch_idx, eng.mtp_acc) {
        var row & = unsafe(eng.rows[row_of(eng, out[k].id)])
        out[k].drafted += row.session.mtp_drafted
        out[k].accepted += row.session.mtp_accepted
        row_answer(row, acc, out[k])
    }
    return joined
}

//! the batch's rows through one step, a token each
def private decode_plain(m : Model; var eng : LlmEngine; var out : array<DecodeAnswer>) {
    let ts_step = prof_ticks()
    eval_batch(m, eng.ws, eng.batch_rows, eng.batch_toks)
    prof_add("sched_eval_batch", ts_step)
    let ts_sample = prof_ticks()
    for (k in eng.batch_idx) {
        row_answer(eng.rows[row_of(eng, out[k].id)], 0l, out[k])
    }
    prof_add("sched_sample", ts_sample)
}

//! The row's tokens of the step: its round's `drafts` accepted ones, evaled already, then the one sampled off the last logits
def private row_answer(var row : EngineRow; drafts : int64; var ans : DecodeAnswer) {
    ans.toks |> reserve(drafts + 1l)
    for (j in range64(1l, drafts + 1l)) {
        ans.toks |> push(row.session.mtp_vbatch[j])
    }
    row.session.recent |> push_from(ans.toks)
    let tok = sample(row.session, row.params)
    if (tok >= 0l) {
        ans.toks |> push(tok)
    }
    row.session.spec_params = null   //! the asks are a step's
    row.session.spec_stops = null
    row.session.pick_asked = false
}

//! Every row released with nothing kept: the model can step no more
def rows_drop(var eng : LlmEngine) {
    if (eng.paged) {
        for (row in eng.rows) {
            release_kv_pages(row.session)
        }
    }
    delete eng.rows
}

//! Row `at` is over: its rows are kept for later prompts or given up, its session is released and the rows after it move down
def row_end(m : Model; var eng : LlmEngine; at : int; how : StreamEnd) {
    let t_reap = ref_time_ticks()
    let id = eng.rows[at].id
    var close_us = 0l
    if (eng.device_kv) {
        let t_park = prof_ticks()
        park_stream(m, eng, eng.rows[at], how)
        prof_add("sched_park", t_park)
    } elif (eng.paged) {
        if (how.keep) {
            donate_stream(m, eng, eng.rows[at], how)
        }
        close_us = int64(get_time_usec(t_reap))
        release_kv_pages(eng.rows[at].session)
    }
    let pages_us = int64(get_time_usec(t_reap))
    if (eng.device_kv && long_length(eng.spare_buffers) < eng.max_streams) {
        var kept <- session_strip_buffers(eng.rows[at].session)
        eng.spare_buffers |> emplace(kept)
    }
    row_drop(eng, at)
    reap_said(id, close_us, pages_us - close_us, int64(get_time_usec(t_reap)) - pages_us)
}

//! Row `at` released with nothing kept: `erase` is a raw memmove, so the session goes first
def row_drop(var eng : LlmEngine; at : int) {
    delete eng.rows[at]
    eng.rows |> erase(at)
}

//! a finished stream's reap of a millisecond or more on one INFO line: its close, its pages' release, its session's delete
[cold_path]
def private reap_said(id, close_us, pages_us, delete_us : int64) {
    if (g_env_gpu.gpu_prof && close_us + pages_us + delete_us >= 1000l) {
        to_log(LOG_INFO, "[stream {id}] reaped in {(close_us + pages_us + delete_us) / 1000l} ms: the close {close_us / 1000l}, the pages' release {pages_us / 1000l}, the session's delete {delete_us / 1000l}\n")
    }
}

//! Eval `how.feed` where it fits and leave in `donate_toks` the token list the session's rows hold, trimmed by the caller to them
def private close_turn(m : Model; var eng : LlmEngine; var st : EngineRow; how : StreamEnd) {
    if (!empty(how.feed)
            && st.session.n_past + long_length(how.feed) <= m.config.seq_len
            && empty(eval_unserved_why(m, st.session, long_length(how.feed)))) {
        eval(m, st.session, how.feed)
    }
    eng.donate_toks |> clear()
    eng.donate_toks |> reserve(st.n_prefilled + long_length(st.session.recent) + long_length(how.feed))
    for (k in range64(st.n_prefilled)) {
        eng.donate_toks |> push(st.prompt[k])
    }
    eng.donate_toks |> push_from(st.session.recent, how.feed)
}

// Donate a finished stream's KV pages, first evaling what the cache still lacks (`StreamEnd.feed`), so the NEXT turn of this
// conversation (prompt + reply + close + new user turn) extends the cached prefix. The tail is skipped when it cannot fit.
// prefix_insert trims to n_past.
def private donate_stream(m : Model; var eng : LlmEngine; var st : EngineRow; how : StreamEnd) {
    let t_close = ref_time_ticks()
    close_turn(m, eng, st, how)
    let window_us = int64(get_time_usec(t_close))
    moe_gpu_hydrate_session(m, st.session)   //! rows a GPU driver stepped live on its copy alone until they come down into the pages
    let why = prefix_insert(eng.prefix, eng.pool, st.session, eng.donate_toks, how.head)
    let close_us = int64(get_time_usec(t_close))
    eng.last_toks := eng.donate_toks
    eng.last_toks |> resize(min(long_length(eng.last_toks), st.session.n_past))
    if (!empty(st.session.dn_state_prefix)) {
        let kept = empty(why) ? "this conversation's next turn attaches here" : "not kept - " + why
        to_log(LOG_INFO, "[stream {st.id}] finished turn checkpoint at {st.session.n_past} tok: {kept} ({length(eng.prefix.states)} checkpoints, {eng.prefix.state_bytes / 1048576l} MB); the close took {close_us / 1000l} ms, {window_us / 1000l} of them its closing tokens' eval\n")
    }
}

[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#scheduler-step")]
def private park_stream(m : Model; var eng : LlmEngine; var st : EngineRow; how : StreamEnd) {
    if (!gpu_device_prefill_continues(m) || !how.keep) {   // the region is given up with no claim kept: nothing adopts its rows
        gpu_device_kv_release(gpu_device_kv_park(st.session))
        return
    }
    close_turn(m, eng, st, how)
    eng.donate_toks |> resize(min(long_length(eng.donate_toks), st.session.n_past))
    eng.last_toks := eng.donate_toks
    let pooled = device_pool_on(m, eng, st.session)
    var tails : array<int64>
    if (pooled) {   //! the shared openings go to the pool now; the conversation's own tails stay the region's until it is lost (`flush_parked`)
        for (stop in st.pool_stops) {
            if (stop.opening) {
                pool_export_live(m, eng, st.session, st.prompt, stop.at, true)
            } else {
                tails |> push(stop.at)
            }
        }
        tails |> push(long_length(eng.donate_toks))
    }
    let claim = gpu_device_kv_park(st.session)
    if (claim == 0l) {
        delete tails
        return
    }
    while (long_length(eng.parked) >= eng.max_streams) {
        let at = parked_drop_at(m, eng)
        flush_parked(m, eng, at, 0l)
        drop_parked(eng, at)
    }
    eng.parked |> emplace(ParkedKv(claim = claim, tokens := eng.donate_toks, whole = !empty(st.session.dn_state_prefix), tails <- tails))
}

//! The longest opening a fresh device-home `session` can start `prompt` from, attached: the parked rows sharing it on the device,
//! a live stream's copied off its region, or the host pool's where that is longer (taken up into a region). `pooled` and
//! `copied` say which served it.
[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#device-home-pool")]
def device_attach(m : Model; var eng : LlmEngine; var session : Session; prompt : array<int64>) : tuple<n : int64; pooled : bool; copied : bool> {
    var held_elsewhere <- mark_held_elsewhere(m, eng)
    let dev = parked_best(eng, prompt, held_elsewhere)
    delete held_elsewhere
    let live = live_best(eng, prompt)
    log_parked(eng, prompt)
    let device_n = max(live.n, dev.n)
    if (device_pool_on(m, eng, session)) {
        let recurrent = !empty(session.dn_state_prefix)
        let pool_n = recurrent ? prefix_state_match_len(eng.prefix, prompt) : prefix_match_len(eng.prefix, eng.pool, prompt)
        if (pool_n > device_n || dev.at < 0 || live.n > dev.n) {   // a region another claim holds is about to be taken: its tails go to the pool first
            flush_victims(m, eng)
        }
        if (pool_n > device_n) {
            let n = pool_import(m, eng, session, prompt)
            return (n = n, pooled = true, copied = false) if (n > 0l)
        }
        if (dev.at >= 0 && !empty(eng.parked[dev.at].tails) && dev.n < eng.parked[dev.at].tails[0]) {
            flush_parked(m, eng, dev.at, dev.n)   //! another conversation on the claim's opening rewrites the rows past it; the claim's own next turn, past its first tail, supersedes them
        }
    }
    let src = live.n > dev.n ? live.claim : parked_copy_claim(eng, dev.at, dev.n)
    if (src != 0l && gpu_device_kv_copy(m, session, src, device_n)) {
        if (!empty(session.ple_prev)) {
            ple_window_seed(session.ple_prev, prompt, device_n)
        }
        return (n = device_n, pooled = false, copied = true)
    }
    return (n = parked_adopt(eng, session, dev.at, dev.n), pooled = false, copied = false)
}

[arch(at="../ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-prefix-copy")]
def private parked_copy_claim(eng : LlmEngine; at : int; n : int64) : int64 {
    return 0l if (at < 0 || n <= 0l || n >= long_length(eng.parked[at].tokens) || gpu_device_kv_unheld() <= 0l)
    return eng.parked[at].claim
}

//! the parked claim a full list gives up: the first whose rows another region holds whole, else the oldest
[arch(at="../ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-prefix-copy")]
def private parked_drop_at(m : Model; eng : LlmEngine) : int {
    var held_elsewhere <- mark_held_elsewhere(m, eng)
    var at = 0
    for (h, i in held_elsewhere, count()) {
        if (h) {
            at = i
            break
        }
    }
    delete held_elsewhere
    return at
}

[arch(at="../ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-prefix-copy")]
def private mark_held_elsewhere(m : Model; eng : LlmEngine) : array<bool> {
    var out : array<bool>
    out |> resize(length(eng.parked))
    return <- out if (!m.metal_blob)   // a discrete home's regions sit in its driver's mirror: no claim is marked
    for (p, pi in eng.parked, count()) {
        continue if (p.whole)
        let n = long_length(p.tokens)
        var elsewhere = false
        for (q, qi in eng.parked, count()) {
            elsewhere ||= (qi != pi && (long_length(q.tokens) > n || (long_length(q.tokens) == n && qi > pi)) && common_prefix_len(q.tokens, p.tokens) == n
                && gpu_device_kv_floor(q.claim) <= n)
        }
        for (st in eng.rows) {
            elsewhere ||= (st.session.kv_pinned && !st.no_cache && min(st.n_prefilled, st.session.n_past) >= n && common_prefix_len(st.prompt, p.tokens) == n
                && gpu_device_kv_floor(gpu_device_kv_claim(st.session)) <= n)
        }
        gpu_device_kv_evict_first(p.claim, elsewhere)
        out[pi] = elsewhere
    }
    return <- out
}

//! the claim of the live stream whose laid-down prompt rows share the longest opening with `prompt`, short of its last token, and that length; 0 and 0 for none
[arch(at="../ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-prefix-copy")]
def private live_best(eng : LlmEngine; prompt : array<int64>) : tuple<claim : int64; n : int64> {
    var best = (claim = 0l, n = 0l)
    for (st in eng.rows) {
        continue if (!st.session.kv_pinned || st.no_cache)
        let claim = gpu_device_kv_claim(st.session)
        continue if (claim == 0l)
        var n = min(common_prefix_len(st.prompt, prompt), min(min(st.n_prefilled, st.session.n_past), long_length(prompt) - 1l))
        if (!empty(st.session.dn_state_prefix)) {
            n = claim_state_at(claim, n, st.session.n_past)
        }
        continue if (n < gpu_device_kv_floor(claim))   // the ring layers past the opening: nothing to copy
        if (n > best.n) {
            best = (claim = claim, n = n)
        }
    }
    return best
}

//! what the device holds for `prompt`, a parked claim a line: its rows, the opening it shares with the prompt, the positions its
//! state stands at - the record a prefix miss is read from
def private log_parked(eng : LlmEngine; prompt : array<int64>) {
    for (p in eng.parked) {
        var ckpts <- gpu_device_kv_checkpoints(p.claim)
        to_log(LOG_INFO, "  parked claim {p.claim}: {length(p.tokens)} rows, {common_prefix_len(p.tokens, prompt)} shared, state at {p.whole ? gpu_device_kv_parked_pos(p.claim) : 0l} and {ckpts}\n")
        delete ckpts
    }
}

//! The parked claim sharing the longest opening with `prompt` (always short of its last token, whose logits the prefill must
//! produce), a recurrent claim only at a position its state stands at: its index and that opening's length, -1 and 0 for none
[arch(at="../ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-prefix-copy")]
def private parked_best(eng : LlmEngine; prompt : array<int64>; held_elsewhere : array<bool>) : tuple<at : int; n : int64> {
    var best = -1
    var best_len = 0l
    for (p, pi in eng.parked, count()) {
        var n = 0l
        let cap = min(long_length(p.tokens), long_length(prompt) - 1l)
        while (n < cap && p.tokens[n] == prompt[n]) {
            n ++
        }
        if (p.whole) {
            n = parked_state_at(p, n)
        }
        continue if (n < gpu_device_kv_floor(p.claim))   // the ring layers past the opening: nothing to adopt
        if (n > best_len || (n > 0l && n == best_len && held_elsewhere[pi] && !held_elsewhere[best])) {
            best = pi
            best_len = n
        }
    }
    return (at = best, n = best_len)
}

//! Adopt `n` rows of parked claim `at`; 0 when none stands. A claim another session took since is dropped where it is found.
def private parked_adopt(var eng : LlmEngine; var session : Session; at : int; n : int64) : int64 {
    return 0l if (at < 0)
    let adopted = gpu_device_kv_adopt(session, eng.parked[at].claim, n)
    if (adopted && !empty(session.ple_prev)) {
        ple_window_seed(session.ple_prev, eng.parked[at].tokens, n)
    }
    drop_parked(eng, at)
    return adopted ? n : 0l
}

//! The host pool serves device mode: a paged scheduler, the pool's pages in the device's codec, a draft head only where the
//! driver runs its whole round on the device (its rows ride the moves beside the trunk's), and a model whose device prefill
//! continues past zero (a hyper-connection model's n-gram ring rides its checkpoints and snapshots)
def device_pool_on(m : Model; eng : LlmEngine; session : Session) : bool {
    let states = empty(session.dn_state_prefix) || eng.prefix.max_states > 0l
    if (m.metal_blob) {   //! the Metal home's pool: the scheduler's codec, a draft head's rows a layer among the rest
        return gpu_device_kv_pool_armed() && eng.pooled && states
    }
    return (gpu_device_kv_pool_armed() && eng.paged && (!eng.mtp || gpu_resident_mtp_device_home(m)) && eng.pool.kdt == gpu_device_session_dtype()
        && gpu_device_prefill_continues(m) && states)
}

//! the scheduler's carrier session, made at its first move and pointed at the pool where the scheduler stands now (a moved
//! scheduler moves its pool), holding no pages
def private pool_carrier(m : Model; var eng : LlmEngine) {
    if (!eng.pool_host_made) {
        eng.pool_host <- create_pool_carrier(m, eng.pool)
        eng.pool_host_made = true
    }
    eng.pool_host.kv_pool = unsafe(addr(eng.pool))
}

//! the carrier's pages back to the pool: it holds nothing between moves
def private pool_carrier_done(var eng : LlmEngine) {
    release_kv_pages(eng.pool_host)
    eng.pool_host.n_past = 0l
}

[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#device-home-pool")]
def private pool_export_live(m : Model; var eng : LlmEngine; var session : Session; tokens : array<int64>; n : int64; opening : bool) {
    return if (n <= 0l || prefix_state_touch(eng.prefix, tokens, n, opening))
    var spare <- prefix_take_spare(eng.prefix)
    var snap <- gpu_device_kv_snapshot(session, n, spare)
    pool_keep(m, eng, gpu_device_kv_claim(session), tokens, n, opening, true, snap)
}

[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#device-home-pool")]
def private pool_export_parked(m : Model; var eng : LlmEngine; p : ParkedKv; n : int64) {
    return if (n <= 0l || (p.whole && prefix_state_touch(eng.prefix, p.tokens, n, false)))
    pool_carrier(m, eng)
    var spare <- prefix_take_spare(eng.prefix)
    var snap <- p.whole ? gpu_device_kv_parked_snapshot(p.claim, n, eng.pool_host, spare) : DnSnapshot()
    delete spare
    pool_keep(m, eng, p.claim, p.tokens, n, false, p.whole, snap)
}

//! The first `n` of `tokens` the region of `claim` holds copied into the prefix cache - a recurrent model's checkpoint with the state
//! `snap` (moved in; one standing elsewhere than `n` keeps nothing), a dense model's pages - reading down only the rows past the
//! pages the cache already holds
def private pool_keep(m : Model; var eng : LlmEngine; claim : int64; tokens : array<int64>; n : int64; opening, recurrent : bool; var snap : DnSnapshot) {
    if (recurrent && snap.pos != n) {
        delete snap
        return
    }
    pool_carrier(m, eng)   //! made before the seed reads its id window: the first opening a fresh scheduler pools has no carrier yet
    if (recurrent && !empty(eng.pool_host.ple_prev)) {
        snap.ple_prev |> reserve(long_length(eng.pool_host.ple_prev))
        snap.ple_prev |> resize(long_length(eng.pool_host.ple_prev))
        ple_window_seed(snap.ple_prev, tokens, n)
    }
    let t0 = prof_ticks()
    let held = prefix_share_pages(eng.prefix, eng.pool, eng.pool_host, tokens, n)
    let moved = gpu_device_kv_export(m, claim, eng.pool_host, held, n)
    if (moved && recurrent) {
        prefix_insert_snapshot(eng.prefix, eng.pool, eng.pool_host, tokens, snap, opening)
    } elif (moved) {
        prefix_insert(eng.prefix, eng.pool, eng.pool_host, tokens)
    }
    delete snap
    pool_carrier_done(eng)
    prof_add("sched_pool_down", t0)
    let kind = opening ? "opening" : "tail"
    to_log(LOG_INFO, moved ? "  host pool: {n} tok {kind} down, {n - held} rows read\n" : "  host pool: {n} tok {kind} declined - the region no longer holds it, or not every row the {kind} needs\n")
}

//! the tails a parked claim's region alone holds past `above` copied into the pool before the region is lost; the claim keeps none
def private flush_parked(m : Model; var eng : LlmEngine; at : int; above : int64) {
    return if (at < 0 || empty(eng.parked[at].tails) || !device_pool_on(m, eng, eng.pool_host))
    for (n in eng.parked[at].tails) {
        if (n > above) {
            pool_export_parked(m, eng, eng.parked[at], n)
        }
    }
    eng.parked[at].tails |> clear()
}

//! the parked claims whose regions the fresh device-home sessions admitted this tick take - one for each not yet in a region, and
//! one for the session about to be admitted - flushed into the pool first
def flush_victims(m : Model; var eng : LlmEngine) {
    var fresh = 1
    for (st in eng.rows) {
        if ((st.session.device_kv || st.session.kv_pinned) && gpu_device_kv_claim(st.session) == 0l) {
            fresh ++
        }
    }
    var victims <- gpu_device_kv_victim_claims(m, fresh)
    for (claim in victims) {
        for (p, pi in eng.parked, count()) {
            if (p.claim == claim) {
                flush_parked(m, eng, pi, 0l)
            }
        }
    }
    delete victims
}

//! The prefix cache's longest opening of `prompt` taken up into a region for the fresh device-home `session`: a recurrent model's
//! checkpoint (its state into the session, which its next prefill hands to the region), a dense model's pages; 0 where none opens
//! it or no region is free
[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#device-home-pool")]
def private pool_import(m : Model; var eng : LlmEngine; var session : Session; prompt : array<int64>) : int64 {
    let t0 = prof_ticks()
    pool_carrier(m, eng)
    var n = 0l
    if (empty(session.dn_state_prefix)) {
        n = prefix_attach(eng.prefix, eng.pool, eng.pool_host, prompt)
        if (n > 0l && !gpu_device_kv_import(m, session, eng.pool_host, n)) {
            n = 0l
        }
    } else {
        n = prefix_attach_state_split(eng.prefix, eng.pool, eng.pool_host, prompt) $(var snap : DnSnapshot; at : int64) : bool {
            return gpu_device_kv_import(m, session, eng.pool_host, at, snap)
        }
    }
    pool_carrier_done(eng)
    prof_add("sched_pool_up", t0)
    to_log(LOG_INFO, "  host pool: {n} tok up\n")
    return n
}

//! the longest opening of a recurrent claim `p` within `n` shared tokens at which a state stands: all of its tokens, else its
//! longest checkpoint under `n`; 0 where none does
def private parked_state_at(p : ParkedKv; n : int64) : int64 => claim_state_at(p.claim, n, long_length(p.tokens))

//! the deepest position at or under `n` a live or parked `claim`'s recurrent state stands at: `state_pos`, where it stands now, or
//! a checkpoint row's
def private claim_state_at(claim, n, state_pos : int64) : int64 {
    return n if (n == state_pos)
    var best = 0l
    var ckpts <- gpu_device_kv_checkpoints(claim)
    for (c in ckpts) {
        if (c <= n && c > best) {
            best = c
        }
    }
    delete ckpts
    return best
}

//! the checkpoint rows a device-home recurrent stream's region keeps: its slice's on Metal, the whole-model driver's elsewhere
def device_checkpoint_rows(eng : LlmEngine) : int64 => eng.slice_ckpt_rows > 0l ? eng.slice_ckpt_rows : gpu_device_kv_checkpoint_rows()

//! every parked claim given up, its region free
def forget_parked(var eng : LlmEngine) {
    while (!empty(eng.parked)) {
        drop_parked(eng, length(eng.parked) - 1)
    }
}

//! Forget a parked claim: its region is freed, or stands under the session that took it. `erase` moves the entries after it
//! down and finalizes nothing, so the entry's lists go first
def private drop_parked(var eng : LlmEngine; at : int) {
    gpu_device_kv_release(eng.parked[at].claim)
    delete eng.parked[at]
    eng.parked |> erase(at)
}

//! why the scheduler cannot save or restore a context now; "" where it can
def private context_file_why(m : Model; eng : LlmEngine; busy : string) : string {
    if (!eng.paged && !eng.pooled) {
        return (eng.pool.page_rows > 0l ? "the streams' regions keep no host pool (DASLLAMA_DEVICE_POOL={device_pool_spelling()}): their rows live on the GPU alone"
            : "the scheduler keeps no prefix cache: paged serving is off")
    }
    return "the scheduler's streams keep their rows in their own device regions and it is not in device mode: no prefix cache holds a row" if (eng.pooled && !eng.device_kv)
    return busy if (!empty(busy))
    if (eng.device_kv && !device_pool_on(m, eng, eng.pool_host)) {
        return "the streams are device-home and keep no host pool (DASLLAMA_DEVICE_POOL=off, or a scheduler whose streams cannot use one): their rows live on the GPU alone"
    }
    return ""
}

[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#context-file")]
def context_save(m : Model; var eng : LlmEngine; path, busy : string) : ContextFile {
    var why = context_file_why(m, eng, busy)
    if (empty(why) && empty(eng.last_toks)) {
        why = "no request has finished here: there is no context to save"
    }
    if (!empty(why)) {
        return <- ContextFile(why = why)
    }
    for (i in range(length(eng.parked))) {
        flush_parked(m, eng, i, 0l)
    }
    return <- prefix_file_save(m, eng.prefix, eng.pool, eng.last_toks, path)
}

[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#context-file")]
def context_restore(m : Model; var eng : LlmEngine; path, busy : string) : ContextFile {
    let why = context_file_why(m, eng, busy)
    if (!empty(why)) {
        return <- ContextFile(why = why)
    }
    var out <- prefix_file_restore(m, eng.prefix, eng.pool, path)
    if (empty(out.why)) {
        eng.last_toks := out.ids
    }
    return <- out
}

//! What `cache_drop` let go of
struct CacheDropped {
    pages : int64        //! host pages the prefix cache held
    checkpoints : int64  //! a recurrent model's host checkpoints
    parked : int64       //! finished turns whose rows waited in a device region
    context : int64      //! tokens of the last finished context, which `context_save` can write no more
}

def cache_drop(var eng : LlmEngine) : CacheDropped {
    //! Forget every cached prompt - the host pages and checkpoints, and the finished turns parked in device regions - so the
    //! next request prefills whole. A live stream keeps its own rows.
    let out = CacheDropped(pages = prefix_held_groups(eng.prefix), checkpoints = long_length(eng.prefix.states),
                           parked = long_length(eng.parked), context = long_length(eng.last_toks))
    prefix_release(eng.prefix, eng.pool)
    forget_parked(eng)
    eng.last_toks |> clear()
    return out
}
