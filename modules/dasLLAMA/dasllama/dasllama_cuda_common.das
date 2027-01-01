options gen2
options indenting = 4
options _dasllama_internal = true

module dasllama_cuda_common shared public

require daslib/cmp
require math   // max: the zeroed buffer's 16-byte floor
require strings
require dasllama/dasllama_lint public
require cuda/das_cuda_boost public
require dasllama/dasllama_gpu_rail public   // the tower rail's roles and profile roles; `CutRail` below is this home's rail
require dasllama/dasllama_env
require dasllama/dasllama_kernel_sources
require dasllama/dasllama_gpu_knee   // set_cud_live_nvrtc: the box's raced picks hold for the compiler they were raced under
require daslib/rtti   // this_context: the context that brought the device up is the one whose end releases it

//! the device state the CUDA home's dispatch rail reads: the primary context, one stream, the warp as the subgroup
struct CudGpu {
    ready : bool
    tried : bool             //! one arm attempt a process: a box with no driver answers once
    why : string             //! the first arm's reason the device did not come up; "" once ready
    cc : CudaContext?
    name : string
    sm_count : int
    sm : int                 //! the compute capability as major x 10 + minor (sm_120 reads 120)
    subgroup_size : int64    //! a warp
    rows_per_wg : int64      //! subgroups a workgroup at `CUD_WG_X` - the GEMV ladders' output rows a workgroup
    stream : void?
    copy : CudCopy           //! the copy stream: every pinned stack's DMA rides it, apart from the launches on `stream`
    up : CudUp
    side : CudSide           //! the rail's side streams, a fork's branches (`rail_fork`)
    commit : void?           //! the recurrent commit's stream: a hybrid round's kept rows scan into their slots beside the drafter's pass
    nvrtc : int              //! the NVRTC version, read once at the arm: the prewarm's cache keys
    driver : int             //! the driver version, the same
    card : string           //! `cud_card`, once it is asked
    dry : bool              //! the lane mint's walk: every seat runs its accept / refuse arithmetic and allocates and uploads nothing (`cud_mint_dry`)
    owner_ctx : uint64       //! the context that brought this state up - the only one whose end releases it
}

struct CudCopy {
    stream : void?
}

//! the mapped host block the device stream's small uploads stage in: the word-copy kernel reads it at `dev`, the next stage
//! lands at `at`, and the cursor starts over each time the stream drains (`cud_sync`)
struct CudUp {
    host : void?
    dev : uint64
    at : int64
    on : bool   //! a swept window is running: the copy stream holds a layer's stack ahead of the device stream's small uploads
}

let CUD_SIDE_STREAMS = 2   //! a rail fork's branches beside the main stream
let CUD_SIDE_MOST = 7      //! the most of any fork (`cud_ensure_sides`)

//! the side streams a fork's branches launch on, the fork's event they wait on and the event each records for the join
struct CudSide {
    streams : void? [CUD_SIDE_MOST]
    joins : void? [CUD_SIDE_MOST]
    fork : void?
}

let CUD_WG_X = 64u   //! the kernel workgroup width the GEMV ladders size against (the Vulkan home's `WG_X`)
let FP4_RUNG_SM = 120   //! the first compute capability with the FP4 tensor rung (the block-scaled mma, an `sm_120a` text): below it the FP4 leaf has no kernel

var g_cud : CudGpu

//! the calling thread bound to the ready device ahead of a serving seat's device work: a host that steps a model from a thread
//! other than the one that loaded it reaches the driver unbound otherwise; no device, nothing to bind
[arch(at="../ARCHITECTURE_GPU_ASYMMETRIES_CUDA.md#cuda-thread-binding")]
def cud_bind() {
    verify(!g_cud.ready || cuda_bind_context(g_cud.cc), "dasLLAMA cuda: the device is ready and the calling thread cannot bind its context")
}

//! the tier's device, made ready once a context and bound to the calling thread at every entry
[arch(at="../ARCHITECTURE_GPU_ASYMMETRIES_CUDA.md#cuda-thread-binding")]
def cud_init() : bool {
    return cuda_bind_context(g_cud.cc) if (g_cud.ready)
    return false if (g_cud.tried)
    return cud_init_first()
}

//! the setting that launches the kernels a race times another way, "" = it is not set, or this card has the one way alone
def cud_launch_settings : string => g_cud.sm >= 90 && !cuda_launch_pdl() ? "DASLLAMA_CUDA_PDL=0" : ""

//! the card, what compiles for it, the sources its kernels come from and how they are launched: what a race's result holds for. The card is up
def cud_card : string {
    if (empty(g_cud.card)) {
        var inscope words <- ["{g_cud.name}", "{g_cud.sm_count} SMs", "sm_{g_cud.sm}", "driver {g_cud.driver}", "nvrtc {g_cud.nvrtc}", cuda_kernel_sources_digest()]
        let set = cud_launch_settings()
        if (!empty(set)) {
            words |> push(set)
        }
        g_cud.card = card_line(words)
    }
    return g_cud.card
}

//! a fork recorded on stream `s`: a side stream branched off it (`cud_fork_branch`) waits on what `s` held up to here and on nothing `s` is given after
def cud_fork_mark(var s : void?) : bool => cuda_event_record(g_cud.side.fork, s)

//! side stream `i` branched off the fork last recorded: the launches encoded on it from here run beside the forked stream's
def cud_fork_branch(i : int) : bool => cuda_stream_wait_event(g_cud.side.streams[i], g_cud.side.fork)

//! side stream `i` joined: `s` goes on once that stream's launches are done
def cud_fork_join(var s : void?; i : int) : bool =>
    cuda_event_record(g_cud.side.joins[i], g_cud.side.streams[i]) && cuda_stream_wait_event(s, g_cud.side.joins[i])

//! side streams 0 .. `n` - 1 and their events, made where they are missing; `n` is `CUD_SIDE_MOST` at most; false = the driver makes no more
def cud_ensure_sides(n : int) : bool {
    var side & = unsafe(g_cud.side)
    for (i in range(n)) {
        if (side.streams[i] == null) {
            side.streams[i] = cuda_stream_create()
        }
        if (side.joins[i] == null) {
            side.joins[i] = cuda_event_create_untimed()
        }
        return false if (side.streams[i] == null || side.joins[i] == null)
    }
    return true
}

//! one [cuda_dispatch] kernel's text, seeded at program start
struct CudKernelText {
    name : string
    text : string
    is_arch_specific : bool   //! an `sm_<cc>a` text: the FP4 rung's
}

var private g_cud_texts : array<CudKernelText>   //! every seeded kernel's text, in seed order
var private g_cud_prewarm_report : CudaPrewarmReport   //! what the last first-arm prewarm did

//! the kernel texts: every [cuda_dispatch] kernel the program links, with its text
def cud_kernel_texts : array<CudKernelText> => clone_to_move(g_cud_texts)

//! a card of compute capability `sm` has a target for a text: an arch-specific one needs the
//! FP4 rung
def cud_has_target(sm : int; is_arch_specific : bool) : bool => !is_arch_specific || sm >= FP4_RUNG_SM

//! the cubin cache folder under the knob `knob`: `CUDA_CACHE_DIR` where it is unset
def cud_cache_dir_of(knob : string) : string => empty(knob) ? CUDA_CACHE_DIR : knob

def cud_cache_dir : string => cud_cache_dir_of(g_env_vulkan.cuda_cache_dir)

//! the prewarm of every seeded kernel a card of compute capability `sm` has a target for into
//! `cache_dir`, keyed by the NVRTC and driver versions given
def cud_prewarm_for(sm : int; cache_dir : string; nvrtc, driver : int; compile : CudaPrewarmCompile) : CudaPrewarmReport {
    let texts <- [for (k in g_cud_texts);
        CudaPrewarmText(name = k.name, source = k.text, compile_opts <- cuda_text_compile_options(sm, k.text));
        where cud_has_target(sm, k.is_arch_specific)]
    return <- cubin_prewarm(texts, cache_dir, nvrtc, driver, compile)
}

var private g_cud_prewarm_rows = -1   //! the kernel texts the last prewarm of this arm saw; -1 before the first

//! the prewarm at a kernel load: every kernel's cubin compiled into the cache ahead of the load,
//! so each load reads its file; a text seeded after the last prewarm brings one more
[cold_path]
def private cud_prewarm {
    g_cud_prewarm_rows = length(g_cud_texts)
    let knob = g_env_vulkan.cuda_cache_dir
    let dir = cud_cache_dir_of(knob)
    var r <- cud_prewarm_for(g_cud.sm, dir, g_cud.nvrtc, g_cud.driver, @@cuda_compile_cubin_unchecked)
    let folder = empty(knob) ? dir : "DASLLAMA_CUDA_CACHE_DIR={dir}"
    to_log(LOG_INFO, "dasLLAMA cuda tier: kernel prewarm {r.wall_ms} ms - {r.compiled} kernels compiled on {r.workers} workers, {r.cached} read from the cache ({folder}), {r.failed} failed\n")
    for (f in r.failures) {
        to_log(LOG_WARNING, "dasLLAMA cuda tier: {f.name} did not compile in the kernel prewarm; its load reports the log\n")
    }
    delete g_cud_prewarm_report
    g_cud_prewarm_report <- r
}

//! what the last prewarm of this context did
def cud_prewarm_report : CudaPrewarmReport => clone_to_move(g_cud_prewarm_report)

[cold_path]
def private cud_init_first() : bool {
    g_cud.tried = true
    if (!cuda_available()) {
        g_cud.why = "no CUDA driver on this box"
        to_log(LOG_INFO, "dasLLAMA cuda tier: {g_cud.why}\n")
        return false
    }
    if (!cuda_nvrtc_available()) {
        g_cud.why = "the driver loads but NVRTC does not - kernels cannot compile"
        to_log(LOG_WARNING, "dasLLAMA cuda tier: {g_cud.why}\n")
        return false
    }
    var cc = cuda_create_context(0)
    if (cc == null) {
        g_cud.why = "no context: {cuda_last_error()}"
        to_log(LOG_WARNING, "dasLLAMA cuda tier: {g_cud.why}\n")
        return false
    }
    g_cud.cc = cc
    g_cud.name = cuda_device_name(cc)
    g_cud.sm_count = cuda_device_sm_count(cc)
    g_cud.sm = cuda_device_compute_capability(cc)
    g_cud.subgroup_size = 32l
    g_cud.rows_per_wg = int64(CUD_WG_X / 32u)
    g_cud.stream = cuda_stream_create()
    g_cud.copy.stream = cuda_stream_create()
    g_cud.commit = cuda_stream_create()
    cud_ensure_sides(CUD_SIDE_STREAMS)
    g_cud.side.fork = cuda_event_create_untimed()
    g_cud.ready = true
    g_cud.owner_ctx = intptr(unsafe(addr(this_context())))
    cuda_set_launch_pdl(g_cud.sm >= 90 && g_env_vulkan.cuda_pdl != 0l)   // every kernel of the home comes through the emitter, which puts the entry wait in each
    g_cud.driver = cuda_driver_version()
    g_cud.nvrtc = cuda_nvrtc_version()
    set_cud_live_nvrtc(int64(g_cud.nvrtc))
    set_cud_card(cud_card())
    if (!cud_picks_hold()) {
        let on = empty(cud_box_picks().raced_on) ? "under NVRTC {cud_raced_nvrtc()}" : "on {cud_box_picks().raced_on}"
        to_log(LOG_WARNING, "dasLLAMA cuda tier: the box's CUDA picks (cud_split_k_tgs, cud_attn_wave, cud_attn_wave_blk, cud_fa_masked_fp4, cud_mmq_split_tgs) were raced {on} and this process drives {cud_card()} - they read as unraced until they are raced again\n")
    }
    to_log(LOG_INFO, "dasLLAMA cuda tier: device ready ({g_cud.name}, {g_cud.sm_count} SMs, sm_{g_cud.sm}, driver {g_cud.driver}, nvrtc {g_cud.nvrtc}, programmatic dependent launch {cuda_launch_pdl() ? "on" : "off"}, the TTS seats' shots in plain stream order by default)\n")
    return true
}

var private g_cud_proc_bufs : array<uint64>   //! device buffers a family holds for the process (the kq grid codebooks): the shutdown frees them

//! a device buffer the shutdown frees
def cud_proc_buf(b : uint64) {
    g_cud_proc_bufs |> push(b)
}

//! the device epoch: a shutdown moves it, so a holder of a process buffer knows its buffer went with the last device
def cud_epoch() : int => g_cud_epoch

var private g_cud_shutdown_hooks : array<function<() : void>>   //! the home's other modules' device state, dropped ahead of the context (the stream chain's)

//! `f` runs at the shutdown before the device goes: a module whose state the context owns registers it once
def cud_on_shutdown(f : function<() : void>) {
    g_cud_shutdown_hooks |> push(f)
}

//! every loaded kernel module released and the device state dropped; a class rebuilds its functions on its next ensure
def cud_shutdown() {
    return if (!g_cud.ready)
    for (f in g_cud_shutdown_hooks) {
        invoke(f)
    }
    for (b in g_cud_proc_bufs) {
        cuda_mem_free(b)
    }
    g_cud_proc_bufs |> clear()
    for (m in g_cud_modules) {
        cuda_release(m)
    }
    g_cud_modules |> clear()
    g_cud_off_rung |> clear()
    g_cud_epoch++
    g_cud_prewarm_rows = -1
    cuda_mem_free_host(g_cud.up.host)
    g_cud.up = CudUp()
    cuda_stream_destroy(g_cud.stream)
    g_cud.stream = null
    cuda_stream_destroy(g_cud.copy.stream)
    g_cud.copy.stream = null
    cuda_stream_destroy(g_cud.commit)
    g_cud.commit = null
    for (i in range(CUD_SIDE_MOST)) {
        cuda_stream_destroy(g_cud.side.streams[i])
        cuda_event_destroy(g_cud.side.joins[i])
    }
    cuda_event_destroy(g_cud.side.fork)
    g_cud.side = CudSide()
    cuda_release(g_cud.cc)
    g_cud.cc = null
    g_cud.ready = false
    g_cud.tried = false
}

//! this context's device state given back at its end: `cud_shutdown` where the device came up and the ending thread binds it
[finalize, arch(at="../ARCHITECTURE_GPU.md#cuda-context-release")]
def cud_context_release {
    return if (!g_cud.ready || g_cud.owner_ctx != intptr(unsafe(addr(this_context()))) || !cuda_bind_context(g_cud.cc))
    cud_shutdown()
}

def cud_sync() : bool {
    return false if (!g_cud.ready || !cuda_stream_synchronize(g_cud.stream))
    g_cud.up.at = 0l
    return true
}

var private g_cud_modules : array<CudaModule?>   //! every kernel module loaded under the live device, released at shutdown
var private g_cud_off_rung : table<string>   //! the kernels this card has no target for: FP4 rung texts below `FP4_RUNG_SM`
var private g_cud_epoch = 0   //! bumped at shutdown: a class built under an older epoch rebuilds

struct CudClass {
    ready : bool
    epoch : int
    fns : array<void?>        //! one per [cuda_dispatch] kernel, by ordinal
    names : array<string>     //! ... the census name each launches under
    smem : array<uint>        //! ... the dynamic shared bytes its launch passes
    blocks : array<uint3>     //! ... its block
}

def cud_class_init(var c : CudClass) {
    c.ready = true
    c.epoch = g_cud_epoch
}

def cud_fn_made(c : CudClass; ord : int) : bool =>
    c.ready && c.epoch == g_cud_epoch && ord < length(c.fns) && c.fns[ord] != null

//! a mapped host block: the host's pointer and the device's address of the same bytes
struct CudMapped {
    host : void?
    dev : uint64
}

let CUD_VRAM_HEADROOM = 512l << 20l   //! the bytes a budget leaves the driver, the kernels' modules and the display

//! the classifier rows a draft scores of `vocab` on this home: every one where `DASLLAMA_DRAFT_ROWS` names no count
[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#vk-draft-rows")]
def cud_draft_rows(vocab : int64) : int64 => draft_rows_of(draft_rows_asked(), 0l, vocab)

//! the free bytes of the card a plan may fill, the other processes' growth left out too: a card filled past it is not refused on
//! Windows, which moves planes to system memory without a word
def cud_plan_room : uint64 => uint64(max(int64(cuda_device_unclaimed_memory()) - 2l * CUD_VRAM_HEADROOM, 0l))

//! `bytes` of device memory, zeroed (0 and `oom` where the card has no room)
def cud_dev_zero(var oom : bool&; bytes : int64) : uint64 {
    let d = cuda_mem_alloc(uint64(max(bytes, 16l)))
    if (d == 0ul) {
        oom = true
        return 0ul
    }
    cuda_memset_d8(d, 0u8, uint64(max(bytes, 16l)), g_cud.stream)
    return d
}

//! `bytes` of `src` into a fresh device buffer (0 and `oom` where the card has no room)
def cud_dev_from(var oom : bool&; src : void?; bytes : int64) : uint64 {
    let d = cuda_mem_alloc(uint64(bytes))
    if (d == 0ul) {
        oom = true
        return 0ul
    }
    cuda_memcpy_htod(d, src, uint64(bytes), g_cud.stream)
    return d
}

//! `bytes` of mapped host memory (a null host and `oom` where the host has no room)
def cud_mapped_make(var oom : bool&; bytes : int64) : CudMapped {
    let m = cuda_mem_alloc_host_mapped(uint64(bytes))
    if (m.host == null) {
        oom = true
    }
    return CudMapped(host = m.host, dev = m.dev)
}

//! the block's host memory freed, the record emptied
def cud_mapped_free(var m : CudMapped) {
    if (m.host != null) {
        cuda_mem_free_host(m.host)
    }
    m = CudMapped()
}

//! the class modules whose kernels with no shared memory leave the carveout to the driver: the tower families' own
let private CUD_L1_CLASS_MODULES = fixed_array("dasllama_cuda_classes_front", "dasllama_cuda_classes_blocks", "dasllama_cuda_classes_asr")

//! the class modules whose every kernel leaves the carveout to the driver, shared memory or
//! none: a family whose kernels re-read one plane through L1 (the rows tensor leaf's feed, read
//! by every tile; the TTS recurrence's matrix, every step)
let private CUD_L1_FAMILY_MODULES = fixed_array("dasllama_cuda_classes_rows",
    "dasllama_cuda_classes_tts")

def cud_l1_scoped(class_module : string; smem : uint64) : bool {
    //! a kernel of `class_module` taking `smem` bytes of shared memory leaves the carveout to the
    //! driver under the policy
    return (has_value(CUD_L1_FAMILY_MODULES, class_module)
        || (smem == 0ul && has_value(CUD_L1_CLASS_MODULES, class_module)))
}

var private g_cud_l1_full = false   //! the scoped kernels (`cud_l1_scoped`) take the full carveout too (`set_cuda_tower_carveout_full`)
var private g_cud_l1_fns : array<void?>   //! the loaded kernels the scoped policy leaves to the driver, this epoch's
var private g_cud_l1_epoch = -1
var private g_cud_blocks_sm : table<string; int>   //! a loaded kernel's resident blocks an SM, by kernel name (`cud_kernel_grid_cap`)

//! the carveout a scoped kernel asks under the policy: the whole of it, or the driver's split (-1, the driver default)
def private cud_l1_carveout : int => g_cud_l1_full ? 100 : -1

//! Test A/B seat: the scoped kernels (`cud_l1_scoped`) on the full carveout (`on`) or the driver's split, re-applied to every
//! kernel already loaded; answers the setting it replaced
def set_cuda_tower_carveout_full(on : bool) : bool {
    let was = g_cud_l1_full
    g_cud_l1_full = on
    if (on != was) {
        to_log(LOG_INFO, "dasLLAMA cuda tier: set_cuda_tower_carveout_full({on}) - the scoped kernels (`cud_l1_scoped`) take {on ? "the full carveout" : "the driver's split"}\n")
        if (g_cud_l1_epoch == g_cud_epoch) {
            for (fn in g_cud_l1_fns) {
                cuda_function_set_shared_carveout(fn, cud_l1_carveout())
            }
        }
    }
    return was
}

def cuda_tower_carveout_full : bool => g_cud_l1_full

//! the kernel's function, stamped in class module `class_module`, loaded from its cached cubin into slot `ord`; false with the reason logged where it fails
[cold_path, arch(at="../ARCHITECTURE_GPU_ASYMMETRIES_CUDA.md#cuda-carveout")]
def cud_class_fn(var c : CudClass; ord : int; text, entry : string; smem : uint64; blk : uint3; kernel, class_module : string) : bool {
    if (c.epoch != g_cud_epoch) {
        c.fns |> clear()
        c.epoch = g_cud_epoch
    }
    while (length(c.fns) <= ord) {
        c.fns |> push(null)
        c.names |> push("")
        c.smem |> push(0u)
        c.blocks |> push(uint3(1u, 1u, 1u))
    }
    if (g_cud_prewarm_rows != length(g_cud_texts)) {
        cud_prewarm()
    }
    return false if (key_exists(g_cud_off_rung, kernel))
    if (!cud_has_target(g_cud.sm, cuda_source_is_arch_specific(text))) {
        g_cud_off_rung |> insert(kernel)
        to_log(LOG_INFO, "dasLLAMA cuda tier: {kernel}: on the FP4 rung, which starts at compute capability {FP4_RUNG_SM}; this card is {g_cud.sm}, so it has no kernel\n")
        return false
    }
    var err : string
    var mod : CudaModule?
    let fn = function_from_source([cc = g_cud.cc, source = text, name = kernel, entry = entry, mod = mod, error = err,
        shared_bytes = uint(smem), cache_dir = cud_cache_dir()])
    if (fn == null) {
        to_log(LOG_ERROR, "dasLLAMA cuda tier: {kernel}: {err}\n")
        return false
    }
    g_cud_modules |> push(mod)
    c.fns[ord] = fn
    c.names[ord] = kernel
    c.smem[ord] = uint(smem)
    c.blocks[ord] = blk
    let threads = int(blk.x * blk.y * blk.z)
    let scoped = cud_l1_scoped(class_module, smem)
    if (scoped) {
        if (g_cud_l1_epoch != g_cud_epoch) {
            g_cud_l1_fns |> clear()
            g_cud_l1_epoch = g_cud_epoch
        }
        g_cud_l1_fns |> push(fn)
    }
    let full_carveout = !scoped || g_cud_l1_full
    if (full_carveout) {
        cuda_function_set_shared_carveout(fn, 100)
    }
    let per_sm = cuda_function_blocks_per_sm(fn, threads, smem)
    g_cud_blocks_sm |> insert(kernel, per_sm)
    to_log(LOG_INFO, "dasLLAMA cuda tier: {kernel} ({class_module}): {cuda_function_regs(fn)} registers a thread, {smem} bytes of dynamic shared memory, {per_sm} blocks of {threads} threads an SM, the carveout {full_carveout ? "full" : "the driver's"}\n")
    return true
}

//! the widest grid of loaded kernel `kernel` whose blocks are all resident at once: its blocks an SM by the card's SMs; 0
//! where the kernel is not loaded. A kernel whose blocks wait on each other inside one launch never takes a wider grid
def cud_kernel_grid_cap(kernel : string) : int64 => int64(g_cud_blocks_sm?[kernel] ?? 0) * int64(g_cud.sm_count)

var private @scratch g_cud_blob : array<uint8>   //! the launch's parameter blob, rebuilt a launch; the driver copies it at the launch call

//! how the launch rail treats a launch: run it and count it, only fold it into the walk's hash and count it (a dry walk), or run it
//! uncounted (the capture of a walk a dry walk counted)
enum CudWalk {
    run
    dry
    quiet
}

var private g_cud_walk = CudWalk.run
var private g_cud_walk_hash = 0ul

//! the launches and transfers `blk` issues, walked under `mode`; a dry walk answers its hash of them in order
[arch(at="../ARCHITECTURE_GPU_ASYMMETRIES_CUDA.md#cuda-chain-graphs")]
def cud_walk(mode : CudWalk; blk : block<void>) : uint64 {
    g_cud_walk = mode
    g_cud_walk_hash = 0x9e37ul
    invoke(blk)
    g_cud_walk = CudWalk.run
    return g_cud_walk_hash
}

//! a dry walk folds a transfer of `bytes` from `src` to `dst` (`src` 0: a zeroed range) into its hash; true where the walk is dry
def cud_walk_transfer(dst, src : uint64; bytes : int64) : bool {
    return false if (g_cud_walk != CudWalk.dry)
    g_cud_walk_hash = hash_combine64(hash_combine64(hash_combine64(g_cud_walk_hash, dst), src), uint64(bytes))
    return true
}

let CUD_WALK_FORK = 0xf0ul     //! the stream-switch words a dry walk folds: a rail fork, a branch (plus the branch's number), a join
let CUD_WALK_BRANCH = 0xb0ul
let CUD_WALK_JOIN = 0xf1ul

//! a dry walk folds a stream switch `word` (`CUD_WALK_FORK`, `CUD_WALK_BRANCH` + the branch, `CUD_WALK_JOIN`) into its hash; true where the walk is dry
def cud_walk_mark(word : uint64) : bool {
    return false if (g_cud_walk != CudWalk.dry)
    g_cud_walk_hash = hash_combine64(g_cud_walk_hash, word)
    return true
}

var private g_cud_skip : array<string>   //! census-name fragments whose launches are dropped (`set_cuda_kernel_skip`)

//! the pricing rail's list (`set_cuda_kernel_skip`): a launch of a kernel whose census name holds one of the comma-separated
//! `frags` is dropped from here on - a command captured before the call keeps the launches it was captured with
def cud_kernel_skip_set(frags : string) {
    delete g_cud_skip
    g_cud_skip <- kernel_skip_parse(frags)
    to_log(LOG_WARNING, "dasLLAMA cuda tier: set_cuda_kernel_skip(\"{frags}\") - the launches of {length(g_cud_skip)} kernel name fragment(s) are dropped: timings only, the output is garbage\n")
}

[cold_path]
def cud_time_key(name : string) : string
    => empty(g_cud_time_site) ? name : "{g_cud_time_site} | {name}"

//! one launch of the class's kernel `ord`: `bufs` the device addresses in binding order, `pc` the args struct, `groups` blocks
def cud_launch(c : CudClass; ord : int; stream : void?; bufs : uint64 const[]; pc : auto(PT); groups : uint) {
    if (!cud_fn_made(c, ord)) {
        panic("dasLLAMA cuda tier: kernel slot {ord} launched before its ensure")
    }
    return if (!empty(g_cud_skip) && kernel_skip_hit(g_cud_skip, c.names[ord]))
    let nb = length(bufs)
    let pbytes = typeinfo sizeof(type<PT>)
    let len = (nb * 8 + pbytes + 7) / 8 * 8
    g_cud_blob |> resize(len)
    unsafe {
        memcpy(addr<void?>(g_cud_blob[0]), addr<void?>(bufs[0]), int64(nb * 8))
        memcpy(addr<void?>(g_cud_blob[nb * 8]), addr<void?>(pc), int64(pbytes))
    }
    for (i in range(nb * 8 + pbytes, len)) {
        g_cud_blob[i] = 0u8
    }
    let timed = g_cud_timing && g_cud_walk != CudWalk.dry
    let tkey = timed ? cud_time_key(c.names[ord]) : ""
    if (timed) {
        let ta = ref_time_ticks()
        cuda_stream_synchronize(stream)
        g_cud_ahead[tkey] = (g_cud_ahead?[tkey] ?? 0l) + get_time_nsec(ta)   // nolint:PERF026 — the profile rail's key inserts at its first timed launch
    }
    let t0 = g_cud_timing ? ref_time_ticks() : 0l
    g_cud_launch_serial++
    if (g_cud_walk == CudWalk.dry) {
        var h = hash_combine64(hash_combine64(g_cud_walk_hash, intptr(c.fns[ord])), uint64(groups))
        unsafe {
            let words = reinterpret<uint64 const?>(addr<void?>(g_cud_blob[0]))
            for (i in range(len / 8)) {
                h = hash_combine64(h, words[i])
            }
        }
        g_cud_walk_hash = h
    } elif (!cuda_launch(c.fns[ord], uint3(groups, 1u, 1u), c.blocks[ord], c.smem[ord], stream, unsafe(addr<void?>(g_cud_blob[0])), uint64(len))) {
        panic("dasLLAMA cuda tier: {c.names[ord]} launch failed: {cuda_last_error()}")
    }
    if (timed) {
        cuda_stream_synchronize(stream)
        g_cud_times[tkey] = (g_cud_times?[tkey] ?? 0l) + get_time_nsec(t0)   // nolint:PERF026 — the profile rail's key inserts at its first timed launch
        g_cud_time_n[tkey] = (g_cud_time_n?[tkey] ?? 0l) + 1l   // nolint:PERF026 — the same
    }
    return if (g_cud_walk == CudWalk.quiet)
    g_cud_census[c.names[ord]] = (g_cud_census?[c.names[ord]] ?? 0) + 1   // nolint:PERF026 — a kernel's key inserts at its first launch, a count after
}

var private g_cud_launch_serial = 0l

//! the launches the rail has taken, a dry walk's among them: two reads that agree saw no kernel launch between them
def cud_launch_serial : int64 => g_cud_launch_serial

var private g_cud_timing = false
var private g_cud_times : table<string; int64>
var private g_cud_ahead : table<string; int64>   //! the wait, a kernel, on what its stream held ahead of the launch: copies, another stream's event

//! the profile rail: every launch waited on its stream and its wall time summed under its kernel's name, the stream drained ahead
//! of it and that wait - the copies and the events queued since the launch before - summed apart; a driver that replays
//! captured graphs runs its commands plainly while the rail is on (`cud_launch_timing_on`), since a capture launches nothing
def cud_launch_timing(on : bool) {
    g_cud_timing = on
}

def cud_launch_timing_on : bool => g_cud_timing

var private g_cud_time_site = ""

//! the profile rail's site: the timed launches from here on sum under `<site> | <kernel>`, so one kernel's time splits by the
//! chain step that launched it; "" sums under the kernel alone. A driver names its steps whether the rail is on or not
def cud_time_site(site : string) {
    g_cud_time_site = site
}

var private g_cud_time_n : table<string; int64>

//! the wall time `kernel`'s timed launches took this process, in nanoseconds
def cud_kernel_time_ns(kernel : string) : int64 => g_cud_times?[kernel] ?? 0l

//! every kernel the profile rail timed since the last call: its milliseconds and launches, and under `ahead of <kernel>` the wait
//! on what its stream held ahead of those launches, the widest first; the rail's sums start over
def cud_kernel_times_take : array<tuple<ms : double; n : int64; name : string>> {
    var rows <- [for (name, ns in keys(g_cud_times), values(g_cud_times)); (ms = double(ns) / 1.0e6lf, n = g_cud_time_n?[name] ?? 0l, name = name)]
    for (name, ns in keys(g_cud_ahead), values(g_cud_ahead)) {
        rows |> push((ms = double(ns) / 1.0e6lf, n = g_cud_time_n?[name] ?? 0l, name = "ahead of {name}"))
    }
    sort(rows) <| cmp_by(-_.ms)
    g_cud_ahead |> clear()
    g_cud_times |> clear()
    g_cud_time_n |> clear()
    return <- rows
}

//! one GEMM site's cm2 pick for an encode: the tile column, its class slot, the k split and the workgroups its schedule map carries
struct CutPick {
    tc : int64
    tci : int
    nsplit : int64
    ksplit : int64
    groups : int64
}

//! the CUDA home's tower rail: the stream a chain body launches on, the planes by role (`TowerBuf`), the lane the chain
//! rides, and its GEMM sites' cm2 picks and bound planes (`dasllama_gpu_rail`); no hazard record, no sets - the stream orders
//! the launches, and a fork's branches launch on side streams its join waits on
struct CutRail {
    stream : void?
    main : void?         //! the stream a fork branched off (`rail_fork`), the one its join returns to
    branched : uint      //! the side streams the open fork launched on, a bit each
    bufs : RailBuf[TOWER_BUFS]
    lane : RailLane
    norms_base : int64   //! 0: this home uploads the blob whole, so every weight offset reads from the plane's start
    ones_off : int64     //! the ones row's element in the norms plane (the weightless rms reads it)
    cap_rows : int64     //! the scratch's row capacity: the im2col fills the column plane to it
    sites : CutPick[RAIL_SITES]          //! each GEMM site's cm2 pick
    binds : RailSiteBind[RAIL_SITES]     //! each GEMM site's planes and weight format
    @scratch @exact_size maps : array<uint>   //! the encode's schedule map offsets, one a GEMM record
}

//! the device address the plane at `role` binds at on a CUDA rail: its buffer's, past the seat's byte offset
def rail_dev(rl : CutRail; role : TowerBuf) : uint64 => rl.bufs[int(role)].dev + uint64(rl.bufs[int(role)].off)

//! kernel `ord` of the class launched over the rail's planes at `roles`: what the [cuda_dispatch] rail overload `enc_<name>(rl, roles, pc, ...)` calls
[arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL.md#tower-rail")]
def cud_rail_launch(c : CudClass; ord : int; rl : CutRail; roles : auto(R); pc : auto(PT); groups : uint) {
    var bufs : uint64[typeinfo dim(roles)]
    for (i in range(typeinfo dim(roles))) {
        bufs[i] = rail_dev(rl, roles[i])
    }
    cud_launch(c, ord, rl.stream, bufs, pc, groups)
}

var private g_cud_census : table<string; int>
var private g_cud_ensures : table<string; function<() : bool>>   //! every [cuda_dispatch] kernel's ensure, seeded at program start: the coverage universe, and the compile gate's reach

//! every [cuda_dispatch] kernel joins the coverage universe and the kernel texts at program start (the macro generates an
//! [init] calling this)
def cud_census_seed(kernel : string; ensure : function<() : bool>; text : string) {
    g_cud_ensures[kernel] = ensure
    g_cud_texts |> push(CudKernelText(name = kernel, text = text, is_arch_specific = cuda_source_is_arch_specific(text)))
}

//! every seeded kernel's ensure run: the names whose function did not compile or load (the home's NVRTC compile gate);
//! a kernel this card has no target for (`cud_off_rung_names`) is not one of them
def cud_ensure_all : array<string> {
    var failed <- [for (name in cud_kernel_names()); name; where !invoke(g_cud_ensures[name]) && !key_exists(g_cud_off_rung, name)]
    return <- failed
}

//! the kernels an ensure found on the FP4 rung with the card below it, sorted
def cud_off_rung_names : array<string> {
    var names <- [for (k in keys(g_cud_off_rung)); k]
    names |> sort()
    return <- names
}

//! Per-kernel launch counts (name -> count): every seeded [cuda_dispatch] kernel appears, so a 0 row is compiled but never launched
def cud_kernel_coverage() : table<string; int64> {
    var out <- {for (name in keys(g_cud_ensures)); name => int64(g_cud_census?[name] ?? 0)}
    return <- out
}

//! the launches `kernel` took this process; a name nothing seeded panics, so a misspelt key cannot read as a zero count
def cud_kernel_coverage_of(kernel : string) : int {
    if (!key_exists(g_cud_ensures, kernel)) {
        panic("dasLLAMA cuda tier: no kernel named {kernel} in the census")
    }
    return g_cud_census?[kernel] ?? 0
}

//! the census count of `kernel`'s dispatches, -1 for a name outside this home's census (a cell's witness over a stamp name
//! the other home spells): the Vulkan cells' `<stem>_spv` names read this home's `<stem>_cuda` through it
def cud_kernel_census_of(kernel : string) : int64 =>
    key_exists(g_cud_ensures, kernel) ? int64(g_cud_census?[kernel] ?? 0) : -1l

def cud_kernel_names : array<string> {
    var names <- [for (k in keys(g_cud_ensures)); k]
    names |> sort()
    return <- names
}

//! the milliseconds `blk`'s launches take on the device stream, event to event
def cud_time_ms(blk : block<void>) : float {
    let e0 = cuda_event_create()
    let e1 = cuda_event_create()
    cuda_event_record(e0, g_cud.stream)
    invoke(blk)
    cuda_event_record(e1, g_cud.stream)
    cuda_event_synchronize(e1)
    let ms = cuda_event_elapsed_ms(e0, e1)
    cuda_event_destroy(e0)
    cuda_event_destroy(e1)
    return ms
}
