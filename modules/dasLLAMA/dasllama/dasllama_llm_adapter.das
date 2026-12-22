options gen2
options _dasllama_internal = true

module dasllama_llm_adapter shared public

require dasllama/dasllama_lint public
require dasllama_llm/dasllama_scheduler public
require dasllama/dasllama_llm_engine public
require dasllama/dasllama
require daslib/dynamic_cast_rtti
require math

//! The `Model` engine behind the scheduler's interface, and the scheduler's calls as a caller that holds a `Model` makes them. A
//! call names its model each time, since a `Model` moves with the slot that holds it.

class EngineText : LlmText {
    @do_not_delete model : Model const?   //! borrowed for the length of a call
    def override const piece(tok : int64) : string => dasllama::piece(*model, tok)
}

class EngineModel : LlmModel {
    @do_not_delete model : Model const?   //! borrowed for the length of a call
    eng : LlmEngine <- LlmEngine()
    words : EngineText?
    def override begin(var ask : StreamAsk) : BeginAnswer => row_begin(*model, eng, ask)
    def override prefill(asks : array<PrefillAsk>) : void {
        row_prefill(*model, eng, asks)
    }
    def override decode(asks : array<DecodeAsk>; var out : array<DecodeAnswer>) : void {
        row_decode(*model, eng, asks, out)
    }
    def override end(id : int64; how : StreamEnd) : void {
        row_end(*model, eng, row_of(eng, id), how)
    }
    def override drop_all : void {
        rows_drop(eng)
    }
    def override const info : LlmInfo => engine_info(*model, eng)
    def override const text : LlmText const? => words
    def override const stats : LlmStats => LlmStats(kv_bytes = kv_pool_bytes(eng.pool), cache_pages = prefix_held_groups(eng.prefix),
        on_card = eng.device_kv, kept = eng.device_kv ? "device regions" : eng.paged ? "paged P={eng.pool.page_rows}" : "flat")
    def override const cached_len(prompt : array<int64>) : int64 => eng.paged ? prefix_match_len(eng.prefix, eng.pool, prompt) : 0l
    def override const cache_list : array<CachedPrompt> {
        var inscope chains <- prefix_chain_list(eng.prefix)
        return <- [for (c in chains); CachedPrompt(tokens = c.n_tokens, pages = c.pages_live, hits = c.hits, born_at = c.born_at,
                                                   last_hit_at = c.last_hit_at, preview = c.preview)]
    }
    def override cache_clear : CacheDropped => cache_drop(eng)
    def override context_save(path : string) : ContextFile => <- dasllama_llm_engine::context_save(*model, eng, path)
    def override context_restore(path : string) : ContextFile => <- dasllama_llm_engine::context_restore(*model, eng, path)
    def override leave_card : void {
        for (row in eng.rows) {
            moe_gpu_hydrate_session(*model, row.session)
        }
    }
}

//! a scheduler over a model of its own kind borrows nothing
def private lend(sch : Scheduler; model : Model) {
    var mine = dynamic_type_cast(sch.model, type<EngineModel>)
    return if (mine == null)
    mine.model = unsafe(addr(model))
    mine.words.model = mine.model
}

var private g_no_engine : LlmEngine <- LlmEngine()

//! the engine behind a scheduler; a scheduler over none (an idle slot's), or over another kind of model, reads one that holds nothing
def operator . eng(sch : Scheduler) : LlmEngine& {
    var mine = dynamic_type_cast(sch.model, type<EngineModel>)
    unsafe {
        return g_no_engine if (mine == null)
        return mine.eng
    }
}

let CPU_CHUNK_TOKENS = 64l        //! the CPU's chunk while a stream decodes: a CPU chunk's time is its token count, so the stall follows it down - under 32 tokens a batch leaves the batched kernels
let GPU_IDLE_CHUNK_TOKENS = 2048l   //! the idle chunk's floor on a GPU: the Metal home's is `METAL_IDLE_CHUNK_TOKENS`; on Vulkan the chunk follows the driver's prompt window (`idle_chunk_default`), since a window streams the routed layers' expert stacks through the device once and a chunk under it streams them again per chunk
let GPU_CHUNK_TOKENS = 4096l   //! a discrete GPU's chunk while a stream decodes: the resident driver's wide prompt window - a window that streams the routed layers' expert stacks through the device pays that sweep whole, a chunk under it once a chunk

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
    let at = unsafe(addr(model))
    var served = new EngineModel(eng <- eng, model = at, words = new EngineText(model = at))
    return <- create_scheduler(served, max_queue, chunk_tokens > 0l ? chunk_tokens : dflt.chunk,
                               idle_chunk_tokens >= 0l ? idle_chunk_tokens : dflt.idle, turn_close, mtp_calls_only, prefill_decode_steps)
}

def submit(model : Model; var sch : Scheduler; var req : PendingReq) : bool {
    lend(sch, model)
    return submit(sch, req)
}

def scheduler_step(m : Model; var sch : Scheduler; var events : array<SchedEvent>) : bool {
    lend(sch, m)
    return scheduler_step(sch, events)
}

def context_save(m : Model; var sch : Scheduler; path : string) : ContextFile {
    lend(sch, m)
    return <- context_save(sch, path)
}

def context_restore(m : Model; var sch : Scheduler; path : string) : ContextFile {
    lend(sch, m)
    return <- context_restore(sch, path)
}

def leave_card(m : Model; var sch : Scheduler) {
    lend(sch, m)
    sch.model->leave_card()
}

//! `set_device_kv` of the scheduler's engine
def set_device_kv(var sch : Scheduler; on : bool) : bool => set_device_kv(sch.eng, on)
