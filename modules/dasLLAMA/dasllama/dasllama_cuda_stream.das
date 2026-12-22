options gen2
options indenting = 4
options _dasllama_internal = true

module dasllama_cuda_stream shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_cuda_common public
require dasllama/dasllama_cuda_classes
require dasllama/dasllama_gpu_tier
require dasllama/dasllama_gpu_stream_cache
require dasllama/dasllama_env
require dasllama/dasllama_kqformat
require dasllama/dasllama_gemm_schema
require dasllama/dasllama_gpu_math
require dasllama/dasllama_gpu_kernels_common
require dasllama/dasllama_gpu_kernels_discrete
require dasllama/dasllama_math   // grow_resize
require dasllama/dasllama_boot_restore
require math
require strings

// The CUDA home's streamed prompt: the Vulkan tier's form (`ARCHITECTURE_GPU_VULKAN_STREAM.md`) over the home's streams and
// events - a stream slot on the device (a whole layer's planes, or the per-expert chain's ring of experts), a copy stream
// the pinned stacks DMA on, the chain's bundles on the device stream each waiting its own copy's event, the hot pool's DMA
// fill off the same stacks, and the expert cache the two homes share (`dasllama_gpu_stream_cache`).

let private CXF_Y_BYTES = 4l * BATCH_Y_BYTES   //! a window's rows and accumulator at most: this home sizes both planes to the window (`cxf_planes`), where the batch tier's are fixed
let private CXF_WS_FLOOR = 64l             //! a scale plane's least bytes: a format with no scales still binds one

//! one stream slot: three plane pairs (gate, up, down) on the device, the group resident in it whole (-1 none, or a ring),
//! the event its last whole-layer copy recorded, and the last whole-layer chain's that read it (`read`: one has) - the next
//! copy into the slot waits that reader alone, so it starts while the layer on the other slot still computes
struct private CxfSlot {
    wq : uint64[3]
    ws : uint64[3]
    qcap : int64[3]
    scap : int64[3]
    group : int = -1
    ev : void?
    rd : void?
    read : bool
}

//! a ring entry of the per-expert chain: its copy's and its chain's events, the push it carries, its three schedule planes
//! (records then the map) with their pinned staging, and its chunk rows' grid entries
struct private CxfEntry {
    ev_c : void?
    ev_x : void?
    ev_s : void?                //! the whole-layer chunk's staged copies landed: its pinned schedules and expert map may be rewritten
    pushed : int64 = -1l
    sched : uint64[3]
    sched_host : array<void?>   //! three pinned staging planes, the schedules' host side
    sched_words : int64
    bkt_dev : uint64
    bkt_host : void?
    rex_dev : uint64            //! the chunk rows' experts: the biased act's row map
    rex_host : void?
}

//! a layer's hot pool as the chain and the DMA fill read it: the three plane pairs (gate, up, down), an expert's blocks a plane
struct CxfPool {
    on : bool
    wq : uint64[3]
    ws : uint64[3]
    blk : int64[3]
    slots : int64
}

typedef CxfPoolPlanesFn = function<(l : int64) : CxfPool>

[unused_argument(l)]
def private cxf_no_pool(l : int64) : CxfPool => CxfPool()

var private g_cxf_pool_planes = @@cxf_no_pool

//! the resident driver's seat: layer `l`'s pool planes, for the pool window's copies and the DMA fill
def set_cxf_pool_planes_fn(f : CxfPoolPlanesFn) {
    g_cxf_pool_planes = f
}

typedef CxfBiasPlanesFn = function<() : tuple<gb : uint64; ub : uint64>>

def private cxf_no_bias_planes : tuple<gb : uint64; ub : uint64> => (gb = 0ul, ub = 0ul)

var private g_cxf_bias_planes = @@cxf_no_bias_planes

//! the resident driver's seat: the routed experts' gate and up bias planes (every routed layer's rows), 0 on a model with none
def set_cxf_bias_planes_fn(f : CxfBiasPlanesFn) {
    g_cxf_bias_planes = f
}

[init, boot_restore]
def private restore_cuda_stream_fn_defaults {}

//! an opened window of the per-expert chain (`XfMeetHost`) and its three planes' formats
struct private CxfMeet : XfMeetHost {
    f1 : int
    f3 : int
    f2 : int
}

struct private CudXf {
    ready : bool
    slots : array<CxfSlot>
    entries : array<CxfEntry>
    land_entry : array<int>     //! a ring position -> the entry of the last chain that read it (-1 none)
    land_push : array<int64>    //! ... and the push that entry carried then: a later push on the entry means that chain retired
    land_at : int64
    n : int64                   //! the chain planes' geometry
    nfe : int64
    cap : int64
    xf_dev, xg, hf, y1, y2, ydn, acc, w_dev, inv_dev : uint64
    xq, xs : uint64             //! the window's rows as Q8_0 blocks and their scales, once a layer: the MMQ gate and up leaves' feed
    hq, hs : uint64             //! a chunk's hidden rows the same way: the MMQ down leaf's feed
    x_bytes : int64             //! the x rows' and the accumulator's bytes
    wi_bytes : int64            //! the weight and map planes' bytes
    x_stage, w_stage, inv_stage, out_stage : void?
    ev_last : void?             //! the close's copy-out, the join's wait
    pending : bool
    per_expert : bool
    empty : bool
    pend_bytes : int64
    m : CxfMeet
    pool_copies : int const?
    pool_n : int64
    pool_g : int = -1
    pool_l : int64
    said_split : bool
    dma_evs : array<void?>      //! the DMA fill's flush events, a ring
    dma_at : int
    dma_open : bool
    dma_fills : int64
    ring_pool_layers : int64    //! the routed layers whose decode experts live in the cache ring (0 = a pool with planes of its own)
    ring_pool_bytes : int64     //! ... and the bytes the pool would have taken, which join the ring
    ring_window_bytes : int64   //! the bytes of the ring a prompt's window planes take while a prompt runs (`cud_ring_window_want`)
    windows : int64
    bundles : int64
    experts : int64
    biased : int64              //! the chain's acts that took the routed form's bias rows
    dev_x : uint64              //! the window's rows where they stand on the device (0 = staged off the host): nothing of the window crosses but its weights and maps
    claim_host : uint?          //! the skip chain's mapped block: a word pair a bundle - the host's ask, the device's answer
    claim_dev : uint64
    claim_serial : int64        //! the bundles that took a pair since the load: a bundle's pair is its serial inside the block
    b_lo : array<int64>         //! the opened window's bundles in push order: their regions, their pair
    b_hi : array<int64>
    b_at : array<int64>
    stolen : int64              //! the window's bundles the host asked for, counted from the last pushed
    push_us : float[4]          //! the opened window's push time by part: the entry's wait, the landings, the lists, the chain's record
    rec_us : float[5]           //! ... and the record's own parts: the row map and the gather, the three schedules, the claim, the tiles and the act, the combine
    b_lands : array<bool>       //! the opened window's bundles in push order: whether one landed an expert
    land_pushed : int64         //! ... the ones that did, and those of them whose chains retired
    land_done : int64
    free_pushed : int64         //! the window's bundles queued past the depth: every expert already in the ring
    out_queued : bool           //! the opened window's read of its sums is queued already (DASLLAMA_GPU_PF_OUT_EARLY): no bundle follows
    host_pushed : int64         //! the `free_pushed` bundles whose kernels read the host's pinned cache in place
}

let private CXF_DMA_RING = 4   //! DMA fill batches in flight: a layer's a batch

var private g_cxf = CudXf()
var private g_cxf_said : table<string>

//! The driver's window keeps its rows on the device at `x` ([npos x n] f32) for the chains opened until it is cleared with 0: the
//! gather reads them there, the accumulator is not copied out, and the join neither waits nor hands rows out - the driver
//! reads the sums off `cud_xf_acc` behind the chain on the device stream
def cud_xf_device_rows(x : uint64) {
    g_cxf.dev_x = x
}

//! the chain's accumulator, [npos x n] f32: a window kept on the device leaves its routed sums here
def cud_xf_acc : uint64 => g_cxf.acc

def private cxf_window_rows : uint64 => g_cxf.dev_x != 0ul ? g_cxf.dev_x : g_cxf.xf_dev

//! StreamPinnedAllocFn: page-locked host memory the copy stream DMAs from; `soft` turns a refusal into a null record
def cud_pinned_alloc(bytes : int64; soft : bool) : PinnedBuf {
    cud_bind()
    let m = cuda_mem_alloc_host_mapped(uint64(bytes))
    if (m.host == null && !soft) {
        panic("dasLLAMA cuda stream: {bytes} bytes of pinned memory refused: {cuda_last_error()}")
    }
    return PinnedBuf(handle = 0ul, aux = m.dev, mapped = m.host, bytes = bytes)
}

//! StreamPinnedFreeFn
def cud_pinned_free(b : PinnedBuf) {
    cud_bind()
    cuda_mem_free_host(b.mapped)
}

//! the chain's streams, events and seats, once a device
def private cxf_init : bool {
    return true if (g_cxf.ready)
    return false if (!cud_init())
    set_stream_pinned_fns(STREAM_HOME_CUDA, @@cud_pinned_alloc, @@cud_pinned_free)
    g_cxf.ev_last = cuda_event_create_untimed()
    if (g_cud.copy.stream == null || g_cxf.ev_last == null) {
        panic("dasLLAMA cuda stream: the copy stream is not open ({cuda_last_error()})")
    }
    cud_on_shutdown(@@cud_stream_shutdown)
    g_cxf.ready = true
    return true
}

//! the device-layout bytes of a [rows x n] stack in format `fmt`
def private cxf_plane_bytes(n, rows : int64; fmt : int) : tuple<q : int64; s : int64> => dev_rows_bytes(kq_fmt_of_slot(fmt), n, rows)

//! MoeGpuUploadFn: a streamed stack into the expert cache's pinned memory; a resident stack is the whole-model driver's, never this
//! tier's (false, the walk keeps the layer on the host)
[cold_path]
def cud_moe_upload_stack(wq : uint8 const?; ws : uint8 const?; woff : int64; n, rows : int64; fmt : int; stream : bool) : bool {
    return false if (!stream || !cxf_init())
    if (!kq_rows_ok(n, fmt)) {
        to_log(LOG_WARNING, "dasLLAMA cuda stream: stack at {woff} declined - row length {n} is not a {kq_unit(fmt)}-block multiple (fmt {fmt})\n")
        return false
    }
    return true if (g_cud.dry)   // the mint's walk: the stack admitted, no pinned mirror made
    let pb = cxf_plane_bytes(n, rows, fmt)
    return stream_stack_make(wq, ws, woff, n, rows, fmt, pb.q, pb.s, false)
}

//! MoeGpuDropFn: the last `n` streamed stacks freed (a resident stack is none of this tier's)
def cud_moe_drop_stacks(n : int; stream : bool) {
    cud_bind()
    return if (!stream)
    stream_stacks_pop(n, true)
}

//! the stream slots the carve counts: one under the split (the chain's ring fills on demand), two with the whole-layer rail
//! (compute on one while the other fills) - the knob's whole-layer arm, and a load that sweeps its full windows
def cud_stream_slot_count : int => (gpu_want_moe_split() && !moe_gpu_stream_sweep()) ? 1 : 2

//! the bytes the streamed slots take off the weight budget where the prompt streams: the driver's need a slot
def cud_stream_carve : int64 {
    return 0l if (gpu_want_moe_stream() == 0l || !gpu_want_pf_stream())
    let need = moe_gpu_stream_need()
    return 0l if (need <= 0l)
    return moe_gpu_stream_chain() + (moe_gpu_stream_sweep() ? need * CXF_RING_CARVE_PCT / 100l : int64(cud_stream_slot_count()) * need)
}

//! MoeGpuFfnXfOkFn: the chain serves a layer whose triple the cm2 tiles stamp (every expert format of the arena set), the
//! window inside the f32 x plane's cap
def cud_moe_ffn_xf_ok(npos, n : int64; f1, f3, f2 : int) : bool {
    return false if (!cud_init())
    for (f in [f1, f3, f2]) {
        return false if (!expert_chain_fmt_ok(kq_fmt_of_slot(f)))
    }
    return npos * n * 4l <= CXF_Y_BYTES
}

let private CXF_CHUNK_MUL = 4l   //! this home's chunk in shared chunk caps: a chunk's gather and combine each walk the whole window, so a layer pays them once a chunk

def private cud_xf_chunk_rows(n, nfe : int64) : int64 => xf_chunk_rows(n, nfe) * CXF_CHUNK_MUL

//! MoeGpuFfnXfRowsFn
def cud_moe_ffn_xf_async_rows(n, nfe : int64) : int64 => cud_xf_chunk_rows(n, nfe)

def private cxf_dev(bytes : int64) : uint64 {
    let b = cuda_mem_alloc(uint64(bytes))
    if (b == 0ul) {
        panic("dasLLAMA cuda stream: {bytes} bytes of device memory refused: {cuda_last_error()}")
    }
    cuda_memset_d8(b, 0u8, uint64(bytes), g_cud.stream)
    return b
}

def private cxf_host(bytes : int64) : void? {
    let m = cuda_mem_alloc_host_mapped(uint64(bytes))
    if (m.host == null) {
        panic("dasLLAMA cuda stream: {bytes} bytes of pinned staging refused: {cuda_last_error()}")
    }
    return m.host
}

//! the chain planes at the model's (n, nfe) geometry, remade where it grows; the x rows, the weights and the map at the window's
def private cxf_planes(n, nfe, npos, nk : int64) {
    if (n != g_cxf.n || nfe != g_cxf.nfe) {
        cxf_planes_drop()
        g_cxf.n = n
        g_cxf.nfe = nfe
        g_cxf.cap = cud_xf_chunk_rows(n, nfe)
        let cap = g_cxf.cap
        g_cxf.xg = cxf_dev((cap + TILE_READ_SLACK) * n * 2l)
        g_cxf.hf = cxf_dev((cap + TILE_READ_SLACK) * nfe * 2l)
        g_cxf.hq = cxf_dev((cap + TILE_READ_SLACK) * nfe)
        g_cxf.hs = cxf_dev((cap + TILE_READ_SLACK) * nfe / 8l)
        g_cxf.y1 = cxf_dev(cap * nfe * 4l)
        g_cxf.y2 = cxf_dev(cap * nfe * 4l)
        g_cxf.ydn = cxf_dev(cap * n * 4l)
    }
    let xb = npos * n * 4l
    if (xb > g_cxf.x_bytes) {
        for (b in [g_cxf.xf_dev, g_cxf.acc, g_cxf.xq, g_cxf.xs]) {
            cuda_mem_free(b)
        }
        for (p in [g_cxf.x_stage, g_cxf.out_stage]) {
            cuda_mem_free_host(p)
        }
        g_cxf.x_bytes = xb
        g_cxf.xf_dev = cxf_dev(xb)
        g_cxf.acc = cxf_dev(xb)
        g_cxf.xq = cxf_dev(xb / 4l)
        g_cxf.xs = cxf_dev(xb / 32l)
        g_cxf.x_stage = cxf_host(xb)
        g_cxf.out_stage = cxf_host(xb)
    }
    let wb = nk * 4l
    if (wb > g_cxf.wi_bytes) {
        for (b in [g_cxf.w_dev, g_cxf.inv_dev]) {
            cuda_mem_free(b)
        }
        for (p in [g_cxf.w_stage, g_cxf.inv_stage]) {
            cuda_mem_free_host(p)
        }
        g_cxf.wi_bytes = wb
        g_cxf.w_dev = cxf_dev(wb)
        g_cxf.inv_dev = cxf_dev(wb)
        g_cxf.w_stage = cxf_host(wb)
        g_cxf.inv_stage = cxf_host(wb)
    }
}

def private cxf_planes_drop {
    for (b in [g_cxf.xg, g_cxf.hf, g_cxf.y1, g_cxf.y2, g_cxf.ydn, g_cxf.xf_dev, g_cxf.acc, g_cxf.w_dev, g_cxf.inv_dev, g_cxf.xq, g_cxf.xs, g_cxf.hq, g_cxf.hs]) {
        cuda_mem_free(b)
    }
    for (p in [g_cxf.x_stage, g_cxf.out_stage, g_cxf.w_stage, g_cxf.inv_stage]) {
        cuda_mem_free_host(p)
    }
    g_cxf.xg = 0ul
    g_cxf.hf = 0ul
    g_cxf.y1 = 0ul
    g_cxf.y2 = 0ul
    g_cxf.ydn = 0ul
    g_cxf.xf_dev = 0ul
    g_cxf.acc = 0ul
    g_cxf.w_dev = 0ul
    g_cxf.inv_dev = 0ul
    g_cxf.xq = 0ul
    g_cxf.xs = 0ul
    g_cxf.hq = 0ul
    g_cxf.hs = 0ul
    g_cxf.x_stage = null
    g_cxf.out_stage = null
    g_cxf.w_stage = null
    g_cxf.inv_stage = null
    g_cxf.n = 0l
    g_cxf.nfe = 0l
    g_cxf.x_bytes = 0l
    g_cxf.wi_bytes = 0l
}

//! The meet's bundles this home holds unfinished before the host stops offering it more: the ring's four widest. The thread that
//! offers them runs the host's batches between offers, a batch several milliseconds, and two bundles ahead drain inside one
let private CUD_XF_AHEAD = 4l

let private CXF_RING_READERS = 8    //! whole-layer chains whose end event a run may still name
let private CXF_RING_RUN = 32l      //! the experts one run lands at most: what the head drops, or steps over, at a time
let private CXF_RING_CARVE_PCT = 240l   //! the ring's bytes, in percent of one whole layer's carve

//! what last read a ring run
enum private CxfRead {
    none
    bundle   //! a per-expert bundle: its entry and the push it carried
    layer    //! a whole-layer chain: its reader event and that event's generation
}

//! a run of the ring: `n` neighbouring experts of one group landed back to back, where each plane's bytes start and how many
struct private CxfRun {
    live : bool
    g : int
    e0 : int
    n : int
    off : int64[3]
    len : int64[3]
    stamp : int64      //! the window (`serial`) that last asked for one of its experts; -1 = none (decode's landing, the profile's)
    rd : CxfRead       //! what last read it ...
    rd_i : int         //! ... its entry, or its reader event
    rd_gen : int64     //! ... the entry's push, or the event's generation: a later one means that reader retired
    batch : int64      //! the decode copy batch that carries its bytes: read once that batch is done (0 = a prompt's, long landed)
    lane : int         //! the lane its bytes sit in
}

let private CXF_RING_LANES = 4   //! the scale-to-quant signatures the cache ring holds a lane for
let private CXF_RING_ALIGN = 256l   //! a quant ring's start and a window span's, in the ring's one block: a device allocation's own alignment

//! One signature's part of the cache ring: the stacks whose three planes share their scale-to-quant ratios (gate, up, down)
//! land here - three quant rings, a scale plane beside each, and a log of its own. `lo` .. `cap` is the part of a quant
//! ring experts use: a prompt's window planes take `win` bytes of one end (`win_low`: the low one)
struct private CxfLane {
    ssb : int64[3]              //! the signature: a kind's scale unit bytes (0 = a format with no scales) ...
    qg : int64[3]               //! ... and the quant bytes of a scale group
    share : int64[3]            //! the lane's stacks' quant bytes a kind
    widest : int64[3]           //! ... and their widest expert
    even : int64[3]             //! ... and their experts' common divisor: a landing steps up to the unit only where the unit does not divide it
    unit : int64[3]             //! a landing's alignment: whole scale groups of every format of the kind
    full : int64[3]             //! a quant ring's bytes
    win : int64[3]
    win_low : bool[3]
    held : int64[3]             //! the bytes of the window end a prompt's planes hold now (`win` under the whole hold)
    lo : int64[3]
    cap : int64[3]
    head : int64[3]
    wq : uint64[3]
    ws : uint64[3]
    q : array<int>              //! the lane's live runs in landing order, a circular queue: the oldest at `q_at`
    q_at, q_n : int
}

//! The cache ring: a lane a scale-to-quant signature (`CxfLane`), three byte rings in each, a plane kind a ring. Every
//! quant ring is a span of one device block (`qblock`), so two rings' window ends meet
struct private CxfRing {
    on : bool
    nexp : int64
    lanes : array<CxfLane>
    lane_of_g : array<int>          //! a stream group's lane
    qblock : uint64                 //! the one device block every quant ring is a span of
    spans : array<tuple<base : uint64; len : int64; mid : int64>>   //! the window's spans: the rings' window ends, two neighbours as one, `mid` the bytes of the lower ring's end
    ws_none : uint64                //! the plane a format with no scales binds
    runs : array<CxfRun>
    free : array<int>               //! the dead entries of `runs`
    run_of : array<int>             //! [groups x nexp] an expert's run, -1 = not in the ring
    serial : int64
    run_cap : int64                 //! the experts one landing run holds at most: `CXF_RING_RUN`, fewer where the rings are near their floors
    cur_g : int = -1                //! the group the running `serial` stands for
    readers : array<void?>          //! the whole-layer chains' end events, a ring
    reader_gen : array<int64>
    reader_at : int
    ev_land : void?                 //! the copy stream's mark behind a window's landings
    land_seq : array<int64>         //! a group's newest landing, as the count of experts landed (`lands`) once it was queued
    waited_seq : int64              //! `lands` at the mark the device stream last waited: a group whose newest landing is not past it is through
    lands, found, copies : int64
    scratch : uint64[3]             //! an expert's plane staged where a slide's old and new places overlap
    scratch_s : uint64              //! ... and its scales
    slides : int64                  //! the runs a landing slid ahead of the gap
    g_of_l : array<int>             //! a routed layer's stream group, -1 = not asked yet
    l_of_g : array<int>             //! ... and a group's layer, -1 = none
    step : int64                    //! decode's step count (`cud_rdec_hot_dma_flush` closes one)
    hit_step : int64 = -1l          //! the step whose hit chain the copy stream already waits
    ev_hit : void?                  //! the device stream's mark behind a step's hit chain
    offers, landed, refused : int64 //! decode's offers, the ones that landed, the ones the ring kept its experts against
    frozen_l : int = -1             //! the layer whose ring row the device reads while the running offers land: none of its experts leaves or moves (`cud_ring_freeze`)
    froze : int64                   //! ... the offers refused over one
    batch : int64                   //! decode's copy batches closed so far, a step's copies one batch
    batch_done : int64              //! ... the last one whose copies are known to have landed
    bev : array<void?>              //! ... their end events, a ring of `CXF_RING_BATCHES`
    poll_step : int64 = -1l         //! the step that last asked the events
    win_held : bool                 //! a prompt's window holds the rings' window ends
    ahead : int64                   //! the experts landed ahead of their layer's window, since the ring's making
    ahead_late : int64              //! the batches landed ahead the link was still carrying when the next window opened
    ahead_cap : int64[16]           //! the experts a batch landed ahead holds at the most, a window width (log2 rows) each: 0 = the start
    ahead_width : int               //! the width class of the batch whose mark is out, -1 = none
    ev_ahead : void?                //! the copy stream's mark behind the last batch landed ahead
    ahead_b_took : int64            //! the last second batch's experts, and the time the host took to queue it, us
    ahead_b_issue_us : int64
    ahead_b_judged : int64          //! the second batch's judgements since the ring's making, and their measured times summed, ms
    ahead_b_slack_ms : float
    ahead_rest : array<int>         //! the candidates the last batch landed ahead did not reach, the likeliest first: the second batch's
    ahead_rest_g : int              //! ... their group, the experts the layer may still land ahead, and the window's width class
    ahead_rest_room : int64
    ahead_rest_w : int
    ahead_b_cap : int64[16]         //! the second batch's cap, a window width each: 0 = the start
    ahead_b_width : int             //! the width class of the second batch whose mark is out, -1 = none
    ev_ahead_b : void?              //! the copy stream's mark behind the last second batch (timed)
    ev_cut : void?                  //! the compute stream's mark where the next window's rows and logits are ready to cross (timed)
    cut_marked : bool
    seed_due : bool                 //! the ring was made, or a prompt gave its window ends back: the profile's fill is owed
    seed_order : array<int>         //! the profile's experts the ring has room for (group x nexp + expert), the most picked first
    seed_target : array<bool>       //! [groups x nexp] ... the same as a set
    seed_used : array<int64>        //! [lanes x 3] the bytes they take of a lane's quant rings
    seed_full : array<bool>         //! a lane the profile already fills
    seed_filling : bool             //! a fill is landing its experts, a few a step
    seed_at : int                   //! ... the next of `seed_order` it looks at
    seed_stop : array<bool>         //! ... a lane whose gap it has filled
    seed_landed : int               //! ... the experts landed so far, their bytes, the steps taken, and its start
    seed_bytes : int64
    seed_steps : int
    seed_t0 : int64
}

var private g_cring = CxfRing()

def private cring_gcd(a, b : int64) : int64 {
    var x = a
    var y = b
    while (y != 0l) {
        let r = x % y
        x = y
        y = r
    }
    return x
}

//! whether lane `L` holds the signature (`ssb`, `qg`): each kind's ratio the same
def private cring_sig_same(L : CxfLane; ssb, qg : int64[3]) : bool {
    for (k in range(3)) {
        return false if (L.ssb[k] * qg[k] != ssb[k] * L.qg[k])
    }
    return true
}

def private cring_live_runs : int {
    var n = 0
    for (L in g_cring.lanes) {
        n += L.q_n
    }
    return n
}

//! The least bytes of lane `L`'s quant ring `k` that hold one layer's `nexp` experts however they land in runs of `run`
//! experts: the experts, the tail a run leaves where it does not fit ahead of the ring's end and starts over (a run's bytes
//! at the most; `run` 0 = the experts alone), and a landing's step up to the lane's unit where the experts are not whole units
def private cring_layer_floor(L : CxfLane; k : int; nexp, run : int64) : int64 {
    let steps = L.even[k] % L.unit[k] == 0l ? 0l : nexp * L.unit[k]
    return (L.widest[k] * (nexp + min(run, nexp)) + steps + L.unit[k] - 1l) / L.unit[k] * L.unit[k]
}

//! the lane of signature (`ssb`, `qg`) in `lanes`, added where none holds it; -1 past the ring's lanes
def private cring_lane_of(var lanes : array<CxfLane>; ssb, qg : int64[3]) : int {
    for (i in range(length(lanes))) {
        return i if (cring_sig_same(lanes[i], ssb, qg))
    }
    return -1 if (length(lanes) >= CXF_RING_LANES)
    let li = length(lanes)
    lanes |> resize(li + 1)
    lanes[li].ssb = ssb
    lanes[li].qg = qg
    for (k in range(3)) {
        lanes[li].unit[k] = 1l
    }
    return li
}

//! a layer's three stacks counted into their lane: a kind's quant bytes (`share`), its widest expert, its landing unit
def private cring_lane_count(var L : CxfLane; qg, wqbytes, qlen : int64[3]) {
    for (k in range(3)) {
        L.unit[k] = L.unit[k] / cring_gcd(L.unit[k], qg[k]) * qg[k]
        L.share[k] += wqbytes[k]
        L.widest[k] = max(L.widest[k], qlen[k])
        L.even[k] = cring_gcd(L.even[k], qlen[k])
    }
}

//! the quant rings sized under a landing run of `run` experts: each ring its share of `ring_bytes`, none under its floor, the
//! rings with room giving what the short ones took. Returns the rings' bytes, the bytes still short of the floors, and the
//! bytes the rings hold past their floors - what a prompt's window may take
def private cring_size(var lanes : array<CxfLane>; nexp, ring_bytes : int64; weight : double; run : int64) : tuple<quant : int64; short : int64; spare : int64> {
    var short = 0l
    for (L in lanes) {
        for (k in range(3)) {
            let layer = cring_layer_floor(L, k, nexp, run)
            L.full[k] = int64(double(ring_bytes) * double(L.share[k]) / weight) / L.unit[k] * L.unit[k]
            if (L.full[k] < layer) {
                short += layer - L.full[k]
                L.full[k] = layer
            }
        }
    }
    var quant = 0l
    var spare = 0l
    for (L in lanes) {
        for (k in range(3)) {
            let layer = cring_layer_floor(L, k, nexp, run)
            if (short > 0l) {
                let give = min((short + L.unit[k] - 1l) / L.unit[k] * L.unit[k], (L.full[k] - layer) / L.unit[k] * L.unit[k])
                L.full[k] -= give
                short -= give
            }
            quant += L.full[k]
            spare += (L.full[k] - layer) / L.unit[k] * L.unit[k]
        }
    }
    return (quant = quant, short = short, spare = spare)
}

//! `lanes`' rings sized over `ring_bytes` at the longest landing run their floors admit: a ring under its floor lands shorter
//! runs - a shorter run leaves a shorter tail - down to `run` 0, the experts alone with no tail counted
def private cring_fit(var lanes : array<CxfLane>; nexp, ring_bytes : int64) : tuple<run : int64; quant : int64; short : int64; spare : int64> {
    var weight = 0.0lf
    for (L in lanes) {
        for (k in range(3)) {
            weight += double(L.share[k]) * (1.0lf + (L.ssb[k] > 0l ? double(L.ssb[k]) / double(L.qg[k]) : 0.0lf))
        }
    }
    var run = CXF_RING_RUN
    var sized = cring_size(lanes, nexp, ring_bytes, weight, run)
    while (run > 0l && sized.short > 0l) {
        run /= 2l
        sized = cring_size(lanes, nexp, ring_bytes, weight, run)
    }
    return (run = run, quant = sized.quant, short = sized.short, spare = sized.spare)
}

//! RdecRingLendFn: what of a prompt's window the cache ring lends on a model whose streamed layers' expert planes are `fmts` /
//! `ns` / `rows` (a triple a layer): the rings as `cring_make` sizes them over the stream's carve and the pool's bytes, each
//! keeping its floor, less the wants' and the spans' rounding. 0 where no ring could be made of them
[cold_path]
def cud_ring_lend(fmts : array<int>; ns, rows : array<int64>; nexp, pool_bytes, window_bytes : int64) : int64 {
    var inscope lanes : array<CxfLane>
    for (gi in range(length(fmts) / 3)) {
        var ssb, qg, wq, ql : int64[3]
        for (k in range(3)) {
            let f = fmts[gi * 3 + k]
            let b = dev_block_bytes(kq_fmt_of_slot(f))
            let pb = cxf_plane_bytes(ns[gi * 3 + k], rows[gi * 3 + k], f)
            qg[k] = b.qsb * b.sgroup
            ssb[k] = pb.s > 0l ? b.ssb : 0l
            ql[k] = pb.q
            wq[k] = pb.q * nexp
        }
        let li = cring_lane_of(lanes, ssb, qg)
        return 0l if (li < 0)
        cring_lane_count(lanes[li], qg, wq, ql)
    }
    return 0l if (empty(lanes))
    let fit = cring_fit(lanes, nexp, moe_gpu_stream_need() * CXF_RING_CARVE_PCT / 100l + pool_bytes)
    return 0l if (fit.short > 0l)
    var rounding = 0l
    for (L in lanes) {
        for (k in range(3)) {
            rounding += L.unit[k] + CXF_RING_ALIGN
        }
    }
    return clamp(fit.spare - rounding, 0l, window_bytes)
}

//! The ring made over the streamed stacks, `budget` bytes in all. The quant rings are spans of one device block, every other
//! one with its window end low, so two neighbours' window ends are one span
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#stream-cache-ring")]
def private cring_make(budget : int64) {   // nolint:STYLE037,STYLE038 - one ring build: lane signatures, shares, window ends and the block's span walk share the lanes' state in order
    var R & = unsafe(g_cring)
    let ng = length(g_stream_stacks) / 3
    R.nexp = g_stream_stacks[0].nexp
    R.lane_of_g |> resize(ng)
    var widest_all : int64[3]
    var widest_s = CXF_WS_FLOOR
    for (gi in range(ng)) {
        var ssb, qg, wq, ql : int64[3]
        for (k in range(3)) {
            let ss & = unsafe(g_stream_stacks[gi * 3 + k])
            verify(ss.nexp == R.nexp && ss.slots >= ss.nexp, "dasLLAMA cuda stream: the cache ring takes whole stacks of one expert count")
            let b = dev_block_bytes(kq_fmt_of_slot(ss.fmt))
            qg[k] = b.qsb * b.sgroup
            ssb[k] = ss.slen > 0l ? b.ssb : 0l
            wq[k] = ss.wqbytes
            ql[k] = ss.qlen
            widest_all[k] = max(widest_all[k], ss.qlen)
            widest_s = max(widest_s, ss.slen)
        }
        let li = cring_lane_of(R.lanes, ssb, qg)
        if (li < 0) {
            panic("dasLLAMA cuda stream: the streamed stacks have more scale-to-quant signatures than the cache ring's {CXF_RING_LANES} lanes")
        }
        R.lane_of_g[gi] = li
        cring_lane_count(R.lanes[li], qg, wq, ql)
    }
    let ring_bytes = budget + (g_cxf.ring_pool_layers > 0l ? g_cxf.ring_pool_bytes : 0l)
    var scales = 0l
    let fit = cring_fit(R.lanes, R.nexp, ring_bytes)
    R.run_cap = max(fit.run, 1l)
    let quant = fit.quant
    if (fit.short > 0l) {
        panic("dasLLAMA cuda stream: the cache ring's {ring_bytes >> 20l} MB are {fit.short >> 20l} MB under one layer's {R.nexp} experts a ring of its {length(R.lanes)} lanes")
    }
    if (g_cxf.ring_window_bytes > 0l) {
        var owed = 0l
        for (L in R.lanes) {
            for (k in range(3)) {
                let want = (int64(double(g_cxf.ring_window_bytes) * double(L.full[k]) / double(quant)) + L.unit[k] - 1l) / L.unit[k] * L.unit[k]
                L.win[k] = min(want, (L.full[k] - cring_layer_floor(L, k, R.nexp, R.run_cap)) / L.unit[k] * L.unit[k])
                owed += want - L.win[k]
            }
        }
        for (L in R.lanes) {
            for (k in range(3)) {
                if (owed > 0l) {
                    let spare = (L.full[k] - cring_layer_floor(L, k, R.nexp, R.run_cap)) / L.unit[k] * L.unit[k] - L.win[k]
                    let more = min((owed + L.unit[k] - 1l) / L.unit[k] * L.unit[k], spare)
                    L.win[k] += more
                    owed -= more
                }
            }
        }
        if (owed > 0l) {
            to_log(LOG_WARNING, "dasLLAMA cuda stream: the cache ring's {quant >> 20l} MB of quant rings lend a prompt's window {(g_cxf.ring_window_bytes - owed) >> 20l} of its {g_cxf.ring_window_bytes >> 20l} MB: each ring keeps one layer's {R.nexp} experts while a prompt runs\n")
        }
    }
    R.qblock = cxf_dev(quant + long_length(R.lanes) * 3l * CXF_RING_ALIGN)
    var at = 0l
    var low = false
    var span_wants_low_end = false
    for (L in R.lanes) {
        for (k in range(3)) {
            at = (at + CXF_RING_ALIGN - 1l) / CXF_RING_ALIGN * CXF_RING_ALIGN   // a ring starts where a device allocation would: the kernels' wide loads need it
            L.wq[k] = R.qblock + uint64(at)
            L.win_low[k] = low
            L.cap[k] = L.full[k]
            L.lo[k] = 0l
            L.head[k] = 0l
            if (L.ssb[k] > 0l) {
                let sbytes = max(L.full[k] / L.qg[k] * L.ssb[k], CXF_WS_FLOOR)
                L.ws[k] = cxf_dev(sbytes)
                scales += sbytes
            }
            if (L.win[k] > 0l) {
                if (low && span_wants_low_end) {   // the neighbour's high window end, the pad between the two rings and this low one are one span
                    var last & = unsafe(R.spans[length(R.spans) - 1])
                    last.len = int64(L.wq[k] - last.base) + L.win[k]
                } else {
                    let from = low ? at : (at + L.full[k] - L.win[k] + CXF_RING_ALIGN - 1l) / CXF_RING_ALIGN * CXF_RING_ALIGN
                    R.spans |> push((base = R.qblock + uint64(from), len = (low ? L.win[k] : at + L.full[k] - from), mid = (low ? 0l : at + L.full[k] - from)))
                }
                span_wants_low_end = !low
            } else {
                span_wants_low_end = false
            }
            at += L.full[k]
            low = !low
        }
    }
    R.ws_none = cxf_dev(CXF_WS_FLOOR)
    for (k in range(3)) {
        R.scratch[k] = cxf_dev(widest_all[k])
    }
    R.scratch_s = cxf_dev(widest_s)
    R.run_of |> resize(ng * int(R.nexp))
    R.land_seq |> clear()
    R.land_seq |> resize(ng)
    R.waited_seq = 0l
    for (v in R.run_of) {
        v = -1
    }
    R.readers |> resize(CXF_RING_READERS)
    R.reader_gen |> resize(CXF_RING_READERS)
    for (ev in R.readers) {
        ev = cuda_event_create_untimed()
    }
    R.ev_land = cuda_event_create_untimed()
    R.ev_ahead = cuda_event_create_untimed()
    R.ahead_width = -1
    R.ev_ahead_b = cuda_event_create()
    R.ev_cut = cuda_event_create()
    R.ahead_b_width = -1
    R.ev_hit = cuda_event_create_untimed()
    R.bev |> resize(CXF_RING_BATCHES)
    for (ev in R.bev) {
        ev = cuda_event_create_untimed()
    }
    R.l_of_g |> resize(ng)
    for (v in R.l_of_g) {
        v = -1
    }
    R.serial = 0l
    R.cur_g = -1
    R.on = true
    R.seed_due = true
    var window = 0l
    for (sp in R.spans) {
        window += sp.len
    }
    if (window > 0l) {
        to_log(LOG_INFO, "dasLLAMA cuda stream: a prompt's window planes take {window >> 20l} MB of the ring's window ends while it runs, in {length(R.spans)} spans, and the experts there go\n")
    }
    to_log(LOG_INFO, "dasLLAMA cuda stream: the cache ring - {ring_bytes >> 20l} MB ({(ring_bytes - budget) >> 20l} of them the decode pool's): {length(R.lanes)} lanes, quant rings {quant >> 20l} MB in one block and scale planes {scales >> 20l} MB, landing runs of {R.run_cap} experts at the most\n")
    for (L, li in R.lanes, count()) {
        to_log(LOG_INFO, "dasLLAMA cuda stream:   lane {li}: quant rings {L.full[0] >> 20l} + {L.full[1] >> 20l} + {L.full[2] >> 20l} MB (gate, up, down), scale units {L.ssb[0]}/{L.qg[0]}, {L.ssb[1]}/{L.qg[1]}, {L.ssb[2]}/{L.qg[2]} bytes\n")
    }
    if (g_env_gpu.gpu_prof) {   // the ring's shape as harness/hot_pool_sim.das reads it
        for (L, li in R.lanes, count()) {
            to_log(LOG_INFO, "ring geometry lane {li} full {L.full[0]} {L.full[1]} {L.full[2]} win {L.win[0]} {L.win[1]} {L.win[2]} low {L.win_low[0] ? 1 : 0} {L.win_low[1] ? 1 : 0} {L.win_low[2] ? 1 : 0} unit {L.unit[0]} {L.unit[1]} {L.unit[2]}\n")
        }
        for (g in range(length(R.lane_of_g))) {
            to_log(LOG_INFO, "ring geometry group {g} lane {R.lane_of_g[g]} qlen {g_stream_stacks[g * 3].qlen} {g_stream_stacks[g * 3 + 1].qlen} {g_stream_stacks[g * 3 + 2].qlen}\n")
        }
    }
}

//! the ring's scale planes against what rides them, under the prof knob: a lane's quant rings and scale planes, and the
//! bytes the experts in the ring have in each now
[cold_path]
def private cring_scale_say(when : string) {
    var R & = unsafe(g_cring)
    var all_planes = 0l
    var all_used = 0l
    let line = build_string() $(var w) {
        w |> write("ring scales ({when}), {cring_live_runs()} runs:")
        for (L, li in R.lanes, count()) {
            var quant, used : int64[3]
            for (i in range(L.q_n)) {
                let run & = unsafe(R.runs[L.q[(L.q_at + i) % length(L.q)]])
                for (k in range(3)) {
                    quant[k] += run.len[k]
                    used[k] += int64(run.n) * g_stream_stacks[run.g * 3 + k].slen
                }
            }
            w |> write(" lane {li}, {L.q_n} runs:")
            for (k in range(3)) {
                let plane = L.ssb[k] > 0l ? max(L.full[k] / L.qg[k] * L.ssb[k], CXF_WS_FLOOR) : 0l
                all_planes += plane
                all_used += used[k]
                w |> write(" kind {k} quant {quant[k] >> 20l} of {L.cap[k] >> 20l} MB, scales {used[k] >> 20l} of {plane >> 20l} MB;")
            }
        }
    }
    to_log(LOG_INFO, "{line} all scale planes {all_used >> 20l} of {all_planes >> 20l} MB used\n")
}

[cold_path]
def private cring_drop {
    return if (!g_cring.on)
    cuda_mem_free(g_cring.qblock)
    for (L in g_cring.lanes) {
        for (k in range(3)) {
            cuda_mem_free(L.ws[k])
        }
    }
    cuda_mem_free(g_cring.ws_none)
    for (k in range(3)) {
        cuda_mem_free(g_cring.scratch[k])
    }
    cuda_mem_free(g_cring.scratch_s)
    for (ev in g_cring.readers) {
        cuda_event_destroy(ev)
    }
    cuda_event_destroy(g_cring.ev_land)
    cuda_event_destroy(g_cring.ev_hit)
    for (ev in g_cring.bev) {
        cuda_event_destroy(ev)
    }
    delete g_cring
    g_cring.cur_g = -1
}

//! the ring's planes as group `g`'s kernels bind them: its lane's quant rings and scale planes
def private cring_planes(g : int) : CxfPool {
    var pl = CxfPool(on = true)
    let L & = unsafe(g_cring.lanes[g_cring.lane_of_g[g]])
    for (k in range(3)) {
        pl.wq[k] = L.wq[k]
        pl.ws[k] = g_stream_stacks[g * 3 + k].slen > 0l ? L.ws[k] : g_cring.ws_none
    }
    return pl
}

//! the block index plane kind `k`'s kernels read expert `e` of group `g` at, which the caller has in the ring
def private cring_blk(g : int; e : int64; k : int) : int64 {
    let run & = unsafe(g_cring.runs[g_cring.run_of[g * int(g_cring.nexp) + int(e)]])
    let ss & = unsafe(g_stream_stacks[g * 3 + k])
    return (run.off[k] + (e - int64(run.e0)) * ss.qlen) / dev_block_bytes(kq_fmt_of_slot(ss.fmt)).qsb
}

//! a window opens on group `g`: its asks stamp runs with a serial of their own, unless the prefetch already opened it
def private cring_window(g : int) {
    if (g_cring.cur_g != g) {
        g_cring.serial++
        g_cring.cur_g = g
    }
}

//! the copy stream waits what last read `run`, where that reader may still run
def private cring_wait_reader(run : CxfRun) {
    var ev : void?
    if (run.rd == CxfRead.bundle && g_cxf.entries[run.rd_i].pushed == run.rd_gen) {
        ev = g_cxf.entries[run.rd_i].ev_c
    } elif (run.rd == CxfRead.layer && g_cring.reader_gen[run.rd_i] == run.rd_gen) {
        ev = g_cring.readers[run.rd_i]
    }
    if (ev != null && !cuda_stream_wait_event(g_cud.copy.stream, ev)) {
        panic("dasLLAMA cuda stream: the copy stream's wait on a ring run's reader did not queue ({cuda_last_error()})")
    }
}

def private cring_evict(ri : int) {
    var R & = unsafe(g_cring)
    var run & = unsafe(R.runs[ri])
    cring_wait_reader(run)
    for (i in range(run.n)) {
        R.run_of[run.g * int(R.nexp) + run.e0 + i] = -1
    }
    run.live = false
    R.free |> push(ri)
}

def private cring_q_push(lane, ri : int) {
    var L & = unsafe(g_cring.lanes[lane])
    if (L.q_n == length(L.q)) {
        var wider : array<int>
        wider |> resize(max(64, 2 * L.q_n))
        for (i in range(L.q_n)) {
            wider[i] = L.q[(L.q_at + i) % length(L.q)]
        }
        delete L.q
        L.q <- wider
        L.q_at = 0
    }
    L.q[(L.q_at + L.q_n) % length(L.q)] = ri
    L.q_n++
}

def private cring_q_pop(lane : int) : int {
    var L & = unsafe(g_cring.lanes[lane])
    let ri = L.q[L.q_at]
    L.q_at = (L.q_at + 1) % length(L.q)
    L.q_n--
    return ri
}

//! whether `len` bytes fit at the write position of `lane`'s ring `k` ahead of the lane's oldest run: the position aligned,
//! and wrapped to the ring's low end past a tail too short
def private cring_fits(lane, k : int; len : int64; slide_unit : int64 = 0l) : bool {
    var R & = unsafe(g_cring)
    var L & = unsafe(R.lanes[lane])
    let unit = slide_unit > 0l ? slide_unit : L.unit[k]
    var at = (L.head[k] + unit - 1l) / unit * unit
    if (L.q_n == 0) {
        L.head[k] = at + len > L.cap[k] ? L.lo[k] : at
        return true
    }
    let oldest = R.runs[L.q[L.q_at]].off[k]   // a wide run's rest starts off the unit: the side is the unaligned position's
    if (L.head[k] > oldest) {
        if (at + len <= L.cap[k]) {
            L.head[k] = at
            return true
        }
        L.head[k] = L.lo[k]
        at = L.lo[k]
    }
    return false if (at + len > oldest)
    L.head[k] = at
    return true
}

//! run `ri`, popped off its lane's queue front, slides to the write positions and is the newest again: a copy on the card
//! where its old and new places are apart, an expert at a time through the scratch where they overlap
def private cring_slide(ri : int) {
    var R & = unsafe(g_cring)
    var run & = unsafe(R.runs[ri])
    var L & = unsafe(R.lanes[run.lane])
    cring_wait_reader(run)
    for (k in range(3)) {
        let fb = dev_block_bytes(kq_fmt_of_slot(g_stream_stacks[run.g * 3 + k].fmt))
        verify(cring_fits(run.lane, k, run.len[k], fb.qsb * fb.sgroup), "dasLLAMA cuda stream: a ring run slides into the room it leaves")
        let dst = L.head[k]
        let src = run.off[k]
        if (dst != src) {
            let ss & = unsafe(g_stream_stacks[run.g * 3 + k])
            let b = dev_block_bytes(kq_fmt_of_slot(ss.fmt))
            let apart = dst + run.len[k] <= src || src + run.len[k] <= dst
            let step = apart ? run.len[k] : ss.qlen
            let sstep = apart ? int64(run.n) * ss.slen : ss.slen
            let shadow = L.ws[k]
            var done = 0l
            while (done < run.len[k]) {
                let qs = L.wq[k] + uint64(src + done)
                let qd = L.wq[k] + uint64(dst + done)
                let s_from = shadow + uint64(dev_scale_off(b, (src + done) / b.qsb))
                let s_to = shadow + uint64(dev_scale_off(b, (dst + done) / b.qsb))
                var ok = true
                if (apart) {
                    ok = cuda_memcpy_dtod(qd, qs, uint64(step), g_cud.copy.stream)
                    ok &&= ss.slen == 0l || cuda_memcpy_dtod(s_to, s_from, uint64(sstep), g_cud.copy.stream)
                } else {
                    ok = cuda_memcpy_dtod(R.scratch[k], qs, uint64(step), g_cud.copy.stream)
                    ok &&= cuda_memcpy_dtod(qd, R.scratch[k], uint64(step), g_cud.copy.stream)
                    if (ss.slen > 0l) {
                        ok &&= cuda_memcpy_dtod(R.scratch_s, s_from, uint64(sstep), g_cud.copy.stream)
                        ok &&= cuda_memcpy_dtod(s_to, R.scratch_s, uint64(sstep), g_cud.copy.stream)
                    }
                }
                if (!ok) {
                    panic("dasLLAMA cuda stream: a ring run's slide did not queue ({cuda_last_error()})")
                }
                done += step
            }
        }
        run.off[k] = dst
        L.head[k] = dst + run.len[k]
    }
    R.slides++
    cring_q_push(run.lane, ri)
}

//! Room for `len` bytes a plane at `lane`'s write positions: the lane's oldest runs leave its queue's front until the gap
//! ahead of them holds it. A turn of the queue that drops nothing spares the running window's runs alone, and a second
//! such turn means the lane is too small for the window
[arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#stream-cache-ring")]
def private cring_room(lane : int; len : int64[3]; what : string; heat : float = -1.0) : bool {
    var R & = unsafe(g_cring)
    let L & = unsafe(R.lanes[lane])
    var spared = R.serial - 1l
    var slid = 0
    var budget = CXF_RING_OFFER_SLIDE
    while (true) {
        var fits = true
        for (k in range(3)) {
            let fk = cring_fits(lane, k, len[k])
            fits = fits && fk
        }
        return true if (fits)
        if (L.q_n == 0) {
            panic("dasLLAMA cuda stream: the cache ring's lane {lane} is narrower than {what}")
        }
        if (heat >= 0.0) {   // a decode offer: the oldest expert stays where it is hotter than the offered one, and slides
            return false if (R.frozen_l >= 0 && R.runs[L.q[L.q_at]].g >= 0 && R.l_of_g[R.runs[L.q[L.q_at]].g] == R.frozen_l)
            cring_front_single(lane)
            let front = R.runs[L.q[L.q_at]]
            let hot = front.g >= 0 && R.l_of_g[front.g] >= 0 ? rdec_ring_interest(int64(R.l_of_g[front.g]), int64(front.e0)) : 0.0
            if (hot + CXF_RING_GAIN > heat) {
                budget -= front.len[0] + front.len[1] + front.len[2]
                return false if (budget < 0l)
                cring_slide(cring_q_pop(lane))
                R.runs[L.q[(L.q_at + L.q_n - 1) % length(L.q)]].batch = R.batch + 1l
            } else {
                cring_evict(cring_q_pop(lane))
            }
            continue
        }
        let ri = cring_q_pop(lane)
        if (R.runs[ri].stamp < spared) {
            cring_evict(ri)
            slid = 0
            continue
        }
        cring_slide(ri)
        slid++
        if (slid > L.q_n) {
            if (spared == R.serial) {
                panic("dasLLAMA cuda stream: the cache ring's lane {lane} has no room for {what} beside the running window's")
            }
            spared = R.serial
            slid = 0
        }
    }
}

let private CXF_RING_OFFER_SLIDE = 16_777_216l   //! the bytes one decode offer may slide ahead of the gap before the ring refuses it
let private CXF_RING_GAIN = 0.0                  //! the heat an offer must have over an expert to take its place
let private CXF_RING_BATCHES = 64                //! decode's copy batches in flight at most: an offer past them waits its turn on the CPU

//! the copy batches whose events have fired since the last look, asked once a step
def private cring_poll {
    var R & = unsafe(g_cring)
    return if (R.poll_step == R.step)
    R.poll_step = R.step
    while (R.batch_done < R.batch && cuda_event_ready(R.bev[int((R.batch_done + 1l) % int64(CXF_RING_BATCHES))])) {
        R.batch_done++
    }
}

//! whether a decode offer of `len` bytes a plane at `heat` would find its room in `lane` inside the slide budget: the
//! lane's queue read from its front, an expert no hotter than the offer counted as room and a hotter one as bytes to
//! slide - nothing moves
def private cring_would_fit(lane : int; len : int64[3]; heat : float) : bool {
    var R & = unsafe(g_cring)
    let L & = unsafe(R.lanes[lane])
    return true if (L.q_n == 0)
    var need : int64[3]
    var short = false
    let front = R.runs[L.q[L.q_at]]
    for (k in range(3)) {
        let gap = L.head[k] > front.off[k] ? max(L.cap[k] - L.head[k], front.off[k] - L.lo[k]) : front.off[k] - L.head[k]
        need[k] = len[k] + L.unit[k] - gap   // the write position may round up a unit
        short ||= need[k] > 0l
    }
    return true if (!short)
    var slide = 0l
    for (i in range(L.q_n)) {
        let run = R.runs[L.q[(L.q_at + i) % length(L.q)]]
        let layer = run.g >= 0 ? R.l_of_g[run.g] : -1
        if (layer >= 0 && layer == R.frozen_l) {
            R.froze++
            return false
        }
        for (j in range(run.n)) {
            var bytes : int64[3]
            for (k in range(3)) {
                bytes[k] = run.len[k] / int64(run.n)
            }
            if (layer >= 0 && rdec_ring_interest(int64(layer), int64(run.e0 + j)) + CXF_RING_GAIN > heat) {
                slide += bytes[0] + bytes[1] + bytes[2]
                return false if (slide > CXF_RING_OFFER_SLIDE)
                continue
            }
            short = false
            for (k in range(3)) {
                need[k] -= bytes[k]
                short ||= need[k] > 0l
            }
            return true if (!short)
        }
    }
    return false
}

//! `lane`'s front run as a run of one expert: a wider run gives up its first expert, the rest keeps the front after it
def private cring_front_single(lane : int) {
    var R & = unsafe(g_cring)
    var L & = unsafe(R.lanes[lane])
    let ri = L.q[L.q_at]
    return if (R.runs[ri].n == 1)
    var first = R.runs[ri]
    var rest & = unsafe(R.runs[ri])
    first.n = 1
    for (k in range(3)) {
        first.len[k] = g_stream_stacks[first.g * 3 + k].qlen
        rest.off[k] += first.len[k]
        rest.len[k] -= first.len[k]
    }
    rest.e0++
    rest.n--
    var fi = length(R.runs)
    if (!empty(R.free)) {
        fi = R.free[length(R.free) - 1]
        R.free |> pop()
    } else {
        R.runs |> push(CxfRun())
    }
    R.runs[fi] = first
    R.run_of[first.g * int(R.nexp) + first.e0] = fi
    if (L.q_n == length(L.q)) {   // room for one more entry ahead of the front
        cring_q_push(lane, 0)
        L.q_n--
    }
    L.q_at = (L.q_at + length(L.q) - 1) % length(L.q)
    L.q[L.q_at] = fi
    L.q_n++
}

//! RdecRingWindowFn: a prompt's window planes take `bytes` of the ring while it runs: said ahead of the ring's making
def cud_ring_window_want(bytes : int64) {
    assert(!g_cring.on || bytes == g_cxf.ring_window_bytes, "dasLLAMA cuda stream: the window's ring bytes said after the cache ring was made")
    g_cxf.ring_window_bytes = bytes
}

//! whether a prompt's window planes ride the ring on this model; the ring made where they do
def cud_ring_window_ready : bool {
    return false if (g_cxf.ring_window_bytes <= 0l || !cxf_init())
    cring_need()
    return !empty(g_cring.spans)
}

def cud_ring_window_wanted : bool => g_cxf.ring_window_bytes > 0l

//! the spans of the ring a prompt's window planes take: how many, and span `i`'s device address and bytes
def cud_ring_window_spans : int => length(g_cring.spans)

def cud_ring_window_span(i : int) : tuple<base : uint64; len : int64; mid : int64> => g_cring.spans[i]

//! A prompt begins: every quant ring gives up its window end, every run that reaches into one leaves, and the copy stream
//! is waited - a decode landing still in flight may write there. False where the window already holds its ends
def cud_ring_window_hold : bool {
    var R & = unsafe(g_cring)
    return false if (!R.on)
    var grew = false
    for (L in R.lanes) {
        for (k in range(3)) {
            grew = grew || L.held[k] < L.win[k]
            L.held[k] = L.win[k]
        }
    }
    return false if (R.win_held && !grew)
    cring_window_apply()
    return true
}

//! A prompt's window planes take the block `at[i]` .. `at[i] + bytes[i]` of window span `i`: each quant ring gives up the
//! part of its window end a block reaches, and no more. The held parts only grow until the release. False where nothing grew
def cud_ring_window_take(at : uint64[8]; bytes : int64[8]) : bool {
    var R & = unsafe(g_cring)
    return false if (!R.on)
    var grew = false
    for (L in R.lanes) {
        for (k in range(3)) {
            continue if (L.win[k] <= 0l)
            let r0 = L.wq[k]
            let r1 = L.wq[k] + uint64(L.full[k])
            var held = 0l
            for (i in range(min(length(R.spans), 8))) {
                continue if (bytes[i] <= 0l)
                let b0 = at[i]
                let b1 = at[i] + uint64(bytes[i])
                if (L.win_low[k]) {
                    if (b1 > r0 && b0 < r0 + uint64(L.win[k])) {
                        held = max(held, int64(b1 - r0))
                    }
                } elif (b0 < r1 && b1 > r1 - uint64(L.win[k])) {
                    held = max(held, int64(r1 - b0))
                }
            }
            held = min((held + L.unit[k] - 1l) / L.unit[k] * L.unit[k], L.win[k])
            if (held > L.held[k]) {
                L.held[k] = held
                grew = true
            }
        }
    }
    return false if (R.win_held && !grew)
    cring_window_apply()
    return true
}

//! the held parts of the rings' window ends leave the experts' part: every run that reaches into one goes, and the copy
//! stream is waited
def private cring_window_apply {
    var R & = unsafe(g_cring)
    if (g_env_gpu.gpu_prof) {
        cring_scale_say("a prompt's start, before its window takes the ring's ends")
    }
    var gone = 0
    for (L in R.lanes) {
        var inscope kept : array<int>
        kept |> reserve(L.q_n)
        for (i in range(L.q_n)) {
            let ri = L.q[(L.q_at + i) % length(L.q)]
            var out = false
            for (k in range(3)) {
                out = out || (L.held[k] > 0l && (L.win_low[k] ? R.runs[ri].off[k] < L.held[k] : R.runs[ri].off[k] + R.runs[ri].len[k] > L.full[k] - L.held[k]))
            }
            if (out) {
                gone += R.runs[ri].n
                cring_evict(ri)
            } else {
                kept |> push(ri)
            }
        }
        L.q_at = 0
        L.q_n = 0
        for (ri in kept) {
            L.q[L.q_n] = ri
            L.q_n++
        }
        for (k in range(3)) {
            L.lo[k] = L.win_low[k] ? L.held[k] : 0l
            L.cap[k] = L.win_low[k] ? L.full[k] : L.full[k] - L.held[k]
            L.head[k] = clamp(L.head[k], L.lo[k], L.cap[k])
        }
    }
    R.win_held = true
    if (!cuda_stream_synchronize(g_cud.copy.stream)) {
        panic("dasLLAMA cuda stream: the copy stream did not drain ahead of a prompt's window ({cuda_last_error()})")
    }
    if (g_env_gpu.gpu_prof) {
        var held = 0l
        for (L in R.lanes) {
            held += L.held[0] + L.held[1] + L.held[2]
        }
        to_log(LOG_INFO, "dasLLAMA cuda stream: a prompt's window took {held >> 20l} MB of the ring's ends - {gone} experts left, {cring_live_runs()} runs stay\n")
    }
}

//! the prompt is over: the rings are whole again, their window ends free room
def cud_ring_window_release {
    var R & = unsafe(g_cring)
    return if (!R.on || !R.win_held)
    for (L in R.lanes) {
        for (k in range(3)) {
            L.lo[k] = 0l
            L.cap[k] = L.full[k]
            L.held[k] = 0l
        }
    }
    R.win_held = false
    R.seed_due = true
}

//! a routed layer's decode experts live in the cache ring, `bytes` of pool room joining it: said ahead of the ring's making
def cud_ring_pool_arm(l, bytes : int64) {
    assert(!g_cring.on, "dasLLAMA cuda stream: a pool layer armed after the cache ring was made")
    g_cxf.ring_pool_layers = max(g_cxf.ring_pool_layers, l + 1l)
    g_cxf.ring_pool_bytes += bytes
}

//! whether a model's decode experts live in the cache ring: the prompt streams and sweeps (`cud_stream_carve`'s ring form)
def cud_ring_pool_form : bool => moe_gpu_stream_sweep() && cud_stream_carve() > 0l

//! the ring made where decode asks ahead of the first streamed window
def private cring_need {
    if (empty(g_cxf.slots)) {
        cxf_slots()
    }
    verify(g_cring.on, "dasLLAMA cuda stream: decode's experts live in the cache ring, and no ring stands")
}

//! layer `l`'s stream group, -1 where its stack is not a streamed one
def private cring_group(l, woff1 : int64; f1 : int) : int {
    var R & = unsafe(g_cring)
    while (long_length(R.g_of_l) <= l) {
        R.g_of_l |> push(-2)
    }
    if (R.g_of_l[l] == -2) {
        R.g_of_l[l] = stream_group_of(woff1, f1)
        if (R.g_of_l[l] >= 0) {
            R.l_of_g[R.g_of_l[l]] = int(l)
        }
        if (g_env_gpu.gpu_prof) {
            to_log(LOG_INFO, "ring geometry layer {l} group {R.g_of_l[l]}\n")
        }
    }
    return R.g_of_l[l]
}

//! the ring's planes as a layer of formats `fmts` (gate, up, down) binds them: its signature's lane's quant rings and scale planes
def cud_ring_pool_planes(fmts : int[3]) : tuple<wq : uint64[3]; ws : uint64[3]> {
    cring_need()
    var ssb, qg : int64[3]
    for (k in range(3)) {
        let b = dev_block_bytes(kq_fmt_of_slot(fmts[k]))
        qg[k] = b.qsb * b.sgroup
        ssb[k] = b.ssb
    }
    var wq, ws : uint64[3]
    for (L in g_cring.lanes) {
        if (cring_sig_same(L, ssb, qg)) {
            for (k in range(3)) {
                wq[k] = L.wq[k]
                ws[k] = L.ssb[k] > 0l ? L.ws[k] : g_cring.ws_none
            }
            return (wq = wq, ws = ws)
        }
    }
    panic("dasLLAMA cuda stream: no lane of the cache ring holds a layer of formats {fmts[0]}/{fmts[1]}/{fmts[2]}")
}

//! the block index plane kind `k`'s kernels read expert `e` of layer `l` at: an expert `cud_rdec_ring_has` answered for
def cud_ring_pool_blk(l, e : int64; k : int) : int64 => cring_blk(g_cring.g_of_l[l], e, k)

//! layer `l`'s row of the table the device's own lookup reads, as the ring stands: `ne` experts, the block each plane kind's
//! kernels read one at, `GEMV_REGION_SKIP` three times where the ring does not hold the expert or its bytes have not landed
//! (`cud_rdec_ring_has`'s answer, an expert each)
def cud_ring_tbl_fill(l, woff1 : int64; f1 : int; ne : int64; var row : uint?) {
    var R & = unsafe(g_cring)
    let g = R.on ? cring_group(l, woff1, f1) : -1
    var qlen, qsb : int64[3]
    if (g >= 0) {
        R.poll_step = -1l
        cring_poll()
        for (k in range(3)) {
            let ss & = unsafe(g_stream_stacks[g * 3 + k])
            qlen[k] = ss.qlen
            qsb[k] = dev_block_bytes(kq_fmt_of_slot(ss.fmt)).qsb
        }
    }
    unsafe {
        for (e in range64(ne)) {
            let ri = g >= 0 && e < R.nexp ? R.run_of[g * int(R.nexp) + int(e)] : -1
            if (ri >= 0 && R.runs[ri].batch <= R.batch_done) {
                let run & = R.runs[ri]
                for (k in range(3)) {
                    row[e * 3l + int64(k)] = uint((run.off[k] + (e - int64(run.e0)) * qlen[k]) / qsb[k])
                }
            } else {
                for (k in range(3)) {
                    row[e * 3l + int64(k)] = GEMV_REGION_SKIP
                }
            }
        }
    }
}

//! RdecRingHasFn: whether expert `e` of layer `l` is in the ring and landed before this step
def cud_rdec_ring_has(l, e, woff1 : int64; f1 : int) : bool {
    return false if (!g_cring.on)
    let g = cring_group(l, woff1, f1)
    return false if (g < 0)
    let ri = g_cring.run_of[g * int(g_cring.nexp) + int(e)]
    return false if (ri < 0)
    cring_poll()
    return g_cring.runs[ri].batch <= g_cring.batch_done
}

//! the layer whose experts the offers that follow leave in place, -1 = none: its row of the device's table was settled
//! ahead of them and the device looks it up while they land
def cud_ring_freeze(l : int64) {
    g_cring.frozen_l = int(l)
}

var private g_cring_host_guards = false

//! the driver has seen the step's hit chain end (`on`): an offer's copies then wait no mark on the device stream
def cud_ring_host_guards(on : bool) {
    g_cring_host_guards = on
}

//! RdecRingOfferFn: a decode miss offered with its heat. It lands at the write position where the ring makes room for it - the
//! oldest experts no hotter than it leave, the hotter ones slide ahead of the gap - and is read from the next step; false where
//! the ring kept its experts, or the expert's stack is not streamed. The step's copies queue behind its hit chain
def cud_rdec_ring_offer(l, e, woff1 : int64; f1 : int; heat : float) : bool {
    cud_bind()
    return false if (!cxf_init())
    cring_need()
    var R & = unsafe(g_cring)
    let g = cring_group(l, woff1, f1)
    return false if (g < 0)
    return true if (R.run_of[g * int(R.nexp) + int(e)] >= 0)
    var len : int64[3]
    for (k in range(3)) {
        return false if (!stream_slot(g * 3 + k, e).present)
        len[k] = g_stream_stacks[g * 3 + k].qlen
    }
    let lane = R.lane_of_g[g]
    R.offers++
    cring_poll()
    if (R.batch - R.batch_done >= int64(CXF_RING_BATCHES) - 1l || !cring_would_fit(lane, len, heat)) {
        R.refused++
        return false
    }
    if (!g_cring_host_guards && R.hit_step != R.step) {   // the hit chain launched ahead of the offers reads the places this step's copies may take
        R.hit_step = R.step
        cuda_event_record(R.ev_hit, g_cud.stream)
        panic("dasLLAMA cuda stream: the copy stream's wait on a step's hit chain did not queue ({cuda_last_error()})") if (!cuda_stream_wait_event(g_cud.copy.stream, R.ev_hit))
    }
    if (!g_cxf.dma_open) {
        if (empty(g_cxf.dma_evs)) {
            g_cxf.dma_evs |> reserve(CXF_DMA_RING)
            for (_i in range(CXF_DMA_RING)) {
                g_cxf.dma_evs |> push(cuda_event_create_untimed())
            }
        }
        g_cxf.dma_open = true
    }
    if (!cring_room(lane, len, "an expert of group {g}", heat)) {
        R.refused++
        return false
    }
    let ri = cring_land_at(g, e, 1l, len)
    R.runs[ri].stamp = -1l
    R.runs[ri].batch = R.batch + 1l
    R.landed++
    g_cxf.dma_fills++
    if (g_env_gpu.gpu_prof && (R.offers & 1023l) == 0l) {
        to_log(LOG_INFO, "dasLLAMA cuda stream: ring decode - {R.offers} offers, {R.landed} landed, {R.refused} refused ({R.froze} over the next layer's experts), {R.slides} slides; {cring_live_runs()} runs in the ring\n")
        if ((R.offers & 8191l) == 0l) {
            cring_scale_say("decode")
        }
    }
    return true
}

let private CXF_RING_SEED_STEP = 3      //! the profile's experts a token step lands: the bus's pace, so the copy calls never wait
let private CXF_RING_SEED_FLIGHT = 56l  //! ... and none where this many copy batches are in flight

//! RdecRingSeedNoteFn: expert `e` of layer `l` is the profile's next, the most picked first: it joins the fill's set while
//! its lane's quant rings hold it beside the ones named before it
def cud_rdec_ring_seed_note(l, e, woff1 : int64; f1 : int) {
    cud_bind()
    return if (!cxf_init())
    cring_need()
    var R & = unsafe(g_cring)
    let g = cring_group(l, woff1, f1)
    return if (g < 0)
    if (empty(R.seed_target)) {
        R.seed_target |> resize(length(R.run_of))
        R.seed_used |> resize(length(R.lanes) * 3)
        R.seed_full |> resize(length(R.lanes))
    }
    let lane = R.lane_of_g[g]
    return if (R.seed_full[lane])
    let L & = unsafe(R.lanes[lane])
    var need : int64[3]
    var fits = true
    for (k in range(3)) {
        return if (!stream_slot(g * 3 + k, e).present)
        need[k] = (g_stream_stacks[g * 3 + k].qlen + L.unit[k] - 1l) / L.unit[k] * L.unit[k]
        fits &&= R.seed_used[lane * 3 + k] + need[k] <= L.full[k]
    }
    if (!fits) {
        R.seed_full[lane] = true
        return
    }
    for (k in range(3)) {
        R.seed_used[lane * 3 + k] += need[k]
    }
    let at = g * int(R.nexp) + int(e)
    R.seed_target[at] = true
    R.seed_order |> push(at)
}

//! whether `len` bytes a plane fit at `lane`'s write positions with every run staying where it is
def private cring_gap_fits(lane : int; len : int64[3]) : bool {
    let R & = unsafe(g_cring)
    let L & = unsafe(R.lanes[lane])
    for (k in range(3)) {
        if (L.q_n == 0) {
            return false if (len[k] > L.cap[k] - L.lo[k])
            continue
        }
        let front = R.runs[L.q[L.q_at]].off[k]
        let gap = L.head[k] > front ? max(L.cap[k] - L.head[k], front - L.lo[k]) : front - L.head[k]
        return false if (len[k] + L.unit[k] > gap)
    }
    return true
}

//! decode's open copy batch closed: its runs are read once the batch's event fires
def private cring_batch_close {
    var R & = unsafe(g_cring)
    R.batch++
    cuda_event_record(R.bev[int(R.batch % int64(CXF_RING_BATCHES))], g_cud.copy.stream)
    g_cxf.dma_open = false
}

//! RdecRingSeedRunFn: a fill from the profile begins where one is owed - asked ahead of a token command's launch, so no kernel
//! reads the ring - and a prompt's window ends go back. Each expert in the ring leaves its lane's queue front in turn: one of
//! the fill's set slides to the write position, any other leaves, so the room is one gap the steps after fill (`cring_seed_more`)
def cud_rdec_ring_seed_run : bool {
    var R & = unsafe(g_cring)
    return false if (!R.on || empty(R.seed_order) || (!R.seed_due && !R.win_held))
    cud_bind()
    cud_ring_window_release()
    return false if (!R.seed_due)
    R.seed_due = false
    let t0 = ref_time_ticks()
    if (g_cxf.dma_open) {
        cring_batch_close()
    }
    var kept = 0
    var gone = 0
    for (li in range(length(R.lanes))) {
        var experts = 0
        for (i in range(R.lanes[li].q_n)) {
            experts += R.runs[R.lanes[li].q[(R.lanes[li].q_at + i) % length(R.lanes[li].q)]].n
        }
        for (_i in range(experts)) {
            cring_front_single(li)
            let ri = cring_q_pop(li)
            if (R.seed_target[R.runs[ri].g * int(R.nexp) + R.runs[ri].e0]) {
                cring_slide(ri)
                R.runs[ri].batch = R.batch + 1l
                kept++
            } else {
                cring_evict(ri)
                gone++
            }
        }
    }
    cring_batch_close()
    R.seed_filling = true
    R.seed_at = 0
    R.seed_landed = 0
    R.seed_bytes = 0l
    R.seed_steps = 0
    R.seed_t0 = ref_time_ticks()
    R.seed_stop |> clear()
    R.seed_stop |> resize(length(R.lanes))
    to_log(LOG_INFO, "dasLLAMA cuda stream: a fill from the profile begins - {kept} experts stay, {gone} leave\n")
    if (g_env_gpu.gpu_prof) {
        to_log(LOG_INFO, "dasLLAMA cuda stream: the fill's begin took {get_time_usec(t0)} us of the decode thread\n")
    }
    return true
}

//! a token step's share of the running fill: the next `CXF_RING_SEED_STEP` of the set's experts not in the ring land in
//! their lanes' gaps, in the step's copy batch; the fill ends with the set, or where every lane's gap is full
def private cring_seed_more {
    var R & = unsafe(g_cring)
    R.seed_steps++
    R.poll_step = -1l
    cring_poll()
    return if (R.batch - R.batch_done >= CXF_RING_SEED_FLIGHT)
    var landed = 0
    while (landed < CXF_RING_SEED_STEP && R.seed_at < length(R.seed_order)) {
        let at = R.seed_order[length(R.seed_order) - 1 - R.seed_at]   // the least picked first: the ring's oldest runs leave first
        R.seed_at++
        continue if (R.run_of[at] >= 0)
        let g = at / int(R.nexp)
        let lane = R.lane_of_g[g]
        continue if (R.seed_stop[lane])
        var len : int64[3]
        for (k in range(3)) {
            len[k] = g_stream_stacks[g * 3 + k].qlen
        }
        if (!cring_gap_fits(lane, len)) {
            R.seed_stop[lane] = true
            continue
        }
        verify(cring_room(lane, len, "a profile expert of group {g}"), "dasLLAMA cuda stream: the ring's gap holds a profile expert")
        let ri = cring_land_at(g, int64(at % int(R.nexp)), 1l, len)
        R.runs[ri].stamp = -1l
        R.runs[ri].batch = R.batch + 1l
        R.seed_bytes += len[0] + len[1] + len[2]
        R.seed_landed++
        landed++
    }
    if (landed > 0) {
        g_cxf.dma_open = true
    }
    if (R.seed_at >= length(R.seed_order)) {
        R.seed_filling = false
        to_log(LOG_INFO, "dasLLAMA cuda stream: the fill from the profile ended - {R.seed_landed} experts landed ({R.seed_bytes >> 20l} MB) over {R.seed_steps} token steps; {cring_live_runs()} runs in the ring\n")
        if (g_env_gpu.gpu_prof) {
            to_log(LOG_INFO, "dasLLAMA cuda stream: the fill from the profile took {get_time_usec(R.seed_t0) / 1000} ms\n")
        }
    }
}

//! Experts [e0, e0 + n) of group `g` land at its lane's write positions as one run, the newest (`cring_room` makes the room)
[arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#stream-cache-ring")]
def private cring_land(g : int; e0 : int64; n : int64) {
    var len : int64[3]
    for (k in range(3)) {
        len[k] = n * g_stream_stacks[g * 3 + k].qlen
    }
    cring_room(g_cring.lane_of_g[g], len, "{n} experts of group {g}")
    cring_land_at(g, e0, n, len)
}

//! experts [e0, e0 + n) of group `g` copied off their pinned stacks to its lane's write positions, which hold `len`: the newest run
def private cring_land_at(g : int; e0, n : int64; len : int64[3]) : int {
    var R & = unsafe(g_cring)
    let lane = R.lane_of_g[g]
    var L & = unsafe(R.lanes[lane])
    let o = L.head
    for (k in range(3)) {
        let sk = g * 3 + k
        let ss & = unsafe(g_stream_stacks[sk])
        let first = stream_slot(sk, e0)
        let last = stream_slot(sk, e0 + n - 1l)
        if (!first.present || !last.present) {
            panic("dasLLAMA cuda stream: the cache ring asked experts {e0}..{e0 + n - 1l} of streamed stack {sk}, which the expert cache does not hold whole")
        }
        let b = dev_block_bytes(kq_fmt_of_slot(ss.fmt))
        unsafe {
            verify(reinterpret<uint8?>(last.q) == reinterpret<uint8?>(first.q) + (n - 1l) * ss.qlen, "dasLLAMA cuda stream: a stack's neighbouring experts are not neighbours in its pinned plane")
            cuda_memcpy_htod(L.wq[k] + uint64(o[k]), reinterpret<void?>(first.q), uint64(len[k]), g_cud.copy.stream)
            if (ss.slen > 0l) {
                cuda_memcpy_htod(L.ws[k] + uint64(dev_scale_off(b, o[k] / b.qsb)), reinterpret<void?>(first.s), uint64(n * ss.slen), g_cud.copy.stream)
            }
        }
        L.head[k] = o[k] + len[k]
        R.copies += ss.slen > 0l ? 2l : 1l
    }
    var ri = length(R.runs)
    if (!empty(R.free)) {
        ri = R.free[length(R.free) - 1]
        R.free |> pop()
    } else {
        R.runs |> push(CxfRun())
    }
    R.runs[ri] = CxfRun(live = true, g = g, e0 = int(e0), n = int(n), off = o, len = len, stamp = R.serial, rd = CxfRead.none, lane = lane)
    cring_q_push(lane, ri)
    for (i in range64(n)) {
        R.run_of[g * int(R.nexp) + int(e0 + i)] = ri
    }
    R.lands += n
    R.land_seq[g] = R.lands
    return ri
}

//! expert `e` of group `g` in the ring for the running window: where it stands, or landed alone
def private cring_ensure(g : int; e : int64) {
    let ri = g_cring.run_of[g * int(g_cring.nexp) + int(e)]
    if (ri < 0) {
        cring_land(g, e, 1l)
    } else {
        g_cring.runs[ri].stamp = g_cring.serial
        g_cring.found++
    }
}

//! every expert of group `g` in the ring for the running window: the ones not there land, neighbours as one run
def private cring_layer(g : int) {
    var R & = unsafe(g_cring)
    var e = 0l
    while (e < R.nexp) {
        let ri = R.run_of[g * int(R.nexp) + int(e)]
        if (ri >= 0) {
            R.runs[ri].stamp = R.serial
            R.found++
            e++
            continue
        }
        var n = 1l
        while (n < R.run_cap && e + n < R.nexp && R.run_of[g * int(R.nexp) + int(e + n)] < 0) {
            n++
        }
        cring_land(g, e, n)
        e += n
    }
}

let private CXF_AHEAD_START = 8l   //! a width's first batch landed ahead, in experts

[arch(at="../ARCHITECTURE_GPU_CUDA_RING.md#ring-landing-ahead")]
def private cring_ahead_judge {
    var R & = unsafe(g_cring)
    return if (R.ahead_width < 0)
    let w = R.ahead_width
    R.ahead_width = -1
    if (cuda_event_ready(R.ev_ahead)) {
        R.ahead_cap[w] = min(R.ahead_cap[w] + 1l, 256l)
    } else {
        R.ahead_cap[w] = max(R.ahead_cap[w] * 3l / 4l, 2l)
        R.ahead_late++
    }
}

//! MoeGpuStreamAheadFn: the stack's experts land in the cache ring ahead of its window, each a run of its own stamped as the
//! running window's - the window after this one still finds it spared. An expert the host's cache does not hold is passed over
def cud_ring_ahead(woff1 : int64; f1 : int; experts : int const?; n : int64; budget : int64; width : int; var landed : int?) : int64 {
    cud_bind()
    return 0l if (!g_cring.on || budget <= 0l)
    let g = stream_group_of(woff1, f1)
    return 0l if (g < 0)
    var R & = unsafe(g_cring)
    let w = clamp(width, 0, 15)
    if (R.ahead_cap[w] <= 0l) {
        R.ahead_cap[w] = CXF_AHEAD_START
    }
    let room = min(budget, R.ahead_cap[w])
    var took = 0l
    var stop = n
    for (i in range64(n)) {
        if (took >= room) {
            stop = i
            break
        }
        let e = int64(unsafe(experts[i]))
        continue if (R.run_of[g * int(R.nexp) + int(e)] >= 0)
        var held = true
        for (k in range(3)) {
            held = held && stream_slot(g * 3 + k, e).present
        }
        continue if (!held)
        cring_land(g, e, 1l)
        unsafe(landed[took]) = int(e)
        took++
    }
    R.ahead += took
    if (took > 0l) {
        cuda_event_record(R.ev_ahead, g_cud.copy.stream)
        R.ahead_width = w
    }
    R.ahead_rest |> clear()
    if (g_env_gpu.gpu_pf_ahead_more != 0l) {
        R.ahead_rest |> reserve(n - stop)
        for (i in range64(stop, n)) {
            R.ahead_rest |> push(unsafe(experts[i]))
        }
        R.ahead_rest_g = g
        R.ahead_rest_room = budget - took
        R.ahead_rest_w = w
    }
    return took
}

//! DASLLAMA_GPU_PF_AHEAD_MORE: the second batch a layer lands ahead - the candidates its first batch did not reach - queued
//! by the caller right after the layer before's sums went up: it rides the link while the layer's attention and router
//! run, and `cud_ring_ahead_cut_judge` sizes it by when it ended against when the layer's rows and logits were ready
def cud_ring_ahead_more {
    return if (!g_cring.on || empty(g_cring.ahead_rest))
    cud_bind()
    var R & = unsafe(g_cring)
    let t_issue = ref_time_ticks()
    let g = R.ahead_rest_g
    let w = R.ahead_rest_w
    if (R.ahead_b_cap[w] <= 0l) {
        R.ahead_b_cap[w] = CXF_AHEAD_START
    }
    let room = min(R.ahead_rest_room, R.ahead_b_cap[w])
    var took = 0l
    for (e32 in R.ahead_rest) {
        break if (took >= room)
        let e = int64(e32)
        continue if (R.run_of[g * int(R.nexp) + int(e)] >= 0)
        var held = true
        for (k in range(3)) {
            held = held && stream_slot(g * 3 + k, e).present
        }
        continue if (!held)
        cring_land(g, e, 1l)
        took++
    }
    R.ahead_rest |> clear()
    R.ahead += took
    if (took > 0l) {
        cuda_event_record(R.ev_ahead_b, g_cud.copy.stream)
        R.ahead_b_width = w
    }
    R.ahead_b_took = took
    R.ahead_b_issue_us = get_time_nsec(t_issue) / 1000l
}

let private CXF_LAND_MS = 0.17   //! an expert's landing on the link, about: the step the measured slack is counted in

//! the compute stream's mark where a window's rows and logits are ready to cross, behind everything queued on `s`: the
//! second batch landed ahead is sized against it
def cud_ring_ahead_cut_mark(var s : void?) {
    return if (!g_cring.on || g_cring.ahead_b_width < 0)
    cuda_event_record(g_cring.ev_cut, s)
    g_cring.cut_marked = true
}

[arch(at="../ARCHITECTURE_GPU_CUDA_RING.md#ring-landing-ahead")]
def cud_ring_ahead_cut_judge {
    var R & = unsafe(g_cring)
    return if (!R.on || R.ahead_b_width < 0 || !R.cut_marked)
    let w = R.ahead_b_width
    R.ahead_b_width = -1
    R.cut_marked = false
    var ms = 0.0
    if (cuEventElapsedTime(ms, R.ev_cut, R.ev_ahead_b) != 0) {   // a mark not passed yet: the batch is still on the link
        R.ahead_b_cap[w] = max(R.ahead_b_cap[w] * 3l / 4l, 2l)
        R.ahead_late++
        return
    }
    let step = int64(abs(ms) / CXF_LAND_MS)
    if (ms > 0.0) {
        R.ahead_b_cap[w] = max(R.ahead_b_cap[w] - max(step, 1l), 2l)
        R.ahead_late++
    } else {
        R.ahead_b_cap[w] = min(R.ahead_b_cap[w] + max(step / 2l, 1l), 256l)
    }
    R.ahead_b_slack_ms += ms
    R.ahead_b_judged++
    if (g_env_gpu.gpu_prof) {
        to_log(LOG_INFO, "cut_judge w{w}: the second batch ended {ms} ms after the reads were ready, cap {R.ahead_b_cap[w]}; its {R.ahead_b_took} experts were queued in {R.ahead_b_issue_us} us\n")   // nolint:PERF026,PERF028,LINT019 - gpu_prof-gated report leg
    }
}

//! the second batch's judgements since the load and the sum of their measured times, ms (negative = the batch ended before
//! the reads were ready), and the caps it stands at
def cud_ring_ahead_more_stats : tuple<judged : int64; ms : float; cap : int64[16]> => (judged = g_cring.ahead_b_judged, ms = g_cring.ahead_b_slack_ms, cap = g_cring.ahead_b_cap)

//! the caps the landing ahead has settled on, a window width (log2 rows) each, and the batches it found late
def cud_ring_ahead_caps : tuple<cap : int64[16]; late : int64> => (cap = g_cring.ahead_cap, late = g_cring.ahead_late)

//! the copy stream's mark behind the window's landings, the device stream waiting it - unless every landing of group `g` was
//! queued ahead of the mark it last waited: a mark set now would stand behind whatever the copy stream took since, the next
//! group's whole stack where a window's short tail runs the layer its full window just ran
def private cring_landed(g : int) {
    return if (g_cring.land_seq[g] <= g_cring.waited_seq)
    g_cring.waited_seq = g_cring.lands
    cuda_event_record(g_cring.ev_land, g_cud.copy.stream)
    panic("dasLLAMA cuda stream: the device stream's wait on the ring's landings did not queue ({cuda_last_error()})") if (!cuda_stream_wait_event(g_cud.stream, g_cring.ev_land))
}

//! a per-expert bundle's stream regions [r_lo, r_hi) are in the ring, the ones not there landing
def private cring_assign(r_lo, r_hi : int64) {
    let m & = unsafe(g_cxf.m)
    let base = g_stream_stacks[m.g * 3].base
    for (r in range64(max(r_lo, m.npool), r_hi)) {
        cring_ensure(m.g, (unsafe(m.offs1[r * 3l]) - base) / m.ege)
    }
}

//! the bundle's runs are read by the chain on entry `j` at push `pushed`
def private cring_read_bundle(r_lo, r_hi : int64; j : int; pushed : int64) {
    let m & = unsafe(g_cxf.m)
    let base = g_stream_stacks[m.g * 3].base   // nolint:LINT021 - a byte offset: the subtraction and divide under int() need 64 bits
    for (r in range64(max(r_lo, m.npool), r_hi)) {
        var run & = unsafe(g_cring.runs[g_cring.run_of[m.g * int(g_cring.nexp) + int((unsafe(m.offs1[r * 3l]) - base) / m.ege)]])
        run.rd = CxfRead.bundle
        run.rd_i = j
        run.rd_gen = pushed
    }
}

//! the whole-layer chain just queued on the device stream reads the runs of group `g`'s `nregions` regions: its end event
def private cring_read_layer(g : int; offs1 : int64 const?; nregions, ege : int64) {
    var R & = unsafe(g_cring)
    let i = R.reader_at
    R.reader_at = (R.reader_at + 1) % CXF_RING_READERS
    R.reader_gen[i]++
    cuda_event_record(R.readers[i], g_cud.stream)
    let base = g_stream_stacks[g * 3].base   // nolint:LINT021 - a byte offset: the subtraction and divide under int() need 64 bits
    for (r in range64(nregions)) {
        var run & = unsafe(R.runs[R.run_of[g * int(R.nexp) + int((unsafe(offs1[r * 3l]) - base) / ege)]])
        run.rd = CxfRead.layer
        run.rd_i = i
        run.rd_gen = R.reader_gen[i]
    }
}

//! the stream slots, made at the first streamed window (the caller holds it to that window): the carve's count, each the caps
//! the stacks ask; a load that sweeps makes the cache ring in their place, and one empty slot
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#stream-slot-ring")]
def private cxf_slots {
    let ringed = moe_gpu_stream_sweep()
    let nslots = ringed ? 1 : cud_stream_slot_count()
    let cap = ringed ? (gu_wq = 0l, gu_ws = 0l, dn_wq = 0l, dn_ws = 0l) : stream_slot_caps()
    let slot_bytes = 2l * (cap.gu_wq + cap.gu_ws) + cap.dn_wq + cap.dn_ws
    let need = moe_gpu_stream_need()
    if (need > 0l && slot_bytes > need) {
        panic("dasLLAMA cuda stream: a stream slot ({slot_bytes} bytes) exceeds the carved stream reserve ({need})")
    }
    if (ringed) {
        cring_make(need * CXF_RING_CARVE_PCT / 100l)
    }
    assert(CUD_XF_AHEAD * XF_BUNDLE <= MOE_GPU_LAND_EXPERTS,
        "dasLLAMA cuda stream: the ring holds fewer experts than the chain keeps in flight - a position would be reused under a chain still reading it")
    g_cxf.slots |> reserve(nslots)
    for (_i in range(nslots)) {
        var sl = CxfSlot()
        for (k in range(3)) {
            let q = k == 2 ? cap.dn_wq : cap.gu_wq
            let s = k == 2 ? cap.dn_ws : cap.gu_ws
            sl.wq[k] = cxf_dev(max(q, 64l))
            sl.ws[k] = cxf_dev(max(s, CXF_WS_FLOOR))
            sl.qcap[k] = q
            sl.scap[k] = s
        }
        sl.ev = cuda_event_create_untimed()
        sl.rd = cuda_event_create_untimed()
        g_cxf.slots |> emplace(sl)
    }
    let ring = max(moe_gpu_stream_ring_experts(), 1l)
    g_cxf.land_entry |> clear()
    g_cxf.land_entry |> resize(ring)
    g_cxf.land_push |> clear()
    g_cxf.land_push |> resize(ring)
    for (i in range64(ring)) {
        g_cxf.land_entry[i] = -1
    }
    g_cxf.land_at = 0l
    cuda_event_record(g_cxf.ev_last, g_cud.stream)   // the slots' clears ride the compute stream: the copy stream's first fills wait them out
    panic("dasLLAMA cuda stream: the copy stream's wait on the slots' clears did not queue ({cuda_last_error()})") if (!cuda_stream_wait_event(g_cud.copy.stream, g_cxf.ev_last))
    let form = ringed ? "the cache ring" : (moe_gpu_stream_ring() ? "a ring of {ring} experts" : "a whole layer")
    to_log(LOG_INFO, "dasLLAMA cuda stream: streamed prefill engaged ({length(g_stream_stacks) / 3} layers, slot {slot_bytes} bytes x {nslots}, {form})\n")
}

//! the ring entries, once a model: each its three events, and its chunk rows' grid entries and row experts with their pinned staging
[cold_path]
def private cxf_entries_make {
    let cap = g_cxf.cap
    g_cxf.entries |> reserve(XF_RING)
    for (_i in range(XF_RING)) {
        var e = CxfEntry()
        e.sched_host |> resize(3)
        e.ev_c = cuda_event_create_untimed()
        e.ev_x = cuda_event_create_untimed()
        e.ev_s = cuda_event_create_untimed()
        e.bkt_dev = cxf_dev((cap * 4l + TILE_READ_SLACK) * 4l)   // the whole-layer rail's row map carries a tile's read slack past the chunk; the one-launch combine's lists ride behind a bundle's rows, three words a row at most
        e.bkt_host = cxf_host((cap * 4l + TILE_READ_SLACK) * 4l)
        e.rex_dev = cxf_dev(cap * 4l)
        e.rex_host = cxf_host(cap * 4l)
        g_cxf.entries |> emplace(e)
    }
    to_log(LOG_INFO, "dasLLAMA cuda stream: per-expert streamed chain engaged (ring {XF_RING}, the copy stream)\n")
}

//! entry `e`'s three schedule planes remade at `words` words, its last chain waited out first
[cold_path]
def private cxf_entry_regrow(var e : CxfEntry; words : int64) {
    if (e.pushed >= 0l) {
        cuda_event_synchronize(e.ev_c)
    }
    for (k in range(3)) {
        cuda_mem_free(e.sched[k])
        cuda_mem_free_host(e.sched_host[k])
        e.sched[k] = cxf_dev(words * 4l)
        e.sched_host[k] = cxf_host(words * 4l)
    }
    e.sched_words = words
}

//! the ring entries hold a schedule of `nreg_max` regions over the chunk cap: made on the first window, a plane regrown where the
//! schedule outgrew it
def private cxf_entries(nreg_max : int64) {
    if (empty(g_cxf.entries)) {
        cxf_entries_make()
    }
    let wtiles = (max(g_cxf.n, g_cxf.nfe) + 127l) / 128l
    let words = 4l * nreg_max + ((g_cxf.cap + 31l) / 32l + nreg_max) * wtiles
    for (e in g_cxf.entries) {
        if (e.sched_words < words) {
            cxf_entry_regrow(e, words)
        }
    }
}

//! the cm2 tile column for `cnt` rows of a `d`-row plane in `fmt`: the s column alone where the stamps skip the others, else the card's pick
def private cxf_tc(fmt : int; d, cnt : int64) : int64 =>
    cud_cm2_s_only(fmt) ? 32l : cm2_wave_col(d, cnt, int64(g_cud.sm_count), 2l * int64(g_cud.sm_count))

def private cxf_tc_key(tc : int64) : int => tc == 256l ? CUD_CM2_TC_L : (tc == 128l ? CUD_CM2_TC_M : CUD_CM2_TC_S)

//! a plane's schedule over `nb` regions into entry `e`'s plane `k`: 4-word records [wblk, row0, cnt, wg0] then the per-workgroup
//! map; `wblk` the region's block base (`blks[i]`), `row0` its chunk-local row base, `cnt` its rows. Returns the workgroup count
//! and the column; the records and the map are staged in pinned memory and copied on the device stream
def private cxf_sched(var e : CxfEntry; k : int; fmt : int; d : int64; blks, row0s, cnts : array<int64>; nb : int64; mmq : bool = false) : tuple<wgs : int64; tc : int64> {
    var rows = 0l
    for (c in cnts) {
        rows += c
    }
    let tc = mmq ? 128l : cxf_tc(fmt, d, nb > 0l ? rows / nb : 1l)   // an MMQ expert leaf's tile is 128 token rows
    let wg = sched_regions(unsafe(reinterpret<uint?>(e.sched_host[k])), blks, row0s, cnts, tc, (d + 127l) / 128l)
    let map_off = nb * 4l
    if (map_off + wg > e.sched_words) {
        panic("dasLLAMA cuda stream: a schedule of {nb} regions and {wg} workgroups passes its plane ({e.sched_words} words)")
    }
    cud_up(e.sched[k], e.sched_host[k], (map_off + wg) * 4l)
    return (wgs = wg, tc = tc)
}

//! one plane's tiles over the schedule in entry `e`'s plane `k`: [wq, ws, schedule, x rows, y] at `n` x `d`
def private cxf_tiles(e : CxfEntry; k : int; fmt : int; wq, ws, xg, y : uint64; n, d : int64; sc : tuple<wgs : int64; tc : int64>) {
    return if (sc.wgs == 0l)
    var pc = BatchArgs(n = uint(n), d = uint(d), map_off = uint(g_cxf_nb[k] * 4l), ksplit = 0u)
    cud_cm2_enc(fmt, cxf_tc_key(sc.tc), g_cud.stream, fixed_array(wq, ws, e.sched[k], xg, y), pc, sc.wgs)
}

//! whether a site of format slot `fmt`, `n` wide over `d` weight rows, runs on its MMQ expert leaf: the knob on, a leaf stamped for
//! the format, the widths on the leaf's lattices (a superblock leaf's scale row is a superblock, every leaf steps a k128 and
//! owns 128 weight rows a tile)
def private cxf_site_mmq(fmt : int; n, d : int64) : bool
    => g_env_vulkan.cuda_mmq != 0l && d % 128l == 0l && n % (kq_sb(fmt) ? 256l : 128l) == 0l && cud_mmq_moe_ensure(fmt)

//! one plane's MMQ expert leaf over the schedule in entry `e`'s plane `k`: the Q8_0 rows `xq` and their scales `xs`, read through
//! the entry's row map where the leaf is a mapped one
def private cxf_tiles_mmq(e : CxfEntry; k : int; fmt : int; wq, ws, xq, xs, y : uint64; n, d : int64; sc : tuple<wgs : int64; tc : int64>) {
    return if (sc.wgs == 0l)
    var pc = MmqArgs(n = uint(n), d = uint(d), map_off = uint(g_cxf_nb[k] * 4l))
    cud_mmq_moe_enc(fmt, g_cud.stream, fixed_array(wq, ws, xq, xs, y, e.sched[k], e.bkt_dev), pc, sc.wgs)
}

//! the chunk's row map into entry `e`: bucket row `b` of [r0, r1) -> the position whose slot it is, off the window's slot map;
//! a tile's read slack past the chunk reads position 0
def private cxf_row_map(var e : CxfEntry; nk, npos, r0, r1 : int64) {
    let k = nk / npos   // nolint:LINT021 - divides the 64-bit loop index `i`; only the quotient narrows
    unsafe {
        var bk = reinterpret<uint?>(e.bkt_host)
        let inv = reinterpret<uint const?>(g_cxf.inv_stage)
        for (i in range64(nk)) {
            let b = int64(inv[i])
            if (b >= r0 && b < r1) {
                bk[b - r0] = uint(i / k)
            }
        }
        for (b in range64(r1 - r0, r1 - r0 + TILE_READ_SLACK)) {
            bk[b] = 0u
        }
    }
    cud_up(e.bkt_dev, e.bkt_host, (r1 - r0 + TILE_READ_SLACK) * 4l)
}

//! the window's rows into Q8_0 blocks, once a layer: every MMQ gate and up leaf of the layer's chunks reads them
def private cxf_quant_window(npos, n : int64) {
    var pcq = RqArgs(inbase = 0u, nblk = uint(npos * n / Q8_BLOCK_ELEMS), lo = 0.0, hi = 0.0)
    enc_cls_dn_rq(g_cud.stream, fixed_array(cxf_window_rows(), g_cxf.xq, g_cxf.xs), pcq, rq_wgs(false, npos * n))
}

var private g_cxf_nb : int64[3]   //! the last schedule's region count a plane: its map's word offset

//! the slot holding group `g`, or -1
def private cxf_slot_of(g : int) : int {
    for (i in range(length(g_cxf.slots))) {
        return i if (g_cxf.slots[i].group == g)
    }
    return -1
}

//! group `g`'s three whole stacks onto slot `si` on the copy stream; the slot's event marks the landing
def private cxf_copy_group(si, g : int) {
    verify(!moe_gpu_stream_ring(), "dasLLAMA cuda stream: the streamed slot is the chain's ring of experts - a whole layer's copy has no room in it")
    var sl & = unsafe(g_cxf.slots[si])
    if (sl.read) {
        panic("dasLLAMA cuda stream: the slot's wait on its last reader did not queue ({cuda_last_error()})") if (!cuda_stream_wait_event(g_cud.copy.stream, sl.rd))
    } elif (sl.group >= 0) {   // a per-expert chain's fills: its window's close stands for its reads
        panic("dasLLAMA cuda stream: the slot's wait on the last window did not queue ({cuda_last_error()})") if (!cuda_stream_wait_event(g_cud.copy.stream, g_cxf.ev_last))
    }
    for (k in range(3)) {
        let ss & = unsafe(g_stream_stacks[g * 3 + k])
        if (ss.slots < ss.nexp) {
            panic("dasLLAMA cuda stream: the whole-layer stream arm copies every expert of streamed stack {g * 3 + k}, and the expert cache holds {ss.slots} of {ss.nexp} - a partial cache serves the split chain alone (DASLLAMA_GPU_MOE_SPLIT=1)")
        }
        assert(ss.wqbytes <= sl.qcap[k] && ss.wsbytes <= max(sl.scap[k], CXF_WS_FLOOR), "dasLLAMA cuda stream: a streamed stack passes its slot's capacity")
        cuda_memcpy_htod(sl.wq[k], ss.hwq.mapped, uint64(ss.wqbytes), g_cud.copy.stream)
        if (ss.wsbytes > 0l) {
            cuda_memcpy_htod(sl.ws[k], ss.hws.mapped, uint64(ss.wsbytes), g_cud.copy.stream)
        }
    }
    cuda_event_record(sl.ev, g_cud.copy.stream)
    sl.group = g
}

//! group `g` bound for a window: its slot filled where it is not, the device stream waiting the fill
def private cxf_group_bind(g : int; f3, f2 : int) : int {
    assert(g_stream_stacks[g * 3 + 1].fmt == f3 && g_stream_stacks[g * 3 + 2].fmt == f2, "dasLLAMA cuda stream: streamed group format mismatch")
    if (empty(g_cxf.slots)) {
        cxf_slots()
    }
    var si = cxf_slot_of(g)
    if (si < 0) {
        si = g % length(g_cxf.slots)
        cxf_copy_group(si, g)
    }
    panic("dasLLAMA cuda stream: the compute stream's wait on the slot's fill did not queue ({cuda_last_error()})") if (!cuda_stream_wait_event(g_cud.stream, g_cxf.slots[si].ev))
    return si
}

//! the next group runs descending while the prompt runs ascending: its copy on the other slot while this one computes
def private cxf_group_prefetch(g : int) {
    let nslots = length(g_cxf.slots)
    if (nslots > 1 && g > 0 && g_cxf.slots[(g - 1) % nslots].group != g - 1) {
        cxf_copy_group((g - 1) % nslots, g - 1)
    }
}

//! the stream group a gate offset belongs to; a region no streamed stack holds is a panic
def private cxf_group_of(offs1 : int64 const?; f1 : int) : int {
    let w0 = unsafe(offs1[0])
    let g = stream_group_at(w0, f1)
    if (g < 0) {
        panic("dasLLAMA cuda stream: dispatch against a region no streamed stack holds (fmt {f1} element offset {w0})")
    }
    return g
}

//! the window staged: the x rows, the weights and the map in pinned memory, the chain planes sized
def private cxf_prepare(xp : float const?; wp : float const?; invp : uint const?; n, nfe, nrows, npos : int64) {
    assert(npos > 0l && nrows % npos == 0l, "dasLLAMA cuda stream: the chain serves the combined form only")
    assert(nrows * 4l <= COMB_WI_BYTES && npos * n * 4l <= CXF_Y_BYTES, "dasLLAMA cuda stream: combined output exceeds capacity")
    cxf_planes(n, nfe, npos, nrows)
    unsafe {
        if (g_cxf.dev_x == 0ul) {
            par_memcpy(g_cxf.x_stage, reinterpret<void?>(xp), npos * n * 4l)
        }
        par_memcpy(g_cxf.w_stage, reinterpret<void?>(wp), nrows * 4l)
        par_memcpy(g_cxf.inv_stage, reinterpret<void?>(invp), nrows * 4l)
    }
}

//! the window's rows, weights and map onto the device, the accumulator zeroed - the first launch of a window
def private cxf_land_window(nk, npos, n : int64) {
    var s = g_cud.stream
    if (g_cxf.dev_x == 0ul) {
        cuda_memcpy_htod(g_cxf.xf_dev, g_cxf.x_stage, uint64(npos * n * 4l), s)
    }
    cud_up(g_cxf.w_dev, g_cxf.w_stage, nk * 4l)
    cud_up(g_cxf.inv_dev, g_cxf.inv_stage, nk * 4l)
    cuda_memset_d8(g_cxf.acc, 0u8, uint64(npos * n * 4l), s)
}

var private @scratch g_cxf_rb1 : array<int64>   //! a schedule's region lists: block bases a plane, the kept regions' indices, chunk-local row bases, counts
var private @scratch g_cxf_rb3 : array<int64>
var private @scratch g_cxf_rb2 : array<int64>
var private @scratch g_cxf_reg : array<int64>
var private @scratch g_cxf_row0 : array<int64>
var private @scratch g_cxf_cnt : array<int64>

var private g_cxf_pcur : array<uint>     //! the one-launch combine's cursor a window position: zero between bundles
var private g_cxf_upos : array<uint>     //! ... and the positions a bundle reaches, in the order its rows reach them

//! the one-launch combine's lists behind entry `e`'s `rows` grid entries: a (first index word, rows) pair a position the
//! bundle reaches, then each position's chunk rows in chunk order. Returns the positions and the plane's words in all
def private cxf_pos_lists(var e : CxfEntry; rows, k, npos : int64) : tuple<nu : int64; words : int64> {
    if (long_length(g_cxf_pcur) < npos) {
        g_cxf_pcur |> resize(npos)
    }
    g_cxf_upos |> clear()
    unsafe {
        var gl = reinterpret<uint?>(e.bkt_host)
        let uk = uint(k)
        for (b in range64(rows)) {
            let p = gl[b] / uk
            if (g_cxf_pcur[p] == 0u) {
                g_cxf_upos |> push(p)
            }
            g_cxf_pcur[p]++
        }
        let nu = long_length(g_cxf_upos)
        var off = uint(rows + nu * 2l)
        for (u in range64(nu)) {
            let p = g_cxf_upos[u]
            let cnt = g_cxf_pcur[p]
            gl[rows + u * 2l] = off
            gl[rows + u * 2l + 1l] = cnt
            g_cxf_pcur[p] = off
            off += cnt
        }
        for (b in range64(rows)) {
            let p = gl[b] / uk
            gl[int64(g_cxf_pcur[p])] = uint(b)
            g_cxf_pcur[p]++
        }
        for (p in g_cxf_upos) {
            g_cxf_pcur[p] = 0u
        }
        return (nu = nu, words = int64(off))
    }
}

//! the block lists emptied, room for `n` regions (`sched_clip` empties the other three)
def private cxf_lists_begin(n : int64) {
    g_cxf_rb1 |> clear()
    g_cxf_rb3 |> clear()
    g_cxf_rb2 |> clear()
    g_cxf_row0 |> clear()
    g_cxf_cnt |> clear()
    g_cxf_rb1 |> reserve(n)
    g_cxf_rb3 |> reserve(n)
    g_cxf_rb2 |> reserve(n)
    g_cxf_row0 |> reserve(n)
    g_cxf_cnt |> reserve(n)
}

//! whether a layer's gate and up sites both run on their MMQ expert leaves, mapped ones: the two share the window's Q8_0 rows
def private cxf_gu_mmq(f1, f3 : int; n, nfe : int64) : bool
    => cxf_site_mmq(f1, n, nfe) && cxf_site_mmq(f3, n, nfe) && cud_mmq_moe_mapped(f1) && cud_mmq_moe_mapped(f3)

//! whether a layer's down site runs on its MMQ expert leaf: an unmapped leaf over the chunk's hidden rows, an unbiased act
def private cxf_dn_mmq(f2 : int; n, nfe : int64) : bool
    => moe_gpu_ffn_form().bias_off < 0l && cxf_site_mmq(f2, nfe, n) && !cud_mmq_moe_mapped(f2)

//! one chunk [r0, r1) of the window form over the slot: the window gather, the three schedules over the regions clipped to the
//! chunk, the tiles, the act, the combine
def private cxf_chunk(si : int; g : int; offs1 : int64 const?; offs3 : int64 const?; offs2 : int64 const?; nregions : int64; n, nfe, nk, npos, r0, r1, ci : int64; f1, f3, f2 : int; is_gelu : bool) {
    var s = g_cud.stream
    let ringed = g_cring.on
    let pl = ringed ? cring_planes(g) : CxfPool(wq = g_cxf.slots[si].wq, ws = g_cxf.slots[si].ws)
    let nent = long_length(g_cxf.entries)
    var e & = unsafe(g_cxf.entries[ci % nent])   // a chunk its own entry: its pinned staging stays until the copies off it landed
    if (ci >= nent) {
        panic("dasLLAMA cuda stream: the chunk's staged copies did not land ({cuda_last_error()})") if (!cuda_event_synchronize(e.ev_s))
    }
    cxf_lists_begin(nregions)
    sched_clip(offs1, nregions, r0, r1, g_cxf_reg, g_cxf_row0, g_cxf_cnt)
    let ege = n * nfe   // nolint:LINT021 — the expert index is plane-offset (64-bit) math, narrowed once to the device word
    unsafe {
        var rx = reinterpret<uint?>(e.rex_host)
        for (r, b0, cnt in g_cxf_reg, g_cxf_row0, g_cxf_cnt) {
            let ex = uint((offs1[r * 3l] - g_stream_stacks[g * 3].base) / ege)
            for (b in range64(b0, b0 + cnt)) {
                rx[b] = ex
            }
            if (ringed) {   // where the expert stands in the ring, which the caller ensured
                g_cxf_rb1 |> push(cring_blk(g, int64(ex), 0))
                g_cxf_rb3 |> push(cring_blk(g, int64(ex), 1))
                g_cxf_rb2 |> push(cring_blk(g, int64(ex), 2))
            } else {
                g_cxf_rb1 |> push((offs1[r * 3l] - g_stream_stacks[g * 3].base) / kq_unit(f1))
                g_cxf_rb3 |> push((offs3[r * 3l] - g_stream_stacks[g * 3 + 1].base) / kq_unit(f3))
                g_cxf_rb2 |> push((offs2[r * 3l] - g_stream_stacks[g * 3 + 2].base) / kq_unit(f2))
            }
        }
    }
    let nb = long_length(g_cxf_cnt)
    let rows = r1 - r0
    let k = uint(nk / npos)
    let gu8 = cxf_gu_mmq(f1, f3, n, nfe)
    let dn8 = cxf_dn_mmq(f2, n, nfe)
    if (gu8) {   // the gate and up leaves read the window's Q8_0 rows where they stand: the chunk's row map, no gather
        cxf_row_map(e, nk, npos, r0, r1)
    } else {
        var pcg = GatherArgs(n = uint(n), k = k, r0 = uint(r0), r1 = uint(r1))
        enc_moe_gather_f16_cls(s, fixed_array(cxf_window_rows(), g_cxf.inv_dev, g_cxf.xg), pcg, nk)
    }
    g_cxf_nb[0] = nb
    g_cxf_nb[1] = nb
    g_cxf_nb[2] = nb
    let sc1 = cxf_sched(e, 0, f1, nfe, g_cxf_rb1, g_cxf_row0, g_cxf_cnt, nb, gu8)
    let sc3 = cxf_sched(e, 1, f3, nfe, g_cxf_rb3, g_cxf_row0, g_cxf_cnt, nb, gu8)
    let sc2 = cxf_sched(e, 2, f2, n, g_cxf_rb2, g_cxf_row0, g_cxf_cnt, nb, dn8)
    if (gu8) {
        cxf_tiles_mmq(e, 0, f1, pl.wq[0], pl.ws[0], g_cxf.xq, g_cxf.xs, g_cxf.y1, n, nfe, sc1)
        cxf_tiles_mmq(e, 1, f3, pl.wq[1], pl.ws[1], g_cxf.xq, g_cxf.xs, g_cxf.y2, n, nfe, sc3)
    } else {
        cxf_tiles(e, 0, f1, pl.wq[0], pl.ws[0], g_cxf.xg, g_cxf.y1, n, nfe, sc1)
        cxf_tiles(e, 1, f3, pl.wq[1], pl.ws[1], g_cxf.xg, g_cxf.y2, n, nfe, sc3)
    }
    if (dn8) {
        var pca = ffn_form_act(rows * nfe, nfe, is_gelu)
        pca.nblk = uint(rows * nfe / Q8_BLOCK_ELEMS)
        cud_actrq_enc(s, fixed_array(g_cxf.y1, g_cxf.y2, g_cxf.hq, g_cxf.hs), false, pca, rows * nfe)
        cxf_tiles_mmq(e, 2, f2, pl.wq[2], pl.ws[2], g_cxf.hq, g_cxf.hs, g_cxf.ydn, nfe, n, sc2)
    } else {
        cxf_act(e, rows, nfe, is_gelu)
        cxf_tiles(e, 2, f2, pl.wq[2], pl.ws[2], g_cxf.hf, g_cxf.ydn, nfe, n, sc2)
    }
    var pcc = GkMoeCombArgs(n = uint(n), k = k, r0 = uint(r0), r1 = uint(r1))
    enc_combine_cls(s, fixed_array(g_cxf.acc, g_cxf.inv_dev, g_cxf.w_dev, g_cxf.ydn), pcc, npos)
    cuda_event_record(e.ev_s, s)
}

//! the accumulator out: the copy queued on the device stream, the join's event after it
def private cxf_close_out(npos, n : int64) {
    if (g_cxf.dev_x == 0ul) {
        cuda_memcpy_dtoh(g_cxf.out_stage, g_cxf.acc, uint64(npos * n * 4l), g_cud.stream)
    }
    cuda_event_record(g_cxf.ev_last, g_cud.stream)
}

//! MoeGpuFfnXfFn: the whole-layer rail - the group bound to a slot (its copy, or the prefetch's), the window chain over it chunk
//! by chunk, each waited, the next group's copy queued behind
[arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#streamed-layer-split")]
def cud_moe_ffn_xf(var goutp : float?; offs1 : int64 const?; offs3 : int64 const?; offs2 : int64 const?; nregions : int64; xp : float const?; wp : float const?; invp : uint const?; n, nfe, nrows, npos : int64; f1, f3, f2 : int; is_gelu : bool) {
    cud_bind()
    assert(!g_cxf.pending, "dasLLAMA cuda stream: a chain opened while one is in flight")
    let t0 = ref_time_ticks()
    let g = cxf_group_of(offs1, f1)
    if (empty(g_cxf.slots)) {
        cxf_slots()
    }
    let ringed = g_cring.on
    let lands0 = g_cring.lands
    let copies0 = g_cring.copies
    if (ringed) {
        cring_window(g)
        cring_layer(g)
        cring_landed(g)
    }
    let cold = ringed ? g_cring.lands > lands0 : cxf_slot_of(g) < 0
    let si = ringed ? 0 : cxf_group_bind(g, f3, f2)
    cxf_prepare(xp, wp, invp, n, nfe, nrows, npos)
    cxf_entries(max(nregions, 1l))
    cxf_land_window(nrows, npos, n)
    if (cxf_gu_mmq(f1, f3, n, nfe)) {
        cxf_quant_window(npos, n)
    }
    let chunk = g_cxf.cap
    var r0 = 0l
    var ci = 0l
    while (r0 < nrows) {
        let r1 = min(r0 + chunk, nrows)
        cxf_chunk(si, g, offs1, offs3, offs2, nregions, n, nfe, nrows, npos, r0, r1, ci, f1, f3, f2, is_gelu)
        r0 = r1
        ci++
    }
    cxf_close_out(npos, n)
    if (ringed) {   // the next group's experts land, every one, while this chain computes
        cring_read_layer(g, offs1, nregions, n * nfe)
        if (g > 0) {
            cring_window(g - 1)
            cring_layer(g - 1)
        }
    } else {
        cuda_event_record(g_cxf.slots[si].rd, g_cud.stream)
        g_cxf.slots[si].read = true
    }
    g_cxf.pending = true
    g_cxf.per_expert = false
    g_cxf.empty = false
    g_cxf.pend_bytes = npos * n * 4l
    if (!ringed) {
        cxf_group_prefetch(g)
    }
    cud_moe_ffn_xf_join(goutp)
    g_cxf.windows++
    if (g_env_gpu.gpu_prof) {
        to_log(LOG_INFO, "cud_stream g{g} {cold ? "cold" : "warm"} {get_time_usec(t0)} us, {nregions} regions {nrows} rows, the ring landed {g_cring.lands - lands0} experts in {g_cring.copies - copies0} copies\n")   // nolint:PERF026,PERF028,LINT019 — gpu_prof-gated report leg
    }
}

//! MoeGpuFfnXfBeginFn: the ring form takes the per-expert chain whole (open, every bundle, close); the whole-layer rail queues
//! one chunk over the slot and returns, the join collecting
def cud_moe_ffn_xf_begin(offs1 : int64 const?; offs3 : int64 const?; offs2 : int64 const?; nregions : int64; xp : float const?; wp : float const?; invp : uint const?; n, nfe, nrows, npos : int64; f1, f3, f2 : int; is_gelu : bool) {
    cud_bind()
    assert(!g_cxf.pending, "dasLLAMA cuda stream: a chain begun while one is in flight")
    if (moe_gpu_stream_ring() || cxf_pool_on() || moe_gpu_stream_sweep()) {
        verify(cud_moe_ffn_xf_open(offs1, offs3, offs2, nregions, xp, wp, invp, n, nfe, nrows, npos, f1, f3, f2, is_gelu), "cud expert chain: the ring form opens over a streamed group")
        var r = 0l
        while (r < nregions) {
            let r_hi = cud_moe_ffn_xf_bundle_end(r, nregions)
            verify(cud_moe_ffn_xf_push(r, r_hi, true), "cud expert chain: a waited push always queues")
            r = r_hi
        }
        cud_moe_ffn_xf_close()
        return
    }
    let cap = cud_xf_chunk_rows(n, nfe)
    assert(nrows <= cap, "dasLLAMA cuda stream: the async chain serves one chunk")
    let g = cxf_group_of(offs1, f1)
    let si = cxf_group_bind(g, f3, f2)
    cxf_prepare(xp, wp, invp, n, nfe, nrows, npos)
    cxf_entries(max(nregions, 1l))
    cxf_land_window(nrows, npos, n)
    cxf_chunk(si, g, offs1, offs3, offs2, nregions, n, nfe, nrows, npos, 0l, nrows, 0l, f1, f3, f2, is_gelu)
    cxf_close_out(npos, n)
    cuda_event_record(g_cxf.slots[si].rd, g_cud.stream)
    g_cxf.slots[si].read = true
    g_cxf.pending = true
    g_cxf.per_expert = false
    g_cxf.empty = false
    g_cxf.pend_bytes = npos * n * 4l
    cxf_group_prefetch(g)
}

//! MoeGpuFfnXfJoinFn: the pending chain's copy-out waited and its combined rows handed out
def cud_moe_ffn_xf_join(var goutp : float?) {
    cud_bind()
    assert(g_cxf.pending, "dasLLAMA cuda stream: a join with nothing in flight")
    if (g_env_gpu.gpu_pf_ahead_judge == 0l) {
        cring_ahead_judge()
    }
    if (g_cxf.dev_x != 0ul) {   // the sums stay in the accumulator, read behind the chain on the device stream: nothing to wait, nothing to hand out
        verify(!g_cxf.empty, "dasLLAMA cuda stream: a window kept on the device pushed no expert")
    } elif (g_cxf.empty) {   // the window pushed no expert: its share of the rows is zero
        for (i in range64(g_cxf.pend_bytes / 4l)) {
            unsafe(goutp[i]) = 0.0
        }
    } else {
        if (!cuda_event_synchronize(g_cxf.ev_last)) {
            panic("dasLLAMA cuda stream: the chain did not complete: {cuda_last_error()}")
        }
        par_memcpy(unsafe(reinterpret<void?>(goutp)), g_cxf.out_stage, g_cxf.pend_bytes)
    }
    g_cxf.pending = false
    g_cxf.per_expert = false
}

def private cxf_pool_on : bool => g_cxf.pool_copies != null

//! MoeGpuXfPoolWindowFn: the next window's first `npool` regions on layer `l`'s pool, copies sourced off the group holding `woff1`
def cud_xf_pool_window(copies : int const?; npool, l, woff1 : int64; fmt1 : int) {
    cud_bind()
    g_cxf.pool_copies = copies
    g_cxf.pool_n = copies == null ? 0l : npool
    g_cxf.pool_g = copies == null ? -1 : stream_group_of(woff1, fmt1)
    g_cxf.pool_l = l
    if (copies != null && g_cxf.pool_g < 0) {
        panic("dasLLAMA cuda stream: the pool window names a layer at {woff1} (fmt {fmt1}) with no streamed stack to copy from")
    }
}

let private XF_CLAIM_PAIRS = 4096l   //! the claim block's bundles: far past the bundles of a window in flight

//! whether the opened window's bundles carry a claim: the knob, on a window whose sums the host waits for
def private cxf_claims : bool => g_env_gpu.gpu_pf_steal != 0l && g_cxf.dev_x == 0ul

//! MoeGpuFfnXfStealFn: the last bundle pushed that the host has not asked for and the device has not answered - the host's
//! ask stored, its regions handed back; lo = -1 where the device reached it or no bundle is left
def cud_moe_ffn_xf_steal : tuple<lo : int64; hi : int64> {
    let p = g_cxf.m.pushed - 1l - g_cxf.stolen
    return (lo = -1l, hi = -1l) if (!g_cxf.m.on || !cxf_claims() || p < 0l)
    unsafe {
        var pair = g_cxf.claim_host + g_cxf.b_at[p] * 2l
        return (lo = -1l, hi = -1l) if (pair[1] != 0u)
        pair[0] = 1u
    }
    g_cxf.stolen++
    return (lo = g_cxf.b_lo[p], hi = g_cxf.b_hi[p])
}

let private XF_FRONT_FAR = 0x7fffffffu   //! the frontier word of a window no host lane has written: past every region

//! MoeGpuFfnXfWalkFn: the opened window's skip chain as the host's lanes read it - the mapped pairs, each pushed bundle's
//! pair index and regions, the frontier word, and the two answer words; `n` 0 where no bundle is queued
def cud_moe_ffn_xf_walk : MoeXfWalk {
    return MoeXfWalk() if (g_cxf.claim_host == null)
    let n = g_cxf.m.on && cxf_claims() ? long_length(g_cxf.b_at) : 0l
    unsafe {
        var wk = MoeXfWalk(pairs = g_cxf.claim_host, front = g_cxf.claim_host + XF_CLAIM_PAIRS * 2l, n = n, device = XF_CLAIM_DEVICE, host = XF_CLAIM_HOST)
        if (n > 0l) {
            wk.at = addr<int64 const?>(g_cxf.b_at[0])
            wk.lo = addr<int64 const?>(g_cxf.b_lo[0])
            wk.hi = addr<int64 const?>(g_cxf.b_hi[0])
            wk.lands = addr<bool const?>(g_cxf.b_lands[0])
        }
        return wk
    }
}

//! MoeGpuFfnXfStolenFn: after the join, whether the `i`-th bundle the host asked for (0 = the last pushed) stayed the host's
def cud_moe_ffn_xf_stolen_kept(i : int64) : bool {
    let p = g_cxf.m.pushed - 1l - i
    let answer = unsafe(g_cxf.claim_host[g_cxf.b_at[p] * 2l + 1l])
    if (answer != XF_CLAIM_HOST && answer != XF_CLAIM_DEVICE) {
        panic("dasLLAMA cuda stream: the device left bundle {p} of the window's skip chain unanswered ({answer})")
    }
    return answer == XF_CLAIM_HOST
}

//! MoeGpuFfnXfOpenFn: the window over group `g` (the pool window's, or the first region's) prepared: the slots, the chain planes,
//! the x rows staged; nothing queued until a push
[arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#streamed-layer-split")]
def cud_moe_ffn_xf_open(offs1 : int64 const?; offs3 : int64 const?; offs2 : int64 const?; nregions : int64; xp : float const?; wp : float const?; invp : uint const?; n, nfe, nrows, npos : int64; f1, f3, f2 : int; is_gelu : bool) : bool {
    cud_bind()
    return false if (!cxf_init())
    let g = cxf_pool_on() ? g_cxf.pool_g : stream_group_at(unsafe(offs1[0]), f1)
    return false if (g < 0)
    assert(!g_cxf.pending && !g_cxf.m.on, "dasLLAMA cuda stream: a chain opened while one is in flight")
    assert(nregions > 0l, "dasLLAMA cuda stream: the per-expert chain opens over no region")
    if (!g_cxf.said_split) {
        g_cxf.said_split = true
        to_log(LOG_INFO, "dasLLAMA cuda stream: streamed prefill split engaged (DASLLAMA_GPU_MOE_SPLIT=0 streams whole layers)\n")
    }
    assert(g_stream_stacks[g * 3 + 1].fmt == f3 && g_stream_stacks[g * 3 + 2].fmt == f2, "dasLLAMA cuda stream: streamed group format mismatch")
    if (empty(g_cxf.slots)) {
        cxf_slots()
    }
    let t0 = ref_time_ticks()
    let npool = cxf_pool_on() ? min(g_cxf.pool_n, nregions) : 0l
    verify(!moe_gpu_stream_ring() || cxf_pool_on(), "dasLLAMA cuda stream: the ring form opens a window with no copy list - every stream region names its expert through it")
    if (g_cring.on) {
        cring_window(g)
    } elif (npool < nregions) {
        g_cxf.slots[0].group = -1   // a partial fill: a later window never mistakes the slot for the whole group
    }
    cxf_prepare(xp, wp, invp, n, nfe, nrows, npos)
    cxf_entries(XF_BUNDLE)
    g_cxf_pos |> grow_resize(nregions)
    g_cxf_bkt |> grow_resize(nrows)
    for (gi in range64(nrows)) {
        g_cxf_bkt[int64(unsafe(invp[gi]))] = uint(gi)
    }
    let ege = nfe * n
    var exp_bytes = 0l
    for (k in range(3)) {
        let ss & = unsafe(g_stream_stacks[g * 3 + k])
        exp_bytes += (ss.wqbytes + ss.wsbytes) / (ss.elems / ege)
    }
    g_cxf.b_lo |> clear()
    g_cxf.b_hi |> clear()
    g_cxf.b_at |> clear()
    g_cxf.stolen = 0l
    g_cxf.b_lands |> clear()
    g_cxf.land_pushed = 0l
    g_cxf.land_done = 0l
    g_cxf.free_pushed = 0l
    g_cxf.out_queued = false
    if (g_env_gpu.gpu_pf_ahead_judge == 1l) {
        cring_ahead_judge()
    }
    g_cxf.host_pushed = 0l
    for (pu in g_cxf.push_us) {
        pu = 0.0
    }
    for (ru in g_cxf.rec_us) {
        ru = 0.0
    }
    if (cxf_claims() && g_cxf.claim_host == null) {
        let cm = cuda_mem_alloc_host_mapped(uint64((XF_CLAIM_PAIRS + 1l) * 8l))   // the bundles' pairs, then the host's frontier word
        if (cm.host == null) {
            panic("dasLLAMA cuda stream: the skip chain's mapped claim block did not allocate: {cuda_last_error()}")
        }
        g_cxf.claim_host = unsafe(reinterpret<uint?>(cm.host))
        g_cxf.claim_dev = cm.dev
    }
    if (g_cxf.claim_host != null) {
        unsafe(g_cxf.claim_host[XF_CLAIM_PAIRS * 2l]) = XF_FRONT_FAR
    }
    g_cxf.m = CxfMeet(on = true, g = g, npool = npool, offs1 = offs1, offs3 = offs3, offs2 = offs2, nregions = nregions, ege = ege, cap = g_cxf.cap,
        n = n, nfe = nfe, nk = nrows, npos = npos, is_gelu = is_gelu, f1 = f1, f3 = f3, f2 = f2, pushed = 0l, done = 0l, experts = 0l, t0 = t0, exp_bytes = exp_bytes)
    return true
}

var private @scratch @exact_size g_cxf_bkt : array<uint>    //! the opened window's bucket row -> grid entry (the slot map's inverse)
var private @scratch @exact_size g_cxf_pos : array<int64>   //! the ring form: the opened window's region -> its ring position

//! MoeGpuFfnXfBundleFn: the end of the bundle starting at region `r_lo` of the opened window
def cud_moe_ffn_xf_bundle_end(r_lo, r_max : int64) : int64 => xf_bundle_end(g_cxf.m, r_lo, r_max)

//! the ring form: regions [r_lo, r_hi) past the pool prefix take the next ring positions, the copy stream waiting the chain that
//! last read each position where that chain may still run
[arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#stream-slot-ring")]
def private cxf_assign_land(r_lo, r_hi : int64) {
    let m & = unsafe(g_cxf.m)
    let ring = moe_gpu_stream_ring_experts()
    for (r in range64(max(r_lo, m.npool), r_hi)) {
        let pos = g_cxf.land_at % ring
        g_cxf.land_at++
        g_cxf_pos[r] = pos
        let je = g_cxf.land_entry[pos]
        if (je >= 0 && g_cxf.entries[je].pushed == g_cxf.land_push[pos]) {
            panic("dasLLAMA cuda stream: the copy stream's wait on the ring entry's chain did not queue ({cuda_last_error()})") if (!cuda_stream_wait_event(g_cud.copy.stream, g_cxf.entries[je].ev_c))
        }
    }
}

//! the ring form: the bundle's positions read by the chain on entry `j` at push `pushed`
def private cxf_land_done(r_lo, r_hi : int64; j : int; pushed : int64) {
    let m & = unsafe(g_cxf.m)
    for (r in range64(max(r_lo, m.npool), r_hi)) {
        g_cxf.land_entry[g_cxf_pos[r]] = j
        g_cxf.land_push[g_cxf_pos[r]] = pushed
    }
}

//! expert `e` of group `g`'s three planes, the cache slot's bytes onto slot `dslot` of the planes `wq` / `ws` whose expert
//! stride is `blk[k]` blocks; an expert the cache does not hold is a panic naming `who`
def private cxf_expert_copy(g : int; e : int64; wq, ws : uint64[3]; blk : int64[3]; dslot : int64; who : string) {
    for (k in range(3)) {
        let sk = g * 3 + k
        let src = stream_slot(sk, e)
        if (!src.present) {
            panic("dasLLAMA cuda stream: {who} claimed expert {e} of streamed stack {sk}, which the expert cache does not hold - the window's fetch missed it")
        }
        let ss & = unsafe(g_stream_stacks[sk])
        let b = dev_block_bytes(kq_fmt_of_slot(ss.fmt))
        assert(ss.qlen == blk[k] * b.qsb, "dasLLAMA cuda stream: a destination slot and a streamed expert differ in bytes")
        unsafe {
            cuda_memcpy_htod(wq[k] + uint64(dslot * ss.qlen), reinterpret<void?>(src.q), uint64(ss.qlen), g_cud.copy.stream)
            if (ss.slen > 0l) {
                cuda_memcpy_htod(ws[k] + uint64(dslot * ss.slen), reinterpret<void?>(src.s), uint64(ss.slen), g_cud.copy.stream)
            }
        }
    }
}

//! the ring slot's expert stride a plane, in blocks
def private cxf_slot_blocks(g : int) : int64[3] {
    var blk : int64[3]
    for (k in range(3)) {
        let ss & = unsafe(g_stream_stacks[g * 3 + k])
        blk[k] = ss.qlen / dev_block_bytes(kq_fmt_of_slot(ss.fmt)).qsb
    }
    return blk
}

//! a bundle region's copy: into its pool slot for a pool region (none for a hit), onto the stream slot otherwise - at the region's
//! ring position under the ring form, at the expert's own index in a whole-layer slot
def private cxf_push_copy(r, base : int64; pool : CxfPool) {
    let m & = unsafe(g_cxf.m)
    if (r < m.npool) {
        let e = int64(unsafe(g_cxf.pool_copies[r]))
        if (e >= 0l) {
            let slot = (unsafe(m.offs1[r * 3l]) - g_cxf.pool_l * 3l) / m.ege
            cxf_expert_copy(m.g, e, pool.wq, pool.ws, pool.blk, slot, "the pool window")
        }
        return
    }
    return if (g_cring.on)   // the region's expert is in the ring, landed where it was not there (`cring_assign`)
    let e = (unsafe(m.offs1[r * 3l]) - base) / m.ege   // the expert off the live offset table: the meet rotates the regions after the window opened
    let sl & = unsafe(g_cxf.slots[0])
    cxf_expert_copy(m.g, e, sl.wq, sl.ws, cxf_slot_blocks(m.g), moe_gpu_stream_ring() ? g_cxf_pos[r] : e, "the expert chain")
}

//! the bundle's three region lists at chunk-local row bases (region after region) and its chunk rows' grid entries into entry `j`
def private cxf_bundle_lists(r_lo, r_hi : int64; var e : CxfEntry; pool : CxfPool; base_blk : int64[3]; host : bool = false) : int64 {
    let m & = unsafe(g_cxf.m)
    let nb = r_hi - r_lo
    cxf_lists_begin(nb)
    var rows = 0l
    let ring = moe_gpu_stream_ring()
    let pooled = r_lo < m.npool
    let base = g_stream_stacks[m.g * 3].base
    unsafe {
        var gl = reinterpret<uint?>(e.bkt_host)
        var rx = reinterpret<uint?>(e.rex_host)
        for (i in range64(nb)) {
            let r = r_lo + i
            let b0 = m.offs1[r * 3l + 1l]
            let cnt = m.offs1[r * 3l + 2l]
            let ex = uint(xf_region_expert(m, r, base))
            if (host) {   // the host's pinned cache: the expert at its slot of each stack's plane
                g_cxf_rb1 |> push(int64(g_stream_stacks[m.g * 3].slot_of[ex]) * base_blk[0])
                g_cxf_rb3 |> push(int64(g_stream_stacks[m.g * 3 + 1].slot_of[ex]) * base_blk[1])
                g_cxf_rb2 |> push(int64(g_stream_stacks[m.g * 3 + 2].slot_of[ex]) * base_blk[2])
            } elif (pooled) {
                let slot = (m.offs1[r * 3l] - g_cxf.pool_l * 3l) / m.ege
                g_cxf_rb1 |> push(slot * pool.blk[0])
                g_cxf_rb3 |> push(slot * pool.blk[1])
                g_cxf_rb2 |> push(slot * pool.blk[2])
            } elif (g_cring.on) {
                g_cxf_rb1 |> push(cring_blk(m.g, int64(ex), 0))
                g_cxf_rb3 |> push(cring_blk(m.g, int64(ex), 1))
                g_cxf_rb2 |> push(cring_blk(m.g, int64(ex), 2))
            } elif (ring) {
                g_cxf_rb1 |> push(g_cxf_pos[r] * base_blk[0])
                g_cxf_rb3 |> push(g_cxf_pos[r] * base_blk[1])
                g_cxf_rb2 |> push(g_cxf_pos[r] * base_blk[2])
            } else {
                g_cxf_rb1 |> push((m.offs1[r * 3l] - g_stream_stacks[m.g * 3].base) / kq_unit(m.f1))
                g_cxf_rb3 |> push((m.offs3[r * 3l] - g_stream_stacks[m.g * 3 + 1].base) / kq_unit(m.f3))
                g_cxf_rb2 |> push((m.offs2[r * 3l] - g_stream_stacks[m.g * 3 + 2].base) / kq_unit(m.f2))
            }
            g_cxf_row0 |> push(rows)
            g_cxf_cnt |> push(cnt)
            for (b in range64(cnt)) {
                gl[rows + b] = g_cxf_bkt[b0 + b]
                rx[rows + b] = ex
            }
            rows += cnt
        }
    }
    return rows
}

//! the chain's act over `rows` chunk rows into the f16 hidden plane under the routed form (`ffn_form_act`), and under a bias the
//! rows' experts (entry `e`'s row map) naming their gate and up bias rows off the resident driver's planes
def private cxf_act(e : CxfEntry; rows, nfe : int64; is_gelu : bool) {
    var s = g_cud.stream
    var pca = ffn_form_act(rows * nfe, nfe, is_gelu)
    pca.nblk = uint(rows * nfe / Q8_BLOCK_ELEMS)
    let wgs = (rows * nfe / 4l + 255l) / 256l
    if (pca.bias_on == 0u) {
        enc_actf16_cls(s, fixed_array(g_cxf.y1, g_cxf.y2, g_cxf.hf), pca, wgs)
        return
    }
    let bp = invoke(g_cxf_bias_planes)
    if (bp.gb == 0ul) {
        panic("dasLLAMA cuda stream: the routed form asks a biased act, and the resident driver holds no bias planes")
    }
    cud_up(e.rex_dev, e.rex_host, rows * 4l)
    enc_actf16_b_cls(s, fixed_array(g_cxf.y1, g_cxf.y2, g_cxf.hf, bp.gb, bp.ub, e.rex_dev), pca, wgs)
    g_cxf.biased++
}

//! one bundle's chain on entry `j` over its `rows` chunk rows: the copy's event waited, the first bundle landing the window,
//! the grid list, the by-row gather, gate and up, the act, down, the by-row combine a region at a time, the chain's event
[arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#streamed-layer-split")]
def private cxf_record_bundle(var e : CxfEntry; rows : int64; nb : int64; first : bool; wq, ws : uint64[3]) {
    let m & = unsafe(g_cxf.m)
    var s = g_cud.stream
    panic("dasLLAMA cuda stream: the compute stream's wait on the entry's copies did not queue ({cuda_last_error()})") if (!cuda_stream_wait_event(s, e.ev_x))
    if (first) {
        cxf_land_window(m.nk, m.npos, m.n)
    }
    let tr = ref_time_ticks()
    let one = g_env_gpu.gpu_xf_combine != 0l
    let pl = one ? cxf_pos_lists(e, rows, m.nk / m.npos, m.npos) : (nu = 0l, words = rows)
    cud_up(e.bkt_dev, e.bkt_host, pl.words * 4l)
    let k = uint(m.nk / m.npos)
    var pcg = GatherArgs(n = uint(m.n), k = k, r0 = 0u, r1 = uint(rows))
    enc_moe_gather_f16_row_cls(s, fixed_array(cxf_window_rows(), e.bkt_dev, g_cxf.xg), pcg, rows)
    g_cxf_nb[0] = nb
    g_cxf_nb[1] = nb
    g_cxf_nb[2] = nb
    let t_map = float(get_time_usec(tr))
    let sc1 = cxf_sched(e, 0, m.f1, m.nfe, g_cxf_rb1, g_cxf_row0, g_cxf_cnt, nb)
    let sc3 = cxf_sched(e, 1, m.f3, m.nfe, g_cxf_rb3, g_cxf_row0, g_cxf_cnt, nb)
    let sc2 = cxf_sched(e, 2, m.f2, m.n, g_cxf_rb2, g_cxf_row0, g_cxf_cnt, nb)
    let t_sched = float(get_time_usec(tr))
    if (cxf_claims()) {   // the bundle's pair, both words zero before its claim kernel is queued
        let at = g_cxf.claim_serial % XF_CLAIM_PAIRS
        g_cxf.claim_serial++
        unsafe {
            g_cxf.claim_host[at * 2l] = 0u
            g_cxf.claim_host[at * 2l + 1l] = 0u
        }
        g_cxf.b_at |> push(at)
        cud_xf_claim(s, g_cxf.claim_dev, e.sched[0], e.sched[1], e.sched[2], g_cxf.w_dev, e.bkt_dev, at * 2l, rows, nb * 4l, sc1.wgs, sc3.wgs, sc2.wgs,
            XF_CLAIM_PAIRS * 2l, g_cxf.b_hi[length(g_cxf.b_hi) - 1], max(g_env_gpu.gpu_pf_front, 0l))
    }
    let t_claim = float(get_time_usec(tr))
    cxf_tiles(e, 0, m.f1, wq[0], ws[0], g_cxf.xg, g_cxf.y1, m.n, m.nfe, sc1)
    cxf_tiles(e, 1, m.f3, wq[1], ws[1], g_cxf.xg, g_cxf.y2, m.n, m.nfe, sc3)
    cxf_act(e, rows, m.nfe, m.is_gelu)
    cxf_tiles(e, 2, m.f2, wq[2], ws[2], g_cxf.hf, g_cxf.ydn, m.nfe, m.n, sc2)
    let t_tiles = float(get_time_usec(tr))
    g_cxf.rec_us[0] += t_map
    g_cxf.rec_us[1] += t_sched - t_map
    g_cxf.rec_us[2] += t_claim - t_sched
    g_cxf.rec_us[3] += t_tiles - t_claim
    if (one) {
        cud_xf_combine(s, g_cxf.acc, g_cxf.w_dev, g_cxf.ydn, e.bkt_dev, m.n, m.nk / m.npos, rows, pl.nu)
        cuda_event_record(e.ev_c, s)
        g_cxf.rec_us[4] += float(get_time_usec(tr)) - t_tiles
        return
    }
    // the combine a region at a time: a bundle's experts share positions, and the by-row add takes no two rows of one dispatch on one position
    for (i in range64(nb)) {
        let rb = uint(g_cxf_row0[i])
        let cnt = g_cxf_cnt[i]
        var pcc = GkMoeCombArgs(n = uint(m.n), k = k, r0 = rb, r1 = rb + uint(cnt), goff = rb)
        enc_combine_row_cls(s, fixed_array(g_cxf.acc, g_cxf.w_dev, g_cxf.ydn, e.bkt_dev), pcc, cnt)
    }
    cuda_event_record(e.ev_c, s)
    g_cxf.rec_us[4] += float(get_time_usec(tr)) - t_tiles
}

//! MoeGpuFfnXfPushFn: regions [r_lo, r_hi) as one bundle on ring entry `pushed % XF_RING`; without `wait` an entry still in
//! flight, or CUD_XF_AHEAD bundles already unfinished, answers false and nothing is queued
[arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#streamed-layer-split")]
def cud_moe_ffn_xf_push(r_lo, r_hi : int64; wait : bool) : bool => cxf_push(r_lo, r_hi, wait, false)

//! MoeGpuFfnXfPushHostFn: the bundle's kernels read its experts off the host's pinned cache in place; false where the meet
//! has no skip chain, an expert is at no pinned slot of its stacks, or the chain is full
def cud_moe_ffn_xf_push_host(r_lo, r_hi : int64) : bool {
    cud_bind()
    return false if (!g_cxf.m.on || !cxf_host_ok(r_lo, r_hi))
    return cxf_push(r_lo, r_hi, false, true)
}

//! the host's pinned cache as group `g`'s kernels bind it: each stack's quant plane and scale plane at their device addresses
def private cxf_host_planes(g : int) : CxfPool {
    var pl = CxfPool(on = true)
    for (k in range(3)) {
        let ss & = unsafe(g_stream_stacks[g * 3 + k])
        pl.wq[k] = ss.hwq.aux
        pl.ws[k] = ss.slen > 0l ? ss.hws.aux : g_cring.ws_none
    }
    return pl
}

//! whether regions [r_lo, r_hi) can run off the host's pinned cache: the ring form under the skip chain, every stack's planes
//! mapped for the device, every expert at a slot of its own in them
def private cxf_host_ok(r_lo, r_hi : int64) : bool {
    let m & = unsafe(g_cxf.m)
    return false if (!g_cring.on || !cxf_claims() || r_lo < m.npool)
    for (k in range(3)) {
        let ss & = unsafe(g_stream_stacks[m.g * 3 + k])
        return false if (ss.hwq.aux == 0ul || (ss.slen > 0l && ss.hws.aux == 0ul))
    }
    let base = g_stream_stacks[m.g * 3].base
    for (r in range64(r_lo, r_hi)) {
        let ex = xf_region_expert(m, r, base)
        for (k in range(3)) {
            let sl = g_stream_stacks[m.g * 3 + k].slot_of[ex]
            return false if (sl < 0 || sl >= STREAM_RING_BASE)
        }
    }
    return true
}

def private cxf_push(r_lo, r_hi : int64; wait, host : bool) : bool {   // nolint:STYLE037,STYLE038 - one bundle push: the depth gate, copies, lists and record share entry `e` and the window's counters in order
    assert(!g_cxf.out_queued, "dasLLAMA cuda stream: a bundle pushed behind the window's read of its sums")
    cud_bind()
    assert(g_cxf.m.on, "dasLLAMA cuda stream: expert chain push with no window open")
    var m & = unsafe(g_cxf.m)
    let j = int(m.pushed % int64(XF_RING))
    var e & = unsafe(g_cxf.entries[j])
    var lands = !host
    if (!host && g_cring.on && cxf_claims()) {   // a bundle of ring residents lands nothing: the host takes it back for free, so the depth does not count it
        lands = false
        let base0 = g_stream_stacks[m.g * 3].base   // nolint:LINT021 - a byte offset: the subtraction and divide under int() need 64 bits
        for (r in range64(max(r_lo, m.npool), r_hi)) {
            if (g_cring.run_of[m.g * int(g_cring.nexp) + int((unsafe(m.offs1[r * 3l]) - base0) / m.ege)] < 0) {
                lands = true
                break
            }
        }
    }
    if (!wait) {
        while (m.done < m.pushed && cuda_event_ready(g_cxf.entries[int(m.done % int64(XF_RING))].ev_c)) {
            g_cxf.land_done += g_cxf.b_lands[m.done] ? 1l : 0l
            m.done++
        }
        let ahead = g_cring.on && g_env_gpu.gpu_xf_ahead > 0l ? min(g_env_gpu.gpu_xf_ahead, int64(XF_RING)) : CUD_XF_AHEAD
        // a host-read bundle is the device's only while it has next to nothing queued: the tail is the host's until the device runs dry
        let deep = host ? m.pushed - m.done >= max(g_env_gpu.gpu_pf_tail, 1l) : (lands ? g_cxf.land_pushed - g_cxf.land_done >= ahead : m.pushed - m.done >= int64(XF_RING) - 1l)
        return false if (deep || (e.pushed >= 0l && (!cuda_event_ready(e.ev_c) || !cuda_event_ready(e.ev_x))))
    }
    g_cxf.b_lands |> push(lands)
    g_cxf.land_pushed += lands ? 1l : 0l
    g_cxf.free_pushed += lands ? 0l : 1l
    let tp = ref_time_ticks()
    let bundle_rows = xf_bundle_rows(m, r_lo, r_hi)
    assert(bundle_rows >= 0l, "dasLLAMA cuda stream: the expert chain's bundle passes the chunk cap or XF_BUNDLE")
    if (e.pushed >= 0l) {   // this entry's earlier chain and copy retired: its events, its schedules and its grid list are free
        cuda_event_synchronize(e.ev_c)
        cuda_event_synchronize(e.ev_x)
    }
    let u0 = float(get_time_usec(tp))
    let base = g_stream_stacks[m.g * 3].base
    let ring = !host && moe_gpu_stream_ring()
    let ringed = !host && g_cring.on
    if (ring) {
        cxf_assign_land(r_lo, r_hi)
    } elif (ringed) {
        cring_assign(r_lo, r_hi)
    }
    let pooled = r_lo < m.npool
    let pool = pooled ? invoke(g_cxf_pool_planes, g_cxf.pool_l) : CxfPool()
    if (pooled && !pool.on) {
        panic("dasLLAMA cuda stream: the pool window names layer {g_cxf.pool_l}, which has no pool on this home")
    }
    if (!host) {   // a host-read bundle copies nothing and waits no copy: its entry's copy event stays as its last chain left it
        for (r in range64(r_lo, r_hi)) {
            cxf_push_copy(r, base, pool)
        }
        cuda_event_record(e.ev_x, g_cud.copy.stream)
    }
    let u1 = float(get_time_usec(tp))
    let lane = host ? cxf_host_planes(m.g) : (ringed ? cring_planes(m.g) : CxfPool(wq = g_cxf.slots[0].wq, ws = g_cxf.slots[0].ws))
    let rows = cxf_bundle_lists(r_lo, r_hi, e, pool, cxf_slot_blocks(m.g), host)
    let nb = r_hi - r_lo
    let u2 = float(get_time_usec(tp))
    g_cxf.b_lo |> push(r_lo)
    g_cxf.b_hi |> push(r_hi)
    cxf_record_bundle(e, rows, nb, m.pushed == 0l, pooled ? pool.wq : lane.wq, pooled ? pool.ws : lane.ws)
    let u3 = float(get_time_usec(tp))
    g_cxf.push_us[0] += u0
    g_cxf.push_us[1] += u1 - u0
    g_cxf.push_us[2] += u2 - u1
    g_cxf.push_us[3] += u3 - u2
    e.pushed = m.pushed
    if (ring) {
        cxf_land_done(r_lo, r_hi, j, m.pushed)
    } elif (ringed) {
        cring_read_bundle(r_lo, r_hi, j, m.pushed)
    }
    g_cxf.host_pushed += host ? 1l : 0l
    m.pushed++
    m.experts += nb
    g_cxf.bundles++
    g_cxf.experts += nb
    return true
}

//! MoeGpuFfnXfOutFn: the opened window's sums queued for the host behind every bundle pushed so far
def cud_moe_ffn_xf_out {
    cud_bind()
    let m & = unsafe(g_cxf.m)
    return if (!m.on || m.pushed == 0l || g_cxf.out_queued)
    cxf_close_out(m.npos, m.n)
    g_cxf.out_queued = true
}

//! MoeGpuFfnXfCloseFn: the accumulator's copy-out queued behind the pushed chains; a window that pushed nothing leaves the join to answer zero rows
[arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#streamed-layer-split")]
def cud_moe_ffn_xf_close {
    cud_bind()
    assert(g_cxf.m.on, "dasLLAMA cuda stream: per-expert chain close with no window open")
    var m & = unsafe(g_cxf.m)
    if (m.pushed > 0l && !g_cxf.out_queued) {
        cxf_close_out(m.npos, m.n)
    }
    g_cxf.pending = true
    g_cxf.per_expert = true
    g_cxf.empty = m.pushed == 0l
    g_cxf.pend_bytes = m.npos * m.n * 4l
    g_cxf.windows++
    if (g_env_gpu.gpu_prof) {
        to_log(LOG_INFO, "cud_xf_experts g{m.g} {m.experts} of {m.nregions} experts in {m.pushed} bundles, {m.nk} rows, {m.exp_bytes * m.experts / 1000000l} MB queued in {get_time_usec(m.t0)} us; pushes: wait {int(g_cxf.push_us[0])} land {int(g_cxf.push_us[1])} lists {int(g_cxf.push_us[2])} record {int(g_cxf.push_us[3])} us, {g_cxf.free_pushed - g_cxf.host_pushed} bundles of residents, {g_cxf.host_pushed} read off the host; record: map {int(g_cxf.rec_us[0])} sched {int(g_cxf.rec_us[1])} claim {int(g_cxf.rec_us[2])} tiles {int(g_cxf.rec_us[3])} combine {int(g_cxf.rec_us[4])} us\n")   // nolint:PERF026,PERF028,LINT019 — gpu_prof-gated report leg
    }
    m.on = false
}

//! RdecHotDmaFn: expert `e`'s planes off its streamed stack into slot `slot` of layer `l`'s pool on the copy stream; false where
//! the stack is not streamed or the cache does not hold the expert - the host's fill then takes it
[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#pool-dma-fill")]
def cud_rdec_hot_dma(l, slot, e, woff1 : int64; f1 : int) : bool {
    cud_bind()
    return false if (!cxf_init())
    let g = stream_group_of(woff1, f1)
    if (g < 0) {
        gpu_said_once(g_cxf_said, LOG_WARNING, "cud_rdec_hot_dma: ", "a routed layer's expert stack (fmt {f1}) is not a streamed stack - the host fill takes its misses")
        return false
    }
    let pool = invoke(g_cxf_pool_planes, l)
    assert(pool.on && slot >= 0l && slot < pool.slots, "cud_rdec_hot_dma: a slot outside the layer's pool")
    for (k in range(3)) {
        let src = stream_slot(g * 3 + k, e)
        if (!src.present) {
            gpu_said_once(g_cxf_said, LOG_WARNING, "cud_rdec_hot_dma: ", "a pool miss outside the streamed stack's resident experts - the host fill takes every such miss (a partial expert cache, DASLLAMA_EXPERT_CACHE_MB, leaves the non-resident experts to it)")
            return false
        }
        let ss & = unsafe(g_stream_stacks[g * 3 + k])
        let b = dev_block_bytes(kq_fmt_of_slot(ss.fmt))
        if (ss.qlen != pool.blk[k] * b.qsb) {   // the host's gather decodes the expert into the slot's form; a copy cannot
            gpu_said_once(g_cxf_said, LOG_WARNING, "cud_rdec_hot_dma: ", "layer {l}'s pool slot ({pool.blk[k] * b.qsb} quant bytes) and its streamed expert ({ss.qlen} bytes in stack {g * 3 + k}, format {ss.fmt}) differ - the host fill takes it")
            return false
        }
    }
    if (!g_cxf.dma_open) {
        if (empty(g_cxf.dma_evs)) {
            g_cxf.dma_evs |> reserve(CXF_DMA_RING)
            for (_i in range(CXF_DMA_RING)) {
                g_cxf.dma_evs |> push(cuda_event_create_untimed())
            }
        }
        g_cxf.dma_open = true
    }
    cxf_expert_copy(g, e, pool.wq, pool.ws, pool.blk, slot, "the DMA fill")
    g_cxf.dma_fills++
    return true
}

//! RdecHotDmaFlushFn: layer `l`'s open DMA batch fenced - the device stream's later work waits its landing
[unused_argument(l)]
def cud_rdec_hot_dma_flush(l : int64) {
    cud_bind()
    g_cring.step++
    if (g_cring.seed_filling) {
        cring_seed_more()
    }
    return if (!g_cxf.dma_open)
    if (g_cring.on && g_cxf.ring_pool_layers > 0l) {   // the ring's landings ride the copy stream unwaited: the batch's event says when its runs may be read
        g_cring.batch++
        cuda_event_record(g_cring.bev[int(g_cring.batch % int64(CXF_RING_BATCHES))], g_cud.copy.stream)
        g_cxf.dma_open = false
        return
    }
    let ev = g_cxf.dma_evs[g_cxf.dma_at]
    cuda_event_record(ev, g_cud.copy.stream)
    panic("dasLLAMA cuda stream: the compute stream's wait on the DMA fill did not queue ({cuda_last_error()})") if (!cuda_stream_wait_event(g_cud.stream, ev))
    g_cxf.dma_at = (g_cxf.dma_at + 1) % CXF_DMA_RING
    g_cxf.dma_open = false
}

//! the DMA fill's expert copies since the device came up (a cell's witness)
def cud_stream_dma_fills : int64 => g_cxf.dma_fills

//! the chain's windows, bundles, experts and biased acts since the device came up (a cell's witness)
def cud_stream_stats : tuple<windows : int64; bundles : int64; experts : int64; biased : int64> =>
    (windows = g_cxf.windows, bundles = g_cxf.bundles, experts = g_cxf.experts, biased = g_cxf.biased)

//! the model's stream state dropped: the slots, the ring entries, the chain planes and the expert cache's pinned memory; the
//! copy stream and the seats stay for the next model
def cud_stream_drop {
    cud_bind()
    return if (!g_cxf.ready)
    assert(!g_cxf.pending && !g_cxf.m.on, "dasLLAMA cuda stream: model drop with a chain in flight")
    cuda_stream_synchronize(g_cud.copy.stream)
    cud_sync()
    for (sl in g_cxf.slots) {
        for (k in range(3)) {
            cuda_mem_free(sl.wq[k])
            cuda_mem_free(sl.ws[k])
        }
        cuda_event_destroy(sl.ev)
        cuda_event_destroy(sl.rd)
    }
    g_cxf.slots |> clear()
    cring_drop()
    g_cxf.ring_pool_layers = 0l
    g_cxf.ring_pool_bytes = 0l
    g_cxf.ring_window_bytes = 0l
    g_cxf_said |> clear()   // the next model's declines log afresh
    for (e in g_cxf.entries) {
        cuda_event_destroy(e.ev_c)
        cuda_event_destroy(e.ev_x)
        cuda_event_destroy(e.ev_s)
        for (k in range(3)) {
            cuda_mem_free(e.sched[k])
            cuda_mem_free_host(e.sched_host[k])
        }
        cuda_mem_free(e.bkt_dev)
        cuda_mem_free_host(e.bkt_host)
        cuda_mem_free(e.rex_dev)
        cuda_mem_free_host(e.rex_host)
    }
    g_cxf.entries |> clear()
    g_cxf.land_entry |> clear()
    g_cxf.land_push |> clear()
    cxf_planes_drop()
    g_cxf.pool_copies = null
    g_cxf.pool_n = 0l
    g_cxf.pool_g = -1
    g_cxf.dma_open = false
    stream_cache_drop(true)
}

//! the device's stream state at the home's shutdown: the model's state dropped, then the events
def cud_stream_shutdown {
    return if (!g_cxf.ready)
    cud_stream_drop()
    for (ev in g_cxf.dma_evs) {
        cuda_event_destroy(ev)
    }
    g_cxf.dma_evs |> clear()
    cuda_event_destroy(g_cxf.ev_last)
    g_cxf.ev_last = null
    g_cxf.ready = false
}
